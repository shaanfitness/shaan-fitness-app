-- Database tests: the lead first (part 91). Runs after 93_partner_referrals.sql on the same database. Rolled back.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set yuser '''10000000-0000-4000-8000-000000000096'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261227000110_lead_first.sql
\ir ../migrations/20261227000110_lead_first.sql
begin;
-- A partner with the code "ylead" (a client account of their own).
insert into auth.users (id, email) values (:yuser, 'ylead@example.com') on conflict do nothing;
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select public.referral_partner_save(:studio, null, 'Yamini Lead', '9703196600', 'influencer', 'ylead');
reset role;
select id as partner from public.members where phone = '9703196600' \gset

-- 1. The visitor opens a partner's link and gives their name and number first: a lead at once ---------------------------
set role anon;
select public.booking_track(jsonb_build_object('session', 'sess-lead-first-01', 'event', 'open', 'source', jsonb_build_object('staff', 'ylead', 'utm_source', 'ylead')));
select test.eq(public.booking_start_lead(jsonb_build_object('name', '  Ravi   Kumar ', 'phone', '+91 97031 96601', 'session', 'sess-lead-first-01',
  'source', jsonb_build_object('staff', 'ylead', 'utm_source', 'ylead')))->>'ok', 'true', 'name and WhatsApp number at the start');
select test.fails($$select public.booking_start_lead('{"name": "R", "phone": "9703196602"}')$$, 'Enter your name.', 'a name is needed');
select test.fails($$select public.booking_start_lead('{"name": "Ravi", "phone": "12345"}')$$, 'Enter a 10-digit mobile number.', 'and a real mobile number');
select test.eq(public.booking_start_lead('{"name": "Robot", "phone": "9703196603", "website": "spam"}')->>'ok', 'true', 'a robot is thanked, nothing kept');
reset role;
select test.eq((select kind || '|' || first_name || '|' || last_name || '|' || source_promotion || '|' || (referred_by_member_id = :'partner')::text from public.members where phone = '9703196601'),
  'enquiry|Ravi|Kumar|Website|true', 'an enquiry with their full name, credited to the partner from the start');
select test.eq((select count(*) from public.members where phone = '9703196603'), 0::bigint, 'nothing from the robot');
select test.eq((select type || '|' || (due_at > now() + interval '100 minutes')::text || '|' || (f.notes like 'Started the coaching questions on the website as Ravi Kumar. Came from: ylead.%')::text
  from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703196601' and f.status = 'open'),
  'Enquiry|true|true', 'a follow-up to call them in two hours if they don''t go on');
select test.eq((select count(*) from public.staff_alerts a join public.members m on m.id = a.member_id where m.phone = '9703196601' and a.kind = 'lead'), 1::bigint, 'and an alert for the desk');
select test.eq((select count(*) from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703196601' and x.dedupe_key like 'plan:%'), 0::bigint,
  'no plan sent yet (only the gym''s usual new-enquiry welcome, if it''s switched on)');
-- Back to the start and on again: still one lead, one follow-up, one alert.
set role anon;
select public.booking_start_lead(jsonb_build_object('name', 'Ravi Kumar', 'phone', '9703196601', 'session', 'sess-lead-first-01', 'source', jsonb_build_object('staff', 'ylead')));
reset role;
select test.eq((select count(*) from public.members where phone = '9703196601'), 1::bigint, 'one person');
select test.eq((select count(*) from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703196601' and f.status = 'open'), 1::bigint, 'one follow-up');
select test.eq((select count(*) from public.staff_alerts a join public.members m on m.id = a.member_id where m.phone = '9703196601' and a.kind = 'lead'), 1::bigint, 'one alert');

-- 2. They finish the questions: their plan on WhatsApp takes over the follow-up; the funnel counts one lead ------------
set role anon;
select public.booking_plan_lead(jsonb_build_object('name', 'Ravi Kumar', 'phone', '9703196601', 'recommended', 'advanced', 'session', 'sess-lead-first-01',
  'consult', jsonb_build_object('summary', 'Goal: fat loss.'), 'source', jsonb_build_object('staff', 'ylead')));
reset role;
select test.eq((select string_agg(f.type || ':' || f.status, ',' order by f.type) from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703196601'),
  'Enquiry:done,Ready To Sign Up:open', 'the start''s follow-up is done; the plan''s is open');
select test.eq((select count(*) from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703196601' and x.dedupe_key like 'plan:%'), 1::bigint, 'their plan is on its way');
select test.eq((select count(*) from public.booking_events where session = 'sess-lead-first-01' and event = 'lead'), 1::bigint, 'one lead in the funnel');

-- 3. Someone already on the books: no second person, their name kept ---------------------------------------------------
insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date) values (:studio, 'member', 'Sita', 'Client', '9703196604', 'Walk-in', current_date);
set role anon;
select public.booking_start_lead('{"name": "Sita Rani", "phone": "9703196604", "session": "sess-lead-first-02"}');
reset role;
select test.eq((select count(*) || '|' || min(first_name) || ' ' || min(last_name) from public.members where phone = '9703196604'), '1|Sita Client', 'same mobile, same person; their name stays');
select test.eq((select f.notes like '%(already a client)%' from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703196604' and f.status = 'open'), true,
  'the desk sees they''re already a client');
rollback;
select 'lead first: ok';
