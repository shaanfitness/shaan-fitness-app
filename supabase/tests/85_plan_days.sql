-- Database tests: the coach moves a sent workout's days (part 82). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
begin;
create temp table t_d (k text primary key, v text);
grant all on t_d to anon, authenticated;
insert into t_d select 'm', id::text from public.members where studio_id = :studio and deleted_at is null and kind = 'member' and active order by created_at limit 1;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
-- A three-day plan on Mon, Wed, Fri: Day 1 legs, Day 2 push, Day 3 pull.
insert into t_d select 'plan', public.coach_workout_save((select v::uuid from t_d where k = 'm'), jsonb_build_object('name', 'Test', 'weekdays', jsonb_build_array(1, 3, 5),
  'start', app.today(:studio), 'ends', app.today(:studio) + 27, 'items', jsonb_build_array(
    jsonb_build_object('day', 1, 'exercise_name', 'Leg press', 'sets', 3), jsonb_build_object('day', 2, 'exercise_name', 'Push-up', 'sets', 3),
    jsonb_build_object('day', 3, 'exercise_name', 'Seated row', 'sets', 3))))::text;
-- Legs to Saturday: Day 1 is now push (Wed), Day 2 pull (Fri), Day 3 legs (Sat).
select test.eq(array_to_string(public.coach_workout_days((select v::uuid from t_d where k = 'm'), array[6, 3, 5]), ','), '3,5,6', 'the days in weekday order');
reset role;
select test.eq((select string_agg(day || ' ' || exercise_name, ', ' order by day) from public.workout_plan_items where plan_id = (select v::uuid from t_d where k = 'plan')),
  '1 Push-up, 2 Seated row, 3 Leg press', 'each day keeps its exercises');
select test.eq((select array_to_string(weekdays, ',') from public.member_workouts where member_id = (select v::uuid from t_d where k = 'm') and active), '3,5,6', 'saved');
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_d where k = 'm') and title = 'Your training days changed')::int, 1, 'the client is told');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails($$select public.coach_workout_days((select v::uuid from t_d where k = 'm'), array[3, 3, 5])$$, '%own weekday%', 'two days on one weekday');
select test.fails($$select public.coach_workout_days((select v::uuid from t_d where k = 'm'), array[3, 5])$$, '%each of the 3%', 'a weekday for every day');
-- A plan shared with other clients: new weekdays only in the same order.
reset role;
update public.workout_plans set for_member_id = null where id = (select v::uuid from t_d where k = 'plan');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails($$select public.coach_workout_days((select v::uuid from t_d where k = 'm'), array[7, 1, 2])$$, '%shared%', 'a shared plan keeps its order');
select test.eq(array_to_string(public.coach_workout_days((select v::uuid from t_d where k = 'm'), array[1, 2, 4]), ','), '1,2,4', 'but takes new weekdays in order');
-- Someone who doesn't train the client can't.
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where user_id is not null and not exists (select 1 from public.staff s where s.user_id = members.user_id) limit 1), false);
select test.fails($$select public.coach_workout_days((select v::uuid from t_d where k = 'm'), array[1, 3, 5])$$, '%can''t change%', 'a client can''t move anyone''s days');
reset role;
rollback;
select 'plan days: ok';
