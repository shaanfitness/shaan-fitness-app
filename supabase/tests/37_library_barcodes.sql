-- Database tests: part 32 (workouts done on your own, plan items keep their library exercise, packaged foods by barcode,
-- the fitness tools on for everyone) and part 33 (more foods). Runs after 36 (own plans).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000046_library_barcodes.sql
\ir ../migrations/20261209000047_more_foods.sql
create temp table t_l (k text primary key, v text);
grant all on t_l to anon, authenticated;
insert into t_l select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_l select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
delete from public.workout_sessions where member_id = (select v::uuid from t_l where k = 'mid');

-- Barcodes -----------------------------------------------------------------------------------------------------------------
select test.eq(app.barcode_ok('012345678905'), true, 'a UPC-A barcode');
select test.eq(app.barcode_ok('96385074'), true, 'an EAN-8 barcode');
select test.eq(app.barcode_ok('4006381333931'), true, 'an EAN-13 barcode');
select test.eq(app.barcode_ok('4006381333932'), false, 'a wrong check digit');
select test.eq(app.barcode_ok('12345'), false, 'too short');

-- Workouts done on your own -----------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_l where k = 'u'), false);
set role authenticated;
select test.fails($$select public.my_session_save('{"title": "Legs", "items": []}')$$, 'Do at least one exercise', 'a workout needs exercises');
insert into t_l select 'ws', public.my_session_save(jsonb_build_object('title', 'Lower body', 'focus', 'lower', 'goal', 'general', 'equipment', '[]'::jsonb, 'minutes', 22,
  'items', jsonb_build_array(
    jsonb_build_object('key', 'bodyweight-squat', 'name', 'Bodyweight squat', 'part', 'Quadriceps', 'sets', 3, 'reps', 12),
    jsonb_build_object('key', 'glute-bridge', 'name', 'Glute bridge', 'part', 'Glutes', 'sets', 2, 'reps', 15),
    jsonb_build_object('key', 'plank', 'name', 'Plank', 'part', 'Abs', 'sets', 2, 'secs', 40))))::text;
select test.eq((select title || '|' || minutes || '|' || jsonb_array_length(items) || '|' || (date = app.today(:studio)) from public.workout_sessions where id = (select v::uuid from t_l where k = 'ws')),
  'Lower body|22|3|true', 'the workout is saved for today');
select test.eq((select (x->>'sets')::int from jsonb_array_elements(public.my_muscle_week()) x where x->>'part' = 'Glutes'), 2, 'its sets count in the week, by muscle');
select test.eq((select count(*) from public.workout_sessions)::int, 1, 'a client sees their own workouts');
-- Plan items keep their library exercise.
select public.my_workout_save(jsonb_build_object('name', 'Home plan', 'goal', 'General Fitness', 'weekdays', '[1,3,5]'::jsonb,
  'items', jsonb_build_array(jsonb_build_object('day', 1, 'exercise_name', 'Push-up', 'body_part', 'Chest', 'sets', 3, 'reps', 12, 'library_key', 'push-up')))) is not null;
reset role;
select test.eq((select i.library_key from public.workout_plan_items i join public.workout_plans p on p.id = i.plan_id
  where p.owner_member_id = (select v::uuid from t_l where k = 'mid') and p.name = 'Home plan'), 'push-up', 'a plan item keeps its library exercise');
-- Another client doesn't see the workout.
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where phone = '9703188974'), false);
set role authenticated;
select test.eq((select count(*) from public.workout_sessions where member_id = (select v::uuid from t_l where k = 'mid'))::int, 0, 'other clients don''t see it');
reset role;

-- Packaged foods -----------------------------------------------------------------------------------------------------------------
delete from public.foods where barcode in ('4006381333931', '012345678905', '96385074');
select set_config('request.jwt.claim.sub', (select v from t_l where k = 'u'), false);
set role authenticated;
select test.fails($$select public.food_add_packaged('{"barcode": "4006381333932", "name": "Oats", "calories": 380}')$$, 'Scan the product''s barcode', 'only with a real barcode');
select test.fails($$select public.food_add_packaged('{"barcode": "4006381333931", "calories": 380}')$$, 'Type the product''s name', 'a name is needed');
select test.fails($$select public.food_add_packaged('{"barcode": "4006381333931", "name": "Bar", "basis": "serving", "calories": 200}')$$, 'serving size', 'per-serving numbers need the serving size');
insert into t_l select 'f1', public.food_add_packaged('{"barcode": "4006381333931", "name": "Protein Bar", "brand": "Test", "unit": "g", "basis": "serving", "serving_qty": 50,
  "serving_label": "1 bar (50 g)", "calories": 200, "protein": 20, "carbs": 18, "fats": 7, "is_veg": true, "source": "member"}')::text;
select test.eq((select name || '|' || quantity::int || unit || '|' || calories::int || '|' || protein::int || '|' || serving_qty::int || '|' || source || '|' || is_verified || '|' || (added_by_member is not null)
  from public.foods where id = (select v::uuid from t_l where k = 'f1')), 'Test Protein Bar|100g|400|40|50|member|false|true', 'kept per 100 g, with one serving and who added it');
select test.eq(public.food_add_packaged('{"barcode": "4006381333931", "name": "Other", "calories": 1}')::text, (select v from t_l where k = 'f1'), 'the same barcode is the same food');
insert into t_l select 'f2', public.food_add_packaged('{"barcode": "012345678905", "name": "Protein Bar", "brand": "Test", "unit": "piece", "calories": 180, "source": "off",
  "image_url": "https://images.openfoodfacts.org/images/products/x.jpg"}')::text;
select test.eq((select name || '|' || quantity::int || unit || '|' || source || '|' || (image_url is not null) from public.foods where id = (select v::uuid from t_l where k = 'f2')),
  'Test Protein Bar · 8905|1piece|off|true', 'a name already used gets the barcode''s end; Open Food Facts pictures are kept');
select test.eq((select count(*) from public.foods where id = (select v::uuid from t_l where k = 'f2') and image_url like 'https://evil%')::int, 0, 'only Open Food Facts pictures');
-- Log it: the numbers follow the amount.
insert into public.food_logs (member_id, date, meal, food_id, name, quantity) values ((select v::uuid from t_l where k = 'mid'), app.today(:studio), 'Breakfast', (select v::uuid from t_l where k = 'f1'), 'x', 50);
select test.eq((select calories::int || '|' || protein::int from public.food_logs where food_id = (select v::uuid from t_l where k = 'f1') order by created_at desc limit 1), '200|20', 'one bar logged: 200 kcal, 20 g protein');
reset role;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq(public.food_add_packaged('{"barcode": "96385074", "name": "Juice", "unit": "ml", "calories": 45}') is not null, true, 'the front desk can add one too');
reset role;

-- The tools for everyone, and more foods ---------------------------------------------------------------------------------------
select test.eq(app.app_flag(:studio, 'can_add_food', false) and app.app_flag(:studio, 'is_woplan_allowed', false) and app.app_flag(:studio, 'allow_workout', false), true, 'fitness tools on for every client');
select test.eq((select count(*) from public.foods where studio_id is null and name in ('Pesarattu', 'Chicken biryani', 'Pootharekulu', 'Ragi mudde (ragi ball)'))::int, 4, 'Andhra and everyday foods on the general list');
select set_config('request.jwt.claim.sub', '', false);
select 'library and barcodes: ok';
