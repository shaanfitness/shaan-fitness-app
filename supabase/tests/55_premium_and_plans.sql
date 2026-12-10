-- Database tests: part 52 (old plans off sale, App Premium, the app levels, coach plan extras). Runs after 54.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../fixtures/razorpay-mock.sql
create temp table t_p (k text primary key, v text);
grant all on t_p to anon, authenticated;
insert into t_p select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_p select 'u', m.user_id::text from public.members m where m.phone = '9703188981';

-- 1. The plans from YDL go off sale once; the website's lengths become plans --------------------------------------------------
insert into public.plans (studio_id, name, plan_code, kind, tenure_value, tenure_unit, price, show_in_app, active)
values (:studio, 'Advanced Training [1 Month]', 'YD-99999', 'gym', 1, 'months', 5999, true, true);
update public.studios set settings = settings #- '{done,plans_52}' where id = :studio;
\ir ../migrations/20261210000066_premium_and_plans.sql
select test.eq((select count(*)::int from public.plans where studio_id = :studio and (active or show_in_app) and coalesce(plan_code, '') not like 'WEB-%'), 0, 'old plans off sale and out of the app');
select test.eq((select count(*)::int from public.plans where studio_id = :studio and plan_code in ('WEB-ADVANCED-4W', 'WEB-ADVANCED-12W', 'WEB-VIP-4W') and active), 3,
  'the website''s coaching lengths are plans the desk can sell');
update public.plans set active = true where plan_code = 'YD-99999';
\ir ../migrations/20261210000066_premium_and_plans.sql
select test.eq((select active from public.plans where plan_code = 'YD-99999'), true, 'only once: a plan the owner turned back on stays on');

-- 2. The levels: coaching plans ---------------------------------------------------------------------------------------------------
select test.eq(app.coaching_plan((select p from public.plans p where plan_code = 'WEB-ADVANCED-4W' and studio_id = :studio), 'gym'), true, 'Advanced Training (group coaching) is coaching');
select test.eq(app.coaching_plan((select p from public.plans p where plan_code = 'YD-99999' and studio_id = :studio), 'gym'), true, 'so is a YDL coaching plan by its name');
insert into public.plans (studio_id, name, plan_code, kind, tenure_value, tenure_unit, price, active) values (:studio, 'Day Club · 1 month', 'T-DAYCLUB', 'gym', 28, 'days', 2999, true);
select test.eq(app.coaching_plan((select p from public.plans p where plan_code = 'T-DAYCLUB' and studio_id = :studio), 'gym'), false, 'Day Club isn''t');

-- 3. Coach plan extras (the coach's workout from test 54 is running) -------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.coach_plan_extras_save((select p.id from public.workout_plans p where p.for_member_id = (select v::uuid from t_p where k = 'mid') order by p.created_at desc limit 1),
  'workout', '{"progression": {"scheme": "double", "weeks": 4, "deload": 4}}');
