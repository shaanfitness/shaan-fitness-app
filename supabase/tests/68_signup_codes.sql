-- Database tests: part 66 (joining on the website with a code from the gym's mailbox; confirming an old login).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261220000082_signup_codes.sql

-- The gym's mailbox "connected": what would be sent is kept here instead.
create table if not exists app.t_sent (id bigserial primary key, channel text, to_address text, body text, subject text);
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select p_channel in ('whatsapp', 'email') $$;
create or replace function app.http_ready() returns boolean language sql stable as $$ select true $$;
create or replace function app.deliver_email(x public.messages) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin insert into app.t_sent (channel, to_address, body, subject) values ('email', x.to_address, x.body, x.subject); return jsonb_build_object('ok', true, 'id', 'E1'); end $$;
create or replace function pg_temp.code_for(p_to text) returns text language sql security definer as $$
  select substring(body from '^([0-9]{6}) is your') from app.t_sent where to_address = p_to order by id desc limit 1 $$;
grant execute on function pg_temp.code_for(text) to anon, authenticated;
create temp table t_s (k text primary key, v text);
grant all on t_s to anon, authenticated;
update public.studios set settings = jsonb_set(coalesce(settings, '{}'), '{app,can_sign_up}', 'true') where id = :studio;

-- Someone new joins ----------------------------------------------------------------------------------------------------------------
set role anon;
insert into t_s select 'tok', public.site_signup_start('{"email": "Meghana.R@Example.com"}')->>'token';
reset role;
select test.eq((select subject from app.t_sent where to_address = 'meghana.r@example.com' order by id desc limit 1) like 'Shaan Fitness code %', true, 'the code comes from the gym, by email');
set role anon;
select test.fails(format($$select public.site_signup_finish('{"token": "%s", "code": "000000", "email": "meghana.r@example.com", "first_name": "Meghana", "phone": "9703300001", "password": "Strong#Pass1"}')$$,
  (select v from t_s where k = 'tok')), 'code is wrong', 'a wrong code');
select test.eq(public.site_signup_finish(jsonb_build_object('token', (select v from t_s where k = 'tok'), 'code', pg_temp.code_for('meghana.r@example.com'),
  'email', 'meghana.r@example.com', 'first_name', 'Meghana', 'last_name', 'R', 'phone', '+91 97033 00001', 'gender', 'female', 'interest', 'Weight Training',
  'password', 'Strong#Pass1', 'privacy_version', 'test-1'))->>'email', 'meghana.r@example.com', 'the right code makes the account');
select test.fails(format($$select public.site_signup_finish('{"token": "%s", "code": "%s", "email": "meghana.r@example.com", "first_name": "Meghana", "phone": "9703300001", "password": "Strong#Pass1"}')$$,
  (select v from t_s where k = 'tok'), pg_temp.code_for('meghana.r@example.com')), 'expired', 'a code works once');
reset role;
select test.eq((select (email_confirmed_at is not null) || '|' || (raw_user_meta_data->>'signup') || '|' || (raw_user_meta_data->>'phone')
                       || '|' || (extensions.crypt('Strong#Pass1', encrypted_password) = encrypted_password)
                from auth.users where email = 'meghana.r@example.com'), 'true|website|9703300001|true', 'confirmed, with their details and password');
select test.eq((select m.kind || '|' || m.first_name || '|' || m.phone || '|' || m.source_promotion || '|' || m.email
                from public.members m join auth.users u on u.id = m.user_id where u.email = 'meghana.r@example.com'),
  'enquiry|Meghana|9703300001|Website|meghana.r@example.com', 'a website enquiry with the login');
select test.eq((select count(*)::int from public.follow_ups f join public.members m on m.id = f.member_id join auth.users u on u.id = m.user_id
                where u.email = 'meghana.r@example.com' and f.notes like 'Joined on the website%'), 1, 'and a follow-up for the desk');
set role anon;
select test.fails($$select public.site_signup_start('{"email": "meghana.r@example.com"}')$$, 'already has an account', 'the same email again');
select test.fails($$select public.site_signup_start('{"email": "someone@mobile.shaanfitness.com"}')$$, 'valid email', 'not a mobile login address');

-- A client the desk already has, joining with the email on their record: the login goes to that record --------------------------
reset role;
insert into public.members (studio_id, kind, first_name, last_name, phone, email) values (:studio, 'member', 'Harsha', 'V', '9703300002', 'harsha.v@example.com');
set role anon;
insert into t_s select 'tok2', public.site_signup_start('{"email": "harsha.v@example.com"}')->>'token';
select public.site_signup_finish(jsonb_build_object('token', (select v from t_s where k = 'tok2'), 'code', pg_temp.code_for('harsha.v@example.com'),
  'email', 'harsha.v@example.com', 'first_name', 'Harsha', 'phone', '9703300002', 'password', 'Strong#Pass2'));
reset role;
select test.eq((select count(*)::int || '|' || min(m.kind) from public.members m join auth.users u on u.id = m.user_id where u.email = 'harsha.v@example.com'),
  '1|member', 'linked to their client record, no extra enquiry');

-- A login Supabase left unconfirmed: joining again with a code makes it theirs -----------------------------------------------------
select app.make_auth_user_meta('old.signup@example.com', '{"first_name": "Old"}');
update auth.users set email_confirmed_at = null where email = 'old.signup@example.com';
set role anon;
insert into t_s select 'tok3', public.site_signup_start('{"email": "old.signup@example.com"}')->>'token';
select public.site_signup_finish(jsonb_build_object('token', (select v from t_s where k = 'tok3'), 'code', pg_temp.code_for('old.signup@example.com'),
  'email', 'old.signup@example.com', 'first_name', 'Lakshmi', 'phone', '9703300003', 'password', 'Strong#Pass3'));
reset role;
select test.eq((select (u.email_confirmed_at is not null) || '|' || m.first_name from auth.users u join public.members m on m.user_id = u.id where u.email = 'old.signup@example.com'),
  'true|Lakshmi', 'confirmed, with the enquiry made');

-- Signing in with an unconfirmed login: a code confirms it ------------------------------------------------------------------------
select app.make_auth_user_meta('stuck@example.com', '{"full_name": "Stuck"}');
update auth.users set email_confirmed_at = null where email = 'stuck@example.com';
set role anon;
insert into t_s select 'tok4', public.email_confirm_start('{"email": "stuck@example.com"}')->>'token';
select test.eq(public.email_confirm_finish(jsonb_build_object('token', (select v from t_s where k = 'tok4'), 'code', pg_temp.code_for('stuck@example.com')))->>'email',
  'stuck@example.com', 'the code confirms the email');
select test.fails($$select public.email_confirm_start('{"email": "stuck@example.com"}')$$, 'already confirmed', 'then it needs no code');
reset role;
select test.eq((select email_confirmed_at is not null from auth.users where email = 'stuck@example.com'), true, 'confirmed');

-- No mailbox connected: the website uses Supabase's email, as before -------------------------------------------------------------
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select false $$;
set role anon;
select test.eq(public.site_signup_start('{"email": "new.person@example.com"}')->>'sent', 'false', 'no mailbox: not sent');
reset role;
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select p_channel in ('whatsapp', 'email') $$;

-- Joining switched off ----------------------------------------------------------------------------------------------------------
update public.studios set settings = jsonb_set(settings, '{app,can_sign_up}', 'false') where id = :studio;
set role anon;
select test.fails($$select public.site_signup_start('{"email": "new.person@example.com"}')$$, 'closed', 'joining online switched off');
reset role;
update public.studios set settings = jsonb_set(settings, '{app,can_sign_up}', 'true') where id = :studio;
\echo 'signup codes: ok'
