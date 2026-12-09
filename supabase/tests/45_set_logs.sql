-- Database tests: part 42 (the workout logger: sets, last time, personal bests, history). Runs after 44.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000056_set_logs.sql
create temp table t_l (k text primary key, v text);
grant all on t_l to anon, authenticated;

-- Anitha follows a plan with a bench press ----------------------------------------------------------------------------------
insert into t_l select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_l select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into public.workout_plans (id, studio_id, name, goal, days_per_week) values ('00000000-0000-4000-8000-00000000c501', :studio, 'Logger Plan', 'Muscle Gain', 7);
insert into public.workout_plan_items (id, studio_id, plan_id, day, seq, exercise_name, body_part, sets, reps, weight_kg)
values ('00000000-0000-4000-8000-00000000c511', :studio, '00000000-0000-4000-8000-00000000c501', 1, 1, 'Barbell Bench Press', 'Chest', 3, 10, 40);
delete from public.member_workouts where member_id = (select v::uuid from t_l where k = 'mid');
insert into public.member_workouts (studio_id, member_id, plan_id, weekdays)
values (:studio, (select v::uuid from t_l where k = 'mid'), '00000000-0000-4000-8000-00000000c501', '{1,2,3,4,5,6,7}');
delete from public.set_logs where member_id = (select v::uuid from t_l where k = 'mid');
-- Last week: 3 × 10 at 40 kg.
insert into public.set_logs (studio_id, member_id, date, ex_key, ex_name, part, set_no, kg, reps)
select :studio, (select v::uuid from t_l where k = 'mid'), app.today(:studio) - 7, 'barbell bench press', 'Barbell Bench Press', 'Chest', g, 40, 10 from generate_series(1, 3) g;

select set_config('request.jwt.claim.sub', (select v from t_l where k = 'u'), false);
set role authenticated;
select test.eq((public.my_exercise_stats(array['Barbell Bench Press', 'Plank'])->'barbell bench press'->'last'->'sets'->0->>'kg')::numeric, 40::numeric,
  'last time: 40 kg');
select test.eq((public.my_exercise_stats(array['Barbell  bench press'])->'barbell bench press'->'best'->>'e1rm')::numeric, 53.3::numeric,
  'best estimated 1-rep max from 40 kg × 10 (names match whatever the case and spaces)');
select test.eq(public.my_exercise_stats(array['Plank']) ? 'plank', false, 'an exercise never logged has no stats');

-- Today: 45 kg × 8, 45 × 8, 42.5 × 8 ---------------------------------------------------------------------------------------------
insert into t_l select 'r1', public.my_sets_save(jsonb_build_object('name', 'Barbell Bench Press', 'part', 'Chest', 'item_id', '00000000-0000-4000-8000-00000000c511',
  'sets', jsonb_build_array(jsonb_build_object('kg', 45, 'reps', 8), jsonb_build_object('kg', 45, 'reps', 8), jsonb_build_object('kg', '', 'reps', ''),
                            jsonb_build_object('kg', 42.5, 'reps', 8))))::text;
select test.eq(((select v::jsonb from t_l where k = 'r1')->>'saved')::int, 3, 'three sets saved (the empty one dropped)');
select test.eq(((select v::jsonb from t_l where k = 'r1')->'new'->>'kg')::numeric, 45::numeric, 'a new heaviest set: 45 kg');
select test.eq(((select v::jsonb from t_l where k = 'r1')->'new'->>'e1rm')::numeric, 57::numeric, 'and a new best 1-rep max: 57 kg');
select test.eq(((select v::jsonb from t_l where k = 'r1')->'stats'->'today'->2->>'kg')::numeric, 42.5::numeric, 'today''s sets come back in order');
reset role;
select test.eq((select sets_done || '|' || reps_done || '|' || weight_kg from public.workout_logs
                where member_id = (select v::uuid from t_l where k = 'mid') and item_id = '00000000-0000-4000-8000-00000000c511' and date = app.today(:studio)),
  '3|8|45.00', 'the plan''s exercise is ticked off with what was done');
select test.eq((select string_agg(set_no::text, ',' order by set_no) from public.set_logs where member_id = (select v::uuid from t_l where k = 'mid') and date = app.today(:studio)),
  '1,2,3', 'numbered 1 to 3');