reset role;
select set_config('request.jwt.claim.sub', (select v from t_p where k = 'u'), false);
set role authenticated;
select test.eq((select public.my_coach_plans()#>>'{workout,extras,progression,scheme}'), 'double', 'the client sees the progression');
select test.fails($$select public.coach_plan_extras_save((select p.id from public.workout_plans p where p.for_member_id = (select v::uuid from t_p where k = 'mid') order by p.created_at desc limit 1), 'workout', '{}')$$,
  'can''t change', 'a client can''t');
reset role;

-- 4. App Premium ----------------------------------------------------------------------------------------------------------------
update public.member_workouts set active = false where member_id = (select v::uuid from t_p where k = 'mid');
update public.member_diets set active = false where member_id = (select v::uuid from t_p where k = 'mid');
update public.subscriptions set plan_id = (select id from public.plans where plan_code = 'T-DAYCLUB'), kind = 'gym' where member_id = (select v::uuid from t_p where k = 'mid');
select test.eq(app.member_tier((select v::uuid from t_p where k = 'mid')), 'basic', 'Day Club: Basic');
-- The owner sets the lengths and prices; the desk can't.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails(format($$select public.premium_settings_save(%L, '{"terms": [{"code": "1m", "label": "1 month", "days": 0, "price": 499}]}')$$, '00000000-0000-4000-8000-000000000001'), 'Each length', 'lengths are checked');
select test.eq((public.premium_settings_save(:studio, '{"enabled": true, "terms": [{"code": "1m", "label": "1 month", "days": 30, "price": 499}, {"code": "3m", "label": "3 months", "days": 90, "price": 1299}]}')->'terms'->1->>'price'), '1299', 'saved');
select public.set_studio_secret(:studio, 'razorpay_key_secret', 'local_mock_secret_0123456789');
select public.set_studio_secret(:studio, 'razorpay_webhook_secret', 'local_webhook_secret_0123456');
select public.save_booking_settings(:studio, '{"key_id": "rzp_test_LOCALMOCK123"}');
-- The desk gives a month (cash): Premium today; another starts when it ends.
select test.eq((select (r->>'starts')::date = app.today(:studio) and (r->>'ends')::date = app.today(:studio) + 29
                from public.premium_grant((select v::uuid from t_p where k = 'mid'), '1m', 'cash') r), true, 'a month from today');
select test.eq((select (r->>'starts')::date from public.premium_grant((select v::uuid from t_p where k = 'mid'), '1m', 'free') r), app.today(:studio) + 30, 'the next one starts after');
select test.fails(format($$select public.premium_grant(%L, '1m', 'bitcoin')$$, (select v from t_p where k = 'mid')), 'how they paid', 'methods are checked');
reset role;
select test.eq(app.member_tier((select v::uuid from t_p where k = 'mid')), 'premium', 'Premium');
select test.eq((select count(*)::int from public.staff_alerts where kind = 'plan' and title like '%App Premium'), 1, 'the desk hears of paid Premium (not free)');
-- The member buys 3 months online.
select set_config('request.jwt.claim.sub', (select v from t_p where k = 'u'), false);
set role authenticated;
select test.fails($$select public.premium_start('9y')$$, 'Choose a length', 'a length on sale');
insert into t_p select 'order', r->>'order_id' from public.premium_start('3m') r;
reset role;
insert into t_p select 'tok', (select id::text from public.app_premium where rzp_order_id = (select v from t_p where k = 'order'));
set role authenticated;
select test.fails(format($$select public.premium_confirm('{"token": "%s", "order_id": "%s", "payment_id": "pay_X", "signature": "nope"}')$$,
  (select v from t_p where k = 'tok'), (select v from t_p where k = 'order')), 'could not check', 'a wrong signature doesn''t start it');
reset role;
insert into app.rzp_mock_payments (id, order_id, status, amount, method) values ('pay_PRM1', (select v from t_p where k = 'order'), 'authorized', 129900, 'upi');
select set_config('request.jwt.claim.sub', (select v from t_p where k = 'u'), false);
set role authenticated;
select test.eq((select (public.my_premium()->>'until')::date), app.today(:studio) + 149, 'paid at Razorpay: 3 more months after the two given');
reset role;
select test.eq((select status || ' ' || coalesce(rzp_payment_id, '') || ' ' || (captured_at is not null)::text from public.app_premium where id = (select v::uuid from t_p where k = 'tok')),
  'paid pay_PRM1 true', 'and captured');
-- Paid while the app was closed: Razorpay's webhook.
select set_config('request.jwt.claim.sub', (select v from t_p where k = 'u'), false);
set role authenticated;
insert into t_p select 'order2', r->>'order_id' from public.premium_start('1m') r;
reset role;
insert into t_p select 'body', jsonb_build_object('event', 'payment.captured', 'payload', jsonb_build_object('payment', jsonb_build_object('entity',
  jsonb_build_object('id', 'pay_PRM2', 'order_id', (select v from t_p where k = 'order2'), 'amount', 49900, 'status', 'captured', 'method', 'card'))))::text;
select test.eq(public.razorpay_webhook((select v from t_p where k = 'body'), 'bad'), 'bad signature', 'the webhook checks its signature');
select test.eq(public.razorpay_webhook((select v from t_p where k = 'body'), app.hmac_hex((select v from t_p where k = 'body'), 'local_webhook_secret_0123456')), 'ok', 'a signed webhook');
select test.eq((select status from public.app_premium where rzp_order_id = (select v from t_p where k = 'order2')), 'paid', 'pays it');
-- What the member's levels page gets.
select set_config('request.jwt.claim.sub', (select v from t_p where k = 'u'), false);
set role authenticated;
select test.eq((select (x->>'tier') || ' ' || (x->'premium'->>'pay') || ' ' || (jsonb_array_length(x->'coaching') >= 1)::text
                || ' ' || (select bool_and(p->>'code' in ('advanced', 'elite', 'vip')) from jsonb_array_elements(x->'coaching') p)::text from public.my_app_tier() x),
  'premium true true true', 'level, online pay, and only the coaching plans on sale');
reset role;
select set_config('request.jwt.claim.sub', '', false);
