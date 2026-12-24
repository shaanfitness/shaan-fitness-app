-- Database tests: online training (part 84). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000002'''
\set muser '''10000000-0000-4000-8000-000000000005'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261224000103_online_training.sql
\ir ../migrations/20261224000103_online_training.sql
begin;
select id as mid from public.members where user_id = :muser and deleted_at is null limit 1 \gset
select id as pk from public.online_packages where studio_id = :studio and weeks = 4 \gset

-- 1. Two packages to start with, no price, and the app's switch on.
select test.eq((select count(*) from public.online_packages where studio_id = :studio), 2::bigint, 'two packages');
select test.eq((select count(*) from public.online_packages where studio_id = :studio and prices <> '{}'::jsonb), 0::bigint, 'no prices made up');
select test.eq((select settings->'app'->>'is_online_training' from public.studios where id = :studio), 'true', 'the switch is on');

-- 2. No price yet: the client asks, the desk is told once.
select set_config('request.jwt.claim.sub', :muser, false);
set role authenticated;
select test.eq(jsonb_array_length(public.online_offer()->'packages'), 2, 'the client sees both');
select test.eq(public.online_offer()->'packages'->0->'price'->>'amount', null, 'with no price');
select test.eq(public.online_start(:'pk')->>'mode', 'request', 'asking');
select test.eq(public.online_start(:'pk')->>'mode', 'request', 'asking again');
reset role;
select test.eq((select count(*) from public.online_clients where member_id = :'mid'), 1::bigint, 'one request');
select test.eq((select count(*) from public.staff_alerts where studio_id = :studio and title like 'Online training request:%'), 1::bigint, 'the desk is told once');

-- 3. The owner sets prices; the client in India sees rupees, abroad dollars.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
update public.online_packages set prices = '{"INR": 4999, "USD": 79}' where id = :'pk';
reset role;
select set_config('request.jwt.claim.sub', :muser, false);
set role authenticated;
select test.eq((select p->'price' from jsonb_array_elements(public.online_offer()->'packages') p where p->>'id' = :'pk'), '{"amount": 4999, "currency": "INR"}'::jsonb, 'rupees in India');
reset role;
update public.members set app_country = 'GB' where id = :'mid';
select set_config('request.jwt.claim.sub', :muser, false);
set role authenticated;
select test.eq((select p->'price'->>'currency' from jsonb_array_elements(public.online_offer()->'packages') p where p->>'id' = :'pk'), 'USD', 'dollars in the UK');
select test.fails($$select public.online_enrol('{}'::jsonb)$$, '%can''t start online training%', 'a client can''t start it for themselves');
select test.fails($$select public.online_board('00000000-0000-4000-8000-000000000001')$$, '%Not allowed%', 'nor see the board');
reset role;
update public.members set app_country = null where id = :'mid';

-- 4. The desk starts it after the call: the request becomes active, with a coach, dates and a welcome.
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select public.online_enrol(jsonb_build_object('member_id', :'mid', 'package_id', :'pk', 'method', 'upi', 'amount', 4999, 'currency', 'INR')) as oc \gset
reset role;
select test.eq((select count(*) from public.online_clients where member_id = :'mid'), 1::bigint, 'the request was used');
select test.eq((select status || ' ' || (end_date - start_date) || ' ' || (coach_id is not null) || ' ' || method from public.online_clients where id = :'oc'), 'active 27 true upi', 'active for 4 weeks with a coach');
select test.eq(app.member_tier(:'mid'), 'coaching', 'online training is coaching');
select test.eq((select count(*) from public.notifications where member_id = :'mid' and title = 'Welcome to online training'), 1::bigint, 'the client is welcomed');
select test.eq((select count(*) from public.coach_notices where member_id = :'mid' and kind = 'ONLINEJOIN'), 1::bigint, 'the coach is told');
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails(format($$select public.online_enrol(jsonb_build_object('member_id', %L, 'package_id', %L, 'method', 'cash'))$$, :'mid', :'pk'), '%already has online training%', 'not twice');
reset role;

-- 5. The weekly check-in, the coach's answer.
select set_config('request.jwt.claim.sub', :muser, false);
set role authenticated;
select test.eq((public.online_offer()->'mine'->>'week_no')::int, 1, 'week 1');
select public.online_checkin_save('{"weight": "80.5", "energy": "4", "workouts_done": "3", "question": "More protein?"}') as ck \gset
select test.eq(public.online_checkin_save('{"weight": "80.2", "energy": "4"}'), :'ck'::uuid, 'the same day changes the same check-in');
select test.eq((public.online_offer()->'mine'->>'checked_this_week')::boolean, true, 'checked in this week');
select test.eq((select count(*) from public.online_clients), 1::bigint, 'a client sees only their own');
reset role;
select test.eq((select weight from public.online_checkins where id = :'ck'), 80.2, 'the later answer kept');
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq(jsonb_array_length(public.online_board(:studio)->'checkins'), 1, 'one check-in to answer');
select public.online_checkin_reply(:'ck', 'Good week. Add a scoop of whey after training.');
select test.eq(jsonb_array_length(public.online_board(:studio)->'checkins'), 0, 'answered');
select test.eq((public.online_board(:studio)->'clients'->0->>'last_checkin')::date, app.today(:studio), 'the last check-in shows');
-- 6. Renewed for 4 more weeks; paused and on again.
select public.online_update(:'oc', '{"add_weeks": 4}');
select public.online_update(:'oc', '{"status": "paused"}');
select public.online_update(:'oc', '{"status": "active", "call_link": "https://meet.google.com/abc-defg-hij"}');
select test.fails(format($$select public.online_update(%L, '{"call_link": "meet.google.com/x"}')$$, :'oc'), '%call_link%', 'a link must start https://');
reset role;
select test.eq((select weeks || ' ' || (end_date - start_date) || ' ' || status from public.online_clients where id = :'oc'), '8 55 active', 'eight weeks now');
select test.eq((select count(*) from public.notifications where member_id = :'mid' and title = 'Your coach answered your check-in'), 1::bigint, 'the client is told');
select set_config('request.jwt.claim.sub', :muser, false);
set role authenticated;
select test.eq(public.online_offer()->'mine'->'checkins'->0->>'coach_reply', 'Good week. Add a scoop of whey after training.', 'the client reads the answer');
reset role;

-- 7. Each morning: finished coaching ends.
update public.online_clients set end_date = app.today(:studio) - 1 where id = :'oc';
select app.online_daily();
select test.eq((select status from public.online_clients where id = :'oc'), 'ended', 'ended after the last day');
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select test.fails($$select count(*) from public.online_clients$$, '%permission denied%', 'not signed in: nothing');
reset role;
rollback;
select 'online training: ok';
