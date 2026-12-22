-- Database tests: the coach's own programs (part 79). Runs after 80. Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000095_program_library.sql
\ir ../migrations/20261222000095_program_library.sql
begin;
create temp table t_l (k text primary key, v text);
grant all on t_l to anon, authenticated;
insert into t_l select 'man', id::text from public.members where studio_id = :studio and gender = 'male' and deleted_at is null and kind = 'member' and active order by (phone = '9703188981') desc, created_at limit 1;
insert into t_l select 'woman', id::text from public.members where studio_id = :studio and gender = 'female' and deleted_at is null and kind = 'member' and active order by created_at limit 1;
select test.eq((select count(*) from t_l where v is not null)::int, 2, 'a man and a woman to test with');
insert into t_l select 'ffl', id::text from public.program_library where studio_id = :studio and base = 'ffl8';
insert into t_l select 'aes', id::text from public.program_library where studio_id = :studio and base = 'aes6';
select test.eq((select count(*) from public.program_library where studio_id = :studio)::int, 2, 'the two programs, once (the migration ran twice)');
select test.eq((select audience || '|' || name from public.program_library where id = (select v::uuid from t_l where k = 'ffl')), 'women|8-Week Female Fat Loss', 'the fat-loss program is for women');
select test.eq((select audience from public.program_library where id = (select v::uuid from t_l where k = 'aes')), 'men', 'Phase 1 is for men');
select test.eq((select s.full_name from public.program_library l join public.staff s on s.id = l.created_by where l.id = (select v::uuid from t_l where k = 'ffl')), 'Sabir Rasool', 'made by Coach Sabir');
select test.eq(app.program_suits('women', 'male') || '|' || app.program_suits('women', 'female') || '|' || app.program_suits('men', 'female') || '|' || app.program_suits('women', null) || '|' || app.program_suits('all', 'male'),
  'false|true|false|true|true', 'who each program suits');
delete from public.program_runs where member_id in ((select v::uuid from t_l where k = 'man'), (select v::uuid from t_l where k = 'woman'));

select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select count(*) from jsonb_array_elements(public.coach_library(:studio)))::int, 2, 'the coach sees their programs');
-- The women's program to a man: refused. To a woman: named for her, from the coach's program.
select test.fails($$select public.coach_program_send((select v::uuid from t_l where k = 'man'), jsonb_build_object('library', (select v from t_l where k = 'ffl')))$$,
  'is for women', 'a women''s program can''t go to a man');
insert into t_l select 'run', (public.coach_program_send((select v::uuid from t_l where k = 'woman'), jsonb_build_object('library', (select v from t_l where k = 'ffl')))->>'id');
select test.eq((select x->'assigned'->0->>'member_id' from jsonb_array_elements(public.coach_library(:studio)) x where x->>'id' = (select v from t_l where k = 'ffl')),
  (select v from t_l where k = 'woman'), 'the program lists who has it');
-- A new program of the coach's own, for men, then changed; it goes to Rohit with its exercises.
insert into t_l select 'new', public.coach_library_save(:studio, jsonb_build_object('base', 'ffl8', 'name', '8-Week Fat Loss for Men', 'audience', 'men',
  'program', jsonb_build_object('days', (select jsonb_agg(jsonb_build_object('n', n, 'items', '[]'::jsonb)) from generate_series(1, 7) n))))->>'id';
select test.fails($$select public.coach_library_save('00000000-0000-4000-8000-000000000001', jsonb_build_object('base', 'ffl8', 'name', ''))$$, 'Give the program a name', 'a name');
select public.coach_library_save(:studio, jsonb_build_object('id', (select v from t_l where k = 'new'), 'name', 'Men''s 8-Week Fat Loss', 'audience', 'men')) is not null;
insert into t_l select 'run2', (public.coach_program_send((select v::uuid from t_l where k = 'man'), jsonb_build_object('library', (select v from t_l where k = 'new')))->>'id');
reset role;
select test.eq((select title || '|' || code || '|' || (library_id::text = (select v from t_l where k = 'new')) || '|' || jsonb_array_length(program->'days')
  from public.program_runs where id = (select v::uuid from t_l where k = 'run2')), (select first_name from public.members where id = (select v::uuid from t_l where k = 'man')) || '''s Men''s 8-Week Fat Loss|ffl8|true|7', 'his program: named for him, from the coach''s program');
-- Put away: no longer listed; Rohit keeps his.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.coach_library_archive((select v::uuid from t_l where k = 'new'));
select test.eq((select count(*) from jsonb_array_elements(public.coach_library(:studio)))::int, 2, 'put away');
reset role;
select test.eq((select status from public.program_runs where id = (select v::uuid from t_l where k = 'run2')), 'active', 'and the client keeps it');
-- A client can't see the coach's programs.
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where user_id is not null and not exists (select 1 from public.staff s where s.user_id = members.user_id) limit 1), false);
set role authenticated;
select test.fails($$select public.coach_library('00000000-0000-4000-8000-000000000001')$$, 'Only coaches', 'clients can''t see them');
reset role;
rollback;
select set_config('request.jwt.claim.sub', '', false);
select 'program library: ok';
