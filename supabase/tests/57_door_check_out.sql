-- Database tests: part 54, the same door QR at the exit checks the client out. Runs after 41 (same client and device).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set dev '''7e000000-0000-4000-8000-000000000037'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261211000068_door_check_out.sql
create temp table t_o (k text primary key, v text);
grant all on t_o to anon, authenticated;
insert into t_o select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_o select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_o select 'code', settings->'door'->>'code' from public.studios where id = :studio;
update public.biometric_devices set active = true, last_seen_at = now() where id = :dev;
update public.studios set settings = jsonb_set(settings, '{door}', coalesce(settings->'door', '{}') || '{"device_id": null, "window": true, "near_meters": null}') where id = :studio;
update public.members set entry_times = 'all_day' where phone = '9703188981';
update public.subscriptions set status = 'live', start_date = app.today(:studio), base_end_date = app.today(:studio) + 27, cancelled_at = null
where member_id = (select v::uuid from t_o where k = 'mid') and deleted_at is null;
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
delete from public.device_operations where device_id = :dev or operation = 'open_door';
create function pg_temp.scan(p_dir text default null) returns jsonb language sql as $$
  select public.door_check_in(jsonb_build_object('code', (select v from t_o where k = 'code')) || coalesce(jsonb_build_object('dir', p_dir), '{}')) $$;
grant execute on function pg_temp.scan(text) to authenticated;
create function pg_temp.att() returns public.attendance language sql as $$
  select a.* from public.attendance a where a.member_id = (select v::uuid from t_o where k = 'mid') and a.date = app.today('00000000-0000-4000-8000-000000000001')
  order by a.check_in desc limit 1 $$;
create function pg_temp.opens() returns int language sql as $$
  select count(*)::int from public.device_operations where device_id = '7e000000-0000-4000-8000-000000000037' and operation = 'open_door' $$;
create function pg_temp.age(p interval) returns void language sql as $$   -- she came in p ago (and the device has moved on)
  update public.attendance set check_in = now() - p where id = (pg_temp.att()).id;
  update public.device_operations set created_at = now() - interval '1 minute' where device_id = '7e000000-0000-4000-8000-000000000037' $$;

-- In, then out by the same QR ---------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'in', 'she scans at the entrance: checked in');
reset role;
select test.eq(pg_temp.opens(), 1, 'the door opens');
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'in', 'a second scan a minute later is the same entry (the door was slow)');
reset role;
select test.eq((pg_temp.att()).check_out, null::timestamptz, 'still inside');
select pg_temp.age(interval '62 minutes');
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select pg_temp.scan() as out1 \gset
reset role;
select test.eq((:'out1'::jsonb)->>'action' || '|' || ((:'out1'::jsonb)->>'minutes') || '|' || ((:'out1'::jsonb)->>'door'), 'out|62|true',
  'an hour later, the same QR at the exit checks her out, with her minutes, and opens the door');
select test.eq(((pg_temp.att()).check_out > now() - interval '5 seconds') || '|' || (pg_temp.att()).check_out_source, 'true|qr', 'her check-out is recorded');
select test.eq((select payload->>'action' from public.device_operations where device_id = :dev and operation = 'open_door' order by created_at desc limit 1), 'out',
  'the door log knows it was a leaving');
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'out', 'scanning again at once is the same exit, not a new visit');
reset role;
select test.eq((pg_temp.att()).check_out is not null, true, 'still checked out');

-- Back for her bottle within 15 minutes: in again, whatever the time -------------------------------------------------------------
update public.attendance set check_out = now() - interval '5 minutes' where id = (pg_temp.att()).id;
update public.members set entry_times = 'timed' where phone = '9703188981';
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'back', 'five minutes after leaving she comes back in, even outside her start time');
reset role;
select test.eq(((pg_temp.att()).check_out is null) || '|' || ((pg_temp.att()).door_in_at is not null), 'true|true', 'the visit carries on');
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'in', 'a second scan then is the same entry (the door opens again)');
reset role;
select test.eq((pg_temp.att()).check_out, null::timestamptz, 'not checked out by it');
update public.attendance set door_in_at = now() - interval '11 minutes' where id = (pg_temp.att()).id;
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'out', 'and on her way out again she scans out');
reset role;
update public.members set entry_times = 'all_day' where phone = '9703188981';

-- Leaving is never held up: an ended plan still gets her out -----------------------------------------------------------------------
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select pg_temp.scan();
reset role;
select pg_temp.age(interval '30 minutes');
update public.subscriptions set start_date = app.today(:studio) - 40, base_end_date = app.today(:studio) - 1 where member_id = (select v::uuid from t_o where k = 'mid') and deleted_at is null;
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'out', 'her plan ended while she trained: she still gets out');
reset role;
update public.subscriptions set start_date = app.today(:studio), base_end_date = app.today(:studio) + 27 where member_id = (select v::uuid from t_o where k = 'mid') and deleted_at is null;

-- Not sure: inside past the auto check-out time, or closed by it ------------------------------------------------------------------
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select pg_temp.scan();
reset role;
select pg_temp.age(interval '120 minutes');
select test.eq(app.auto_checkout(:studio) >= 1, true, 'the hourly auto check-out closes her visit');
select test.eq((pg_temp.att()).check_out_source, 'auto', 'and marks it as its own');
delete from public.device_operations where device_id = :dev and operation = 'open_door';
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select pg_temp.scan() as which \gset
reset role;
select test.eq((:'which'::jsonb)->>'reason', 'which', 'scanning then, the phone asks: coming in or leaving?');
select test.eq(pg_temp.opens(), 0, 'nothing opens before she answers');
select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan('out')->>'action', 'out', '"I''m leaving": checked out now, door open');
reset role;
select test.eq(((pg_temp.att()).check_out > now() - interval '5 seconds') || '|' || (pg_temp.att()).check_out_source, 'true|qr', 'the real time she left replaces the guess');

-- Staff: out the same way ----------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
insert into t_o select 'sid', app.my_staff_id(:studio)::text;
delete from public.staff_attendance where staff_id = (select v::uuid from t_o where k = 'sid') and date = app.today(:studio);
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'in', 'the owner scans in');
reset role;
update public.staff_attendance set check_in = now() - interval '3 hours' where staff_id = (select v::uuid from t_o where k = 'sid') and date = app.today(:studio);
update public.device_operations set created_at = now() - interval '1 minute' where device_id = :dev;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'out', 'and out at the end of the day');
reset role;
select test.eq((select count(*) from public.staff_attendance where staff_id = (select v::uuid from t_o where k = 'sid') and date = app.today(:studio) and check_out is not null)::int, 1,
  'their day is closed');

update public.members set entry_times = null where phone = '9703188981';
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
update public.biometric_devices set active = false where id = :dev;
select set_config('request.jwt.claim.sub', '', false);
\echo 'door check-out: ok'
