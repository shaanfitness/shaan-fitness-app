-- Database tests: part 37 (fingerprint entry by time). A timed client is blocked on the device outside their window and
-- opened for it, stays open while their session is on, the desk's Block User stands, "all day" opens them at once, the
-- morning check leaves timed clients alone outside their time, and a timed client let in outside it is reported.
-- Runs after 34 (Anitha and the "Test now" batch).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set dev '''7e000000-0000-4000-8000-000000000037'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000051_entry_times.sql
create temp table t_e (k text primary key, v text);
grant all on t_e to anon, authenticated;
insert into t_e select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_e select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_e select 'pin', app.device_pin(m) from public.members m where m.phone = '9703188981';

-- Her plan is live, on the "Test now" batch (every day), and she's on the studio's device with a fingerprint.
update public.subscriptions set status = 'live', start_date = app.today(:studio), base_end_date = app.today(:studio) + 27, cancelled_at = null,
  batch_id = (select id from public.batches where name = 'Test now')
where member_id = (select v::uuid from t_e where k = 'mid') and deleted_at is null;
update public.biometric_devices set active = false where studio_id = :studio;
insert into public.biometric_devices (id, studio_id, serial, name, created_at, expiry_rule, last_seen_at) values (:dev, :studio, 'ENTRYTIME0001', 'Front door', now() - interval '2 days', true, now());
insert into public.device_users (device_id, studio_id, pin, name, fingers, on_device, blocked)
values (:dev, :studio, (select v from t_e where k = 'pin'), 'Anitha', '{"6": {"size": 8, "valid": 1, "tmp": "QUJDREVGR0g="}}', true, false);
delete from public.attendance where member_id = (select v::uuid from t_e where k = 'mid') and date = app.today(:studio);
delete from public.device_commands where member_id = (select v::uuid from t_e where k = 'mid');
update public.studios set settings = jsonb_set(settings, '{biometric,entry_times}', '"all_day"') where id = :studio;

-- Her start time, p minutes from now (the "Test now" batch, as in test 34).
create function pg_temp.at_minutes(p int) returns time language sql as $$
  select ((now() at time zone 'Asia/Kolkata')::time + make_interval(mins => p))::time $$;
create function pg_temp.set_start(p int) returns void language sql as $$
  update public.batches set start_time = pg_temp.at_minutes(p),
    end_time = case when pg_temp.at_minutes(p) + interval '80 minutes' > pg_temp.at_minutes(p) then pg_temp.at_minutes(p) + interval '80 minutes' else '23:59'::time end
  where name = 'Test now' $$;

-- The device takes what it is sent and says it's done.
create function pg_temp.device_runs() returns text language plpgsql as $$
declare v_out text; v_no text; v_body text := '';
begin
  v_out := public.device_poll('ENTRYTIME0001', '{}');
  for v_no in select distinct split_part(split_part(l, ':', 2), '.', 1) from unnest(string_to_array(v_out, E'\n')) l where l like 'C:%' loop
    v_body := v_body || 'ID=' || v_no || '&Return=0&CMD=DATA' || E'\n';
  end loop;
  perform public.device_report('ENTRYTIME0001', v_body);
  return (select case when blocked then 'blocked' else 'open' end from public.device_users where device_id = '7e000000-0000-4000-8000-000000000037'
          and pin = (select v from t_e where k = 'pin'));
end $$;
create function pg_temp.last_cmd() returns text language sql as $$
  select command || ':' || coalesce(reason, '-') || ':' || status from public.device_commands
  where member_id = (select v::uuid from t_e where k = 'mid') order by cmd_no desc limit 1 $$;

select test.eq(app.entry_timed((select v::uuid from t_e where k = 'mid')), false, 'the gym''s setting is all day');
select test.eq((select count(*) from public.device_commands where member_id = (select v::uuid from t_e where k = 'mid'))::int, 0, 'nothing to do all day');
select test.eq(app.default_biometric_settings()->>'entry_times', 'all_day', 'all day unless the owner chooses');

select (now() at time zone 'Asia/Kolkata')::time between '04:20' and '19:30' as clock_ok \gset
\if :clock_ok
-- Timed, with her start in 3 hours: blocked now ------------------------------------------------------------------------------
select pg_temp.set_start(180);
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.set_entry_times((select v::uuid from t_e where k = 'mid'), 'timed')->>'timed')::boolean, true, 'the desk sets her to her start time');
reset role;
select test.eq(pg_temp.last_cmd(), 'block:time:queued', 'outside her time: a block goes to the device at once');
select test.eq(pg_temp.device_runs(), 'blocked', 'and the device blocks her');
select test.eq(app.device_entry_tick(), 0, 'the minute check has nothing more to do');
-- Her window opens (start in 18 minutes: the door's 15 minutes plus 5 for the device) ----------------------------------------
select pg_temp.set_start(18);
select test.eq(app.device_entry_tick(), 1, 'her time: one command');
select test.eq(pg_temp.last_cmd(), 'unblock:time:queued', 'an unblock');
select test.eq(pg_temp.device_runs(), 'open', 'the device lets her in');
-- After her window, with a session on: still open; after it, blocked -----------------------------------------------------------
select pg_temp.set_start(-40);
insert into public.attendance (studio_id, member_id, date, check_in, status, source, batch_id)
values (:studio, (select v::uuid from t_e where k = 'mid'), app.today(:studio), now() - interval '30 minutes', 'present', 'biometric', (select id from public.batches where name = 'Test now'));
select test.eq(app.device_entry_tick(), 0, 'during the session she started, she stays open');
delete from public.attendance where member_id = (select v::uuid from t_e where k = 'mid') and date = app.today(:studio);
select test.eq(app.device_entry_tick(), 1, 'when it''s over, she''s blocked');
select test.eq(pg_temp.device_runs(), 'blocked', 'on the device');
-- A change the device never got that isn't wanted any more isn't sent ------------------------------------------------------
select pg_temp.set_start(10);
select app.device_entry_tick();
update public.device_commands set created_at = now() - interval '5 minutes' where member_id = (select v::uuid from t_e where k = 'mid') and status = 'queued';
select pg_temp.set_start(-40);
select app.device_entry_tick();
select test.eq((select status || ':' || result from public.device_commands where member_id = (select v::uuid from t_e where k = 'mid') and command = 'unblock' order by cmd_no desc limit 1),
  'failed:Not sent: no longer needed', 'an unblock queued while the device was away, after her time: not sent');
-- The morning check doesn't open her outside her time ------------------------------------------------------------------------
select app.device_access_check(:studio);
select test.eq(pg_temp.last_cmd(), 'unblock:time:failed', 'the morning check leaves her blocked outside her time');
-- All day: open at once -------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.set_entry_times((select v::uuid from t_e where k = 'mid'), 'all_day')->>'timed')::boolean, false, 'the desk sets her to all day');
reset role;
select test.eq(pg_temp.last_cmd(), 'unblock:time:queued', 'and she''s unblocked at once');
select test.eq(pg_temp.device_runs(), 'open', 'on the device');
-- The desk's Block User stands -------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.set_entry_times((select v::uuid from t_e where k = 'mid'), 'gym');
insert into public.device_commands (studio_id, member_id, command, method) values (:studio, (select v::uuid from t_e where k = 'mid'), 'block', 'finger');
reset role;
select test.eq(pg_temp.device_runs(), 'blocked', 'the desk blocks her by hand');
update public.device_commands set created_at = now() - interval '4 hours' where member_id = (select v::uuid from t_e where k = 'mid');
update public.studios set settings = jsonb_set(settings, '{biometric,entry_times}', '"timed"') where id = :studio;
select pg_temp.set_start(5);
select test.eq(app.device_entry_tick(), 0, 'in her time, the minute check doesn''t undo the desk''s block');
select test.eq(app.device_access_check(:studio), 0, 'nor does the morning check');
-- The status for her profile --------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select (s->>'timed') || '|' || coalesce(s->>'rule', 'gym') || '|' || (s->'devices'->0->>'kind') || '|' || (s->'window' is not null)
                from public.entry_status((select v::uuid from t_e where k = 'mid')) s), 'true|gym|desk|true', 'the profile shows her rule, the desk''s block and her window');
reset role;
-- A client can't change it --------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_e where k = 'u'), false);
set role authenticated;
select test.fails($$select public.set_entry_times((select id from public.members where phone = '9703188981'), 'all_day')$$, 'change a client''s entry times', 'not the client');
reset role;
-- Let in outside her time (the device hadn't the change): the desk is told -------------------------------------------------------
select pg_temp.set_start(180);
delete from public.staff_alerts where member_id = (select v::uuid from t_e where k = 'mid') and kind = 'door';
insert into public.device_punches (studio_id, device_id, pin, punched_at, member_id, result)
values (:studio, :dev, (select v from t_e where k = 'pin'), now(), (select v::uuid from t_e where k = 'mid'), 'check_in');
select test.eq((select count(*) from public.staff_alerts where member_id = (select v::uuid from t_e where k = 'mid') and kind = 'door'
                and title like '% came in outside their time' and body like 'By fingerprint at %The device hadn''t been told to block them yet.')::int, 1,
  'a timed client let in outside her time: the desk gets a notice');
select pg_temp.set_start(5);
insert into public.device_punches (studio_id, device_id, pin, punched_at, member_id, result)
values (:studio, :dev, (select v from t_e where k = 'pin'), now() + interval '1 second', (select v::uuid from t_e where k = 'mid'), 'check_in');
select test.eq((select count(*) from public.staff_alerts where member_id = (select v::uuid from t_e where k = 'mid') and kind = 'door')::int, 1, 'in her time: no notice');
\endif
update public.studios set settings = jsonb_set(settings, '{biometric,entry_times}', '"all_day"') where id = :studio;
update public.members set entry_times = null where phone = '9703188981';
update public.biometric_devices set active = false where id = :dev;
select set_config('request.jwt.claim.sub', '', false);
\echo 'entry times: ok'
