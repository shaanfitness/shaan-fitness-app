-- Database tests: Meta's Lead at the name and WhatsApp number, counted once from the browser and the database (part 94).
-- Runs after 98. Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261231000112_meta_event_ids.sql
\ir ../migrations/20261231000113_meta_lead.sql
\ir ../migrations/20261231000113_meta_lead.sql

create table if not exists test.meta_calls (id serial, url text, body jsonb);
create or replace function app.wa_http(p_studio uuid, p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 15000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into test.meta_calls (url, body) values (p_url, p_body::jsonb);
  return jsonb_build_object('status', 200, 'body', jsonb_build_object('events_received', jsonb_array_length(p_body::jsonb->'data'), 'fbtrace_id', 'T1')::text);
end $$;

begin;
delete from public.booking_events where event = 'lead';   -- the flood guard counts recent leads

-- 1. A visitor leaves their name and number: one Lead, its ID returned for the pixel --------------------------------------
set role anon;
select public.booking_start_lead('{"name": "Lead Ninety Four", "phone": "97031 99401", "session": "s-meta-94",
  "source": {"utm_source": "meta_ads", "fbp": "fb.1.1712248396123.1098115397"}}') as r1 \gset
reset role;
select test.eq(:'r1'::jsonb->>'meta_id', 'lead-' || left(app.sha('s-meta-94|9703199401'), 32), 'the event ID comes back for the pixel');
select payload as e from public.meta_events where event_id = :'r1'::jsonb->>'meta_id' \gset
select test.eq(:'e'::jsonb->>'event_name', 'Lead', 'a Lead');
select test.eq(:'e'::jsonb->'user_data'->'ph'->>0, app.sha('919703199401'), 'mobile hashed with 91');
select test.eq(:'e'::jsonb->'user_data'->'fn'->>0, app.sha('lead'), 'first name hashed');
select test.eq(:'e'::jsonb->'user_data'->>'fbp', 'fb.1.1712248396123.1098115397', 'Meta''s browser ID');
select test.eq(:'e'::jsonb->>'event_source_url' like '%/book', true, 'from the booking page');
select test.eq(:'e'::jsonb->'custom_data'->>'content_name', null::text, 'no plan when they didn''t come for one');
select test.eq((:'e'::jsonb::text like '%Ninety%' or :'e'::jsonb::text like '%99401%'), false, 'no name or number in plain text');

-- 2. The same visit asks again: still one Lead -------------------------------------------------------------------------
set role anon;
select public.booking_start_lead('{"name": "Lead Ninety Four", "phone": "9703199401", "session": "s-meta-94"}') as r2 \gset
reset role;
select test.eq(:'r2'::jsonb->>'meta_id', :'r1'::jsonb->>'meta_id', 'same visit and number: same ID');
select test.eq((select count(*) from public.meta_events where event_id = :'r1'::jsonb->>'meta_id')::int, 1, 'one Lead');

-- 3. They came for a plan (a program's link): its name goes with the Lead ----------------------------------------------
set role anon;
select public.booking_start_lead('{"name": "Plan Ninety Four", "phone": "9703199402", "session": "s-meta-94b", "program": "elite"}') as r3 \gset
reset role;
select test.eq((select payload->'custom_data'->>'content_category' from public.meta_events where event_id = :'r3'::jsonb->>'meta_id'), 'elite', 'the plan''s code');
select test.eq((select payload->'custom_data'->>'content_name' from public.meta_events where event_id = :'r3'::jsonb->>'meta_id'),
  (select app.booking_program(app.booking_settings(:studio), 'elite')->>'name'), 'the plan''s name');

-- 4. A robot (the hidden field filled): no lead, no Meta event, no ID --------------------------------------------------
set role anon;
select public.booking_start_lead('{"name": "Robot", "phone": "9703199403", "session": "s-robot", "website": "spam"}') as r4 \gset
reset role;
select test.eq(:'r4'::jsonb ? 'meta_id', false, 'robots: nothing for Meta');

-- 5. "Send a test event" with a test code: lead, checkout and purchase ------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_meta_settings(:studio, '{"dataset_id": "1841105727172656", "capi": true, "test_code": "test94"}');
select public.set_studio_secret(:studio, 'meta_capi_token', 'EA' || repeat('Ab1', 40));
select public.meta_test(:studio) as t \gset
reset role;
select test.eq(:'t'::jsonb->'events', '["PageView", "Lead", "InitiateCheckout", "Purchase"]'::jsonb, 'test: page view, lead, checkout, purchase');
select test.eq((select body->'data'->1->>'event_name' from test.meta_calls order by id desc limit 1), 'Lead', 'the test lead goes to Meta');
select test.eq((select body->>'test_event_code' from test.meta_calls order by id desc limit 1), 'TEST94', 'with the test code');

rollback;
select 'part 94 meta lead: ok';
