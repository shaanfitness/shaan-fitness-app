-- Database tests: part 60, the 66-Day Hybrid Challenge and App Premium priced country by country.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../fixtures/razorpay-mock.sql
update public.studios set settings = settings #- '{premium}' where id = :studio;
create temp table t_c (k text primary key, v text);
grant all on t_c to anon, authenticated;

-- The earlier starting tiers, saved unchanged from the dashboard, give way to the new prices -------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.premium_settings_save(:studio, '{"regions": [
  {"code": "high", "name": "High-income countries", "currency": "USD", "month": 9.99, "year": 59.99, "countries": ["US", "CA", "GB", "IE", "AU", "NZ", "SG", "HK", "JP", "KR", "TW", "AE", "SA", "QA", "KW", "BH", "OM", "IL", "CH", "NO", "IS", "SE", "DK", "FI", "DE", "AT", "NL", "BE", "LU", "FR", "IT", "ES", "PT", "MC", "LI", "AD", "SM", "BN"]},
  {"code": "mid", "name": "Middle-income countries", "currency": "USD", "month": 4.99, "year": 29.99, "countries": ["MY", "TH", "CN", "BR", "MX", "AR", "CL", "UY", "CO", "PE", "CR", "PA", "DO", "TR", "ZA", "RU", "KZ", "PL", "CZ", "SK", "HU", "RO", "BG", "HR", "SI", "RS", "EE", "LV", "LT", "GR", "CY", "MT", "MU", "MV", "BW", "NA", "GA", "AZ", "GE", "AM", "SC"]},
  {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 2.99, "year": 17.99, "countries": ["*"]}]}');
reset role;
\ir ../migrations/20261213000074_hybrid_challenge.sql
select test.eq((select (settings->'premium'->'regions' is null)::text || ' ' || (settings->'premium'->'terms'->0->>'price') from public.studios where id = :studio), 'true 499',
  'the old starting tiers are cleared; India''s lengths stay');

-- What Premium costs where ------------------------------------------------------------------------------------------------------
set role anon;
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') || ' ' || (o->'terms'->1->>'price') from (select public.app_offer(null, 'US')->'offer' o) x), 'USD 5.99 49.99', 'United States');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') || ' ' || (o->'terms'->1->>'price') from (select public.app_offer(null, 'GB')->'offer' o) x), 'GBP 4.99 39.99', 'United Kingdom');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') || ' ' || (o->'terms'->1->>'price') from (select public.app_offer(null, 'AE')->'offer' o) x), 'AED 19.99 149', 'UAE');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') from (select public.app_offer(null, 'SA')->'offer' o) x), 'SAR 19.99', 'Saudi Arabia');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') from (select public.app_offer(null, 'QA')->'offer' o) x), 'QAR 19.99', 'Qatar');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') || ' ' || (o->'terms'->1->>'price') from (select public.app_offer(null, 'KW')->'offer' o) x), 'KWD 1.49 11.99', 'Kuwait, in dinars');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') || ' ' || (o->'terms'->1->>'price') from (select public.app_offer(null, 'AU')->'offer' o) x), 'AUD 8.99 69.99', 'Australia');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') from (select public.app_offer(null, 'CA')->'offer' o) x), 'CAD 7.99', 'Canada');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') from (select public.app_offer(null, 'SG')->'offer' o) x), 'SGD 7.99', 'Singapore');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price')::numeric || ' ' || (o->'terms'->1->>'price')::numeric from (select public.app_offer(null, 'MY')->'offer' o) x), 'MYR 12.90 99.90', 'Malaysia');
select test.eq((select o->>'region' || ' ' || (o->'terms'->0->>'price') from (select public.app_offer(null, 'DE')->'offer' o) x), 'high 5.99', 'Germany: other high-income, at the US price');
select test.eq((select o->>'region' || ' ' || (o->'terms'->0->>'price') from (select public.app_offer(null, 'BR')->'offer' o) x), 'mid 2.99', 'Brazil: middle-income');
select test.eq((select o->>'region' || ' ' || (o->'terms'->0->>'price') || ' ' || (o->'terms'->1->>'price') from (select public.app_offer(null, 'NG')->'offer' o) x), 'rest 1.99 14.99', 'Nigeria: the rest of the world');
select test.eq((select o->>'currency' || ' ' || (o->'terms'->0->>'price') from (select public.app_offer(null, 'IN')->'offer' o) x), 'INR 499', 'India: the gym''s rupee lengths');
reset role;

-- Three-decimal dinars -----------------------------------------------------------------------------------------------------------
select test.eq(app.money_minor(1.49, 'KWD'), 1490::bigint, 'KWD 1.49 is 1,490 fils');
select test.eq(app.money_minor(11.99, 'kwd'), 11990::bigint, 'KWD 11.99 is 11,990 fils');
select test.eq(app.money_minor(5.99, 'USD'), 599::bigint, 'USD in cents');
select test.eq(app.money_minor(499, 'INR'), 49900::bigint, 'INR in paise');
select test.eq(app.premium_currency_ok('KWD') and app.premium_currency_ok('BHD') and app.premium_currency_ok('OMR'), true, 'the dinars can be chosen');

