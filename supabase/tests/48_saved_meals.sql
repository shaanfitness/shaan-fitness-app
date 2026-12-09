-- Database tests: part 45 (saved meals). Runs after 47.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000059_saved_meals.sql
create temp table t_m (k text primary key, v text);
grant all on t_m to anon, authenticated;
insert into t_m select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_m select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_m select 'food', id::text from public.foods where studio_id is null and quantity > 0 order by name limit 1;
delete from public.food_logs where member_id = (select v::uuid from t_m where k = 'mid') and date >= app.today(:studio) - 2;
delete from public.saved_meals where member_id = (select v::uuid from t_m where k = 'mid');
update public.studios set settings = jsonb_set(settings, '{app}', coalesce(settings->'app', '{}') || '{"can_add_food": true}') where id = :studio;

-- Yesterday's breakfast: a food from the list (double the amount) and a typed one ---------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_m where k = 'u'), false);
set role authenticated;
insert into public.food_logs (member_id, date, meal, food_id, name, quantity)
select (select v::uuid from t_m where k = 'mid'), app.today(:studio) - 1, 'Breakfast', f.id, f.name, f.quantity * 2 from public.foods f where f.id = (select v::uuid from t_m where k = 'food');
insert into public.food_logs (member_id, date, meal, name, calories, protein) values ((select v::uuid from t_m where k = 'mid'), app.today(:studio) - 1, 'Breakfast', 'Filter coffee', 90, 3);
select test.fails(format($$select public.my_meal_save('Lunch', %L, 'Lunch')$$, app.today(:studio) - 1), 'Nothing is logged', 'an empty meal can''t be saved');
select test.fails(format($$select public.my_meal_save(' ', %L, 'Breakfast')$$, app.today(:studio) - 1), 'name', 'a name is needed');
insert into t_m select 'meal', public.my_meal_save('My usual breakfast', app.today(:studio) - 1, 'Breakfast')::text;
select test.eq((select jsonb_array_length(items) from public.saved_meals where id = (select v::uuid from t_m where k = 'meal')), 2, 'saved with both foods');

-- Today, one tap: the same breakfast as an evening snack --------------------------------------------------------------------
select test.eq(public.my_meal_log((select v::uuid from t_m where k = 'meal'), app.today(:studio), 'Evening Snack'), 2, 'two foods added');
select test.eq((select string_agg(round(calories)::text, ',' order by name) from public.food_logs
                where member_id = (select v::uuid from t_m where k = 'mid') and date = app.today(:studio)),
  (select string_agg(round(calories)::text, ',' order by name) from public.food_logs
   where member_id = (select v::uuid from t_m where k = 'mid') and date = app.today(:studio) - 1)
  , 'with the same calories');
reset role;
select test.eq((select count(*) from public.food_logs where member_id = (select v::uuid from t_m where k = 'mid') and date = app.today(:studio) and meal = 'Evening Snack')::int, 2,
  'both in the evening snack');

-- Private, and deleted by its owner only ---------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select m.user_id::text from public.members m where m.email = 'member@example.com'), false);
set role authenticated;
select test.eq((select count(*) from public.saved_meals where id = (select v::uuid from t_m where k = 'meal'))::int, 0, 'another member can''t see it');
select test.fails(format($$select public.my_meal_log(%L, %L, 'Lunch')$$, (select v from t_m where k = 'meal'), app.today(:studio)), 'meal', 'or add it');
select public.my_meal_delete((select v::uuid from t_m where k = 'meal'));
reset role;
select test.eq((select count(*) from public.saved_meals where id = (select v::uuid from t_m where k = 'meal'))::int, 1, 'or delete it');
select set_config('request.jwt.claim.sub', (select v from t_m where k = 'u'), false);
set role authenticated;
select public.my_meal_delete((select v::uuid from t_m where k = 'meal'));
reset role;
select test.eq((select count(*) from public.saved_meals where id = (select v::uuid from t_m where k = 'meal'))::int, 0, 'she deletes it');
delete from public.food_logs where member_id = (select v::uuid from t_m where k = 'mid') and date >= app.today(:studio) - 2;
select set_config('request.jwt.claim.sub', '', false);
