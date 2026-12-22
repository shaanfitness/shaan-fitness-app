-- Database tests: personal coach programs (part 75). Runs after 76.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000091_personal_programs.sql
\ir ../migrations/20261222000091_personal_programs.sql
create temp table t_q (k text primary key, v text);
grant all on t_q to anon, authenticated;
insert into t_q select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_q select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_q select 'first', m.first_name from public.members m where m.phone = '9703188981';
delete from public.program_runs where member_id = (select v::uuid from t_q where k = 'mid');

select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
-- The title carries the client's name.
insert into t_q select 'run', public.coach_program_send((select v::uuid from t_q where k = 'mid'), '{"code": "ffl8"}')->>'id';
select test.eq((select public.coach_program((select v::uuid from t_q where k = 'mid'))->>'title'), (select v from t_q where k = 'first') || '''s 8-Week Female Fat Loss', 'named for the client');
select test.eq((select jsonb_typeof(public.coach_program((select v::uuid from t_q where k = 'mid'))->'program')), 'null', 'following the guide until changed');
-- The coach changes it for this client only.
select test.fails(format($$select public.coach_program_update(%L, '{"program": {"days": []}}')$$, (select v from t_q where k = 'run')), 'not complete', 'a copy has its seven days');
select test.eq((select public.coach_program_update((select v::uuid from t_q where k = 'run'), jsonb_build_object('title', 'Rohit''s Fat Loss',
  'program', jsonb_build_object('code', 'ffl8', 'days', (select jsonb_agg(jsonb_build_object('n', g, 'items', case when g = 2 then '[{"key": "f2-squat", "sets": 4}]'::jsonb else '[]'::jsonb end)) from generate_series(1, 7) g))))->>'title'),
  'Rohit''s Fat Loss', 'renamed');
select test.eq((select public.coach_program((select v::uuid from t_q where k = 'mid'))->'program'->'days'->1->'items'->0->>'sets'), '4', 'the client''s own copy is kept');
select test.fails(format($$select public.coach_program_update(%L, '{"title": ""}')$$, (select v from t_q where k = 'run')), 'up to 80', 'a name is needed');
reset role;
select set_config('request.jwt.claim.sub', (select v from t_q where k = 'u'), false);
set role authenticated;
select test.eq((select public.my_program()->>'title'), 'Rohit''s Fat Loss', 'the client sees their program''s name');
select test.eq((select public.my_program()->'program'->'days'->1->'items'->0->>'sets'), '4', 'and their own copy');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select jsonb_typeof(public.coach_program_update((select v::uuid from t_q where k = 'run'), '{"program": null}')->'program')), 'null', 'back to the guide');
select public.coach_program_note((select v::uuid from t_q where k = 'run'), '{"kind": "review", "body": "Good", "week": 4}') is not null;
reset role;
select test.eq((select count(*)::int from public.notifications where member_id = (select v::uuid from t_q where k = 'mid') and title like '%reviewed Week 4 of Rohit''s Fat Loss'), 1, 'notices name the program');
select test.eq((select count(*)::int from public.notifications where member_id = (select v::uuid from t_q where k = 'mid') and title like 'Your personal program from%'), 1, 'the client is told it''s theirs');
delete from public.program_runs where member_id = (select v::uuid from t_q where k = 'mid');
select set_config('request.jwt.claim.sub', '', false);
select 'personal programs: ok';
