-- Database tests: part 44 (the days a client trained, for streaks). Runs after 46.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000058_training_days.sql
create temp table t_t (k text primary key, v text);
grant all on t_t to anon, authenticated;
insert into t_t select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_t select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
delete from public.attendance where member_id = (select v::uuid from t_t where k = 'mid') and date >= app.today(:studio) - 30;
delete from public.workout_sessions where member_id = (select v::uuid from t_t where k = 'mid');
delete from public.set_logs where member_id = (select v::uuid from t_t where k = 'mid') and date >= app.today(:studio) - 30;
delete from public.workout_logs where member_id = (select v::uuid from t_t where k = 'mid') and date >= app.today(:studio) - 30;
-- At the gym 3 and 2 days ago; a Train now workout 2 days ago and yesterday.
insert into public.attendance (studio_id, member_id, date, check_in, source, status)
select :studio, (select v::uuid from t_t where k = 'mid'), app.today(:studio) - g, now() - make_interval(days => g), 'manual', 'present' from unnest(array[3, 2]) g;
insert into public.workout_sessions (studio_id, member_id, date, title, items)
select :studio, (select v::uuid from t_t where k = 'mid'), app.today(:studio) - g, 'Home', '[{"name": "Push-Up", "sets": 3}]' from unnest(array[2, 1]) g;

select set_config('request.jwt.claim.sub', (select v from t_t where k = 'u'), false);
set role authenticated;
select test.eq((public.my_training_days(30)->>'today')::date, app.today(:studio), 'the gym''s today');
select test.eq((select string_agg((app.today(:studio) - (d->>'d')::date) || ':' || (d->>'gym') || '/' || (d->>'workout'), ',' order by d->>'d')
                from jsonb_array_elements(public.my_training_days(30)->'days') d where (d->>'d')::date >= app.today(:studio) - 5),
  '3:true/false,2:true/true,1:false/true', 'each day once, with where they trained');
reset role;
select set_config('request.jwt.claim.sub', (select m.user_id::text from public.members m where m.email = 'member@example.com'), false);
set role authenticated;
select test.eq((select count(*) from jsonb_array_elements(public.my_training_days(30)->'days') d
                where (d->>'d')::date = app.today(:studio) - 1 and d->>'workout' = 'true' and not exists (
                  select 1 from public.workout_sessions s where s.date = app.today(:studio) - 1 and s.member_id = (select id from public.members where email = 'member@example.com')))::int,
  0, 'another member sees only their own days');
reset role;
delete from public.workout_sessions where member_id = (select v::uuid from t_t where k = 'mid');
delete from public.attendance where member_id = (select v::uuid from t_t where k = 'mid') and date >= app.today(:studio) - 30;
select set_config('request.jwt.claim.sub', '', false);