-- Saving again replaces today's sets; no new best against itself ------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_l where k = 'u'), false);
set role authenticated;
insert into t_l select 'r2', public.my_sets_save(jsonb_build_object('name', 'Barbell Bench Press', 'item_id', '00000000-0000-4000-8000-00000000c511',
  'sets', jsonb_build_array(jsonb_build_object('kg', 45, 'reps', 8), jsonb_build_object('kg', 45, 'reps', 7))))::text;
select test.eq(((select v::jsonb from t_l where k = 'r2')->'new')::text, '{}', 'saving the same 45 kg again doesn''t celebrate twice');
select test.eq(jsonb_array_length(public.my_exercise_stats(array['Barbell Bench Press'])->'barbell bench press'->'today'), 2, 'today now has 2 sets');
select test.eq(((select v::jsonb from t_l where k = 'r2')->'stats'->'last'->>'date')::date, app.today(:studio) - 7, 'last time is still last week');

-- Train now: a workout with logged sets, and its bests --------------------------------------------------------------------------
insert into t_l select 'sess', public.my_session_save(jsonb_build_object('title', 'Upper body', 'focus', 'upper', 'minutes', 30, 'items', jsonb_build_array(
  jsonb_build_object('key', 'arm-circles', 'name', 'Arm Circles', 'part', 'Shoulder', 'sets', 1, 'secs', 30, 'warm', true, 'log', jsonb_build_array(jsonb_build_object('secs', 30))),
  jsonb_build_object('key', 'bench', 'name', 'Barbell Bench Press', 'part', 'Chest', 'sets', 2, 'reps', 6,
                     'log', jsonb_build_array(jsonb_build_object('kg', 50, 'reps', 6), jsonb_build_object('kg', 50, 'reps', 5))),
  jsonb_build_object('key', 'push-up', 'name', 'Push-Up', 'part', 'Chest', 'sets', 2, 'reps', 12,
                     'log', jsonb_build_array(jsonb_build_object('reps', 15), jsonb_build_object('reps', 12))))))::text;
select test.eq((select count(*) from public.set_logs where session_id = (select v::uuid from t_l where k = 'sess'))::int, 4, 'Train now keeps 4 sets (not the warm-up)');
select test.eq((select (items->1->>'kg')::numeric from public.workout_sessions where id = (select v::uuid from t_l where k = 'sess')), 50::numeric,
  'the workout keeps the heaviest weight per exercise');
select test.eq((select string_agg((b->>'name') || ':' || coalesce(((b->>'kg')::numeric)::int::text, '-'), ',') from jsonb_array_elements(public.my_session_bests((select v::uuid from t_l where k = 'sess'))) b),
  'Barbell Bench Press:50', 'a new best: 50 kg on the bench (push-ups were a first time, so no best yet)');
select test.eq(jsonb_array_length(public.my_exercise_history('Barbell Bench Press')), 2, 'history: two days');
select test.eq((public.my_exercise_history('Barbell Bench Press')->0->>'top_kg')::numeric, 50::numeric, 'today''s heaviest set: 50 kg');
select test.eq((public.my_exercise_history('Barbell Bench Press')->1->>'volume')::numeric, 1200::numeric, 'last week''s volume: 1,200 kg');
select test.eq((public.my_bests()->0->>'name'), 'Barbell Bench Press', 'personal bests list the bench press first');
select test.eq((select (w->>'volume')::numeric from jsonb_array_elements(public.workout_analysis(null, 2)->'weeks') w order by w->>'week' desc limit 1)
             >= (45 * 8 + 45 * 7 + 50 * 6 + 50 * 5)::numeric, true, 'this week''s volume counts the logged sets');
reset role;

-- Someone else's sets stay private ------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select m.user_id::text from public.members m where m.email = 'member@example.com'), false);
set role authenticated;
select test.eq((select count(*) from public.set_logs where member_id = (select v::uuid from t_l where k = 'mid'))::int, 0, 'another member can''t see her sets');
select test.eq(jsonb_array_length(public.my_session_bests((select v::uuid from t_l where k = 'sess'))), 0, 'or her workout''s bests');
reset role;
delete from public.member_workouts where plan_id = '00000000-0000-4000-8000-00000000c501';
delete from public.workout_plans where id = '00000000-0000-4000-8000-00000000c501';
select set_config('request.jwt.claim.sub', '', false);
