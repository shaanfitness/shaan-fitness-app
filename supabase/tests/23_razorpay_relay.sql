-- Database tests: Razorpay through the website, bookings that can't start a payment, and the owner's key check (part 18).
-- Runs after 22_day_club_sender.sql on the same database.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- Part 18 again: the earlier tests replaced app.razorpay with Razorpay's stand-in; this puts the real one back, so only the
-- HTTP calls below are stood in for.
\ir ../migrations/20261203000031_razorpay_relay.sql
-- Room for more bookings (the earlier tests made many in the last ten minutes).
update public.online_bookings set created_at = created_at - interval '1 hour';

-- How a call reaches Razorpay -------------------------------------------------------------------------------------------------
-- The stand-in answers by the test's mode: website ok / website down / website HTML / both down / Razorpay says no.
create table app.http_full_log (id bigserial primary key, method text, url text, headers jsonb, body text, timeout_ms int);
create table app.http_full_mode (mode text);
insert into app.http_full_mode values ('website ok');
create or replace function app.http_full(p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 10000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m text := (select mode from app.http_full_mode);
begin
  insert into app.http_full_log (method, url, headers, body, timeout_ms) values (p_method, p_url, p_headers, p_body, p_timeout_ms);
  if p_url like 'https://www.shaanfitness.com/razorpay/api/%' then
    if m = 'website ok' then return jsonb_build_object('status', 200, 'body', '{"id": "order_WEB1", "status": "created"}'); end if;
    if m = 'keys wrong' then return jsonb_build_object('status', 401, 'body', '{"error": {"code": "BAD_REQUEST_ERROR", "description": "Authentication failed"}}'); end if;
    if m = 'website html' then return jsonb_build_object('status', 403, 'body', '<!doctype html><title>Just a moment</title>'); end if;
    raise exception 'OpenSSL SSL_read: SSL_ERROR_SYSCALL, errno 0';
  end if;
  if p_url like 'https://api.razorpay.com/v1/%' then
    if m = 'both down' then raise exception 'OpenSSL SSL_read: SSL_ERROR_SYSCALL, errno 0'; end if;
    return jsonb_build_object('status', 200, 'body', '{"id": "order_DIRECT1", "status": "created"}');
  end if;
  raise exception 'unexpected url %', p_url;
end $$;

select test.eq((select r->>'via' || '|' || (r->'body'->>'id') from (select app.razorpay_send('https://www.shaanfitness.com', 'Basic abc', 'post', '/orders', '{"amount": 99900}') r) x),
  'website|order_WEB1', 'Razorpay calls go through the website first');
select test.eq((select method || ' ' || url || ' ' || (headers->>'Authorization') || ' ' || (body::jsonb->>'amount') from app.http_full_log order by id desc limit 1),
  'POST https://www.shaanfitness.com/razorpay/api/v1/orders Basic abc 99900', '… with the keys and the order, unchanged');
select test.eq((select count(*) from app.http_full_log)::int, 1, 'and nothing else when the website answers');

update app.http_full_mode set mode = 'website down';
select test.eq((select r->>'via' || '|' || (r->'body'->>'id') from (select app.razorpay_send('https://www.shaanfitness.com', 'Basic abc', 'POST', '/orders', '{}') r) x),
  'direct|order_DIRECT1', 'if the website fails, straight to Razorpay');
update app.http_full_mode set mode = 'website html';
select test.eq((select app.razorpay_send('https://www.shaanfitness.com', 'Basic abc', 'GET', '/orders/order_1/payments')->>'via'), 'direct',
  'a web page instead of Razorpay''s answer counts as the website failing');
select test.eq((select url from app.http_full_log order by id desc limit 1), 'https://api.razorpay.com/v1/orders/order_1/payments', 'with the same path');
update app.http_full_mode set mode = 'keys wrong';
select test.eq((select r->>'via' || '|' || (r->>'status') from (select app.razorpay_send('https://www.shaanfitness.com', 'Basic abc', 'GET', '/orders?count=1') r) x),
  'website|401', 'Razorpay''s own "no" comes back as it is');
update app.http_full_mode set mode = 'both down';
select test.eq((select (r->>'status') || '|' || (r->>'error' like 'website: OpenSSL%; direct: OpenSSL%')::text
  from (select app.razorpay_send('https://www.shaanfitness.com', 'Basic abc', 'POST', '/orders', '{}') r) x), '0|true', 'neither answered: status 0, with both reasons');
select test.eq((select app.razorpay_send('http://evil.example', 'Basic abc', 'GET', '/orders')->>'error'), 'direct: OpenSSL SSL_read: SSL_ERROR_SYSCALL, errno 0',
  'only an https site address is used as the relay');

-- A payment that can't start still brings the booking in --------------------------------------------------------------------
-- The real app.razorpay with the test keys, so the stand-in calls above decide the answer.
create temp table t_r (k text primary key, v text);
grant all on t_r to anon, authenticated;
insert into t_r select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '10:00';

set role anon;
select test.eq((select public.booking_start(jsonb_build_object('slot_id', (select v from t_r where k = 'slot'), 'term', '1m', 'name', 'Relay Ravi',
  'phone', '9703188801', 'agree', true))->>'mode'), 'request', 'when Razorpay can''t be reached, the booking comes in as a request, not an error');
reset role;
select test.eq((select status || '|' || (hold_until is null)::text || '|' || (last_error like 'Payment did not start: Razorpay could not be reached%')::text
  from public.online_bookings where phone = '9703188801'), 'requested|true|true', '… kept, with the reason, holding no seat');
select test.eq((select count(*) from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703188801' and f.type = 'Ready To Sign Up')::int, 1,
  'and the team gets a call to make');

update app.http_full_mode set mode = 'website ok';
set role anon;
select test.eq((select public.booking_start(jsonb_build_object('slot_id', (select v from t_r where k = 'slot'), 'term', '1m', 'name', 'Relay Rani',
  'phone', '9703188802', 'agree', true))->>'order_id'), 'order_WEB1', 'when the website reaches Razorpay, checkout opens with that order');
reset role;
select test.eq((select status || '|' || rzp_order_id from public.online_bookings where phone = '9703188802'), 'held|order_WEB1', 'the seat is held for paying');

-- The owner's check ------------------------------------------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select test.eq((select (r->>'ok') || '|' || (r->>'via') || '|' || (r->>'message' like 'Connected.%')::text from (select public.razorpay_check(:studio) r) x),
  'true|website|true', 'the owner sees the keys work');
reset role;
select test.eq((select url from app.http_full_log order by id desc limit 1), 'https://www.shaanfitness.com/razorpay/api/v1/orders?count=1', 'by asking for one order');
update app.http_full_mode set mode = 'keys wrong';
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select test.eq((select (r->>'ok') || '|' || (r->>'status') || '|' || (r->>'message' like '%Key Id or Key Secret is wrong%')::text from (select public.razorpay_check(:studio) r) x),
  'false|401|true', 'or that Razorpay refused them');
select set_config('request.jwt.claim.sub', :desk, false);
select test.fails($$select public.razorpay_check('00000000-0000-4000-8000-000000000001')$$, 'Only the owner', 'only the owner can check');
reset role;
set role anon;
select test.fails($$select public.razorpay_check('00000000-0000-4000-8000-000000000001')$$, 'permission denied', 'visitors can''t');
reset role;

select 'razorpay relay: ok';
