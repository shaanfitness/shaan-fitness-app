-- Database tests: the Justdial key out of the settings, and medical details for those who care for the client (part 87).
-- Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000002'''
\set muser '''10000000-0000-4000-8000-000000000005'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
begin;
-- A studio as the live one is before part 87: the Justdial key in its settings.
update public.studios set settings = jsonb_set(settings, '{justdial}', '{"key": "aaaabbbbccccddddeeeeffff0000111122223333", "active": true, "since": "2026-12-09T10:00:00Z"}') where id = :studio;
\ir ../migrations/20261225000106_privacy_and_keys.sql
\ir ../migrations/20261225000106_privacy_and_keys.sql

-- 1. The key moved, the same link still works, and nobody can read it from the settings any more.
select test.eq((select settings->'justdial' ? 'key' from public.studios where id = :studio), false, 'the key is no longer in the settings');
select test.eq((select value from public.studio_secrets where studio_id = :studio and key = 'justdial_key'), 'aaaabbbbccccddddeeeeffff0000111122223333', 'the same key is kept, so the link Justdial has keeps working');
set role anon;
select test.eq(public.justdial_lead('aaaabbbbccccddddeeeeffff0000111122223333', '{"leadid": "T-1", "name": "Test Lead", "mobile": "919812300001", "test": "1"}') <> 'INVALID KEY', true, 'a lead with the key is accepted');
select test.eq(public.justdial_lead('zzzzbbbbccccddddeeeeffff0000111122223333', '{"leadid": "T-2"}'), 'INVALID KEY', 'a wrong key is refused');
reset role;
select set_config('request.jwt.claim.sub', :muser, false) is not null;
set role authenticated;
select test.eq((select count(*) from public.studios where settings::text like '%aaaabbbbcccc%')::int, 0, 'a client reading the gym''s settings sees no key');
select test.fails('select count(*) from public.studio_secrets', '%permission denied%', 'clients can''t read the secrets table');
reset role;
select set_config('request.jwt.claim.sub', :desk, false) is not null;
set role authenticated;
select test.fails(format('select public.justdial_admin(%L)', :studio), '%Only the owner%', 'the desk can''t see the link');
reset role;
select set_config('request.jwt.claim.sub', :owner, false) is not null;
set role authenticated;
select test.eq(public.justdial_admin(:studio)->>'key', 'aaaabbbbccccddddeeeeffff0000111122223333', 'the owner''s card shows the link');
select (public.justdial_save(:studio, true, true)->>'key') as newkey \gset
reset role;
select test.eq(:'newkey' <> 'aaaabbbbccccddddeeeeffff0000111122223333' and length(:'newkey') = 64, true, 'a new link makes a new 64-character key');
select test.eq((select settings->'justdial' ? 'key' from public.studios where id = :studio), false, 'the new key isn''t written to the settings either');
set role anon;
select test.eq(public.justdial_lead('aaaabbbbccccddddeeeeffff0000111122223333', '{"leadid": "T-3"}'), 'INVALID KEY', 'the old link stops working');
select test.eq(public.justdial_lead(:'newkey', '{"leadid": "T-4", "name": "Test Two", "mobile": "919812300002", "test": "1"}') <> 'INVALID KEY', true, 'the new link works');
reset role;

-- 2. Medical details. A client of the gym with medical answers, an ID document and a medical document.
insert into public.members (studio_id, kind, first_name, last_name, phone) values (:studio, 'member', 'Medi', 'Test', '9812300009') returning id as mem \gset
insert into public.member_medical (member_id, studio_id, answers, note) values (:'mem', :studio, '{"heart": true}', 'Takes BP tablets');
insert into public.member_documents (studio_id, member_id, doc_type, file_name, path) values
  (:studio, :'mem', 'Aadhaar Card', 'id.jpg', '00000000-0000-4000-8000-000000000001/' || :'mem' || '/id.jpg'),
  (:studio, :'mem', 'Medical History', 'ecg.pdf', '00000000-0000-4000-8000-000000000001/' || :'mem' || '/ecg.pdf');

select set_config('request.jwt.claim.sub', :desk, false) is not null;
set role authenticated;
select test.eq((select count(*) from public.member_medical where member_id = :'mem')::int, 0, 'the front desk can''t read medical answers');
select test.eq((select string_agg(doc_type, ',') from public.member_documents where member_id = :'mem'), 'Aadhaar Card', 'the desk sees the ID document, not the medical one');
select test.eq(public.medical_access(:'mem')->>'access', 'recorded', 'the desk is told answers are on file, not what they are');
select test.fails(format($$select public.save_medical(%L, '{"heart": false}', null)$$, :'mem'), '%already recorded%', 'the desk can''t overwrite recorded answers');
select test.eq(app.is_medical_document('00000000-0000-4000-8000-000000000001/' || :'mem' || '/ecg.pdf'), true, 'the medical file is recognised for the storage rule');
select test.eq(app.is_medical_document('00000000-0000-4000-8000-000000000001/' || :'mem' || '/id.jpg'), false, 'the ID file is not');
reset role;

