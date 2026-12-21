-- Database tests: YDL's whole follow-up history comes over (part 70). Runs after 71.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261221000086_ydl_followup_history.sql
insert into public.members (studio_id, kind, first_name, phone, member_code) values (:studio, 'member', 'History Harini', '9641735301', 'SF-700000001');

select test.eq(app.import_follow_up_type('Renewal Membership') || '|' || app.import_follow_up_type('RE-ENQUIRY') || '|' || app.import_follow_up_type('Irregular')
  || '|' || app.import_follow_up_type(''), 'Membership Renewal|RE-Enquiry|Irregular Member|Enquiry', 'YDL''s type names');

select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.ydl_import(:studio, 'follow_ups', jsonb_build_array(
  jsonb_build_object('member_code', 'SF-700000001', 'type', 'Renewal Membership', 'due_at', '2025-03-01 10:30', 'created_at', '2025-02-25 09:00',
    'notes', 'Renew reminder', 'status', 'CLOSED', 'closed_by', 'Sabir Rasool', 'expected_date', '2025-03-01', 'expected_amount', '2999'),
  jsonb_build_object('member_code', 'SF-700000001', 'type', 'Enquiry', 'due_at', '2025-04-01 18:00', 'notes', 'Not interested now', 'status', 'Not Interested'),
  jsonb_build_object('phone', '9641735301', 'name', 'History Harini', 'type', 'Balance due', 'due_at', '2030-01-05', 'notes', 'Balance 500', 'status', 'OPEN')
))->>'added')::int, 3, 'closed, not-interested and open follow-ups all come over');
-- Again: nothing more.
select test.eq((public.ydl_import(:studio, 'follow_ups', jsonb_build_array(
  jsonb_build_object('member_code', 'SF-700000001', 'type', 'Renewal Membership', 'due_at', '2025-03-01 10:30', 'status', 'CLOSED'),
  jsonb_build_object('member_code', 'SF-700000001', 'type', 'Balance due', 'due_at', '2030-01-07', 'status', 'OPEN')
))->>'added')::int, 0, 'a second run adds nothing (and an open reminder 2 days off isn''t doubled)');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select test.eq((select string_agg(f.type || ':' || f.status || ':' || coalesce(f.response, '-'), ', ' order by f.due_at) from public.follow_ups f
  join public.members m on m.id = f.member_id where m.member_code = 'SF-700000001'),
  'Membership Renewal:done:Closed in YDL by Sabir Rasool, Enquiry:not_interested:Closed in YDL, Balance due:open:-', 'each keeps its status');
select test.eq((select to_char(f.created_at at time zone 'Asia/Kolkata', 'YYYY-MM-DD HH24:MI') || '|' || f.expected_amount::text || '|' || f.expected_date::text
  from public.follow_ups f join public.members m on m.id = f.member_id where m.member_code = 'SF-700000001' and f.type = 'Membership Renewal'),
  '2025-02-25 09:00|2999.00|2025-03-01', 'the date it was added, and the expected amount and date');
select test.eq((select count(*)::int from public.staff_alerts a join public.members m on m.id = a.member_id where m.member_code = 'SF-700000001'), 0, 'no alerts for history');
select 'ydl follow-up history: ok';