-- Signing up from Kuwait and paying in dinars ---------------------------------------------------------------------------------------
set role anon;
select public.app_signup('{"first_name": "Fatima", "email": "fatima@example.com", "password": "strongpass1", "country": "KW"}'::jsonb);
reset role;
insert into t_c select 'u', user_id::text from public.members where email = 'fatima@example.com';
insert into t_c select 'm', id::text from public.members where email = 'fatima@example.com';
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.eq(public.my_app_tier()->'premium'->>'currency', 'KWD', 'she''s priced in dinars');
insert into t_c select 'pay1', r::text from public.premium_start('1m') r;
reset role;
select test.eq((select (v::jsonb)->>'currency' || ' ' || ((v::jsonb)->>'amount') from t_c where k = 'pay1'), 'KWD 1490', 'checkout asks for 1,490 fils');
select test.eq((select body->>'amount' from app.rzp_mock_log where path = '/orders' and body->>'currency' = 'KWD' order by id desc limit 1), '1490', 'and so does the Razorpay order');
-- Razorpay reports the payment: the poll matches it in fils.
insert into app.rzp_mock_payments (id, order_id, status, amount, method)
select 'pay_kw1', rzp_order_id, 'captured', 1490, 'card' from public.app_premium where id = ((select v from t_c where k = 'pay1')::jsonb->>'token')::uuid;
select test.eq(app.premium_poll(((select v from t_c where k = 'pay1')::jsonb->>'token')::uuid, 'test'), 'paid', 'the dinar payment is recognised');
-- The yearly plan, confirmed by the webhook.
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
insert into t_c select 'pay2', r::text from public.premium_start('12m') r;
reset role;
insert into public.studio_secrets (studio_id, key, value) values (:studio, 'razorpay_webhook_secret', 'whsec_test')
on conflict (studio_id, key) do update set value = excluded.value;
insert into t_c select 'body', jsonb_build_object('event', 'payment.captured', 'payload', jsonb_build_object('payment', jsonb_build_object('entity', jsonb_build_object(
  'id', 'pay_kw2', 'order_id', (select rzp_order_id from public.app_premium where id = ((select v from t_c where k = 'pay2')::jsonb->>'token')::uuid),
  'amount', 11990, 'currency', 'KWD', 'status', 'captured', 'method', 'card'))))::text;
select test.eq(public.razorpay_webhook((select v from t_c where k = 'body'), app.hmac_hex((select v from t_c where k = 'body'), 'whsec_test')), 'ok', 'the webhook takes 11,990 fils');
select test.eq((select status || ' ' || currency || ' ' || amount from public.app_premium where id = ((select v from t_c where k = 'pay2')::jsonb->>'token')::uuid), 'paid KWD 11.99',
  'the yearly plan is paid');

-- The owner can keep a tier per country (13 and more) ------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(jsonb_array_length(public.premium_settings_save(:studio, jsonb_build_object('regions', app.default_premium_regions()))->'regions'), 13, 'all 13 starting tiers save');
select test.fails(format($$select public.premium_settings_save(%L, jsonb_build_object('regions', (select jsonb_agg(jsonb_build_object('code', 't' || i, 'name', 'T' || i, 'currency', 'USD', 'month', 1, 'year', 9, 'countries', jsonb_build_array(case when i = 1 then '*' else 'X' || chr(64 + (i %% 26) + 1) end))) from generate_series(1, 41) i)))$$, :studio),
  'Keep to 40', 'at most 40 tiers');
select public.premium_settings_save(:studio, '{"regions": [{"code": "gulf", "name": "Gulf", "currency": "AED", "month": 25, "year": 180, "countries": ["AE"]},
  {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 3, "year": 20, "countries": ["*"]}]}');
reset role;
\ir ../migrations/20261213000074_hybrid_challenge.sql
select test.eq(public.app_offer(null, 'AE')->'offer'->'terms'->0->>'price', '25', 'the owner''s own tiers are kept when the update runs again');
update public.studios set settings = settings #- '{premium}' where id = :studio;

