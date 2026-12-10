-- Database tests: part 50 (training styles: blocks in plans, the gym's equipment). Runs after 51.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261210000064_training_styles.sql
create temp table t_s (k text primary key, v text);
grant all on t_s to anon, authenticated;
insert into t_s select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_s select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
update public.subscriptions set status = 'live', start_date = app.today(:studio), base_end_date = app.today(:studio) + 27, cancelled_at = null
where member_id = (select v::uuid from t_s where k = 'mid') and deleted_at is null;

-- The coach sends a Hyrox week: each exercise keeps its block ----------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_s select 'wplan', public.coach_workout_save((select v::uuid from t_s where k = 'mid'), jsonb_build_object(
  'name', 'Hyrox for Anitha', 'goal', 'Hyrox', 'level', 'Intermediate', 'weekdays', '[1,3,5]'::jsonb, 'start', app.today(:studio), 'ends', app.today(:studio) + 27,
  'items', jsonb_build_array(
    jsonb_build_object('day', 1, 'exercise_name', 'Leg swings', 'sets', 1, 'time', 45, 'time_unit', 'secs', 'block', 'Warm-up'),
    jsonb_build_object('day', 1, 'exercise_name', 'Run', 'sets', 4, 'time', 5, 'time_unit', 'mins', 'notes', '1 km at race pace', 'block', 'Hyrox intervals · 4 rounds', 'library_key', 'run'),
    jsonb_build_object('day', 1, 'exercise_name', 'SkiErg', 'sets', 4, 'time', 2, 'time_unit', 'mins', 'block', '   ', 'library_key', 'ski-erg'),
    jsonb_build_object('day', 2, 'exercise_name', 'Wall ball', 'sets', 3, 'reps', 25, 'block', repeat('x', 120)))))::uuid;
reset role;
select test.eq((select string_agg(coalesce(block, '-'), ' | ' order by seq) from public.workout_plan_items where plan_id = (select v::uuid from t_s where k = 'wplan')),
  'Warm-up | Hyrox intervals · 4 rounds | - | ' || repeat('x', 80), 'blocks kept (blank is none, long ones cut to 80)');
select test.eq((select goal from public.workout_plans where id = (select v::uuid from t_s where k = 'wplan')), 'Hyrox', 'the style is the plan''s goal');

-- The client's own CrossFit plan keeps blocks too ------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
insert into t_s select 'own', public.my_workout_save(jsonb_build_object('name', 'My CrossFit', 'goal', 'CrossFit', 'level', 'Beginner', 'weekdays', '[2,4]'::jsonb,
  'items', jsonb_build_array(
    jsonb_build_object('day', 1, 'exercise_name', 'Back squat', 'sets', 5, 'reps', 5, 'block', 'Strength · 5 × 5'),
    jsonb_build_object('day', 1, 'exercise_name', 'Thruster', 'sets', 1, 'reps', 9, 'block', 'Metcon · AMRAP 12 min'))))::uuid;
reset role;
select test.eq((select string_agg(block, ' | ' order by seq) from public.workout_plan_items where plan_id = (select v::uuid from t_s where k = 'own')),
  'Strength · 5 × 5 | Metcon · AMRAP 12 min', 'the client''s own plan keeps its blocks');

-- The gym's equipment ----------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(public.gym_kit_save(:studio, array['sled', 'dumbbell', 'Bad Item!', 'skierg', 'sled'])::text, '{dumbbell,skierg,sled}', 'the team saves the gym''s equipment (clean, once each)');
reset role;
select test.eq((select settings->'training'->'kit' from public.studios where id = :studio)::text, '["dumbbell", "skierg", "sled"]', 'kept in the gym''s settings');
select test.eq((select settings ? 'app' from public.studios where id = :studio), true, 'other settings untouched');
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
select test.fails(format($$select public.gym_kit_save(%L, array['sled'])$$, '00000000-0000-4000-8000-000000000001'), 'team', 'a client can''t change it');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(public.gym_kit_save(:studio, null)::text, '{}', 'clearing it');
reset role;
select test.eq((select jsonb_typeof(settings->'training'->'kit') from public.studios where id = :studio), 'null', 'cleared: every item counts again');
select set_config('request.jwt.claim.sub', '', false);
