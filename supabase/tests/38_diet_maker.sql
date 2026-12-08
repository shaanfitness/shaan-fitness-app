-- Database tests: part 34 (foods described for the diet maker, and more foods from around the world) and part 35 (a diet
-- made from the client: their details and targets, a menu for each day). Runs after 37.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000048_diet_foods.sql
\ir ../migrations/20261209000049_diet_profiles.sql
create temp table t_d (k text primary key, v text);
grant all on t_d to anon, authenticated;
insert into t_d select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_d select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
delete from public.member_diet_profiles where member_id = (select v::uuid from t_d where k = 'mid');
delete from public.measurements where member_id = (select v::uuid from t_d where k = 'mid') and measured_on = app.today(:studio);

-- Foods ---------------------------------------------------------------------------------------------------------------------------
select test.eq((select count(*) from public.foods where studio_id is null and (category is null or meals is null or cuisine is null))::int, 0, 'every general food has a kind, meals and cuisine');
select test.eq((select count(*) from public.foods where studio_id is null and name in ('Tofu', 'Hummus', 'Quinoa (cooked)', 'Greek yogurt, plain (non-fat)', 'Sardines, canned'))::int, 5, 'foods from around the world');
select test.eq((select 'meat' = any(tags) from public.foods where studio_id is null and name = 'Chicken breast (cooked)'), true, 'chicken is tagged meat');
select test.eq((select 'gluten' = any(tags) from public.foods where studio_id is null and name = 'Chapati (with oil)'), true, 'chapati is tagged gluten');
select test.eq((select category from public.foods where studio_id is null and name = 'Jaggery'), 'ingredient', 'an ingredient is never put in a made diet');

-- Details and targets -----------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.eq(public.my_diet_profile()->'profile', 'null'::jsonb, 'no saved answers yet');
select test.fails($$select public.my_diet_profile_save('{"weight": 12}')$$, 'Weight should be between 25 and 300 kg', 'a weight must be real');
select test.fails($$select public.my_diet_profile_save('{"height": 400}')$$, 'Height should be between 100 and 250 cm', 'a height must be real');
select public.my_diet_profile_save('{"age": 29, "gender": "male", "height": 176, "weight": 82.5, "target_kg": 75, "activity": "moderate", "goal": "lose", "pace": "steady",
  "eats": "egg", "style": "highprotein", "avoid": ["peanut", "nonsense"], "cuisines": ["south", "global"], "meals": 5, "fasting": false, "special": "none",
  "targets": {"calories": 2290, "protein": 165, "carbs": 260, "fats": 64, "fibre": 32, "water_ml": 2750}}');
select test.eq((select x->'profile'->>'eats' || '|' || (x->'profile'->>'meals') || '|' || (x->'profile'->'avoid')::text || '|' || (x->'profile'->>'target_kg') || '|' || (x->>'weight') || '|' || (x->>'height') || '|' || (x->>'gender')
  from public.my_diet_profile() x), 'egg|5|["peanut"]|75.0|82.50|176.00|male', 'the answers come back; a food to leave out that the app doesn''t know is dropped');
select test.eq((select g->>'calories' || '|' || (g->>'protein_g') || '|' || (g->>'carbs_g') || '|' || (g->>'fats_g') || '|' || (g->>'fibre_g') || '|' || (g->>'water_ml')
  from (select public.my_diet_profile()->'goals' g) x), '2290|165|260|64|32|2750', 'the targets are their goals now (Track shows them)');
reset role;
select test.eq((select weight_kg::text || '|' || height_cm::text || '|' || note from public.measurements where member_id = (select v::uuid from t_d where k = 'mid') and measured_on = app.today(:studio)),
  '82.50|176.00|From the diet maker', 'a new weight and height are today''s measurement');
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
-- Saving again with the same weight adds no measurement and changes the answers.
select public.my_diet_profile_save('{"age": 29, "gender": "male", "height": 176, "weight": 82.5, "activity": "active", "goal": "muscle", "eats": "vegan", "style": "keto", "meals": 3, "fasting": true,
  "targets": {"calories": 2900, "protein": 150, "carbs": 30, "fats": 240}}');
select test.eq((select x->'profile'->>'eats' || '|' || (x->'profile'->>'style') || '|' || (x->'profile'->>'fasting') || '|' || (x->'goals'->>'carbs_g') || '|' || (x->'goals'->>'water_ml')
  from public.my_diet_profile() x), 'vegan|keto|true|30|2750', 'answers change; water stays when none is given');
reset role;
select test.eq((select count(*) from public.measurements where member_id = (select v::uuid from t_d where k = 'mid') and measured_on = app.today(:studio))::int, 1, 'still one measurement today');
-- Another client can't see the answers.
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where phone = '9703188974'), false);
set role authenticated;
select test.eq((select count(*) from public.member_diet_profiles where member_id = (select v::uuid from t_d where k = 'mid'))::int, 0, 'other clients don''t see them');
reset role;

-- A menu for each day -----------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
insert into t_d select 'plan', public.my_diet_save(jsonb_build_object('name', 'My week', 'goal', 'Weight Gain', 'calories_target', 2900, 'items', jsonb_build_array(
  jsonb_build_object('weekday', 1, 'meal', 'Lunch', 'item_name', 'Tofu', 'quantity', 200, 'unit', 'g', 'calories', 152, 'protein', 16, 'carbs', 4, 'fats', 9, 'fibre', 1),
  jsonb_build_object('weekday', 2, 'meal', 'Lunch', 'item_name', 'Tempeh', 'quantity', 150, 'unit', 'g', 'calories', 288, 'protein', 30, 'carbs', 14, 'fats', 16, 'fibre', 2),
  jsonb_build_object('weekday', 9, 'meal', 'Dinner', 'item_name', 'Broccoli', 'quantity', 100, 'unit', 'g', 'calories', 34, 'protein', 3, 'carbs', 7, 'fats', 0, 'fibre', 3))))::text;
reset role;
select test.eq((select string_agg(weekday || ':' || item_name, ',' order by seq) from public.diet_plan_items where plan_id = (select v::uuid from t_d where k = 'plan')),
  '1:Tofu,2:Tempeh,0:Broccoli', 'each food keeps its day (a day that isn''t one becomes every day)');
select test.eq((select goal from public.diet_plans where id = (select v::uuid from t_d where k = 'plan')), 'Weight Gain', 'a weight-gain diet');
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.fails(format($$select public.my_diet_save(jsonb_build_object('name', 'Too long', 'items', (select jsonb_agg(jsonb_build_object('meal', 'Lunch', 'item_name', 'Rice', 'calories', 100)) from generate_series(1, 401))))$$),
  'At most 400 foods in a plan', 'at most 400 foods');
reset role;
select set_config('request.jwt.claim.sub', '', false);
\echo 'diet maker: ok'
