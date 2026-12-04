-- Database tests: codes (OTP) for bookings, password reset by code, the desk sets passwords, the receipt opens in the
-- app, the gym's WhatsApp link status, and the client's details (part 24). Runs after 28.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
\set coach '''10000000-0000-4000-8000-000000000071'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests put back older booking functions: this part's versions again.
\ir ../migrations/20261204000037_client_access.sql
\ir ../fixtures/razorpay-mock.sql
update public.online_bookings set created_at = created_at - interval '1 hour';

-- WhatsApp and email "connected": what would be sent is kept here instead.
create table if not exists app.t_sent (id bigserial primary key, channel text, to_address text, body text, subject text);
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select p_channel in ('whatsapp', 'email') $$;
create or replace function app.http_ready() returns boolean language sql stable as $$ select true $$;
create or replace function app.deliver_whatsapp(x public.messages) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin insert into app.t_sent (channel, to_address, body) values ('whatsapp', x.to_address, x.body); return jsonb_build_object('ok', true, 'id', 'W1'); end $$;
create or replace function app.deliver_email(x public.messages) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin insert into app.t_sent (channel, to_address, body, subject) values ('email', x.to_address, x.body, x.subject); return jsonb_build_object('ok', true, 'id', 'E1'); end $$;
create or replace function pg_temp.last_code(p_to text) returns text language sql security definer as $$
  select substring(body from '^([0-9]{6}) is your') from app.t_sent where to_address = p_to order by id desc limit 1 $$;
grant execute on function pg_temp.last_code(text) to anon, authenticated;
grant select on app.t_sent to anon, authenticated;

create temp table t_c (k text primary key, v text);
grant all on t_c to anon, authenticated;
insert into t_c select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '16:00';
insert into t_c select 'start', (date_trunc('week', current_date + 49)::date + 2)::text;
create or replace function pg_temp.book(p_name text, p_phone text, p_proof text) returns jsonb language sql as $$
  select public.booking_start(jsonb_build_object('slot_id', (select v from t_c where k = 'slot'), 'term', '1m', 'start', (select v from t_c where k = 'start'),
    'name', p_name, 'phone', p_phone, 'email', 'otp@example.com', 'agree', true, 'source', '{}'::jsonb, 'phone_proof', p_proof)) $$;
create or replace function pg_temp.pay(p jsonb, p_pay text) returns jsonb language sql as $$
  select public.booking_confirm(jsonb_build_object('token', p->>'token', 'order_id', p->>'order_id', 'payment_id', p_pay,
    'signature', app.hmac_hex((p->>'order_id') || '|' || p_pay, 'local_mock_secret_0123456789'))) $$;
grant execute on function pg_temp.book(text, text, text) to anon;

-- Codes for the mobile number, once WhatsApp is connected ------------------------------------------------------------
set role anon;
select test.eq(public.booking_otp_state(null), '{"email": true, "mobile": true}'::jsonb, 'with WhatsApp connected, the booking asks for the mobile code');
select test.fails($$select pg_temp.book('No Code', '9703188981', null)$$, 'Confirm your mobile number', 'no payment without the mobile code');
insert into t_c select 'otp', (public.otp_send(jsonb_build_object('channel', 'whatsapp', 'to', '97031 88981'))->>'token');
reset role;
select test.eq((select count(*) from app.t_sent where to_address = '9703188981' and body ~ '^[0-9]{6} is your')::int, 1, 'the code goes out on WhatsApp straight away');
set role anon;
reset role;
select test.eq((select count(*) from public.messages where body ~ '^[0-9]{6} is your')::int, 0, 'and is never kept in Messages History');
set role anon;
select test.fails($$select public.otp_verify(jsonb_build_object('token', (select v from t_c where k = 'otp'), 'code', '000000'))$$, 'wrong', 'a wrong code is refused');
select test.eq((public.otp_verify(jsonb_build_object('token', (select v from t_c where k = 'otp'), 'code', pg_temp.last_code('9703188981')))->>'verified')::boolean,
  true, 'the right code confirms the number');
select test.fails($$select pg_temp.book('Other Number', '9703188982', (select v from t_c where k = 'otp'))$$, 'Confirm your mobile number',
  'the code confirms only the number it was sent to');
select test.eq((pg_temp.book('With Code', '9703188981', (select v from t_c where k = 'otp'))->>'order_id') is not null, true, 'with the code, payment starts');
select public.otp_send(jsonb_build_object('channel', 'whatsapp', 'to', '9703188983')) is not null;
select public.otp_send(jsonb_build_object('channel', 'whatsapp', 'to', '9703188983')) is not null;
select public.otp_send(jsonb_build_object('channel', 'whatsapp', 'to', '9703188983')) is not null;
select test.fails($$select public.otp_send(jsonb_build_object('channel', 'whatsapp', 'to', '9703188983'))$$, 'Too many codes', 'at most 3 codes in 10 minutes');
-- The email, if they choose: a code by email.
select test.eq(public.otp_send(jsonb_build_object('channel', 'email', 'to', 'Otp@Example.com'))->>'to', 'o••@example.com', 'a code by email, the address shown in part');
reset role;
select pg_temp.pay((select (pg_temp.book('With Code', '9703188981', (select v from t_c where k = 'otp')))), 'pay_OTP001') is not null;
select test.eq((select (phone_verified_at is not null)::text from public.members where phone = '9703188981'), 'true', 'the client''s record shows the mobile number was confirmed');

-- The receipt's password opens the app on that receipt ----------------------------------------------------------------
insert into t_c select 'tok', token from public.online_bookings where phone = '9703188981' and status = 'paid';
insert into t_c select 'pay', payment_id::text from public.online_bookings where phone = '9703188981' and status = 'paid';
set role anon;
select test.eq(public.booking_set_password(jsonb_build_object('token', (select v from t_c where k = 'tok'), 'password', 'Otp-pass-111'))->>'payment_id',
  (select v from t_c where k = 'pay'), 'choosing the password returns the receipt to open in the app');
reset role;

-- Forgot password: a code on WhatsApp ---------------------------------------------------------------------------------
set role anon;
select test.fails($$select public.password_reset_start('{"login": "9999999990"}')$$, 'No account', 'an unknown number is said so');
insert into t_c select 'reset', public.password_reset_start('{"login": "+91 97031 88981"}')->>'token';
reset role;
select test.eq((select count(*) from app.t_sent where to_address = '9703188981' and body ~ '^[0-9]{6} is your')::int, 2, 'a reset code goes to their WhatsApp');
set role anon;
select test.fails($$select public.password_reset_finish(jsonb_build_object('token', (select v from t_c where k = 'reset'), 'code', '123', 'password', 'Brand-new-22'))$$,
  'wrong', 'the reset needs the right code');
select test.eq(public.password_reset_finish(jsonb_build_object('token', (select v from t_c where k = 'reset'), 'code', pg_temp.last_code('9703188981'), 'password', 'Brand-new-22'))->>'email',
  '9703188981@mobile.shaanfitness.com', 'the new password is set, and the login comes back to sign in with');
select test.fails($$select public.password_reset_finish(jsonb_build_object('token', (select v from t_c where k = 'reset'), 'code', pg_temp.last_code('9703188981'), 'password', 'Again-pass-33'))$$,
  'expired', 'a code works once');
reset role;
select test.eq((select encrypted_password = extensions.crypt('Brand-new-22', encrypted_password) from auth.users where email = '9703188981@mobile.shaanfitness.com'), true,
  'stored as the new bcrypt password');
-- The team, by email: the code goes to the phone on their staff record.
update public.staff set phone = '9703188984', email = 'kiran.coach@example.com' where id = '00000000-0000-4000-8000-0000000000d7';
update auth.users set email = 'kiran.coach@example.com' where id = '10000000-0000-4000-8000-000000000071';
set role anon;
select test.eq((public.password_reset_start('{"login": "Kiran.Coach@example.com"}')->'to'->>0), 'WhatsApp 97••••••84', 'a team member gets the code on the WhatsApp of their staff record');
reset role;
-- Nothing connected: their email gets Supabase's own link (client logins by mobile: the front desk).
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select false $$;
set role anon;
select test.eq(public.password_reset_start('{"login": "kiran.coach@example.com"}'), '{"sent": false, "email_link": true}'::jsonb, 'without WhatsApp or email here, the email link');
select test.eq(public.password_reset_start('{"login": "9703188981"}'), '{"sent": false, "email_link": false}'::jsonb, 'and a mobile login asks the front desk');
select test.eq(public.booking_otp_state(null), '{"email": false, "mobile": false}'::jsonb, 'and bookings don''t ask for a code');
reset role;
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select p_channel in ('whatsapp', 'email') $$;

-- The front desk sets a client's password ----------------------------------------------------------------------------
insert into public.members (studio_id, kind, first_name, last_name, phone) values (:studio, 'member', 'Desk', 'Password', '9703188985');
insert into t_c select 'm', id::text from public.members where phone = '9703188985';
select set_config('request.jwt.claim.sub', :coach, false);
set role authenticated;
select test.fails($$select public.client_set_password((select v::uuid from t_c where k = 'm'), 'Desk-pass-99')$$, 'front desk', 'only the front desk sets passwords');
reset role;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails($$select public.client_set_password((select v::uuid from t_c where k = 'm'), 'short')$$, 'at least 8', 'at least 8 characters');
select test.eq(public.client_set_password((select v::uuid from t_c where k = 'm'), 'Desk-pass-99')->>'mobile', '9703188985', 'the desk sets it; the login is the mobile number');
reset role;
select test.eq((select encrypted_password = extensions.crypt('Desk-pass-99', encrypted_password) from auth.users where email = '9703188985@mobile.shaanfitness.com'), true,
  'the client can sign in with it');
select test.eq((select scope || '|' || (body like '%/login with your mobile number%') || '|' || (body like '%Desk-pass-99%') from public.messages
  where source = 'account' and to_address like '%9703188985%'), 'website|true|false', 'the client is told on WhatsApp where to sign in, never the password');
select set_config('request.jwt.claim.sub', '', false);

-- The gym's WhatsApp, linked by QR -------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails($$select public.whatsapp_link_status('00000000-0000-4000-8000-000000000001')$$, 'Only the owner', 'only the owner sees the QR');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_message_settings(:studio, 'whatsapp', '{"provider": "none"}') is null;
select test.eq(public.whatsapp_link_status(:studio)->>'state', 'not_set', 'nothing set up yet');
select test.fails($$select public.save_message_settings('00000000-0000-4000-8000-000000000001', 'whatsapp', '{"api_url": "https://evil.example.com"}')$$, 'API URL',
  'the Green API address must be Green API''s');
select public.save_message_settings(:studio, 'whatsapp', '{"provider": "greenapi", "instance_id": "7103123456", "api_url": "https://7103.api.greenapi.com/"}') is null;
reset role;
insert into public.studio_secrets (studio_id, key, value) values (:studio, 'whatsapp_token', 'tok123') on conflict (studio_id, key) do update set value = excluded.value;
create or replace function app.http_full(p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 10000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_url like '%/wa/relay' then
    if p_body::jsonb->>'url' like '%/getStateInstance/%' then return jsonb_build_object('status', 200, 'body', '{"status": 200, "body": "{\"stateInstance\": \"notAuthorized\"}"}'); end if;
    if p_body::jsonb->>'url' like 'https://7103.api.greenapi.com/waInstance7103123456/qr/tok123' then
      return jsonb_build_object('status', 200, 'body', '{"status": 200, "body": "{\"type\": \"qrCode\", \"message\": \"iVBORw0KGgo=\"}"}');
    end if;
  end if;
  return jsonb_build_object('status', 404, 'body', '');
end $$;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(public.whatsapp_link_status(:studio) - 'provider', '{"state": "qr", "qr_png": "iVBORw0KGgo="}'::jsonb, 'not linked yet: the QR to scan, through the website, from the instance''s own address');
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- The client's details ------------------------------------------------------------------------------------------------
insert into t_c select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_c select 'mid', m.id::text from public.members m where m.phone = '9703188981';
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.eq((select jsonb_array_length(public.my_details()->'missing') >= 4), true, 'a new client has details to add');
select test.fails($$select public.save_my_details('{"date_of_birth": "1995-05-05", "gender": "female", "street1": "12 Main Road", "city": "Kakinada",
  "pincode": "5330", "emergency_first_name": "Ravi", "emergency_phone": "9703100001", "emergency_relationship": "Brother"}')$$, 'PIN code', 'a 6-digit PIN code');
select test.fails($$select public.save_my_details('{"date_of_birth": "1995-05-05", "gender": "female", "street1": "12 Main Road", "city": "Kakinada",
  "pincode": "533003", "emergency_first_name": "Ravi", "emergency_phone": "9703188981", "emergency_relationship": "Brother"}')$$, 'different number', 'the emergency number isn''t their own');
select test.fails($$select public.save_my_details('{"date_of_birth": "1995-05-05", "gender": "female", "street1": "12 Main Road", "city": "Kakinada",
  "pincode": "533003", "emergency_first_name": "Ravi", "emergency_phone": "9703100001", "emergency_relationship": "Brother"}')$$, 'Add your photo', 'a photo is needed');
select test.fails(format($$select public.save_my_details('{"date_of_birth": "1995-05-05", "gender": "female", "street1": "12 Main Road", "city": "Kakinada",
  "pincode": "533003", "emergency_first_name": "Ravi", "emergency_phone": "9703100001", "emergency_relationship": "Brother",
  "photo_url": "00000000-0000-4000-8000-000000000001/someone-else/selfie-1.jpg"}')$$), 'photo again', 'only a photo in their own folder');
select test.eq(jsonb_array_length(public.save_my_details(jsonb_build_object('date_of_birth', '1995-05-05', 'gender', 'female', 'street1', '12 Main Road',
  'city', 'Kakinada', 'pincode', '533003', 'emergency_first_name', 'Ravi', 'emergency_phone', '97031 00001', 'emergency_relationship', 'Brother',
  'photo_url', '00000000-0000-4000-8000-000000000001/' || (select v from t_c where k = 'mid') || '/selfie-1733300000.jpg'))->'missing'), 0, 'all details given');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select test.eq((select emergency_phone || '|' || pincode from public.members where phone = '9703188981'), '9703100001|533003', 'kept on their record for the front desk');
select 'client access: ok';
