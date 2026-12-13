-- Database tests: part 62, no sun salutations or pranayama in the 66 Days Challenge, and Surya Namaskar switched off.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests re-apply part 61's content, so apply this part again.
\ir ../migrations/20261213000077_habits_and_plan.sql

select test.eq(app.habit_catalog() ? 'sun_salute', false, 'no sun salutations among the habits');
select test.eq(app.habit_catalog()->>'bodyweight15', 'training', 'a bodyweight workout in its place');
select test.eq(app.habit_catalog()->>'breathwork', 'mindset', 'breathing exercises stay');
select test.eq((select count(*) from jsonb_object_keys(app.habit_catalog()))::int, 48, 'still 48 habits');
select test.eq((select position('pranayama' in lower(data::text)) + position('sun salut' in lower(data::text)) from public.challenge_programs where code = 'hybrid66'), 0,
  'the plan has neither');

-- Someone who had picked sun salutations keeps their run, moved to the bodyweight workout.
update public.challenge_runs set picks = '["sun_salute", "protein_goal", "prayer"]'::jsonb,
  habits = jsonb_build_object(current_date::text, '["sun_salute", "prayer"]'::jsonb)
where code = 'habits66' and member_id = (select id from public.members where email = 'fatima@example.com');
insert into public.exercises (studio_id, name, exercise_type, body_part) select null, 'Surya Namaskar', 'Yoga', 'Full Body'
where not exists (select 1 from public.exercises where studio_id is null and lower(name) = 'surya namaskar');
update public.exercises set active = true where lower(name) = 'surya namaskar';
\ir ../migrations/20261213000078_no_sun_salutation.sql
select test.eq((select picks from public.challenge_runs where code = 'habits66' and member_id = (select id from public.members where email = 'fatima@example.com')),
  '["bodyweight15", "protein_goal", "prayer"]'::jsonb, 'the pick moves to the bodyweight workout, in the same place');
select test.eq((select habits->current_date::text from public.challenge_runs where code = 'habits66' and member_id = (select id from public.members where email = 'fatima@example.com')),
  '["bodyweight15", "prayer"]'::jsonb, 'and so do the days she ticked');
select test.eq((select count(*) from public.challenge_runs where picks ? 'sun_salute' or habits::text like '%sun_salute%')::int, 0, 'no one has sun salutations left');
select test.eq((select bool_or(active) from public.exercises where lower(name) = 'surya namaskar'), false, 'Surya Namaskar is switched off in the staff exercise list');
select test.eq((select count(*) from public.exercises where lower(name) = 'surya namaskar')::int >= 1, true, 'not deleted');
\echo 'no sun salutation: ok'
