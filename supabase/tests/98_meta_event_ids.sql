-- Database tests: Meta checkouts and purchases counted once from the browser and the database (part 93). Runs after 33
-- (its stand-in for Meta's answers). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261231000112_meta_event_ids.sql
\ir ../migrations/20261231000112_meta_event_ids.sql

-- Meta's answers, without the internet (as in 33).
create table if not exists test.meta_calls (id serial, url text, body jsonb);
create or replace function app.wa_http(p_studio uuid, p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 15000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into test.meta_calls (url, body) values (p_url, p_body::jsonb);
  return jsonb_build_object('status', 200, 'body', jsonb_build_object('events_received', jsonb_array_length(p_body::jsonb->'data'), 'fbtrace_id', 'T1')::text);
end $$;

begin;
update public.studios set settings = settings - 'meta' where id = :studio;
delete from public.studio_secrets where studio_id = :studio and key = 'meta_capi_token';

-- 1. Sending is off and no token: the checkout is still kept, under the ID the browser uses -----------------------------
-- (the website hashes the receipt token the same way: SHA-256, first 32 characters).
insert into public.online_bookings (studio_id, token, program, term, program_name, term_label, slot_text, start_date, end_date, amount, name, phone, email, status, page)
values (:studio, '0123456789abcdef0123456789abcdef', 'dayclub', 'm1', 'Day Club', '1 month', '4:30 PM', current_date + 1, current_date + 30, 1499,
        'Meta Ninety Three', '9703199301', 'm93@example.com', 'held', '/day-club');
select id as b1 from public.online_bookings where token = '0123456789abcdef0123456789abcdef' \gset
select test.eq((select event_id || '|' || status from public.meta_events where booking_id = :'b1' and event_name = 'InitiateCheckout'),
  'checkout-3eb1bd439947eb762998e566ccc2e099|queued', 'checkout kept while sending is off, ID from the token''s hash');
select test.eq((select payload::text like '%0123456789abcdef%' from public.meta_events where booking_id = :'b1'), false, 'the receipt token itself never goes to Meta');
select test.eq(app.run_meta_events(), 0, 'nothing sent while off');
select test.eq((select status from public.meta_events where booking_id = :'b1' and event_name = 'InitiateCheckout'), 'queued', 'still waiting');

-- 2. Paid: one Purchase, with what was paid, in rupees, the plan and the receipt number ---------------------------------
update public.online_bookings set status = 'paid', paid_at = now(), receipt_no = 'SFG-R/09301/26-27' where id = :'b1';
update public.online_bookings set status = 'paid' where id = :'b1';
select payload as p from public.meta_events where booking_id = :'b1' and event_name = 'Purchase' \gset
select test.eq((select count(*) from public.meta_events where booking_id = :'b1' and event_name = 'Purchase')::int, 1, 'one Purchase, however often it is saved');
select test.eq(:'p'::jsonb->>'event_id', 'purchase-3eb1bd439947eb762998e566ccc2e099', 'Purchase ID matches the browser''s');
select test.eq((:'p'::jsonb->'custom_data'->>'value')::numeric, 1499::numeric, 'value: the amount paid');
select test.eq(:'p'::jsonb->'custom_data'->>'currency', 'INR', 'INR');
select test.eq(:'p'::jsonb->'custom_data'->>'content_name', 'Day Club · 1 month', 'the plan');
select test.eq(:'p'::jsonb->'custom_data'->>'order_id', 'SFG-R/09301/26-27', 'order ID: the receipt number');

-- 3. A deposit: the value is the part paid now, not the plan's price --------------------------------------------------
insert into public.online_bookings (studio_id, program, term, program_name, term_label, slot_text, start_date, end_date, amount, full_price, name, phone, status, page)
values (:studio, 'dayclub', 'm3', 'Day Club', '3 months', '11:30 AM', current_date + 5, current_date + 95, 2000, 3999, 'Deposit Ninety Three', '9703199302', 'held', '/book');
select id as b2, token as t2 from public.online_bookings where phone = '9703199302' \gset
update public.online_bookings set status = 'paid', paid_at = now() + interval '1 minute', receipt_no = 'SFG-R/09302/26-27' where id = :'b2';
select test.eq((select (payload->'custom_data'->>'value')::numeric from public.meta_events where booking_id = :'b2' and event_name = 'Purchase'), 2000::numeric,
  'deposit: value is the ₹2,000 paid now');
select test.eq((select event_id from public.meta_events where booking_id = :'b2' and event_name = 'Purchase'), 'purchase-' || left(app.sha(:'t2'), 32), 'its own ID');

-- 4. A request still goes as Schedule (no payment, no browser twin) --------------------------------------------------
insert into public.online_bookings (studio_id, program, term, program_name, term_label, slot_text, start_date, end_date, amount, name, phone, status)
values (:studio, 'elite', '4w', 'Elite Coaching', '4 weeks', '6:00 PM', current_date + 1, current_date + 28, 7999, 'Request Ninety Three', '9703199303', 'requested');
select test.eq((select count(*) from public.meta_events e join public.online_bookings b on e.booking_id = b.id where b.phone = '9703199303' and e.event_name = 'Schedule')::int, 1, 'request: Schedule');

-- 5. The owner saves the token and switches sending on: what waited goes to Meta -----------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_meta_settings(:studio, '{"dataset_id": "1841105727172656", "capi": true}');
select public.set_studio_secret(:studio, 'meta_capi_token', 'EA' || repeat('Ab1', 40));
reset role;
select set_config('request.jwt.claim.sub', '', false);
select test.eq(app.run_meta_events() >= 5, true, 'the waiting events are sent once switched on');
select test.eq((select count(*) from public.meta_events where booking_id in (:'b1', :'b2') and status <> 'sent')::int, 0, 'all received');
select test.eq((select body->>'test_event_code' from test.meta_calls order by id desc limit 1) is null, true, 'no test code: they count for ads');

-- 6. "Send a test event": without a test code, the page view alone; with one, a checkout and a purchase too -------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(public.meta_test(:studio)->'events', '["PageView"]'::jsonb, 'no test code: only a page view (never a purchase that would count)');
select public.save_meta_settings(:studio, '{"dataset_id": "1841105727172656", "capi": true, "test_code": "test93"}');
select public.meta_test(:studio) as r \gset
reset role;
select test.eq(:'r'::jsonb->'events', '["PageView", "InitiateCheckout", "Purchase"]'::jsonb, 'with a test code: page view, checkout and purchase');
select body as tb from test.meta_calls order by id desc limit 1 \gset
select test.eq(:'tb'::jsonb->>'test_event_code', 'TEST93', 'sent with the test code');
select test.eq(:'tb'::jsonb->'data'->2->>'event_name', 'Purchase', 'a purchase');
select test.eq((:'tb'::jsonb->'data'->2->'custom_data'->>'value')::numeric, 2000::numeric, 'shaped like the last paid booking: its amount');
select test.eq(:'tb'::jsonb->'data'->2->'custom_data'->>'order_id', 'TEST-SFG-R/09302/26-27', 'order ID marked TEST');
select test.eq(:'tb'::jsonb->'data'->2->'custom_data'->>'content_name', 'Test · Day Club · 3 months', 'plan marked Test');
select test.eq((select count(*) from public.meta_events where studio_id = :studio and event_id like 'test-purchase-%' and result = 'Received by Meta (test)')::int, 1,
  'the test purchase shows in the dashboard list');

rollback;
select 'part 93 meta event ids: ok';
