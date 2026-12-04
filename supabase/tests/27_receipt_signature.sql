-- Database tests: who signs the receipt, team booking links, whether the receipt went out (part 22). Runs after 26.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set coach '''10000000-0000-4000-8000-000000000071'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261204000035_receipt_signature.sql
\ir ../fixtures/razorpay-mock.sql
update public.online_bookings set created_at = created_at - interval '1 hour';
-- A coach with a login, for these tests.
insert into auth.users (id, phone, email) values ('10000000-0000-4000-8000-000000000071', '919000000771', null);
insert into public.staff (id, studio_id, role, first_name, last_name, phone, user_id) values
  ('00000000-0000-4000-8000-0000000000d7', :studio, 'coach', 'Kiran', 'Kumar', '9000000771', '10000000-0000-4000-8000-000000000071');

-- Codes: first names, unique in the studio ------------------------------------------------------------------------
select test.eq((select ref_code from public.staff where id = '00000000-0000-4000-8000-0000000000d7'), 'kiran', 'a team member''s link code is their first name');
select test.eq((select ref_code from public.staff where id = '00000000-0000-4000-8000-0000000000c2'), 'varun', 'every team member got one, those who left too');
insert into public.staff (studio_id, role, first_name, last_name, phone) values (:studio, 'coach', 'Varun', 'Second', '9000000777');
select test.eq((select ref_code from public.staff where phone = '9000000777'), 'varun2', 'a second Varun gets varun2');
select test.eq((select count(*) from public.staff where ref_code is null)::int, 0, 'every team member has a code');
select test.eq(app.clean_source('{"staff": "Varun!", "utm_source": "ig"}'::jsonb)->>'staff', 'varun', 'the code is kept with the visitor''s source, cleaned');

create temp table t_r (k text primary key, v text);
grant all on t_r to anon, authenticated;
insert into t_r select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '15:00';
insert into t_r select 'start', (date_trunc('week', current_date + 35)::date + 2)::text;
create or replace function pg_temp.book(p_name text, p_phone text, p_source jsonb) returns jsonb language sql as $$
  select public.booking_start(jsonb_build_object('slot_id', (select v from t_r where k = 'slot'), 'term', '1m', 'start', (select v from t_r where k = 'start'),
    'name', p_name, 'phone', p_phone, 'email', 'client@example.com', 'agree', true, 'source', p_source)) $$;
create or replace function pg_temp.pay(p jsonb, p_pay text) returns jsonb language sql as $$
  select public.booking_confirm(jsonb_build_object('token', p->>'token', 'order_id', p->>'order_id', 'payment_id', p_pay,
    'signature', app.hmac_hex((p->>'order_id') || '|' || p_pay, 'local_mock_secret_0123456789'))) $$;
grant execute on function pg_temp.book(text, text, jsonb) to anon;

-- Through Varun's link: his name signs it, and the sale is his ------------------------------------------------------
set role anon;
insert into t_r select 'a', pg_temp.book('Referred Ravi', '9703188961', '{"staff": "kiran", "landing": "/day-club"}'::jsonb)::text;
reset role;
select pg_temp.pay((select v::jsonb from t_r where k = 'a'), 'pay_REF001') is not null;    -- Razorpay's checkout, signed
set role anon;
select test.eq((public.booking_receipt((select v::jsonb->>'token' from t_r where k = 'a'))->>'signed_by'), 'Kiran Kumar', 'the receipt is signed by the team member whose link it came through');
select test.eq((select (r ? 'sent') and (r ? 'channels') from (select public.booking_receipt((select v::jsonb->>'token' from t_r where k = 'a')) r) x), true,
  'the receipt says whether it went out on WhatsApp and by email');
reset role;
select test.eq((select st.full_name from public.online_bookings b join public.staff st on st.id = b.staff_id where b.phone = '9703188961'), 'Kiran Kumar', 'the booking knows who sent the client');
select test.eq((select s.bill_rep_id::text || '|' || p.added_by::text from public.online_bookings b join public.subscriptions s on s.id = b.subscription_id
  join public.payments p on p.id = b.payment_id where b.phone = '9703188961'),
  '00000000-0000-4000-8000-0000000000d7|00000000-0000-4000-8000-0000000000d7', 'the bill''s sales rep and the receipt''s added-by are that team member');
select test.eq((select m.html like '%Signed by%Kiran Kumar%' from public.messages m join public.online_bookings b on m.dedupe_key = 'online:' || b.id where b.phone = '9703188961'),
  true, 'the email receipt is signed too');

-- On their own: "Website" ------------------------------------------------------------------------------------------
set role anon;
insert into t_r select 'b', pg_temp.book('Direct Divya', '9703188962', '{"utm_source": "instagram"}'::jsonb)::text;
reset role;
select pg_temp.pay((select v::jsonb from t_r where k = 'b'), 'pay_DIR001') is not null;
set role anon;
select test.eq((public.booking_receipt((select v::jsonb->>'token' from t_r where k = 'b'))->>'signed_by'), 'Website', 'booked and paid on their own: signed by the website');
-- An unknown code, or a team member who has left (Varun), signs nothing.
insert into t_r select 'c', pg_temp.book('Unknown Uma', '9703188963', '{"staff": "nobody"}'::jsonb)::text;
select test.eq((public.booking_receipt((select v::jsonb->>'token' from t_r where k = 'c'))->>'signed_by'), 'Website', 'an unknown code: the website');
insert into t_r select 'd', pg_temp.book('Left Lakshmi', '9703188964', '{"staff": "varun"}'::jsonb)::text;
select test.eq((public.booking_receipt((select v::jsonb->>'token' from t_r where k = 'd'))->>'signed_by'), 'Website', 'a team member who has left: the website');
reset role;
select test.eq((select p.added_by is null and s.bill_rep_id is null from public.online_bookings b join public.subscriptions s on s.id = b.subscription_id
  join public.payments p on p.id = b.payment_id where b.phone = '9703188962'), true, 'a website sale has no sales rep');

-- Links: a coach sees their own; the front desk sees the team; visitors see none ---------------------------------
select set_config('request.jwt.claim.sub', :coach, false);
set role authenticated;
select test.eq((select string_agg(x->>'code' || ':' || (x->>'me'), ',') from jsonb_array_elements(public.staff_booking_links(:studio)) x), 'kiran:true', 'a coach sees only their own link');
reset role;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((select count(*) > 3 and bool_or((x->>'me')::boolean) from jsonb_array_elements(public.staff_booking_links(:studio)) x), true, 'the front desk sees every team member''s link');
reset role;
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select test.fails($$select public.staff_booking_links('00000000-0000-4000-8000-000000000001')$$, 'permission denied', 'visitors see no links');
reset role;
select 'receipt signature: ok';
