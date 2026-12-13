-- Database tests: part 59, the app worldwide (free sign-up, App Premium priced by country).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../fixtures/razorpay-mock.sql
-- As on the live database: clients whose address country the desk typed as "India".
update public.members set country = 'India' where id in (select id from public.members where studio_id = :studio order by created_at limit 3);
-- Earlier tests re-apply older parts (App Premium's among them), so apply this part again.
\ir ../migrations/20261213000073_worldwide_app.sql
select test.eq((select count(*) from public.members where country = 'India')::int >= 3, true, 'address countries ("India") are untouched');
update public.members set country = 'India' where id = (select id from public.members where studio_id = :studio order by created_at offset 3 limit 1);
select test.eq((select count(*) from public.members where app_country is not null)::int, 0, 'no one has a price country until they sign up in the app');
update public.studios set settings = settings #- '{premium}' where id = :studio;
create temp table t_w (k text primary key, v text);
grant all on t_w to anon, authenticated;

-- What Premium costs where ------------------------------------------------------------------------------------------------------
set role anon;
select test.eq(public.app_offer(null, 'IN')->'offer'->>'currency' || ' ' || (public.app_offer(null, 'IN')->'offer'->'terms'->0->>'price'), 'INR 499', 'India: the gym''s rupee prices');
select test.eq(public.app_offer(null, 'US')->'offer'->>'currency' || ' ' || (public.app_offer(null, 'US')->'offer'->'terms'->0->>'price') || ' ' || (public.app_offer(null, 'US')->'offer'->'terms'->1->>'price'),
  'USD 9.99 59.99', 'the United States: high-income tier, monthly and yearly');
select test.eq(public.app_offer(null, 'AE')->'offer'->>'region', 'high', 'the Gulf is high-income');
select test.eq(public.app_offer(null, 'MY')->'offer'->>'region' || ' ' || (public.app_offer(null, 'MY')->'offer'->'terms'->0->>'price'), 'mid 4.99', 'Malaysia: middle-income');
select test.eq(public.app_offer(null, 'BD')->'offer'->>'region' || ' ' || (public.app_offer(null, 'BD')->'offer'->'terms'->0->>'price'), 'rest 2.99', 'Bangladesh: the rest of the world');
select test.eq(public.app_offer(null, null)->'offer'->>'currency', 'INR', 'no country known: India');
select test.eq(public.app_offer()->>'open', 'true', 'sign-up is open');

-- Signing up from Dubai ---------------------------------------------------------------------------------------------------------
select test.eq(public.app_signup('{"first_name": "Arjun", "last_name": "Rao", "email": "Arjun.Rao@Example.com", "password": "strongpass1", "country": "AE"}'::jsonb)->>'email',
  'arjun.rao@example.com', 'an account in one step');
select test.fails($$select public.app_signup('{"first_name": "Arjun", "email": "arjun.rao@example.com", "password": "strongpass1", "country": "AE"}'::jsonb)$$,
  'already has an account', 'the same email twice is refused');
select test.fails($$select public.app_signup('{"first_name": "X", "email": "not-an-email", "password": "strongpass1"}'::jsonb)$$, 'valid email', 'a bad email is refused');
select test.fails($$select public.app_signup('{"first_name": "X", "email": "x@example.com", "password": "short"}'::jsonb)$$, 'at least 8', 'a short password is refused');
select test.fails($$select public.app_signup('{"first_name": "", "email": "y@example.com", "password": "strongpass1"}'::jsonb)$$, 'first name', 'a name is needed');
reset role;
select test.eq((select m.app_only::text || ' ' || m.app_country || ' ' || m.kind || ' ' || (m.user_id is not null)::text from public.members m where m.email = 'arjun.rao@example.com'),
  'true AE member true', 'an app member in the UAE with a login');
select test.eq((select (u.encrypted_password like '$2%')::text from auth.users u where lower(u.email) = 'arjun.rao@example.com'), 'true', 'the password is stored hashed');
select test.eq((select made_by from app.client_logins c join public.members m on m.user_id = c.user_id where m.email = 'arjun.rao@example.com'), 'signup', 'the login says it came from sign-up');
insert into t_w select 'u', user_id::text from public.members where email = 'arjun.rao@example.com';
insert into t_w select 'mid', id::text from public.members where email = 'arjun.rao@example.com';

-- He sees his price and pays in dollars --------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_w where k = 'u'), false);
set role authenticated;
select test.eq(public.my_app_tier()->>'app_only' || ' ' || (public.my_app_tier()->>'tier') || ' ' || (public.my_app_tier()->'premium'->>'currency'), 'true basic USD', 'free level, priced in US dollars');
select test.eq(jsonb_array_length(public.my_app_tier()->'coaching'), 0, 'no gym coaching plans for an app member');
select test.fails($$select public.premium_start('3m')$$, 'Choose a length', 'India''s 3 months isn''t his');
insert into t_w select 'order', r->>'order_id' from public.premium_start('12m') r;
select test.eq((select r->>'currency' || ' ' || (r->>'amount') from public.premium_start('1m') r), 'USD 999', 'checkout in US cents');
reset role;
select test.eq((select body->>'currency' || ' ' || (body->>'amount') from app.rzp_mock_log where path = '/orders' and body->'notes'->>'country' = 'AE' order by id limit 1), 'USD 5999',
  'Razorpay is asked for USD 59.99');
