-- Database tests: doctor, physio and dietitian apps (part 96). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
\set udoc '''10000000-0000-4000-8000-0000000000d1'''
\set uphy '''10000000-0000-4000-8000-0000000000d2'''
\set udie '''10000000-0000-4000-8000-0000000000d3'''
\set ucoach '''10000000-0000-4000-8000-0000000000d4'''
\set uone '''10000000-0000-4000-8000-0000000000d5'''
\set utwo '''10000000-0000-4000-8000-0000000000d6'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20270102000120_care_apps.sql
\ir ../migrations/20270102000120_care_apps.sql
begin;
insert into auth.users (id, email) values (:udoc, 'd1@example.com'), (:uphy, 'd2@example.com'), (:udie, 'd3@example.com'), (:ucoach, 'd4@example.com'), (:uone, 'd5@example.com'), (:utwo, 'd6@example.com') on conflict do nothing;
insert into public.staff (id, studio_id, user_id, role, employee_type, first_name, last_name, phone) values
  ('00000000-0000-4000-8000-00000000ca01', :studio, :udoc, 'doctor', 'Doctor', 'Dee', 'Doctor', '9703190001'),
  ('00000000-0000-4000-8000-00000000ca02', :studio, :uphy, 'doctor', 'Physiotherapist', 'Fee', 'Physio', '9703190002'),
  ('00000000-0000-4000-8000-00000000ca03', :studio, :udie, 'doctor', 'Dietitian', 'Nia', 'Diet', '9703190003'),
  ('00000000-0000-4000-8000-00000000ca04', :studio, :ucoach, 'coach', 'Trainer', 'Cal', 'Coach', '9703190004');
insert into public.members (id, studio_id, user_id, first_name, last_name, phone, trainer_id) values
  ('00000000-0000-4000-8000-00000000cb01', :studio, :uone, 'Onea', 'Client', '9703190011', '00000000-0000-4000-8000-00000000ca04'),
  ('00000000-0000-4000-8000-00000000cb02', :studio, :utwo, 'Twoa', 'Client', '9703190012', null);
\set one '''00000000-0000-4000-8000-00000000cb01'''
\set two '''00000000-0000-4000-8000-00000000cb02'''
insert into public.care_team (studio_id, member_id, staff_id, role) select :studio, :one, s, 'doctor' from unnest(array['00000000-0000-4000-8000-00000000ca01', '00000000-0000-4000-8000-00000000ca02', '00000000-0000-4000-8000-00000000ca03']::uuid[]) s;

-- 1. A client reports pain: their coach and care team hear about it, the front desk doesn't ------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :uone, false);
select public.pain_report('{"area": "knee", "side": "right", "feel": "sharp", "level": 6, "doing": "Squats"}') as pain \gset
reset role;
select test.eq((select string_agg(link, ',' order by link) from public.coach_notices where kind = 'care' and member_id = :one),
  '/care/dietitian/' || :one || ',/care/doctor/' || :one || ',/care/physio/' || :one || ',/coach/clients/' || :one || '?tab=care', 'each opens it in their own app');
set role authenticated;
select set_config('request.jwt.claim.sub', :desk, false);
select test.eq((select count(*) from public.pain_reports), 0::bigint, 'the front desk reads no pain reports');
select test.eq((select count(*) from public.care_limits), 0::bigint, 'or limits');
select set_config('request.jwt.claim.sub', :utwo, false);
select test.eq((select count(*) from public.pain_reports), 0::bigint, 'another client reads nothing');
select test.fails(format($$select public.pain_seen(%L, 'hi')$$, :'pain'), 'Not found', 'or answers');

-- 2. The physio: a limit, home work, a visit. Only for their own clients, and only as a physio ---------------------------
select set_config('request.jwt.claim.sub', :uphy, false);
select test.eq((select jsonb_array_length(public.care_day('physio')->'clients')), 1, 'the physio sees the one client on their list');
select test.eq(public.care_day('physio')#>>'{clients,0,pain,level}', '6', 'with the pain');
select test.fails($$select public.care_day('doctor')$$, 'Open the app for your own profession', 'not the doctor''s app');
select public.care_limit_save(:one, '{"kind": "physio", "avoid": ["jumping", "deep_knee"], "note": "Nothing below a chair"}') as lim \gset
select test.fails($$select public.care_limit_save('00000000-0000-4000-8000-00000000cb01', '{"kind": "doctor", "avoid": ["jumping"]}')$$, 'Open the app for your own profession', 'not as a doctor');
select test.fails($$select public.care_limit_save('00000000-0000-4000-8000-00000000cb02', '{"kind": "physio", "avoid": ["jumping"]}')$$, 'This client isn''t on your care list', 'not for someone else''s client');
select test.fails($$select public.care_limit_save('00000000-0000-4000-8000-00000000cb01', '{"kind": "physio", "avoid": ["moonwalk"]}')$$, '%check%', 'only moves the coach''s maker knows');
select test.fails($$select public.care_limit_save('00000000-0000-4000-8000-00000000cb01', '{"kind": "physio", "avoid": []}')$$, 'Choose at least one thing to avoid', 'something to avoid');
select public.care_task_save(:one, '{"kind": "physio", "title": "Wall sit", "dose": "3 x 30 seconds"}') as task \gset
select public.care_visit_save(:one, '{"kind": "physio", "private_note": "PRIVATE WORDS", "shared_note": "Ice after training", "follow_up": "2027-02-01"}');
select public.pain_seen(:'pain', 'Stop squats until I see you');
select test.fails($$insert into public.member_health (studio_id, member_id, doctor_decision) values ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-00000000cb01', 'approved')$$,
  'Only the member''s doctor%', 'a physio can''t record the doctor''s decision');
select test.fails($$select public.coach_diet_save('00000000-0000-4000-8000-00000000cb01', '{"ends": "2027-03-01", "items": [{"item_name": "Rice"}]}')$$, 'You can''t give this client a diet', 'or send a diet');
select test.fails($$insert into public.care_limits (studio_id, member_id, kind, avoid) values ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-00000000cb01', 'physio', '{jumping}')$$, 'permission denied%', 'only through the functions');

-- 3. What the client sees ---------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :uone, false);
select test.eq(public.my_care()#>>'{limits,0,avoid}' is not null, true, 'their limit');
select test.eq(public.my_care()#>>'{pain,0,answer}', 'Stop squats until I see you', 'the answer to their pain');
select test.eq(public.my_care()#>>'{notes,0,text}', 'Ice after training', 'the note written for them');
select test.eq(position('PRIVATE WORDS' in public.my_care()::text), 0, 'never the private note');
select test.eq((select count(*) from public.care_visits), 0::bigint, 'nor the visit itself');
select test.eq(jsonb_array_length(public.my_care()->'team'), 4, 'the coach and three care staff');
select public.care_task_tick(:'task', true, 2);
select public.care_task_tick(:'task', true, 3);
select test.eq(public.my_care()#>>'{tasks,0,done}', 'true', 'ticked once for the day');
select test.eq(public.my_care()#>>'{tasks,0,week}', '1', 'not twice');

-- 4. The coach: limits and pain, never visit notes ------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :ucoach, false);
select test.eq((select count(*) from public.care_limits), 1::bigint, 'the coach sees the limit');
select test.eq((select count(*) from public.care_visits), 0::bigint, 'not the visit notes');
select test.fails($$select public.care_day('physio')$$, 'This app is for%', 'the care apps are for care staff');
select test.fails(format($$select public.care_limit_lift(%L)$$, :'lim'), 'This client isn''t on your care list', 'a coach can''t lift it');

-- 5. The dietitian sends a diet; the doctor decides; each reads the others' notes ----------------------------------------
select set_config('request.jwt.claim.sub', :udie, false);
select test.fails(format($$select public.care_limit_lift(%L)$$, :'lim'), 'Open the app for your own profession', 'a dietitian can''t lift a physio''s limit');
select public.coach_diet_save(:one, '{"ends": "2027-03-01", "items": [{"item_name": "Rice", "quantity": 1}]}') as diet \gset
select public.coach_plan_extras_save(:'diet', 'diet', '{"meals": []}');
select test.fails($$select public.coach_diet_save('00000000-0000-4000-8000-00000000cb02', '{"ends": "2027-03-01", "items": [{"item_name": "Rice"}]}')$$, 'You can''t give this client a diet', 'only for clients on their list');
select test.eq(public.care_day('dietitian')#>>'{clients,0,diet_ends}', '2027-03-01', 'the diet shows on their morning table');
select set_config('request.jwt.claim.sub', :udoc, false);
insert into public.member_health (studio_id, member_id, doctor_decision, doctor_limits) values (:studio, :one, 'approved_with_limits', 'No heavy lifting');
select test.eq((select private_note from public.care_visits), 'PRIVATE WORDS', 'the care team reads each other''s notes');
select set_config('request.jwt.claim.sub', :owner, false);
select test.eq((select count(*) from public.care_visits where private_note is not null and member_id = :one), 0::bigint, 'the owner doesn''t');
select public.care_limit_lift(:'lim');
select set_config('request.jwt.claim.sub', :uone, false);
select test.eq(jsonb_array_length(public.my_care()->'limits'), 0, 'lifted: gone from their app');
reset role;
set role anon;
select test.fails($$select public.my_care()$$, 'permission denied%', 'nothing without signing in');
reset role;
rollback;
\echo 'care apps: all passed'
