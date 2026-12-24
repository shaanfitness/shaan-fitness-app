-- Database tests: team logins, staff times and the door's answer (part 85). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set muser '''10000000-0000-4000-8000-000000000005'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261224000104_team_logins.sql
\ir ../migrations/20261224000104_team_logins.sql
begin;
-- A trainer who is also on the staff, as Pavithra came from YDL: two records, the same email and mobile, no login.
insert into public.staff (studio_id, role, first_name, last_name, email, phone, active) values (:studio, 'coach', 'Gangada', 'Test', 'gangada.test@example.com', '8688600001', true) returning id as tr \gset
insert into public.staff (studio_id, role, first_name, last_name, email, phone, active, access_type) values (:studio, 'front_desk', 'Gangada', 'Test', 'gangada.test@example.com', '8688600001', true, 'sales_manager') returning id as sf \gset

-- 1. Forgot password before there's a login says who sets it up.
set role anon;
select test.fails($$select public.password_reset_start('{"login": "8688600001"}')$$, '%login isn''t set up yet%', 'no login yet: ask the owner');
reset role;

-- 2. The owner sets her password: a confirmed login, both records linked.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(public.staff_set_password(:'tr', 'Pavithra@25')->>'login', 'gangada.test@example.com', 'the login is her email');
select test.fails(format($$select public.staff_set_password(%L, 'short')$$, :'tr'), '%at least 8%', 'eight characters at least');
reset role;
select test.eq((select count(distinct user_id) || '|' || count(*) filter (where user_id is not null) from public.staff where id in (:'tr', :'sf')), '1|2', 'both records share one login');
select test.eq((select email_confirmed_at is not null from auth.users where lower(email) = 'gangada.test@example.com'), true, 'confirmed: no email link to wait for');
select set_config('request.jwt.claim.sub', :muser, false) is not null;
set role authenticated;
select test.fails(format($$select public.staff_set_password(%L, 'Another@99')$$, :'tr'), '%Only the owner%', 'a client can''t set passwords');
reset role;

-- 3. Her mobile number signs in with her password, and only with it.
set role anon;
select test.eq(public.login_for_mobile('86886 00001', 'Pavithra@25'), 'gangada.test@example.com', 'the mobile number finds her login with the right password');
select test.eq(public.login_for_mobile('+91 8688600001', 'wrong-pass1'), null, 'nothing with a wrong password');
select test.eq(public.login_for_mobile('gangada.test@example.com', 'Pavithra@25'), null, 'an email isn''t looked up here');
reset role;
-- The password changed again: the new one works, the old one doesn't.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.staff_set_password(:'sf', 'Newpass@2026');
reset role;
set role anon;
select test.eq(public.login_for_mobile('8688600001', 'Pavithra@25'), null, 'the old password no longer works');
select test.eq(public.login_for_mobile('8688600001', 'Newpass@2026'), 'gangada.test@example.com', 'the new one does');
reset role;
-- Ten tries a quarter of an hour for a number.
insert into app.login_tries (key) select '8688600001' from generate_series(1, 10);
set role anon;
select test.fails($$select public.login_for_mobile('8688600001', 'Newpass@2026')$$, '%Too many tries%', 'too many tries stop');
reset role;
delete from app.login_tries;
-- An old login left waiting for its email link works after the update.
update auth.users set email_confirmed_at = null where lower(email) = 'gangada.test@example.com';
\ir ../migrations/20261224000104_team_logins.sql
select test.eq((select email_confirmed_at is not null from auth.users where lower(email) = 'gangada.test@example.com'), true, 'team logins waiting for a link are confirmed');

-- 4. A check-in time entered by hand corrects the visit already there.
insert into public.staff_attendance (studio_id, staff_id, date, check_in, source) values (:studio, :'tr', app.today(:studio), now() - interval '5 minutes', 'manual');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.staff_add_time(:'tr', now() - interval '65 minutes', null);
reset role;
select test.eq((select count(*) || '|' || bool_and(check_out is null) || '|' || (min(check_in) < now() - interval '1 hour') from public.staff_attendance where staff_id = :'tr' and date = app.today(:studio)),
  '1|true|true', 'one visit, from the earlier time, still in');
select test.eq((select today_check_in < now() - interval '1 hour' from public.staff_overview where id = :'tr'), true, 'the list shows the earlier time');
-- A time that doesn't touch the visit is a visit of its own; a check-out time closes it.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.staff_add_time(:'sf', now() - interval '3 hours', now() - interval '2 hours');
select public.staff_add_time(:'sf', now() - interval '150 minutes', now() - interval '90 minutes');
reset role;
select test.eq((select count(*) || '|' || (max(check_out) > now() - interval '91 minutes') from public.staff_attendance where staff_id = :'sf' and date = app.today(:studio)),
  '1|true', 'an overlapping time with a check-out widens the visit');
-- Two open visits left from before are one.
insert into public.staff_attendance (studio_id, staff_id, date, check_in, source) values (:studio, :'sf', app.today(:studio), now() - interval '20 minutes', 'manual');
insert into public.staff_attendance (studio_id, staff_id, date, check_in, source) values (:studio, :'sf', app.today(:studio), now() - interval '10 minutes', 'app');
\ir ../migrations/20261224000104_team_logins.sql
select test.eq((select count(*) from public.staff_attendance where staff_id = :'sf' and date = app.today(:studio) and check_out is null), 1::bigint, 'one open visit');

-- 5. The door: AC_UNLOCK, and the desk is told when the device doesn't answer.
update public.studios set settings = jsonb_set(settings, '{door}', coalesce(settings->'door', '{}'::jsonb) || '{"command": "CONTROL DEVICE 01010105"}') where id = :studio;
\ir ../migrations/20261224000104_team_logins.sql
select test.eq((select settings->'door'->>'command' from public.studios where id = :studio), 'AC_UNLOCK', 'the door command is AC_UNLOCK');
insert into public.biometric_devices (studio_id, serial, name, last_seen_at) values (:studio, 'DOORSLOW01', 'Entrance', now() - interval '2 hours') returning id as dev \gset
insert into public.device_operations (studio_id, device_id, operation, status, payload, created_at)
values (:studio, :'dev', 'open_door', 'queued', jsonb_build_object('user', :muser, 'name', 'Rohit Sharma', 'kind', 'member', 'command', 'AC_UNLOCK'), now() - interval '25 seconds')
returning id as op \gset
select set_config('request.jwt.claim.sub', :muser, false);
set role authenticated;
select test.eq(public.door_status(:'op')->>'status', 'queued', 'still waiting');
select test.eq((public.door_status(:'op')->>'device_seen')::int > 3600, true, 'the phone knows the device is away');
reset role;
select test.eq((select count(*) from public.staff_alerts where ref_id = :'op'), 1::bigint, 'the desk is told once');
select test.eq((select body like '%hasn''t checked in since%' from public.staff_alerts where ref_id = :'op'), true, 'with why');
set role anon;
select test.fails(format($$select public.door_status(%L)$$, :'op'), '%permission denied%', 'not signed in: nothing');
reset role;
rollback;
select 'team logins: ok';
