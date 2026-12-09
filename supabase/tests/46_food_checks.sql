-- Database tests: part 43 (the gym checks the foods clients add). Runs after 45.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000057_food_checks.sql
create temp table t_f (k text primary key, v text);
grant all on t_f to anon, authenticated;
delete from public.foods where barcode in ('8901234567890', '8901234567883');

-- A client adds a packaged food by barcode: the desk is told -------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select m.user_id::text from public.members m where m.phone = '9703188981'), false);
set role authenticated;
insert into t_f select 'f1', public.food_add_packaged('{"barcode": "8901234567890", "name": "Check Bar", "brand": "Test", "calories": 400, "protein": 20}')::text;
reset role;
select test.eq((select count(*) from public.staff_alerts where kind = 'food' and ref_id = (select v::uuid from t_f where k = 'f1') and done_at is null)::int, 1,
  'a new client food goes to the desk''s notifications');
select test.eq((select title || '|' || link from public.staff_alerts where kind = 'food' and ref_id = (select v::uuid from t_f where k = 'f1')),
  'Food to check: Test Check Bar|/diets/foods?tab=check', 'naming the food, linking to the check list');
select test.eq((select body like '% added it by barcode (8901234567890)%' from public.staff_alerts where kind = 'food' and ref_id = (select v::uuid from t_f where k = 'f1')),
  true, 'with who added it and the barcode');

-- Verifying it closes the notification ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
update public.foods set is_verified = true where id = (select v::uuid from t_f where k = 'f1');
reset role;
select test.eq((select done_at is not null and done_by is not null from public.staff_alerts where kind = 'food' and ref_id = (select v::uuid from t_f where k = 'f1')),
  true, 'verifying the food closes it, by the desk');

-- Removing one closes it too; foods the gym adds itself aren't notified ---------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select m.user_id::text from public.members m where m.phone = '9703188981'), false);
set role authenticated;
insert into t_f select 'f2', public.food_add_packaged('{"barcode": "8901234567883", "name": "Check Drink", "unit": "ml", "calories": 45}')::text;
reset role;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
delete from public.foods where id = (select v::uuid from t_f where k = 'f2');
reset role;
select test.eq((select done_at is not null from public.staff_alerts where kind = 'food' and ref_id = (select v::uuid from t_f where k = 'f2')), true, 'removing it closes it');
insert into public.foods (studio_id, name, quantity, unit, calories) values (:studio, 'Gym Check Food', 100, 'g', 100);
select test.eq((select count(*) from public.staff_alerts where kind = 'food' and title = 'Food to check: Gym Check Food')::int, 0, 'the gym''s own foods aren''t notified');
delete from public.foods where name = 'Gym Check Food';
select set_config('request.jwt.claim.sub', '', false);
