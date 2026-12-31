-- Database tests: Meta Conversions API (part 28). Runs after 32.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261205000041_meta_conversions.sql
\ir ../migrations/20261205000042_meta_test_recorded.sql

-- Meta's answers, without the internet: every call is kept here.
create table if not exists test.meta_calls (id serial, url text, body jsonb);
create or replace function app.wa_http(p_studio uuid, p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 15000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into test.meta_calls (url, body) values (p_url, p_body::jsonb);
  if p_url like '%/999999999/%' then
    return jsonb_build_object('status', 400, 'body', '{"error":{"message":"Invalid parameter","error_user_msg":"The dataset ID is not right"}}');
  end if;
  return jsonb_build_object('status', 200, 'body', jsonb_build_object('events_received', jsonb_array_length(p_body::jsonb->'data'), 'fbtrace_id', 'T1')::text);
end $$;

-- Hashes as Meta asks: SHA-256 of the lower-case value; the mobile with 91 in front.
select test.eq(app.sha('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', 'SHA-256');
select test.eq(app.sha('  '), null::text, 'nothing to hash');
select test.eq(app.clean_source('{"fbp": "fb.1.1712248396123.1098115397", "fbc": "fb.1.1712248396123.IwAR2F4-dbP0l7Mn1IawQQ", "utm_source": "fb"}'::jsonb),
  '{"fbc": "fb.1.1712248396123.IwAR2F4-dbP0l7Mn1IawQQ", "fbp": "fb.1.1712248396123.1098115397", "utm_source": "fb"}'::jsonb, 'Meta''s browser and click IDs kept');
select test.eq(app.clean_source('{"fbp": "<script>", "fbc": "fb.1.x.y"}'::jsonb) is null, true, 'anything else dropped');

-- Off: nothing is queued (part 28's rule; part 93 keeps them, tested in 98). Events earlier tests left queued are cleared.
delete from public.meta_events where studio_id = :studio;
insert into public.online_bookings (studio_id, program, term, program_name, term_label, slot_text, start_date, end_date, amount, name, phone, email, status, page)
values (:studio, 'dayclub', '1m', 'Day Club', '1 month', '11:30 AM', current_date + 1, current_date + 28, 999, 'Meta Off', '+91 90000 33001', null, 'held', '/day-club');
select test.eq((select count(*) from public.meta_events where studio_id = :studio)::int, 0, 'nothing while the Conversions API is off');

-- The owner turns it on; the token is checked.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_meta_settings(:studio, '{"dataset_id": "1841105727172656", "capi": true, "test_code": "test12345"}');
do $$
declare v_err text;
begin
  perform public.set_studio_secret('00000000-0000-4000-8000-000000000001', 'meta_capi_token', 'not-a-token');
  raise exception 'should have been refused';
exception when others then
  get stacked diagnostics v_err = message_text;
  if v_err not like 'That doesn''t look like a Conversions API access token%' then raise exception 'wrong error: %', v_err; end if;
end $$;
select public.set_studio_secret(:studio, 'meta_capi_token', 'EA' || repeat('Ab1', 40));
select test.eq((public.meta_admin(:studio)->'settings'->>'test_code'), 'TEST12345', 'settings saved (code in capitals)');
select test.eq((public.meta_admin(:studio)->>'token_saved_at') is not null, true, 'token saved, never shown');
select test.eq((public.meta_admin(:studio)::text like '%Ab1Ab1%'), false, 'the token never leaves the database');
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- A visitor books: their IP and browser come with the request (as Supabase passes them on).
select set_config('request.headers', '{"x-forwarded-for": "49.37.1.2, 10.0.0.1", "user-agent": "Mozilla/5.0 (Test)"}', false);
insert into public.online_bookings (studio_id, program, term, program_name, term_label, slot_text, start_date, end_date, amount, name, phone, email, status, page, source)
values (:studio, 'dayclub', '3m', 'Day Club', '3 months', '2:00 PM', current_date + 1, current_date + 84, 2699, 'Ravi Teja Kumar', '+91 90000 33002', 'Ravi@Example.com', 'held', '/day-club',
        app.clean_source('{"utm_source": "fb", "fbp": "fb.1.1712248396123.1098115397", "fbc": "fb.1.1712248396123.IwAR2F4-dbP0l7Mn1IawQQ"}'));
select set_config('request.headers', '', false);
select id as booking from public.online_bookings where phone = '+91 90000 33002' \gset
select test.eq((select source->>'ip' from public.online_bookings where id = :'booking'), '49.37.1.2', 'the visitor''s IP kept with the booking');

select test.eq((select event_name from public.meta_events where event_id = 'checkout-' || :'booking'), 'InitiateCheckout', 'seat held: InitiateCheckout');
select payload as e from public.meta_events where event_id = 'checkout-' || :'booking' \gset
select test.eq((:'e'::jsonb->'user_data'->'em'->>0), app.sha('ravi@example.com'), 'email hashed, lower case');
select test.eq((:'e'::jsonb->'user_data'->'ph'->>0), app.sha('919000033002'), 'mobile hashed with 91');
select test.eq((:'e'::jsonb->'user_data'->'fn'->>0), app.sha('ravi'), 'first name hashed');
select test.eq((:'e'::jsonb->'user_data'->'ln'->>0), app.sha('kumar'), 'last name hashed');
select test.eq((:'e'::jsonb->'user_data'->>'client_ip_address'), '49.37.1.2', 'IP');
select test.eq((:'e'::jsonb->'user_data'->>'client_user_agent'), 'Mozilla/5.0 (Test)', 'browser');
select test.eq((:'e'::jsonb->'user_data'->>'fbp'), 'fb.1.1712248396123.1098115397', 'fbp as is');
select test.eq((:'e'::jsonb->'custom_data'->>'currency'), 'INR', 'rupees');
select test.eq((:'e'::jsonb->'custom_data'->>'value')::numeric, 2699::numeric, 'value');
select test.eq((:'e'::jsonb->>'event_source_url') like 'https://%/day-club', true, 'the page');
select test.eq((:'e'::jsonb::text like '%Ravi%' or :'e'::jsonb::text like '%90000%'), false, 'no name or number in plain text');

-- Paid: Purchase, once.
update public.online_bookings set status = 'paid', paid_at = now(), receipt_no = 'SFG-R/99999' where id = :'booking';
update public.online_bookings set status = 'paid' where id = :'booking';
select test.eq((select count(*) from public.meta_events where event_id = 'purchase-' || :'booking')::int, 1, 'paid: one Purchase');
select test.eq((select payload->'custom_data'->>'order_id' from public.meta_events where event_id = 'purchase-' || :'booking'), 'SFG-R/99999', 'order id');

-- A request (no payment) and a website enquiry.
insert into public.online_bookings (studio_id, program, term, program_name, term_label, slot_text, start_date, end_date, amount, name, phone, status)
values (:studio, 'elite', '4w', 'Elite Coaching', '4 weeks', '6:00 PM', current_date + 1, current_date + 28, 7999, 'Request Person', '9000033003', 'requested');
select test.eq((select count(*) from public.meta_events e join public.online_bookings b on e.booking_id = b.id where b.phone = '9000033003' and e.event_name = 'Schedule')::int, 1, 'request: Schedule');
insert into public.site_leads (studio_id, name, phone, interest, page) values (:studio, 'Lead Person', '9000033004', 'Weight loss', '/personal-training-kakinada');
select test.eq((select count(*) from public.meta_events where studio_id = :studio and event_name = 'Lead')::int, 1, 'enquiry: Lead');

-- Sending: one call with every queued event and the test code; all marked received.
select test.eq(app.run_meta_events(), 4, 'four events sent');
select test.eq((select url like 'https://graph.facebook.com/v25.0/1841105727172656/events?access_token=EA%' from test.meta_calls order by id desc limit 1), true, 'to the dataset');
select test.eq((select body->>'test_event_code' from test.meta_calls order by id desc limit 1), 'TEST12345', 'with the test code');
select test.eq((select count(*) from public.meta_events where studio_id = :studio and status = 'sent')::int, 4, 'all received');
select test.eq(app.run_meta_events(), 0, 'nothing sent twice');

-- Meta says no: kept with Meta's reason, tried again later, given up after 5 tries.
update public.studios set settings = jsonb_set(settings, '{meta,dataset_id}', '"999999999"') where id = :studio;
insert into public.site_leads (studio_id, name, phone, page) values (:studio, 'Second Lead', '9000033005', '/');
select test.eq(app.run_meta_events(), 0, 'not received');
select test.eq((select result from public.meta_events where studio_id = :studio and status = 'queued' order by id desc limit 1), 'The dataset ID is not right', 'Meta''s reason kept');
select app.run_meta_events() from generate_series(1, 4);
select test.eq((select status from public.meta_events where studio_id = :studio order by id desc limit 1), 'failed', 'given up after 5 tries');

-- Too old for Meta: skipped.
insert into public.meta_events (studio_id, event_name, event_id, payload, created_at) values (:studio, 'Lead', 'old-1', '{}', now() - interval '8 days');
select app.run_meta_events();
select test.eq((select status from public.meta_events where event_id = 'old-1'), 'skipped', 'older than 7 days: skipped');

-- The test button: one PageView with the test code, and Meta's answer.
update public.studios set settings = jsonb_set(settings, '{meta,dataset_id}', '"1841105727172656"') where id = :studio;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.meta_test(:studio)->>'ok')::boolean, true, 'test event received');
reset role;
select test.eq((select body->'data'->0->>'event_name' from test.meta_calls order by id desc limit 1), 'PageView', 'a page view');
select test.eq((select status || ' ' || result from public.meta_events where studio_id = :studio and event_id like 'test-%' order by id desc limit 1),
  'sent Received by Meta (test)', 'the test shows in the list');

-- Only the owner.
select set_config('request.jwt.claim.sub', '', false);
set role authenticated;
do $$ begin
  perform public.meta_admin('00000000-0000-4000-8000-000000000001');
  raise exception 'should have been refused';
exception when others then
  if sqlerrm not like 'Only the owner%' then raise; end if;
end $$;
reset role;
-- Back off for anything after this.
update public.studios set settings = settings - 'meta' where id = :studio;
delete from public.studio_secrets where studio_id = :studio and key = 'meta_capi_token';
select 'part 28 meta conversions: ok';