select test.eq((select currency || ' ' || amount || ' ' || region || ' ' || country from public.app_premium where rzp_order_id = (select v from t_w where k = 'order')), 'USD 59.99 high AE',
  'the order remembers its currency, tier and country');

-- Razorpay without international payments: he's told, the gym is told -------------------------------------------------------------
create or replace function app.razorpay(p_studio uuid, p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  return jsonb_build_object('status', 400, 'body', jsonb_build_object('error', jsonb_build_object('description', 'Currency is not supported')));
end $$;
select set_config('request.jwt.claim.sub', (select v from t_w where k = 'u'), false);
set role authenticated;
select test.eq(public.premium_start('1m')->>'mode', 'unavailable', 'no payment when international payments are off');
select test.eq(public.premium_start('1m')->>'message' like 'Payment from your country isn''t switched on yet%', true, 'with a clear message');
reset role;
select test.eq((select count(*) from public.staff_alerts where studio_id = :studio and title like 'App Premium: international payment%')::int, 1, 'and the gym hears of it, once');
\ir ../fixtures/razorpay-mock.sql

-- The owner edits the tiers ---------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails(format($$select public.premium_settings_save(%L, '{"regions": [{"code": "gulf", "name": "Gulf", "currency": "AED", "month": 29, "year": 199, "countries": ["AE"]}]}')$$, :studio),
  'Put \* in one tier', 'one tier must catch every other country');
select test.fails(format($$select public.premium_settings_save(%L, '{"regions": [{"code": "a", "name": "A", "currency": "USD", "month": 5, "year": 50, "countries": ["AE", "*"]}, {"code": "b", "name": "B", "currency": "USD", "month": 5, "year": 50, "countries": ["AE"]}]}')$$, :studio),
  'AE is in two tiers', 'a country sits in one tier');
select test.fails(format($$select public.premium_settings_save(%L, '{"regions": [{"code": "a", "name": "A", "currency": "XYZ", "month": 5, "year": 50, "countries": ["*"]}]}')$$, :studio),
  'isn''t a currency', 'only currencies the app can charge in');
select test.eq((public.premium_settings_save(:studio, '{"worldwide": true, "regions": [
   {"code": "gulf", "name": "Gulf", "currency": "AED", "month": 29, "year": 199, "countries": ["ae", "SA"]},
   {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 3.99, "year": 24.99, "countries": ["*"]}]}')->'regions'->0->'countries')::text, '["AE", "SA"]',
  'saved, country codes in capitals');
reset role;
select test.eq(public.app_offer(null, 'AE')->'offer'->>'currency' || ' ' || (public.app_offer(null, 'AE')->'offer'->'terms'->0->>'price'), 'AED 29', 'the UAE now pays in dirhams');
select test.eq(public.app_offer(null, 'US')->'offer'->>'region' || ' ' || (public.app_offer(null, 'US')->'offer'->'terms'->0->>'price'), 'rest 3.99', 'the US falls to the rest of the world');
select test.eq((select (settings->'premium'->'terms'->0->>'price') from public.studios where id = :studio), '499', 'India''s lengths are kept');
select test.eq(public.premium_admin(:studio)->>'app_members', '1', 'the dashboard counts app members');
select test.eq(public.premium_admin(:studio)->'countries'->0->>'country', 'AE', 'by country');

-- Sign-up closed ---------------------------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.premium_settings_save(:studio, '{"worldwide": false}');
reset role;
set role anon;
select test.fails($$select public.app_signup('{"first_name": "Z", "email": "z@example.com", "password": "strongpass1"}'::jsonb)$$, 'isn''t open', 'the owner can close sign-up');
reset role;
update public.studios set settings = settings #- '{premium}' where id = :studio;
select set_config('request.jwt.claim.sub', '', false);
\echo 'worldwide: ok'
