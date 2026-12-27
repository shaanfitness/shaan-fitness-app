-- Database tests: part 40 (Justdial leads into the CRM). Runs after 42.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000054_justdial.sql
-- Part 87 keeps the Justdial key in studio_secrets: test the functions as they are now.
\ir ../migrations/20261225000106_privacy_and_keys.sql
update public.studios set settings = settings - 'justdial' where id = :studio;
delete from public.justdial_leads;
create temp table t_j (k text primary key, v text);
grant all on t_j to anon, authenticated;

-- The owner makes the link ----------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.justdial_admin(:studio)->>'key') is null, true, 'no link yet');
insert into t_j select 'key', public.justdial_save(:studio, true)->>'key';
reset role;
select test.eq((select length(v) from t_j where k = 'key'), 64, 'a long random key');
-- Not the front desk, not a client.
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where phone = '9703188981'), false);
set role authenticated;
select test.fails($$select public.justdial_admin('00000000-0000-4000-8000-000000000001')$$, 'Only the owner can see the Justdial link', 'a client can''t see it');
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- A new lead ------------------------------------------------------------------------------------------------------------------
set role anon;
select test.eq(public.justdial_lead('wrong-key-wrong-key-wrong-key-wrong-key', '{"leadid": "X1", "mobile": "9703100001"}'), 'INVALID KEY', 'a wrong key is refused');
select test.eq(public.justdial_lead((select v from t_j where k = 'key'),
  '{"leadid": "JD1001", "prefix": "Mr", "name": "Ravi Teja", "mobile": "919703100001", "email": "Ravi@Example.com", "category": "Gyms", "area": "Sarpavaram", "city": "Kakinada", "date": "2026-12-09", "time": "17:40:12"}'),
  'RECEIVED', 'a lead: RECEIVED');
reset role;
select test.eq((select kind || '|' || first_name || '|' || last_name || '|' || phone || '|' || email || '|' || source_promotion || '|' || (enquiry_date = app.today(:studio))
                from public.members where phone = '9703100001'), 'enquiry|Ravi|Teja|9703100001|ravi@example.com|Just Dial|true', 'an enquiry from Just Dial');
select test.eq((select f.type || '|' || f.status || '|' || f.notes from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703100001'),
  'Enquiry|open|New Justdial lead: searched "Gyms" in Sarpavaram, Kakinada on 2026-12-09 17:40:12. Call them now: Justdial sends the same enquiry to other gyms nearby.',
  'a follow-up to call now');
select test.eq((select a.kind || '|' || a.title from public.staff_alerts a join public.members m on m.id = a.member_id where m.phone = '9703100001'),
  'lead|New Justdial lead: Ravi Teja', 'and a notification for the front desk');
-- The same lead again: once.
set role anon;
select public.justdial_lead((select v from t_j where k = 'key'), '{"leadid": "JD1001", "name": "Ravi Teja", "mobile": "9703100001"}');
reset role;
select test.eq((select count(*) from public.members where phone = '9703100001')::int || '|' || (select count(*) from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703100001'),
  '1|1', 'the same lead twice is taken once');
-- Someone the gym has: a follow-up on their record.
set role anon;
select public.justdial_lead((select v from t_j where k = 'key'), '{"leadid": "JD1002", "name": "Anitha K", "mobile": "09703188981", "category": "Fitness Centres"}');
reset role;
select test.eq((select result from public.justdial_leads where lead_id = 'JD1002'), 'known', 'already with the gym');
select test.eq((select count(*) from public.members where app.same_phone(phone, '9703188981') and deleted_at is null)::int, 1, 'no second record');
select test.eq((select f.notes like 'New Justdial lead: searched "Fitness Centres". Already with you as % (gave the name Anitha K). Call them now%' from public.follow_ups f
                join public.members m on m.id = f.member_id where m.phone = '9703188981' order by f.created_at desc limit 1), true, 'the follow-up says so');
-- No mobile number (a landline only): kept in the list, nothing else.
set role anon;
select public.justdial_lead((select v from t_j where k = 'key'), '{"leadid": "JD1003", "name": "Office", "phone": "0884-2345678"}');
reset role;
select test.eq((select result from public.justdial_leads where lead_id = 'JD1003'), 'no_mobile', 'a lead without a mobile number is listed');
-- A test from the dashboard: listed, no enquiry.
set role anon;
select public.justdial_lead((select v from t_j where k = 'key'), '{"leadid": "TEST-1", "test": "1", "name": "Test Lead", "mobile": "919999999999"}');
reset role;
select test.eq((select result from public.justdial_leads where lead_id = 'TEST-1') || '|' || (select count(*) from public.members where phone = '9999999999'), 'test|0', 'a test lead makes no enquiry');

-- The owner's list, off, and a new link -----------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select (a->>'total') || '|' || jsonb_array_length(a->'leads') from public.justdial_admin(:studio) a), '3|4', 'the list: 3 leads and the test');
select public.justdial_save(:studio, false);
reset role;
set role anon;
select test.eq(public.justdial_lead((select v from t_j where k = 'key'), '{"leadid": "JD1004", "mobile": "9703100004"}'), 'INVALID KEY', 'off: leads are refused');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_j select 'key2', public.justdial_save(:studio, true, true)->>'key';
reset role;
set role anon;
select test.eq(public.justdial_lead((select v from t_j where k = 'key'), '{"leadid": "JD1005", "mobile": "9703100005"}'), 'INVALID KEY', 'a new link: the old one stops working');
select test.eq(public.justdial_lead((select v from t_j where k = 'key2'), '{"leadid": "JD1005", "mobile": "9703100005"}'), 'RECEIVED', 'the new one works');
reset role;
select test.eq((select first_name || '|' || coalesce(last_name, '') from public.members where phone = '9703100005'), 'Justdial|lead', 'a lead with no name: "Justdial lead"');
select set_config('request.jwt.claim.sub', '', false);
\echo 'justdial: ok'
