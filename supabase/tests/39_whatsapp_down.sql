-- Database tests: part 36 (the gym's WhatsApp can't send: codes answer "not sent", bookings go on without the WhatsApp
-- code, a password reset tries email, the owner sees why). Runs after 38.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests put back older versions: this part's again.
\ir ../migrations/20261209000050_whatsapp_down.sql
\ir ../fixtures/razorpay-mock.sql
delete from app.channel_faults;

-- WhatsApp "connected" but Green API's free plan is used up; email works.
create table if not exists app.t_sent (id bigserial primary key, channel text, to_address text, body text, subject text);
create table if not exists app.t_wa (k text primary key, v text);
insert into app.t_wa values ('answer', 'quota') on conflict (k) do update set v = excluded.v;
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select p_channel in ('whatsapp', 'email') $$;
create or replace function app.http_ready() returns boolean language sql stable as $$ select true $$;
create or replace function app.deliver_whatsapp(x public.messages) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  case (select v from app.t_wa where k = 'answer')
    when 'quota' then return jsonb_build_object('ok', false, 'error', 'Green API 466: {"invokeStatus":{"method":"sendmessage","used":140,"total":0,"status":"QUOTE_EXCEEDED","description":"Monthly quota has been exceeded."}}');
    when 'bad number' then return jsonb_build_object('ok', false, 'error', 'Green API 400: {"message":"chatId is invalid"}');
    else insert into app.t_sent (channel, to_address, body) values ('whatsapp', x.to_address, x.body); return jsonb_build_object('ok', true, 'id', 'W1');
  end case;
end $$;
create or replace function app.deliver_email(x public.messages) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin insert into app.t_sent (channel, to_address, body, subject) values ('email', x.to_address, x.body, x.subject); return jsonb_build_object('ok', true, 'id', 'E1'); end $$;

create temp table t_w (k text primary key, v text);
grant all on t_w to anon, authenticated;
insert into t_w select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '16:00';
insert into t_w select 'start', (date_trunc('week', current_date + 56)::date + 2)::text;
create or replace function pg_temp.book(p_name text, p_phone text) returns jsonb language sql as $$
  select public.booking_start(jsonb_build_object('slot_id', (select v from t_w where k = 'slot'), 'term', '1m', 'start', (select v from t_w where k = 'start'),
    'name', p_name, 'phone', p_phone, 'email', 'down@example.com', 'agree', true, 'source', '{}'::jsonb)) $$;
grant execute on function pg_temp.book(text, text) to anon;

-- Bookings ------------------------------------------------------------------------------------------------------------------
set role anon;
select test.eq((public.booking_otp_state(null)->>'mobile')::boolean, true, 'with WhatsApp connected, the booking asks for the mobile code');
select test.fails($$select pg_temp.book('Waiting Client', '9703177701')$$, 'Confirm your mobile number', 'no booking without the code while WhatsApp works');
select test.eq(public.otp_send(jsonb_build_object('channel', 'whatsapp', 'to', '9703177701')), '{"sent": false, "reason": "whatsapp_down"}'::jsonb,
  'the plan used up: "not sent", no Green API details for the client');
select test.eq((public.booking_otp_state(null)->>'mobile')::boolean, false, 'then the booking stops asking for the WhatsApp code');
select test.eq((pg_temp.book('Waiting Client', '9703177701')->>'order_id') is not null, true, 'and the client can pay');
reset role;
select test.eq((select count(*) from app.otp_codes where address = '9703177701')::int, 0, 'no code is kept that never went out');

-- The owner sees why; other people don't.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select (f->>'down')::boolean and f->>'error' like 'Green API 466%' from public.whatsapp_fault(:studio) f), true, 'the owner sees the plan is used up');
reset role;
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where phone = '9703188974'), false);
set role authenticated;
select test.fails($$select public.whatsapp_fault('00000000-0000-4000-8000-000000000001')$$, 'Not allowed', 'a client can''t');
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- A wrong number is the client's to fix, not an outage.
update app.t_wa set v = 'bad number';
delete from app.channel_faults;
set role anon;
select test.fails($$select public.otp_send(jsonb_build_object('channel', 'whatsapp', 'to', '9703177702'))$$, 'to this number. Check it', 'a wrong number: plain words');
select test.eq((public.booking_otp_state(null)->>'mobile')::boolean, true, 'and the code is still asked for');
reset role;

-- Password reset: WhatsApp down, so the code goes by email.
update app.t_wa set v = 'quota';
update public.members set email = 'reset-down@example.com' where phone = '9703188981';
set role anon;
select test.eq((select r->>'sent' || '|' || (r->'to'->>0) like 'true|email r%@example.com' from (select public.password_reset_start('{"login": "97031 88981"}') r) x), true,
  'with WhatsApp down, the reset code goes to their email');
reset role;
select test.eq((select count(*) from app.t_sent where to_address = 'reset-down@example.com' and channel = 'email')::int, 1, 'one email with the code');

-- WhatsApp working again: a code goes out and bookings ask for it again.
update app.t_wa set v = 'ok';
update app.channel_faults set last_at = now() - interval '4 hours';
set role anon;
select test.eq((public.booking_otp_state(null)->>'mobile')::boolean, true, 'three hours after the last failure, the code is asked for again');
select test.eq((public.otp_send(jsonb_build_object('channel', 'whatsapp', 'to', '9703177703'))->>'sent')::boolean, true, 'and goes out');
reset role;
select test.eq((select count(*) from app.channel_faults)::int, 0, 'a code that goes out clears the fault');
select set_config('request.jwt.claim.sub', '', false);
\echo 'whatsapp down: ok'
