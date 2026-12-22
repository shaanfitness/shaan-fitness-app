-- Database tests: coach programs (part 74). Runs after 75.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000090_coach_programs.sql
\ir ../migrations/20261222000090_coach_programs.sql
create temp table t_p (k text primary key, v text);
grant all on t_p to anon, authenticated;
insert into t_p select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_p select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
delete from public.program_runs where member_id = (select v::uuid from t_p where k = 'mid');

-- The coach sends the fat-loss program ----------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails(format($$select public.coach_program_send(%L, '{"code": "xyz"}')$$, (select v from t_p where k = 'mid')), 'Choose a program', 'an unknown program is refused');
insert into t_p select 'run', public.coach_program_send((select v::uuid from t_p where k = 'mid'), jsonb_build_object('code', 'ffl8', 'start', app.today(:studio) - 3,
  'flags', jsonb_build_object('beginner', true, 'bogus', true), 'choices', jsonb_build_object('f2-squat', 'hack-squat'), 'note', 'Let''s go!', 'coach_notes', 'Coach only: left knee'))->>'id';
select test.eq((select (public.coach_program((select v::uuid from t_p where k = 'mid'))->'flags')::text), '{"beginner": true}', 'only known settings are kept');
select test.eq((select public.coach_program((select v::uuid from t_p where k = 'mid'))->>'coach_notes'), 'Coach only: left knee', 'the coach sees their notes');
reset role;
select test.eq((select count(*)::int from public.notifications where member_id = (select v::uuid from t_p where k = 'mid') and title like 'A coach program from%'), 1, 'the client is told');

-- The client ------------------------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_p where k = 'u'), false);
set role authenticated;
select test.eq((select public.my_program()->>'code'), 'ffl8', 'the client sees the program');
select test.eq((select (public.my_program() ? 'coach_notes')::text), 'false', 'but not the coach''s own notes');
select test.eq((select public.my_program()->'choices'->>'f2-squat'), 'hack-squat', 'and the coach''s variation');
select test.fails($$select 1 from public.program_runs$$, 'permission denied', 'the tables are closed');
select test.fails(format($$select public.my_program_session(%L, '{"week": 9, "day": 1}')$$, (select v from t_p where k = 'run')), 'week of the program', 'week 9 isn''t in an 8-week program');
select test.fails(format($$select public.my_program_session(%L, %L)$$, (select v from t_p where k = 'run'), jsonb_build_object('week', 1, 'day', 1, 'date', app.today(:studio) - 10)), 'start until today', 'not before the start');
select test.eq((select jsonb_array_length(public.my_program_session((select v::uuid from t_p where k = 'run'), jsonb_build_object('week', 1, 'day', 2, 'minutes', 52,
  'check', jsonb_build_object('sleep', 3, 'sore', 1, 'energy', 2),
  'items', jsonb_build_object('f2-squat', jsonb_build_object('sets', jsonb_build_array(jsonb_build_object('kg', 40, 'reps', 8, 'rir', 3), jsonb_build_object('kg', 40, 'reps', 8, 'rir', 3)), 'v', 'hack-squat')),
  'logs', jsonb_build_array(jsonb_build_object('name', 'Hack squat', 'part', 'Quadriceps', 'sets', jsonb_build_array(jsonb_build_object('kg', 40, 'reps', 8), jsonb_build_object('kg', 40, 'reps', 8))))))->'sessions')), 1,
  'a session is saved');
select test.eq((select count(*)::int from public.set_logs where member_id = (select v::uuid from t_p where k = 'mid') and program_session_id is not null), 2, 'its sets are in the workout log');
select public.my_program_session((select v::uuid from t_p where k = 'run'), jsonb_build_object('week', 1, 'day', 2, 'minutes', 55, 'check', '{}'::jsonb,
  'items', jsonb_build_object('f2-squat', jsonb_build_object('sets', jsonb_build_array(jsonb_build_object('kg', 40, 'reps', 9, 'rir', 3)))),
  'logs', jsonb_build_array(jsonb_build_object('name', 'Hack squat', 'sets', jsonb_build_array(jsonb_build_object('kg', 40, 'reps', 9)))))) is not null;
select test.eq((select count(*)::int from public.set_logs where member_id = (select v::uuid from t_p where k = 'mid') and program_session_id is not null), 1, 'logging it again replaces its sets');
select test.eq((select public.my_program()->'sessions'->0->>'minutes'), '55', 'and the session');
-- Safety reaches the team.
select public.my_program_session((select v::uuid from t_p where k = 'run'), jsonb_build_object('week', 1, 'day', 3, 'status', 'stopped', 'check', jsonb_build_object('symptoms', true, 'spo2', 92),
  'items', jsonb_build_object('f3-catcow', jsonb_build_object('sets', '[]'::jsonb, 'pain', true)), 'pain', jsonb_build_array(jsonb_build_object('key', 'f3-catcow', 'label', 'Cat-cow')), 'deload', true, 'deload_why', 'poor recovery')) is not null;
