-- Database tests: the door QR (check in from the app, the eSSL device opens the door, attendance recorded) and the
-- "session ends soon" reminder (part 25). Runs after 29 (its messages are kept, not sent).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
\set coach '''10000000-0000-4000-8000-000000000071'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261204000038_door_qr.sql
create temp table t_d (k text primary key, v text);
grant all on t_d to anon, authenticated;
insert into public.biometric_devices (studio_id, serial, name, last_seen_at) values (:studio, 'DOORTEST001', 'Entrance', now());

-- Turning the door QR on ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails($$select public.save_door('00000000-0000-4000-8000-000000000001', '{"new_code": true}')$$, 'Only the owner', 'only the owner changes the door QR');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_d select 'code', public.save_door(:studio, '{"new_code": true}')->>'code';
select test.eq(length((select v from t_d where k = 'code')), 20, 'a new door code');
select test.eq((public.door_admin(:studio)->'devices'->0->>'serial'), 'DOORTEST001', 'the owner sees the device the door uses');
reset role;
select test.eq(public.device_hello('DOORTEST001') like '%Delay=3%', true, 'with the door QR on, the device asks for work every 3 seconds');
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select test.eq(public.door_info((select v from t_d where k = 'code'))->>'studio', 'Shaan Fitness', 'the door page knows the gym');
select test.eq(public.door_info('nope-not-a-door-code'), null::jsonb, 'a wrong code: nothing');
reset role;

-- A client with an active membership and their details: checked in, door opens ---------------------------------------
-- (Anitha, from test 29: paid Day Club and gave her details.)
insert into t_d select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_d select 'mid', m.id::text from public.members m where m.phone = '9703188981';
update public.subscriptions set start_date = app.today(:studio)
where member_id = (select v::uuid from t_d where k = 'mid');
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.eq((public.door_check_in(jsonb_build_object('code', 'wrong-code-0000000000')))->>'reason', 'code', 'an old or wrong QR is refused');
insert into t_d select 'r1', public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code')))::text;
select test.eq(((select v::jsonb from t_d where k = 'r1')->>'ok')::boolean, true, 'the client is let in');
select test.eq(((select v::jsonb from t_d where k = 'r1')->>'kind'), 'member', 'as a member');
reset role;
select test.eq((select count(*) || '|' || min(source) from public.attendance where member_id = (select v::uuid from t_d where k = 'mid') and date = app.today(:studio)),
  '1|qr', 'the check-in is in attendance, with the time, from the QR');
select test.eq((select payload->>'command' || '|' || status from public.device_operations where id = ((select v::jsonb from t_d where k = 'r1')->>'op')::uuid),
  'CONTROL DEVICE 01010105|queued', 'the device is asked to open the door for 5 seconds');
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.eq((public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code')))->>'op'), ((select v::jsonb from t_d where k = 'r1')->>'op'),
  'scanning twice in a row opens it once');
reset role;
select test.eq((select count(*) from public.attendance where member_id = (select v::uuid from t_d where k = 'mid') and date = app.today(:studio))::int, 1,
  'and checks in once');
-- The device picks it up and answers.
insert into t_d select 'poll', public.device_poll('DOORTEST001', '{}');
select test.eq((select v from t_d where k = 'poll') ~ ('C:[0-9]+:CONTROL DEVICE 01010105'), true, 'the device gets "CONTROL DEVICE" on its next call');
select public.device_report('DOORTEST001', 'ID=' || (select cmd_no from public.device_operations where id = ((select v::jsonb from t_d where k = 'r1')->>'op')::uuid)
  || '&Return=0&CMD=CONTROL') is not null;
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.eq(public.door_status(((select v::jsonb from t_d where k = 'r1')->>'op')::uuid)->>'status', 'done', 'and the app sees the door opened');
reset role;

-- Who can't come in ---------------------------------------------------------------------------------------------------
update public.members set pincode = null where id = (select v::uuid from t_d where k = 'mid');
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.eq(public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code')))->>'reason', 'details', 'details missing: add them first');
reset role;
update public.members set pincode = '533003' where id = (select v::uuid from t_d where k = 'mid');
update public.subscriptions set start_date = app.today(:studio) - 60, base_end_date = app.today(:studio) - 33 where member_id = (select v::uuid from t_d where k = 'mid');
update public.studios set settings = jsonb_set(settings, '{biometric}', coalesce(settings->'biometric', '{}') || '{"block_users_expired": true}') where id = :studio;
update public.device_operations set created_at = created_at - interval '1 minute' where operation = 'open_door';
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.eq(public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code')))->>'reason', 'membership', 'membership ended: not let in');
reset role;
update public.subscriptions set start_date = app.today(:studio), base_end_date = app.today(:studio) + 27 where member_id = (select v::uuid from t_d where k = 'mid');

-- Near the gym only, when the owner asks for it.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_door(:studio, '{"near_meters": 150, "lat": 16.9891, "lng": 82.2475}') is not null;
reset role;
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.eq(public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code')))->>'reason', 'location', 'location asked for');
select test.eq(public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code'), 'lat', 17.6868, 'lng', 83.2185))->>'reason', 'far', 'far from the gym: no');
select test.eq((public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code'), 'lat', 16.9895, 'lng', 82.2478))->>'ok')::boolean, true, 'at the gym: yes');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_door(:studio, '{"near_meters": null}') is not null;
reset role;

-- A team member: their own attendance ------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :coach, false);
set role authenticated;
select test.eq(public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code')))->>'kind', 'staff', 'a team member is let in as staff');
reset role;
select test.eq((select count(*) || '|' || min(source) from public.staff_attendance where staff_id = '00000000-0000-4000-8000-0000000000d7' and date = app.today(:studio)),
  '1|app', 'and it is their staff attendance');
-- A new code: the old one stops working.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_door(:studio, '{"new_code": true}') is not null;
reset role;
select set_config('request.jwt.claim.sub', :coach, false);
set role authenticated;
select test.eq(public.door_check_in(jsonb_build_object('code', (select v from t_d where k = 'code')))->>'reason', 'code', 'after a new QR, the old one is refused');
reset role;

-- "Your session ends soon" -----------------------------------------------------------------------------------------------
update public.attendance set check_in = now() - interval '82 minutes', batch_id = null, subscription_id = null
where member_id = (select v::uuid from t_d where k = 'mid') and date = app.today(:studio);
select test.eq(app.run_session_reminders(), 1, 'ten minutes before the session ends, one reminder');
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_d where k = 'mid') and title = 'Your session ends soon')::int, 1,
  'a notice in the app');
select test.eq((select scope || '|' || (body like '%your session ends at%') from public.messages where source = 'session'
  and member_id = (select v::uuid from t_d where k = 'mid')), 'website|true', 'and a WhatsApp');
select test.eq(app.run_session_reminders(), 0, 'only once');
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.eq((select (public.my_session()->>'ends_at')::timestamptz between now() + interval '7 minutes' and now() + interval '9 minutes'), true,
  'the app knows when the session ends');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select 'door qr: ok';
