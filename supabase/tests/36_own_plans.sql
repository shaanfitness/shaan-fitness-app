-- Database tests: part 31. A session ends at the end of the client's start time, however late they came in; the front
-- desk's password link goes through the gym's WhatsApp; clients' own workout and diet plans, and sets by muscle.
-- Runs after 28 (client logins) and 34 (start times).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
\set coach '''10000000-0000-4000-8000-000000000071'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261208000045_own_plans.sql
create temp table t_o (k text primary key, v text);
grant all on t_o to anon, authenticated;

-- 1. When a session ends ------------------------------------------------------------------------------------------------
-- Anitha (from test 29) on a 4 PM – 5:30 PM start time, every day.
insert into t_o select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_o select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into public.batches (studio_id, name, start_time, end_time, days, capacity) values (:studio, 'Test 4 PM', '16:00', '17:30', '{1,2,3,4,5,6,7}', 10);
insert into t_o select 'b4', id::text from public.batches where name = 'Test 4 PM';
update public.subscriptions set batch_id = (select v::uuid from t_o where k = 'b4'), status = 'live', start_date = app.today(:studio) - 1,
  base_end_date = app.today(:studio) + 20
where member_id = (select v::uuid from t_o where k = 'mid') and deleted_at is null;
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
-- Checked in at 4:12 PM by the fingerprint machine (no start time on the check-in).
insert into public.attendance (studio_id, member_id, date, check_in, source, status)
values (:studio, (select v::uuid from t_o where k = 'mid'), app.today(:studio), (app.today(:studio) + time '16:12') at time zone 'Asia/Kolkata', 'biometric', 'present');
insert into t_o select 'a', id::text from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
select test.eq((select to_char(app.session_end(a) at time zone 'Asia/Kolkata', 'HH24:MI') from public.attendance a where a.id = (select v::uuid from t_o where k = 'a')),
  '17:30', 'in at 4:12 PM for the 4 PM time: the session ends at 5:30 PM, not 90 minutes after 4:12');
update public.attendance set check_in = (app.today(:studio) + time '15:20') at time zone 'Asia/Kolkata' where id = (select v::uuid from t_o where k = 'a');
select test.eq((select to_char(app.session_end(a) at time zone 'Asia/Kolkata', 'HH24:MI') from public.attendance a where a.id = (select v::uuid from t_o where k = 'a')),
  '17:30', 'early for the 4 PM time: it still ends at 5:30 PM');
update public.attendance set check_in = (app.today(:studio) + time '16:45') at time zone 'Asia/Kolkata', batch_id = (select v::uuid from t_o where k = 'b4')
where id = (select v::uuid from t_o where k = 'a');
select test.eq((select to_char(app.session_end(a) at time zone 'Asia/Kolkata', 'HH24:MI') from public.attendance a where a.id = (select v::uuid from t_o where k = 'a')),
  '17:30', 'with the start time on the check-in: 5:30 PM');
update public.attendance set check_in = (app.today(:studio) + time '19:00') at time zone 'Asia/Kolkata', batch_id = null where id = (select v::uuid from t_o where k = 'a');
select test.eq((select to_char(app.session_end(a) at time zone 'Asia/Kolkata', 'HH24:MI') from public.attendance a where a.id = (select v::uuid from t_o where k = 'a')),
  '20:30', 'in at 7 PM, outside their time: the usual 90 minutes');
delete from public.attendance where id = (select v::uuid from t_o where k = 'a');

-- 2. The password link through the gym's WhatsApp ------------------------------------------------------------------------
insert into public.members (studio_id, kind, first_name, last_name, phone) values (:studio, 'member', 'Link', 'Sent', '9703188976');
insert into t_o select 'lm', id::text from public.members where phone = '9703188976';
-- WhatsApp not connected.
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select false $$;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
insert into t_o select 'tok', public.client_login_link((select v::uuid from t_o where k = 'lm'))->>'token';
select test.eq(public.client_login_link_send((select v::uuid from t_o where k = 'lm'), (select v from t_o where k = 'tok'), null), '{"queued": false, "connected": false}'::jsonb,
  'without the gym''s WhatsApp connected, nothing is queued (the desk''s phone sends it)');
reset role;
-- WhatsApp connected (as in test 29).
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select p_channel in ('whatsapp', 'email') $$;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((public.client_login_link_send((select v::uuid from t_o where k = 'lm'), (select v from t_o where k = 'tok'), 'https://www.shaanfitness.com')->>'queued')::boolean,
  true, 'the desk sends the link through the gym''s WhatsApp');
select test.eq((public.client_login_link_send((select v::uuid from t_o where k = 'lm'), (select v from t_o where k = 'tok'), 'https://www.shaanfitness.com')->>'queued')::boolean,
  false, 'pressing Send again doesn''t send it twice');
select test.fails($$select public.client_login_link_send((select v::uuid from t_o where k = 'lm'), 'not-the-link', null)$$, 'That link has changed',
  'only the link the desk just made');
reset role;
select test.eq((select count(*) from public.messages m where m.member_id = (select v::uuid from t_o where k = 'lm') and m.channel = 'whatsapp'
  and m.body like '%https://www.shaanfitness.com/set-password/' || (select v from t_o where k = 'tok'))::int, 1, 'one WhatsApp message with the link');
select set_config('request.jwt.claim.sub', :coach, false);
set role authenticated;
select test.fails($$select public.client_login_link_send((select v::uuid from t_o where k = 'lm'), (select v from t_o where k = 'tok'), null)$$, 'Only the front desk',
  'a coach can''t send password links');
reset role;

-- 3. Own plans ----------------------------------------------------------------------------------------------------------
-- A coach's workout plan she already follows.
insert into public.workout_plans (studio_id, name, goal, days_per_week) values (:studio, 'Test coach plan', 'Fat Loss', 3);
insert into t_o select 'cp', id::text from public.workout_plans where name = 'Test coach plan';
insert into public.workout_plans (studio_id, name, goal, days_per_week, is_public) values (:studio, 'Test other plan', 'Fat Loss', 3, true);
insert into t_o select 'op', id::text from public.workout_plans where name = 'Test other plan';
update public.member_workouts set active = false where member_id = (select v::uuid from t_o where k = 'mid');
insert into public.member_workouts (studio_id, member_id, plan_id, weekdays, assigned_by)
values (:studio, (select v::uuid from t_o where k = 'mid'), (select v::uuid from t_o where k = 'cp'), '{1,3,5}', (select id from public.staff where studio_id = :studio order by created_at limit 1));
insert into t_o select 'ex', id::text from public.exercises where body_part = 'Chest' and exercise_type = 'Weight Training' order by name limit 1;
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.fails($$select public.my_workout_save('{"name": "Mine", "weekdays": [1,3,5], "items": []}')$$, 'Add at least one exercise', 'a plan needs exercises');
select test.fails($$select public.my_workout_save('{"name": "Mine", "weekdays": [], "items": [{"exercise_name": "Push-up"}]}')$$, 'training days', 'and training days');
insert into t_o select 'wp', public.my_workout_save(jsonb_build_object('name', 'My muscle plan', 'goal', 'Muscle Gain', 'level', 'Intermediate', 'weekdays', '[2,4,6]'::jsonb,
  'items', jsonb_build_array(
    jsonb_build_object('day', 1, 'exercise_id', (select v from t_o where k = 'ex'), 'exercise_name', 'Bench press', 'body_part', 'Chest', 'sets', 4, 'reps', 10, 'weight_kg', 40),
    jsonb_build_object('day', 2, 'exercise_name', 'Squat', 'body_part', 'Quadriceps', 'sets', 4, 'reps', 8),
    jsonb_build_object('day', 1, 'exercise_name', 'Treadmill', 'body_part', 'Cardio', 'exercise_type', 'Cardio', 'sets', 1, 'time', 15, 'time_unit', 'mins'))))::text;
select test.eq((select count(*) from public.workout_plan_items where plan_id = (select v::uuid from t_o where k = 'wp'))::int, 3, 'her plan has its three exercises');
select test.eq((select string_agg(exercise_name || ':' || day || ':' || coalesce(time::int::text, '-') || time_unit, ',' order by seq) from public.workout_plan_items where plan_id = (select v::uuid from t_o where k = 'wp')),
  'Bench press:1:-secs,Squat:2:-secs,Treadmill:1:15mins', 'exercises keep their day, and cardio its minutes');
select test.eq((select string_agg(case when plan_id = (select v::uuid from t_o where k = 'wp') then 'mine:' || weekdays::text else 'coach' end || ':' || active, ',' order by assigned_by nulls first)
  from public.member_workouts where member_id = (select v::uuid from t_o where k = 'mid') and (active or plan_id = (select v::uuid from t_o where k = 'cp'))),
  'mine:{2,4,6}:true,coach:false', 'she follows her own plan now; her coach''s plan is kept');
select test.eq(public.my_own_plans()->'coach_workout'->>'name', 'Test coach plan', 'the app offers her coach''s plan to go back to');
select public.my_plan_follow('workout', (select v::uuid from t_o where k = 'cp'));
select test.eq((select plan_id from public.member_workouts where member_id = (select v::uuid from t_o where k = 'mid') and active), (select v::uuid from t_o where k = 'cp'),
  'back to her coach''s plan in one tap');
select public.my_plan_follow('workout', (select v::uuid from t_o where k = 'wp'));
select test.fails(format($$select public.my_plan_follow('workout', '%s')$$, (select v from t_o where k = 'op')),
  'Plan not found', 'only her own plan or her coach''s');
-- Edit it: same plan, new exercises, still one own plan.
select public.my_workout_save(jsonb_build_object('id', (select v from t_o where k = 'wp'), 'name', 'My muscle plan', 'goal', 'Muscle Gain', 'weekdays', '[1,2,4,5]'::jsonb,
  'items', jsonb_build_array(jsonb_build_object('day', 1, 'exercise_id', (select v from t_o where k = 'ex'), 'exercise_name', 'Bench press', 'body_part', 'Chest', 'sets', 4, 'reps', 10),
    jsonb_build_object('day', 2, 'exercise_name', 'Row', 'body_part', 'Back', 'sets', 4, 'reps', 10),
    jsonb_build_object('day', 3, 'exercise_name', 'Squat', 'body_part', 'Quadriceps', 'sets', 4, 'reps', 8),
    jsonb_build_object('day', 4, 'exercise_name', 'Press', 'body_part', 'Shoulder', 'sets', 3, 'reps', 10)))) is not null;
select test.eq((select plan_id from public.member_workouts where member_id = (select v::uuid from t_o where k = 'mid') and active), (select v::uuid from t_o where k = 'wp'), 'editing keeps her plan the one she follows');
select test.eq((select days_per_week from public.workout_plans where id = (select v::uuid from t_o where k = 'wp'))::int, 4, 'four training days now');
select test.eq(jsonb_array_length(public.my_own_plans()->'workout'->'items'), 4, 'the app opens her plan to edit, with its exercises');
select test.eq((select count(*) from public.workout_plans where owner_member_id = (select v::uuid from t_o where k = 'mid'))::int, 1, 'her plan is hers (kept out of the gym''s library)');
reset role;
-- She ticks off bench press today (4 sets): sets by muscle this week.
insert into public.workout_logs (studio_id, member_id, item_id, date, sets_done)
select :studio, (select v::uuid from t_o where k = 'mid'), i.id, app.today(:studio), 4 from public.workout_plan_items i
where i.plan_id = (select v::uuid from t_o where k = 'wp') and i.exercise_name = 'Bench press';
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq((select (x->>'sets')::int from jsonb_array_elements(public.my_muscle_week()) x where x->>'part' = 'Chest'), 4, 'four chest sets this week');
-- Her diet.
select test.fails($$select public.my_diet_save('{"name": "Mine", "items": []}')$$, 'Add at least one food', 'a diet needs food');
insert into t_o select 'dp', public.my_diet_save(jsonb_build_object('name', 'My diet', 'goal', 'Muscle Gain', 'calories_target', 2200, 'items', jsonb_build_array(
  jsonb_build_object('meal', 'Breakfast', 'meal_time', '08:00', 'item_name', 'Idli', 'quantity', 4, 'unit', 'piece', 'calories', 232, 'protein', 8),
  jsonb_build_object('meal', 'Lunch', 'item_name', 'Rajma (boiled)', 'quantity', 150, 'unit', 'g', 'calories', 190.5, 'protein', 13.1))))::text;
select test.eq((select string_agg(meal || ':' || item_name || ':' || calories::text || ':' || weekday, ',' order by seq) from public.diet_plan_items where plan_id = (select v::uuid from t_o where k = 'dp')),
  'Breakfast:Idli:232.00:0,Lunch:Rajma (boiled):190.50:0', 'her meals, the same every day');
select test.eq((select calories from public.member_goals where member_id = (select v::uuid from t_o where k = 'mid')), 2200, 'her calorie goal follows her diet');
select test.eq((public.my_own_plans()->'diet'->>'calories_target')::int, 2200, 'the app opens her diet to edit');
reset role;
-- Someone else can't change her plan.
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where phone = '9703188974'), false);
set role authenticated;
select test.fails(format($$select public.my_workout_save('{"id": "%s", "name": "x", "weekdays": [1], "items": [{"exercise_name": "x"}]}')$$, (select v from t_o where k = 'wp')),
  'Plan not found', 'another client can''t change her plan');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select 'own plans: ok';
