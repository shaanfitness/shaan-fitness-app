-- Database tests: the client's app login from online booking, and "Website Enrolled" (part 23). Runs after 27.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
\set coach '''10000000-0000-4000-8000-000000000071'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261204000036_client_app_login.sql
\ir ../fixtures/razorpay-mock.sql
update public.online_bookings set created_at = created_at - interval '1 hour';

create temp table t_l (k text primary key, v text);
grant all on t_l to anon, authenticated;
insert into t_l select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '15:30';
insert into t_l select 'start', (date_trunc('week', current_date + 42)::date + 2)::text;
create or replace function pg_temp.book(p_name text, p_phone text, p_email text) returns jsonb language sql as $$
  select public.booking_start(jsonb_build_object('slot_id', (select v from t_l where k = 'slot'), 'term', '1m', 'start', (select v from t_l where k = 'start'),
    'name', p_name, 'phone', p_phone, 'email', p_email, 'agree', true, 'source', '{}'::jsonb)) $$;
create or replace function pg_temp.pay(p jsonb, p_pay text) returns jsonb language sql as $$
  select public.booking_confirm(jsonb_build_object('token', p->>'token', 'order_id', p->>'order_id', 'payment_id', p_pay,
    'signature', app.hmac_hex((p->>'order_id') || '|' || p_pay, 'local_mock_secret_0123456789'))) $$;
grant execute on function pg_temp.book(text, text, text) to anon;
create or replace function pg_temp.tok(p_k text) returns text language sql as $$ select v::jsonb->>'token' from t_l where k = p_k $$;
grant execute on function pg_temp.tok(text) to anon;

-- Paid online: a login on their mobile number, no password yet ------------------------------------------------------
set role anon;
insert into t_l select 'a', pg_temp.book('Anitha Reddy', '9703188971', 'anitha@example.com')::text;
reset role;
select pg_temp.pay((select v::jsonb from t_l where k = 'a'), 'pay_LOG001') is not null;
select test.eq((select au.email || '|' || coalesce(au.encrypted_password, 'null') || '|' || (au.email_confirmed_at is not null)
  from public.online_bookings b join public.members m on m.id = b.member_id join auth.users au on au.id = m.user_id where b.phone = '9703188971'),
  '9703188971@mobile.shaanfitness.com||true', 'paying online makes the client''s login: their mobile number, confirmed, no password yet');
select test.eq((select i.provider || '|' || (i.provider_id = i.user_id::text) || '|' || i.email from auth.identities i
  join public.members m on m.user_id = i.user_id join public.online_bookings b on b.member_id = m.id where b.phone = '9703188971'),
  'email|true|9703188971@mobile.shaanfitness.com', 'with its email identity, as Supabase writes it');
select test.eq((select au.aud || '|' || au.role || '|' || au.confirmation_token || '|' || au.recovery_token || '|' || (au.raw_app_meta_data->>'provider')
  from public.online_bookings b join public.members m on m.id = b.member_id join auth.users au on au.id = m.user_id where b.phone = '9703188971'),
  'authenticated|authenticated|||email', 'and the fields Supabase''s login server reads filled in');
select test.eq((select made_by || '|' || (password_set_at is null) from app.client_logins cl join public.members m on m.id = cl.member_id where m.phone = '9703188971'),
  'booking|true', 'the login is kept as made by online booking');
set role anon;
select test.eq((select r->'login'->>'state' || '|' || (r->'login'->>'by') || '|' || (r->'login'->>'can_set') || '|' || (r->>'signed_by')
  from (select public.booking_receipt(pg_temp.tok('a')) r) x), 'new|mobile|true|Website Enrolled', 'the receipt asks for a password, and is signed "Website Enrolled"');
reset role;
select test.eq((select m.html like '%Signed by%Website Enrolled%' and m.html like '%create your password%' from public.messages m
  join public.online_bookings b on m.dedupe_key = 'online:' || b.id where b.phone = '9703188971'), true, 'the email receipt says the same, and how to sign in');

-- Choosing the password from the receipt -----------------------------------------------------------------------------
set role anon;
select test.fails($$select public.booking_set_password(jsonb_build_object('token', pg_temp.tok('a'), 'password', 'short'))$$, 'at least 8', 'at least 8 characters');
select test.fails($$select public.booking_set_password(jsonb_build_object('token', 'x' || pg_temp.tok('a'), 'password', 'Strong-pass-1'))$$, 'not found', 'only with the receipt''s own link');
select test.eq(public.booking_set_password(jsonb_build_object('token', pg_temp.tok('a'), 'password', 'Strong-pass-1'))->>'email',
  '9703188971@mobile.shaanfitness.com', 'the password is set, and the login comes back to sign in with');
select test.fails($$select public.booking_set_password(jsonb_build_object('token', pg_temp.tok('a'), 'password', 'Other-pass-22'))$$, 'already set',
  'only once: the receipt link can''t change it later');
select test.eq((select r->'login'->>'state' from (select public.booking_receipt(pg_temp.tok('a')) r) x), 'ready', 'then the receipt offers "Open my app"');
reset role;
select test.eq((select au.encrypted_password like '$2%' and au.encrypted_password = extensions.crypt('Strong-pass-1', au.encrypted_password)
  from auth.users au where au.email = '9703188971@mobile.shaanfitness.com'), true, 'stored as a bcrypt hash, as Supabase checks it');

-- A team member's own number: the client login is separate and reaches nothing of the team's ----------------------
update public.staff set phone = '9703188972' where id = '00000000-0000-4000-8000-0000000000d7';
set role anon;
insert into t_l select 'b', pg_temp.book('Kiran Kumar', '9703188972', null)::text;
reset role;
select pg_temp.pay((select v::jsonb from t_l where k = 'b'), 'pay_LOG002') is not null;
select test.eq((select (m.user_id is not null and m.user_id <> '10000000-0000-4000-8000-000000000071')::text
  || '|' || (select count(*) from public.staff s where s.user_id = m.user_id)
  from public.online_bookings b join public.members m on m.id = b.member_id where b.phone = '9703188972'), 'true|0',
  'a client on a team member''s number gets their own login, with no team access');
select test.eq((select user_id::text from public.staff where id = '00000000-0000-4000-8000-0000000000d7'), '10000000-0000-4000-8000-000000000071',
  'and the team member keeps theirs');

-- Someone with their own login (joined on the website with their email) ---------------------------------------------
insert into auth.users (id, phone, email, raw_user_meta_data) values ('10000000-0000-4000-8000-000000000081', null, 'own@example.com', '{"full_name": "Own Login"}');
insert into public.members (studio_id, kind, first_name, last_name, phone, email) values (:studio, 'enquiry', 'Own', 'Login', '9703188973', 'own@example.com');
set role anon;
insert into t_l select 'c', pg_temp.book('Own Login', '9703188973', 'own@example.com')::text;
reset role;
select pg_temp.pay((select v::jsonb from t_l where k = 'c'), 'pay_LOG003') is not null;
set role anon;
select test.eq((select r->'login'->>'state' || '|' || (r->'login'->>'by') from (select public.booking_receipt(pg_temp.tok('c')) r) x), 'ready|email',
  'a client who already has a login keeps it: sign in with your email');
select test.fails($$select public.booking_set_password(jsonb_build_object('token', pg_temp.tok('c'), 'password', 'Strong-pass-1'))$$, 'sign in with your email',
  'and the receipt can''t set a password on it');
reset role;

-- After 30 days the receipt no longer sets it -------------------------------------------------------------------------
update public.online_bookings set paid_at = now() - interval '31 days' where phone = '9703188972';
set role anon;
select test.fails($$select public.booking_set_password(jsonb_build_object('token', pg_temp.tok('b'), 'password', 'Strong-pass-1'))$$, '30 days', 'not after 30 days');
reset role;

-- The front desk's set-password link -----------------------------------------------------------------------------------
insert into public.members (studio_id, kind, first_name, last_name, phone) values (:studio, 'member', 'Desk', 'Joined', '9703188974');
insert into t_l select 'm', id::text from public.members where phone = '9703188974';
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((select public.client_login((select v::uuid from t_l where k = 'm'))->>'state'), 'none', 'the desk sees a client with no login yet');
insert into t_l select 'link', public.client_login_link((select v::uuid from t_l where k = 'm'))->>'token';
select test.eq((select public.client_login((select v::uuid from t_l where k = 'm'))->>'state'), 'new', 'the link makes the login, waiting for a password');
reset role;
select set_config('request.jwt.claim.sub', :coach, false);
set role authenticated;
select test.fails($$select public.client_login_link((select v::uuid from t_l where k = 'm'))$$, 'front desk', 'only the front desk makes links');
reset role;
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select test.fails($$select public.client_login_link((select v::uuid from t_l where k = 'm'))$$, 'permission denied', 'visitors can''t');
select test.eq((public.login_link_check((select v from t_l where k = 'link'))->>'name'), 'Desk', 'the link page knows who it is for');
select test.eq(public.login_link_check('nope' || repeat('0', 60)), null::jsonb, 'a wrong link: nothing');
select test.eq(public.login_link_set_password(jsonb_build_object('token', (select v from t_l where k = 'link'), 'password', 'Desk-pass-123'))->>'email',
  '9703188974@mobile.shaanfitness.com', 'the client chooses their password from the link');
select test.fails($$select public.login_link_set_password(jsonb_build_object('token', (select v from t_l where k = 'link'), 'password', 'Desk-pass-456'))$$,
  'expired or was already used', 'the link works once');
reset role;
-- A new link changes a forgotten password.
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
insert into t_l select 'link2', public.client_login_link((select v::uuid from t_l where k = 'm'))->>'token';
reset role;
set role anon;
select public.login_link_set_password(jsonb_build_object('token', (select v from t_l where k = 'link2'), 'password', 'New-pass-789')) is not null;
reset role;
select test.eq((select encrypted_password = extensions.crypt('New-pass-789', encrypted_password) from auth.users where email = '9703188974@mobile.shaanfitness.com'),
  true, 'a second link sets a new password (forgotten password)');

-- Printed bills: who signs, for the client themself (they can't read the team's records) ---------------------------
insert into t_l select 'pay_a', b.payment_id::text from public.online_bookings b where b.phone = '9703188971';
insert into t_l select 'user_a', m.user_id::text from public.online_bookings b join public.members m on m.id = b.member_id where b.phone = '9703188971';
select set_config('request.jwt.claim.sub', (select v from t_l where k = 'user_a'), false);
set role authenticated;
select test.eq(public.bill_signer('receipt', (select v::uuid from t_l where k = 'pay_a')), 'Website Enrolled', 'the client sees who signed their receipt');
reset role;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000081', false);
set role authenticated;
select test.eq(public.bill_signer('receipt', (select v::uuid from t_l where k = 'pay_a')), null::text, 'another client sees nothing');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select 'client app login: ok';
