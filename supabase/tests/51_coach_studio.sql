-- Database tests: part 48 (the coach studio: briefs, plans for one client with an end date). Runs after 50.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261210000062_coach_studio.sql
create temp table t_c (k text primary key, v text);
grant all on t_c to anon, authenticated;
insert into t_c select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_c select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
delete from public.client_briefs where member_id = (select v::uuid from t_c where k = 'mid');
delete from public.notifications where member_id = (select v::uuid from t_c where k = 'mid') and title ilike '%plan%' or title ilike '%from your coach%';
delete from public.member_nudges where member_id = (select v::uuid from t_c where k = 'mid') and kind = 'plan_end';

-- The brief ----------------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.coach_brief_save((select v::uuid from t_c where k = 'mid'), jsonb_build_object(
  'injuries', jsonb_build_array(jsonb_build_object('area', 'knee', 'side', 'left', 'severity', 'moderate')),
  'conditions', jsonb_build_array('hypertension', 'vit_d_low', 'Bad Value!'),
  'labs', jsonb_build_object('vit_d', jsonb_build_object('value', 14, 'on', '2026-12-01')),
  'assessment', jsonb_build_object('level', 'Beginner', 'pushups', 6), 'notes', 'Prefers mornings'))->'conditions')::text,
  '["hypertension", "vit_d_low"]', 'the brief keeps the injuries, conditions (clean ones) and labs');
select test.fails(format($$select public.coach_brief_save(%L, '{"injuries": {"x": 1}}')$$, (select v from t_c where k = 'mid')), 'injuries', 'injuries are a list');
reset role;
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.eq((select injuries->0->>'area' from public.client_briefs where member_id = (select v::uuid from t_c where k = 'mid')), 'knee', 'the client can read their own brief');
select test.fails(format($$select public.coach_brief_save(%L, '{}')$$, (select v from t_c where k = 'mid')), 'can''t change', 'but not change it');
reset role;

-- A workout for her alone, until a date ---------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails(format($$select public.coach_workout_save(%L, %L)$$, (select v from t_c where k = 'mid'), jsonb_build_object('weekdays', '[1]'::jsonb, 'ends', app.today(:studio) - 1,
  'items', '[{"exercise_name": "Glute Bridge"}]'::jsonb)), 'end date', 'the end date can''t be before the start');
insert into t_c select 'wplan', public.coach_workout_save((select v::uuid from t_c where k = 'mid'), jsonb_build_object(
  'name', 'Knee-friendly strength', 'goal', 'Strength', 'level', 'Beginner', 'weekdays', '[1, 3, 5]'::jsonb, 'ends', app.today(:studio) + 27,
  'note', 'Keep the knee pain-free. Tell me if anything hurts.', 'instructions', 'Warm up 8 minutes first.',
  'items', jsonb_build_array(
    jsonb_build_object('day', 1, 'exercise_name', 'Glute Bridge', 'library_key', 'glute-bridge', 'sets', 3, 'reps', 12, 'rpe', 7, 'tempo', '2-1-2-0', 'notes', 'Squeeze at the top'),
    jsonb_build_object('day', 2, 'exercise_name', 'Seated Row', 'sets', 3, 'reps', 10, 'rpe', 15))))::text;
reset role;
select test.eq((select for_member_id = (select v::uuid from t_c where k = 'mid') and not is_public from public.workout_plans where id = (select v::uuid from t_c where k = 'wplan')),
  true, 'a plan for her alone, out of the library');
select test.eq((select string_agg(coalesce(rpe::text, '-') || '|' || coalesce(tempo, '-'), ',' order by seq) from public.workout_plan_items where plan_id = (select v::uuid from t_c where k = 'wplan')),
  '7|2-1-2-0,10|-', 'with effort (RPE, kept to 10 at most) and tempo');
select test.eq((select active and expires_on = app.today(:studio) + 27 and coach_note like 'Keep the knee%' from public.member_workouts
                where plan_id = (select v::uuid from t_c where k = 'wplan')), true, 'she follows it until its end date, with the coach''s note');
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_c where k = 'mid') and title = 'A new workout from your coach')::int, 1, 'she is told');

-- And a diet --------------------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_c select 'dplan', public.coach_diet_save((select v::uuid from t_c where k = 'mid'), jsonb_build_object(
  'name', 'Low-salt fat loss', 'calories', 1700, 'macros', jsonb_build_object('protein', 110, 'carbs', 180, 'fats', 55, 'fibre', 28), 'ends', app.today(:studio) + 3,
  'items', jsonb_build_array(jsonb_build_object('weekday', 0, 'meal', 'Breakfast', 'item_name', 'Moong dal chilla', 'quantity', 2, 'unit', 'piece', 'calories', 260, 'protein', 14))))::text;
reset role;
select test.eq((select calories || '|' || protein_g::int || '|' || fibre_g::int from public.member_goals where member_id = (select v::uuid from t_c where k = 'mid')),
  '1700|110|28', 'her targets follow the diet');

-- What she sees ---------------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.eq((select (x->'workout'->>'name') || '|' || (x->'workout'->>'coach') || '|' || (x->'diet'->>'calories') from (select public.my_coach_plans() as x) y),
  'Knee-friendly strength|Sabir Rasool|1700', 'her plans from her coach, with the coach''s name');
reset role;

-- On the end date they leave her app ----------------------------------------------------------------------------------------------
update public.member_workouts set expires_on = app.today(:studio) - 1 where plan_id = (select v::uuid from t_c where k = 'wplan');
select test.eq(app.expire_coach_plans() >= 1, true, 'the hourly check ends it');
select test.eq((select not active and end_date = app.today(:studio) - 1 from public.member_workouts where plan_id = (select v::uuid from t_c where k = 'wplan')),
  true, 'on its end date');
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_c where k = 'mid') and title = 'Your workout plan has ended')::int, 1, 'she is told it ended');
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_c where k = 'mid') and title = 'Your diet plan ends in 3 days')::int, 1,
  'and that the diet ends in 3 days');
select app.expire_coach_plans();
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_c where k = 'mid') and title = 'Your diet plan ends in 3 days')::int, 1, 'once');
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.eq((public.my_coach_plans()->>'workout') is null, true, 'the workout is gone from her app');
select test.eq((public.my_coach_plans()->'ended'->0->>'kind'), 'workout', 'with a note that it ended');
select test.fails(format($$select public.my_plan_follow('workout', %L)$$, (select v from t_c where k = 'wplan')), 'has ended', 'she can''t switch it back on');
reset role;

-- The coach's list --------------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select (c->'diet'->>'ends')::date = app.today(:studio) + 3 and (c->>'brief')::boolean and (c->>'flags')::int = 3
                from jsonb_array_elements(public.coach_clients()) c where c->>'id' = (select v from t_c where k = 'mid')), true,
  'the coach sees her: the diet''s end date, the brief and its 3 flags');
reset role;
select set_config('request.jwt.claim.sub', '', false);