-- A new client at the desk: answers can be recorded the first time.
insert into public.members (studio_id, kind, first_name, last_name, phone) values (:studio, 'member', 'New', 'Joiner', '9812300010') returning id as mem2 \gset
select set_config('request.jwt.claim.sub', :desk, false) is not null;
set role authenticated;
select test.eq(public.medical_access(:'mem2')->>'access', 'record', 'nothing on file: the desk may record');
select public.save_medical(:'mem2', '{"heart": false, "joints": true}', 'Knee surgery 2024');
select test.eq((select count(*) from public.member_medical where member_id = :'mem2')::int, 0, 'and can''t read them back');
select test.eq(public.medical_access(:'mem2')->>'access', 'recorded', 'now recorded');
reset role;
select test.eq((select answers->>'joints' from public.member_medical where member_id = :'mem2'), 'true', 'the desk''s answers were saved');

-- The owner, the client's coach (care team) and the client still read them.
select set_config('request.jwt.claim.sub', :owner, false) is not null;
set role authenticated;
select test.eq((select note from public.member_medical where member_id = :'mem'), 'Takes BP tablets', 'the owner reads medical answers');
select test.eq((select count(*) from public.member_documents where member_id = :'mem')::int, 2, 'the owner sees both documents');
select test.eq(public.medical_access(:'mem')->>'access', 'full', 'full access for the owner');
reset role;
-- A coach of our own for this test (with a login), in the client's care team.
insert into auth.users (id, email) values ('40000000-0000-4000-8000-000000000091', 'coach91@example.com');
insert into public.staff (studio_id, role, first_name, last_name, phone, user_id, active)
values (:studio, 'coach', 'Care', 'Coach', '9812300091', '40000000-0000-4000-8000-000000000091', true) returning id as c91 \gset
insert into public.care_team (studio_id, member_id, staff_id, role) values (:studio, :'mem', :'c91', 'coach');
select set_config('request.jwt.claim.sub', '40000000-0000-4000-8000-000000000091', false) is not null;
set role authenticated;
select test.eq((select count(*) from public.member_medical where member_id = :'mem')::int, 1, 'the client''s coach reads them');
select public.save_medical(:'mem', '{"heart": true, "joints": false}', 'Takes BP tablets; cleared by GP');
reset role;
select test.eq((select note from public.member_medical where member_id = :'mem'), 'Takes BP tablets; cleared by GP', 'the coach can update them');

-- 3. The owner's decision to let the desk read them needs a reason, and is logged.
select set_config('request.jwt.claim.sub', :desk, false) is not null;
set role authenticated;
select test.fails(format('select public.privacy_save(%L, true, %L)', :studio, 'needed for safety at the desk'), '%Only the owner%', 'the desk can''t give itself access');
reset role;
select set_config('request.jwt.claim.sub', :owner, false) is not null;
set role authenticated;
select test.fails(format('select public.privacy_save(%L, true, null)', :studio), '%reason%', 'no reason, no access');
select public.privacy_save(:studio, true, 'Front desk runs the PAR-Q screening at joining (policy of 25 Dec 2026)');
reset role;
select test.eq((select count(*) from public.activity_log where studio_id = :studio and table_name = 'studios' and changes ? 'privacy')::int >= 1, true, 'the decision is in the activity log');
select set_config('request.jwt.claim.sub', :desk, false) is not null;
set role authenticated;
select test.eq((select count(*) from public.member_medical where member_id = :'mem')::int, 1, 'with the owner''s reasoned decision the desk reads them');
select test.eq((select count(*) from public.member_documents where member_id = :'mem')::int, 2, 'and the medical documents');
reset role;
select set_config('request.jwt.claim.sub', :owner, false) is not null;
set role authenticated;
select public.privacy_save(:studio, false);
reset role;
select set_config('request.jwt.claim.sub', :desk, false) is not null;
set role authenticated;
select test.eq((select count(*) from public.member_medical where member_id = :'mem')::int, 0, 'turned off again: hidden again');
reset role;

-- 4. Clients and visitors never see someone else's medical details.
select set_config('request.jwt.claim.sub', :muser, false) is not null;
set role authenticated;
select test.eq((select count(*) from public.member_medical where member_id in (:'mem', :'mem2'))::int, 0, 'another client sees nothing');
select test.fails(format('select public.medical_access(%L)', :'mem'), '%not found%', 'and can''t ask about it');
reset role;
set role anon;
select test.fails('select count(*) from public.member_medical', '%permission denied%', 'visitors have no access at all');
reset role;
rollback;