reset role;
select test.eq((select string_agg(title, ' | ' order by title) from public.staff_alerts where kind = 'program' and member_id = (select v::uuid from t_p where k = 'mid')),
  (select string_agg(x, ' | ' order by x) from unnest(array[(select full_name from public.members where phone = '9703188981') || ': oxygen 92%',
    (select full_name from public.members where phone = '9703188981') || ': pain in an exercise', (select full_name from public.members where phone = '9703188981') || ': recovery mode started',
    (select full_name from public.members where phone = '9703188981') || ': stopped a session', (select full_name from public.members where phone = '9703188981') || ': symptoms before a session']) x),
  'symptoms, a stop, low oxygen, pain and recovery mode tell the team');
select test.eq((select body like '%Cat-cow%' from public.staff_alerts where kind = 'program' and title like '%pain%' and member_id = (select v::uuid from t_p where k = 'mid'))::text, 'true', 'by exercise name');
-- The client's own choices; the coach's are refused.
select set_config('request.jwt.claim.sub', (select v from t_p where k = 'u'), false);
set role authenticated;
select test.eq((select public.my_program_decide((select v::uuid from t_p where k = 'run'), '{"kind": "extra", "value": "a3-lateral"}')->'decisions'->0->>'by'), 'client', 'the client picks the extra set');
select test.fails(format($$select public.my_program_decide(%L, '{"kind": "deload"}')$$, (select v from t_p where k = 'run')), 'Your coach', 'recovery mode is the coach''s call');
select public.my_program_seen((select v::uuid from t_p where k = 'run'), array['start:x', 'week:2', 'start:x']);
select test.eq((select jsonb_array_length(public.my_program()->'seen')), 2, 'seen moments, once each');
reset role;

-- The coach decides, writes and reviews -------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select public.coach_program_decide((select v::uuid from t_p where k = 'run'), '{"kind": "load", "key": "f2-squat", "value": 37.5}')->'decisions'->1->>'value'), '37.5', 'the coach sets a load');
select test.fails(format($$select public.coach_program_decide(%L, '{"kind": "load", "key": "f2-squat", "value": 900}')$$, (select v from t_p where k = 'run')), 'between 0 and 500', 'a sensible load');
select test.fails(format($$select public.coach_program_decide(%L, '{"kind": "dance"}')$$, (select v from t_p where k = 'run')), 'Unknown decision', 'known decisions only');
select test.eq((select jsonb_array_length(public.coach_program_note((select v::uuid from t_p where k = 'run'), '{"kind": "note", "body": "Brilliant first week!"}')->'notes')), 1, 'a note');
select test.fails(format($$select public.coach_program_note(%L, '{"kind": "review", "body": "Good"}')$$, (select v from t_p where k = 'run')), 'week reviewed', 'a review names its week');
select test.eq((select public.coach_program_note((select v::uuid from t_p where k = 'run'), '{"kind": "review", "body": "On track", "week": 4, "decision": "progress"}')->'notes'->1->>'decision'), 'progress', 'a review with its decision');
select test.eq((select count(*)::int from jsonb_array_elements(public.coach_programs()) x where x->>'id' = (select v from t_p where k = 'run')), 1, 'the coach''s programs list');
select test.eq((select public.coach_program_update((select v::uuid from t_p where k = 'run'), '{"flags": {"hiitReady": true}}')->'flags'->>'hiitReady'), 'true', 'settings change');
select test.fails(format($$select public.coach_program_update(%L, %L)$$, (select v from t_p where k = 'run'), jsonb_build_object('start', app.today(:studio) + 1)), 'logged before', 'the start can''t move past logged sessions');
-- A new program ends the old one; Phase 1 starts on a Monday.
insert into t_p select 'run2', public.coach_program_send((select v::uuid from t_p where k = 'mid'), jsonb_build_object('code', 'aes6', 'start', '2026-12-24'))->>'id';
select test.eq((select extract(isodow from (public.coach_program((select v::uuid from t_p where k = 'mid'))->>'start')::date)::int), 1, 'Phase 1 starts on a Monday');
reset role;
select test.eq((select count(*)::int from public.program_runs where member_id = (select v::uuid from t_p where k = 'mid') and status <> 'ended'), 1, 'one running program a client');
select test.eq((select status from public.program_runs where id = (select v::uuid from t_p where k = 'run')), 'ended', 'the old one ended');
select test.eq((select count(*)::int from public.notifications where member_id = (select v::uuid from t_p where k = 'mid') and (title like 'A note from%' or title like '%reviewed your Week 4')), 2, 'notes and reviews reach the client');
set role anon;
select test.fails($$select public.my_program()$$, 'permission denied', 'visitors can''t');
reset role;
delete from public.program_runs where member_id = (select v::uuid from t_p where k = 'mid');
delete from public.staff_alerts where kind = 'program';
select set_config('request.jwt.claim.sub', '', false);
select 'coach programs: ok';
