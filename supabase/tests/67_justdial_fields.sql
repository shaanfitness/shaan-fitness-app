-- Database tests: part 65 (Justdial leads under other field names, what they wrote, and the same mobile sent again).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261220000081_justdial_fields.sql
-- Part 87 keeps the Justdial key in studio_secrets: test the functions as they are now.
\ir ../migrations/20261225000106_privacy_and_keys.sql
update public.studios set settings = settings - 'justdial' where id = :studio;
delete from public.justdial_leads;
create temp table t_k (k text primary key, v text);
grant all on t_k to anon, authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_k select 'key', public.justdial_save(:studio, true)->>'key';
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- The usual fields still work, as before -------------------------------------------------------------------------------------------
set role anon;
select test.eq(public.justdial_lead((select v from t_k), '{"leadid": "JF1", "prefix": "Mr", "name": "Ravi Teja", "mobile": "919703200001", "category": "Gyms", "area": "Sarpavaram", "city": "Kakinada", "date": "2026-12-20", "time": "10:05:00"}'),
  'RECEIVED', 'a usual lead');
reset role;
select test.eq((select f.notes from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703200001'),
  'New Justdial lead: searched "Gyms" in Sarpavaram, Kakinada on 2026-12-20 10:05:00. Call them now: Justdial sends the same enquiry to other gyms nearby.',
  'the same follow-up as before');

-- Other names for the fields (any case, spaces or underscores), and what they wrote -------------------------------------------------
set role anon;
select test.eq(public.justdial_lead((select v from t_k),
  '{"Lead ID": "JF2", "Customer_Name": "Sravani P", "Mobile No": "+91 97032 00002", "email_id": "Sravani@Example.com", "Service": "Fitness Centres", "Requirement": "Weight loss, evening   batch", "Locality": "Gandhi Nagar", "City": "Kakinada"}'),
  'RECEIVED', 'a lead with other field names');
reset role;
select test.eq((select first_name || '|' || last_name || '|' || email || '|' || source_promotion || '|' || notes from public.members where phone = '9703200002'),
  'Sravani|P|sravani@example.com|Just Dial|From Justdial: Fitness Centres, Gandhi Nagar, Kakinada. They wrote: "Weight loss, evening batch"', 'name, mobile, email and requirement found');
select test.eq((select f.notes from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703200002'),
  'New Justdial lead: searched "Fitness Centres" in Gandhi Nagar, Kakinada. They wrote: "Weight loss, evening batch". Call them now: Justdial sends the same enquiry to other gyms nearby.',
  'the follow-up says what they wrote');
select test.eq((select lead_id || '|' || requirement || '|' || result from public.justdial_leads where phone = '9703200002'), 'JF2|Weight loss, evening batch|new', 'listed with the requirement');
-- full_name, contact_no (a mobile with 91 in the contact field), message.
set role anon;
select public.justdial_lead((select v from t_k), '{"leadid": "JF3", "full_name": "Kiran", "contact_no": "919703200003", "message": "Call after 6 PM"}');
reset role;
select test.eq((select first_name || '|' || notes from public.members where phone = '9703200003'), 'Kiran|From Justdial. They wrote: "Call after 6 PM"', 'full_name, contact_no and message');
-- A prefix with no name.
set role anon;
select public.justdial_lead((select v from t_k), '{"leadid": "JF4", "prefix": "Mr", "mobile": "9703200004"}');
reset role;
select test.eq((select first_name || '|' || last_name from public.members where phone = '9703200004'), 'Justdial|lead', 'only "Mr": a lead with no name');

-- The same mobile again within a day, under another lead id: listed, no second call ------------------------------------------------
set role anon;
select public.justdial_lead((select v from t_k), '{"leadid": "JF2-B", "name": "Sravani P", "mobile": "9703200002", "category": "Gyms"}');
select public.justdial_lead((select v from t_k), '{"leadid": "JF2", "name": "Sravani P", "mobile": "9703200002"}');
reset role;
select test.eq((select count(*) from public.members where phone = '9703200002')::int || '|' || (select count(*) from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703200002')
               || '|' || (select count(*) from public.staff_alerts a join public.members m on m.id = a.member_id where m.phone = '9703200002' and a.kind = 'lead'),
  '1|1|1', 'one enquiry, one follow-up, one notification');
select test.eq((select result || '|' || (member_id = (select id from public.members where phone = '9703200002')) from public.justdial_leads where lead_id = 'JF2-B'), 'repeat|true', 'the repeat is listed as sent again');
-- A day later it is a new enquiry for the desk again (a follow-up on the same record).
update public.justdial_leads set created_at = created_at - interval '25 hours' where phone = '9703200002';
set role anon;
select public.justdial_lead((select v from t_k), '{"leadid": "JF2-C", "name": "Sravani P", "mobile": "9703200002"}');
reset role;
-- (The test runs on one day, so it joins that day's open call; on a later day it is a new call.)
select test.eq((select result from public.justdial_leads where lead_id = 'JF2-C') || '|' || (select count(*) from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703200002')
               || '|' || (select count(*) from public.staff_alerts a join public.members m on m.id = a.member_id where m.phone = '9703200002' and a.kind = 'lead'),
  'known|1|2', 'after a day: on the same record, and the desk is told again');

-- Someone with an open enquiry call today (from the desk): the lead goes on that call, and the desk is told.
reset role;
insert into public.members (studio_id, kind, first_name, last_name, phone) values (:studio, 'enquiry', 'Anitha', 'Rao', '9703200006');
insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes)
select studio_id, id, 'Enquiry', now(), 'open', 'Phone', 'Walked in, call back' from public.members where phone = '9703200006';
set role anon;
select test.eq(public.justdial_lead((select v from t_k), '{"leadid": "JF6", "name": "Anitha", "mobile": "9703200006", "category": "Gyms"}'), 'RECEIVED', 'a lead for someone with a call today');
reset role;
select test.eq((select count(*) || '|' || bool_or(f.notes like 'Walked in, call back' || E'\n' || 'New Justdial lead: searched "Gyms". Already with you as %')
                from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703200006' and f.type = 'Enquiry' and f.status = 'open'
                  and (f.due_at at time zone 'Asia/Kolkata')::date = (now() at time zone 'Asia/Kolkata')::date), '1|true', 'added to that call');
select test.eq((select count(*) from public.staff_alerts a join public.members m on m.id = a.member_id where m.phone = '9703200006' and a.kind = 'lead' and a.title like 'New Justdial lead: %')::int >= 1, true, 'and the desk is told');
select test.eq((select result from public.justdial_leads where lead_id = 'JF6'), 'known', 'listed as already with you');

-- A JSON push whose fields came through the website lower-cased, with a landline only: listed --------------------------------------
set role anon;
select public.justdial_lead((select v from t_k), '{"leadid": "JF5", "name": "Office", "phone_no": "0884-2345678"}');
reset role;
select test.eq((select result || '|' || phone from public.justdial_leads where lead_id = 'JF5'), 'no_mobile|08842345678', 'a landline only: listed');

-- The owner's card: repeats and tests aren't counted, the requirement is shown ----------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select (a->>'total') || '|' || jsonb_array_length(a->'leads') from public.justdial_admin(:studio) a), '7|8', 'seven leads, the repeat listed but not counted');
select test.eq((select l->>'requirement' from public.justdial_admin(:studio) a, jsonb_array_elements(a->'leads') l where l->>'name' = 'Kiran'), 'Call after 6 PM', 'the card shows what they wrote');
reset role;
select set_config('request.jwt.claim.sub', '', false);
\echo 'justdial fields: ok'
