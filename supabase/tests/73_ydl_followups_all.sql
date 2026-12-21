-- Database tests: every YDL follow-up comes over as YDL has it; only the app's own reminders stand in for one (part 71). Runs after 72.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261221000087_ydl_followups_all.sql
insert into public.members (studio_id, kind, first_name, phone, member_code) values (:studio, 'member', 'Reminder Ravali', '9641735302', 'SF-700000002');
-- The app's own automatic renewal reminder for her.
insert into public.follow_ups (studio_id, member_id, type, due_at, status, source)
select :studio, id, 'Membership Renewal', '2031-01-10 10:00+05:30', 'open', 'system' from public.members where member_code = 'SF-700000002';

select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.ydl_import(:studio, 'follow_ups', jsonb_build_array(
  jsonb_build_object('member_code', 'SF-700000002', 'type', 'Renewal Membership', 'due_at', '2030-06-01 10:00', 'notes', 'First call', 'status', 'OPEN'),
  jsonb_build_object('member_code', 'SF-700000002', 'type', 'Renewal Membership', 'due_at', '2030-06-03 10:00', 'notes', 'Second call', 'status', 'OPEN'),
  jsonb_build_object('member_code', 'SF-700000002', 'type', 'Enquiry', 'due_at', '2025-05-01 18:00', 'notes', 'Asked about PT', 'status', 'CLOSED'),
  jsonb_build_object('member_code', 'SF-700000002', 'type', 'Enquiry', 'due_at', '2025-05-01 18:00', 'notes', 'Asked about diet', 'status', 'CLOSED'),
  jsonb_build_object('member_code', 'SF-700000002', 'type', 'Renewal Membership', 'due_at', '2031-01-12 10:00', 'notes', 'Renew', 'status', 'OPEN')
))->>'added')::int, 4, 'YDL''s own reminders days apart and two at the same time all come over; the app''s own reminder stands in for the fifth');
select test.eq((public.ydl_import(:studio, 'follow_ups', jsonb_build_array(
  jsonb_build_object('member_code', 'SF-700000002', 'type', 'Renewal Membership', 'due_at', '2030-06-01 10:00', 'notes', 'First call', 'status', 'OPEN'),
  jsonb_build_object('member_code', 'SF-700000002', 'type', 'Enquiry', 'due_at', '2025-05-01 18:00', 'notes', 'Asked about diet', 'status', 'CLOSED')
))->>'added')::int, 0, 'running it again adds nothing');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select test.eq((select count(*)::int from public.follow_ups f join public.members m on m.id = f.member_id where m.member_code = 'SF-700000002'), 5,
  'four from YDL and the app''s own one');
select 'ydl follow-ups, all of them: ok';
