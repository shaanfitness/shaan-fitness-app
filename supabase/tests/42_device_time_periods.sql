-- Database tests: part 39 (entry times by the device's own time periods; no messages on the device's screen). Runs after 41.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set dev '''7e000000-0000-4000-8000-000000000037'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000053_device_time_periods.sql
create temp table t_p (k text primary key, v text);
grant all on t_p to anon, authenticated;
insert into t_p select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_p select 'pin', app.device_pin(m) from public.members m where m.phone = '9703188981';
insert into t_p select 'batch', id::text from public.batches where name = 'Test now';
update public.biometric_devices set active = true, last_seen_at = now() where id = :dev;
update public.members set entry_times = null where phone = '9703188981';
update public.subscriptions set status = 'live', start_date = app.today(:studio), base_end_date = app.today(:studio) + 27, cancelled_at = null,
  batch_id = (select v::uuid from t_p where k = 'batch')
where member_id = (select v::uuid from t_p where k = 'mid') and deleted_at is null;
delete from public.device_commands where member_id = (select v::uuid from t_p where k = 'mid');
delete from public.device_time_periods;
update public.device_users set blocked = false, on_device = true where device_id = :dev;
create function pg_temp.device_runs() returns text language plpgsql as $$
declare v_out text; v_no text; v_body text := '';
begin
  v_out := public.device_poll('ENTRYTIME0001', '{}');
  insert into t_p values ('sent', v_out) on conflict (k) do update set v = excluded.v;
  for v_no in select distinct split_part(split_part(l, ':', 2), '.', 1) from unnest(string_to_array(v_out, E'\n')) l where l like 'C:%' loop
    v_body := v_body || 'ID=' || v_no || '&Return=0&CMD=DATA' || E'\n';
  end loop;
  perform public.device_report('ENTRYTIME0001', v_body);
  return (select coalesce(tz, '?') from public.device_users where device_id = '7e000000-0000-4000-8000-000000000037' and pin = (select v from t_p where k = 'pin'));
end $$;

-- The device tells the app each person's group and time period ----------------------------------------------------------------
select public.device_upload('ENTRYTIME0001', 'OPERLOG',
  'USER PIN=' || (select v from t_p where k = 'pin') || E'\tName=Anitha\tPri=0\tPasswd=\tCard=\tGrp=1\tTZ=0001000300000000\tVerify=-1' || E'\n'
  || 'FP PIN=' || (select v from t_p where k = 'pin') || E'\tFID=6\tSize=8\tValid=1\tTMP=QUJDREVGR0g=' || E'\n', '500');
-- A second client on her start time, also on period 3 (the device needs two agreeing to learn it).
insert into t_p select 'm2', s.member_id::text from public.subscriptions s join public.members m on m.id = s.member_id and m.deleted_at is null
where s.studio_id = :studio and s.status = 'live' and s.deleted_at is null and s.cancelled_at is null and s.member_id <> (select v::uuid from t_p where k = 'mid')
  and app.device_pin(m) is not null order by s.created_at limit 1;
update public.subscriptions set batch_id = (select v::uuid from t_p where k = 'batch')
where member_id = (select v::uuid from t_p where k = 'm2') and status = 'live' and deleted_at is null;
select public.device_upload('ENTRYTIME0001', 'OPERLOG', 'USER PIN=' || (select app.device_pin(m) from public.members m where m.id = (select v::uuid from t_p where k = 'm2'))
  || E'\tName=Second\tPri=0\tPasswd=\tCard=\tGrp=1\tTZ=0001000300000000\tVerify=-1\n', '501');
select test.eq((select grp || '|' || tz from public.device_users where device_id = :dev and pin = (select v from t_p where k = 'pin')), '1|0001000300000000',
  'the app keeps her group and time period as the device has them');
select test.eq(app.default_biometric_settings()->>'entry_times', 'timed', 'the default: only around each client''s start time');
select test.eq((select settings->'biometric'->>'entry_times' from public.studios where id = :studio), 'timed', 'and the gym is on it');
select test.eq(app.entry_timed((select v::uuid from t_p where k = 'mid')), true, 'so she follows her start time');

-- Learned from the device: her start time uses time period 3 -----------------------------------------------------------------------
select test.eq(app.device_entry_tick(), 0, 'she has it: nothing to send');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select (x->>'learned_no') || '|' || coalesce(x->>'set_no', '-') || '|' || (x->>'source') || '|' || ((x->>'clients')::int >= 1)
                from jsonb_array_elements(public.device_time_periods_list(:studio)) x where x->>'batch_id' = (select v from t_p where k = 'batch')),
  '3|3|device|true', 'Time periods: her start time uses period 3 on the device, learned and kept');
reset role;
select test.eq(app.device_tz_for((select v::uuid from t_p where k = 'mid'), :studio), '0001000300000000', 'she should have period 3');

-- All day: the device gets the group's (all day), and keeps her fingerprints --------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.set_entry_times((select v::uuid from t_p where k = 'mid'), 'all_day')->'devices'->0->>'pending'), 'sync', 'the desk sets her to all day: a user update');
reset role;
select test.eq(pg_temp.device_runs(), '0000000000000000', 'the device takes it');
select test.eq((select v from t_p where k = 'sent') like E'%DATA UPDATE USERINFO PIN=%\tGrp=1\tTZ=0000000000000000\tVerify=0\tViceCard=%', true, 'as a user update with the group''s time period');
select test.eq((select v from t_p where k = 'sent') like '%DELETE%', false, 'nobody is taken off the device');
-- Back to the gym's setting: period 3 again.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.set_entry_times((select v::uuid from t_p where k = 'mid'), 'gym');
reset role;
select test.eq(pg_temp.device_runs(), '0001000300000000', 'back to her start time: period 3');
-- The owner picks period 5 for her start time ----------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select x->>'set_no' from jsonb_array_elements(public.save_device_time_period(:studio, (select v::uuid from t_p where k = 'batch'), 5)) x
                where x->>'batch_id' = (select v from t_p where k = 'batch')), '5', 'the owner sets period 5');
reset role;
select test.eq(pg_temp.device_runs(), '0001000500000000', 'her time period on the device follows');
select test.fails($$select public.save_device_time_period('00000000-0000-4000-8000-000000000001', (select id from public.batches where name = 'Test now'), 51)$$,
  'A time period on the device is 1 to 50', 'a period is 1 to 50');
-- Re-Add keeps her time period ------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into public.device_commands (studio_id, member_id, command, method) values (:studio, (select v::uuid from t_p where k = 'mid'), 're_add', 'finger');
reset role;
select test.eq(pg_temp.device_runs(), '0001000500000000', 'Re-Add User');
select test.eq((select v from t_p where k = 'sent') like E'%TZ=0001000500000000%DATA UPDATE FINGERTMP%', true, 'sends her with period 5 and her fingerprint');
-- A start time with no period on the device and none set: what the device has stays -----------------------------------------------
insert into public.batches (studio_id, name, start_time, end_time, days, capacity) values (:studio, 'Test unmapped', '09:00', '10:00', '{1,2,3,4,5,6,7}', 10);
update public.subscriptions set batch_id = (select id from public.batches where name = 'Test unmapped') where member_id = (select v::uuid from t_p where k = 'mid') and deleted_at is null;
select test.eq(app.device_tz_for((select v::uuid from t_p where k = 'mid'), :studio), null::text, 'a start time with no period: unknown');
select test.eq(app.device_entry_tick(), 0, 'so nothing is sent');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.entry_status((select v::uuid from t_p where k = 'mid'))->>'period_missing')::boolean, true, 'her profile says her start time needs a period');
reset role;
update public.subscriptions set batch_id = (select v::uuid from t_p where k = 'batch') where member_id = (select v::uuid from t_p where k = 'mid') and deleted_at is null;
-- Anyone part 37 took off the device for their time comes back ----------------------------------------------------------------------
update public.device_commands set created_at = now() - interval '4 hours' where member_id = (select v::uuid from t_p where k = 'mid');   -- the desk's Re-Add was hours ago
update public.device_users set blocked = true, on_device = false where device_id = :dev and pin = (select v from t_p where k = 'pin');
insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason, status, done_at)
values (:studio, :dev, (select v::uuid from t_p where k = 'mid'), 'block', (select v from t_p where k = 'pin'), 'time', 'done', now());
select test.eq(app.device_entry_tick(), 1, 'blocked for her time by part 37: one command');
select test.eq(pg_temp.device_runs(), '0001000500000000', 'she''s back on the device with her period');
select test.eq((select blocked from public.device_users where device_id = :dev and pin = (select v from t_p where k = 'pin')), false, 'not blocked');
-- No messages on the screen -----------------------------------------------------------------------------------------------------------
select test.eq(app.door_screen(:studio, 'Hello'), null::uuid, 'no messages on the device''s screen');
select test.eq((select count(*) from public.device_operations where operation = 'message' and status = 'queued')::int, 0, 'none waiting');
-- The device is asked to send its users again, once.
select test.eq((select count(*) from public.device_operations where device_id = :dev and operation = 'reset_op_stamp' and status = 'queued')::int <= 1, true, 'Reset OP Stamp, once');

delete from public.device_time_periods;
update public.biometric_devices set active = false where id = :dev;
select set_config('request.jwt.claim.sub', '', false);
\echo 'device time periods: ok'