-- The 66-Day Hybrid Challenge ------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.eq(public.my_challenge('hybrid66') is null, true, 'not started yet');
select test.eq(public.my_challenge('nope') is null, true, 'no such challenge: nothing');
select test.fails($$select public.my_challenge_start('nope')$$, 'no such challenge', 'only real challenges start');
select test.fails($$select public.my_challenge_day('hybrid66', 1)$$, 'Start the challenge first', 'a day needs a start');
select test.eq((select r->>'next' || ' ' || (r->>'days_done') || ' ' || (r->>'started_on') from public.my_challenge_start('hybrid66', current_date) r), '1 0 ' || current_date::text, 'started: Day 1 next');
select test.eq(public.my_challenge_day('hybrid66', 1)->>'next', '2', 'Day 1 done: Day 2 next');
select test.eq((select r->>'next' || ' ' || (r->>'days_done') from public.my_challenge_day('hybrid66', 3) r), '2 2', 'a day ahead counts; the first one left is next');
select test.eq((select r->>'days_done' || ' ' || (r->'done' ? '3')::text from public.my_challenge_day('hybrid66', 3, false) r), '1 false', 'and can be undone');
select test.fails($$select public.my_challenge_day('hybrid66', 67)$$, 'from 1 to 66', 'there are 66 days');
select test.eq(public.my_challenge_habit('hybrid66', current_date, 'walk')->'habits'->current_date::text, '["walk"]'::jsonb, 'a habit ticked for today');
select test.eq(public.my_challenge_habit('hybrid66', current_date, 'cold_shower')->'habits'->current_date::text, '["walk", "cold_shower"]'::jsonb, 'another');
select test.eq(public.my_challenge_habit('hybrid66', current_date, 'walk', false)->'habits'->current_date::text, '["cold_shower"]'::jsonb, 'and unticked');
select test.fails($$select public.my_challenge_habit('hybrid66', current_date, 'sleep')$$, 'no such habit', 'only the challenge''s habits');
select test.fails($$select public.my_challenge_habit('hybrid66', current_date - 10, 'walk')$$, 'today', 'only today''s habits');
select test.eq(public.my_challenge_max('hybrid66', 'squat', 102.5)->'maxes'->>'squat', '102.5', 'her back squat max');
select test.eq(public.my_challenge_max('hybrid66', 'snatch', 45)->'maxes'->>'snatch', '45', 'and snatch');
select test.fails($$select public.my_challenge_max('hybrid66', 'squat', 900)$$, 'between 1 and 500', 'a sensible weight');
select test.fails($$select public.my_challenge_max('hybrid66', 'bench', 60)$$, 'no such lift', 'only the challenge''s lifts');
select test.eq(public.my_challenge_max('hybrid66', 'snatch', null)->'maxes' ? 'snatch', false, 'a max can be cleared');
select test.eq((select r->>'finished_at' is not null from (select public.my_challenge_day('hybrid66', d) r from generate_series(1, 66) d) x order by (r->>'days_done')::int desc limit 1), true,
  'all 66 days: finished');
select test.eq((select r->>'finished_at' is null and r->>'next' = '66' from public.my_challenge_day('hybrid66', 66, false) r), true, 'undoing the last day un-finishes it');
select test.eq((select (r->>'days_done') || ' ' || (r->'maxes'->>'squat') || ' ' || (r->'habits' = '{}'::jsonb)::text from public.my_challenge_start('hybrid66', current_date, true) r),
  '0 102.5 true', 'start again: Day 1, the maxes kept');
select test.eq(public.my_challenge_start('hybrid66')->>'days_done', '0', 'starting twice changes nothing');
select public.my_challenge_day('hybrid66', 1);
reset role;
select test.eq((select count(*) from public.challenge_runs where code = 'hybrid66')::int, 1, 'one run per member');

-- Another client sees only their own -------------------------------------------------------------------------------------------------
set role anon;
select public.app_signup('{"first_name": "Leo", "email": "leo@example.com", "password": "strongpass1", "country": "GB"}'::jsonb);
reset role;
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where email = 'leo@example.com'), false);
set role authenticated;
select test.eq(public.my_challenge('hybrid66') is null, true, 'Leo hasn''t started');
select test.fails($$select * from public.challenge_runs$$, 'permission denied', 'the table isn''t readable directly');
select test.fails(format($$select public.challenge_stats(%L)$$, :studio), 'Staff only', 'members can''t see the team''s stats');
reset role;
set role anon;
select test.fails($$select public.my_challenge('hybrid66')$$, 'permission denied', 'signed out: nothing');
reset role;

-- The team sees it -------------------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select s->>'started' || ' ' || (s->>'active_week') || ' ' || (s->>'finished') || ' ' || (s->>'app_members') from public.challenge_stats(:studio) s), '1 1 0 1',
  'started, active this week, finished, app members');
select test.eq((select s->'rows'->0->>'name' || ' ' || (s->'rows'->0->>'days_done') || ' ' || (s->'rows'->0->>'country') from public.challenge_stats(:studio) s), 'Fatima 1 KW', 'who, how far, where');
reset role;
delete from public.studio_secrets where studio_id = :studio and key = 'razorpay_webhook_secret' and value = 'whsec_test';
select set_config('request.jwt.claim.sub', '', false);
\echo 'hybrid challenge: ok'
