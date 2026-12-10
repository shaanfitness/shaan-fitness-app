-- Database tests: part 38 (the device answers the door QR; the QR follows the client's own entry rule). Runs after 40.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set dev '''7e000000-0000-4000-8000-000000000037'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000052_door_screen.sql
create temp table t_q (k text primary key, v text);
grant all on t_q to anon, authenticated;
insert into t_q select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_q select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_q select 'code', settings->'door'->>'code' from public.studios where id = :studio;
update public.biometric_devices set active = true, last_seen_at = now() where id = :dev;
update public.studios set settings = jsonb_set(settings, '{door}', coalesce(settings->'door', '{}') || '{"device_id": null, "window": true, "near_meters": null}') where id = :studio;
update public.members set entry_times = null where phone = '9703188981';
update public.subscriptions set status = 'live', start_date = app.today(:studio), base_end_date = app.today(:studio) + 27, cancelled_at = null,
  batch_id = (select id from public.batches where name = 'Test now')
where member_id = (select v::uuid from t_q where k = 'mid') and deleted_at is null;
delete from public.attendance where member_id = (select v::uuid from t_q where k = 'mid') and date = app.today(:studio);
delete from public.device_operations where device_id = :dev or operation = 'open_door';
create function pg_temp.set_start(p int) returns void language sql as $$
  update public.batches set start_time = ((now() at time zone 'Asia/Kolkata')::time + make_interval(mins => p))::time,
    end_time = ((now() at time zone 'Asia/Kolkata')::time + make_interval(mins => p + 80))::time where name = 'Test now' $$;
create function pg_temp.scan() returns jsonb language sql as $$ select public.door_check_in(jsonb_build_object('code', (select v from t_q where k = 'code'))) $$;
grant execute on function pg_temp.scan() to authenticated;
create function pg_temp.screen() returns text language sql as $$
  select payload->>'text' from public.device_operations where device_id = '7e000000-0000-4000-8000-000000000037' and operation = 'message' order by created_at desc limit 1 $$;

-- A message line the device understands ------------------------------------------------------------------------------------
select test.eq(app.door_screen(:studio, 'Ravi’s start – 6:15 AM… ✓') is not null, true, 'a message for the screen');
select test.eq(pg_temp.screen(), 'Ravi''s start - 6:15 AM...', 'plain letters only');
select test.eq((select payload->>'line' like E'DATA UPDATE SMS MSG=Ravi''s start - 6:15 AM...\tTAG=253\tUID=9001\tMIN=2\tStartTime=____-__-__ __:__:__'
                from public.device_operations where device_id = :dev and operation = 'message' order by created_at desc limit 1), true,
  'a public message, the same number each time, for 2 minutes');
select test.eq(app.door_screen(:studio, 'Ravi’s start – 6:15 AM… ✓'), null::uuid, 'not the same text twice in 20 seconds');
select test.eq(public.device_poll('ENTRYTIME0001', '{}') like E'%:DATA UPDATE SMS MSG=Ravi''s start - 6:15 AM...\tTAG=253%', true, 'the device gets it on its next call');
select test.eq((select status from public.device_operations where device_id = :dev and operation = 'message' order by created_at desc limit 1), 'sent', 'and it''s marked sent');
update public.device_operations set created_at = now() - interval '2 minutes' where device_id = :dev;
select app.door_screen(:studio, 'Too late to show');
update public.device_operations set created_at = now() - interval '2 minutes' where device_id = :dev and payload->>'text' = 'Too late to show';
select public.device_poll('ENTRYTIME0001', '{}');
select test.eq((select status from public.device_operations where payload->>'text' = 'Too late to show'), 'failed', 'a message the device didn''t ask for within a minute isn''t shown');

select (now() at time zone 'Asia/Kolkata')::time between '04:20' and '19:30' as clock_ok \gset
\if :clock_ok
-- Scanning outside her time: the screen tells her ------------------------------------------------------------------------------
select pg_temp.set_start(180);
select set_config('request.jwt.claim.sub', (select v from t_q where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'reason', 'time', 'outside her time: the app says so');
reset role;
select test.eq(pg_temp.screen() like '%: not your time. Your start is %, entry % to %. The front desk%', true,   -- 100 characters at most: late hours cut the end
  'and the device''s screen tells her too');
-- All day (her own rule): the door opens, and the screen welcomes her --------------------------------------------------------------
update public.members set entry_times = 'all_day' where phone = '9703188981';
select set_config('request.jwt.claim.sub', (select v from t_q where k = 'u'), false);
set role authenticated;
select test.eq((pg_temp.scan()->>'ok')::boolean, true, '"all day" lets her in by the QR any time');
reset role;
select test.eq((select count(*) from public.device_operations where device_id = :dev and operation = 'open_door' and status = 'queued')::int, 1, 'the door opens');
select test.eq(pg_temp.screen() ~ '^Welcome, [A-Za-z]+!$', true, 'and the screen welcomes her');
delete from public.attendance where member_id = (select v::uuid from t_q where k = 'mid') and date = app.today(:studio);
-- Her own "start time" rule holds even with the door's window off ----------------------------------------------------------------
update public.members set entry_times = 'timed' where phone = '9703188981';
update public.studios set settings = jsonb_set(settings, '{door,window}', 'false') where id = :studio;
select test.eq((app.door_time((select v::uuid from t_q where k = 'mid'), :studio)->>'ok')::boolean, false, 'timed: held to her start time');
update public.members set entry_times = null where phone = '9703188981';
select test.eq((app.door_time((select v::uuid from t_q where k = 'mid'), :studio)->>'ok')::boolean, true, 'the gym''s setting: the door''s window (off)');
update public.studios set settings = jsonb_set(settings, '{door,window}', 'true') where id = :studio;
-- The desk lets her in: welcome on the screen ------------------------------------------------------------------------------------
delete from public.device_operations where device_id = :dev;
select set_config('request.jwt.claim.sub', (select v from t_q where k = 'u'), false);
set role authenticated;
insert into t_q select 'req', pg_temp.scan()->>'request';
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(public.door_answer((select v::uuid from t_q where k = 'req'), true)->>'status', 'let_in', 'the desk lets her in');
reset role;
select test.eq(pg_temp.screen() ~ '^Welcome, [A-Za-z]+!$', true, 'the door opens with a welcome');
delete from public.attendance where member_id = (select v::uuid from t_q where k = 'mid') and date = app.today(:studio);
\endif
-- An ended plan: the screen sends her to the desk ------------------------------------------------------------------------------
update public.subscriptions set start_date = app.today(:studio) - 40, base_end_date = app.today(:studio) - 2 where member_id = (select v::uuid from t_q where k = 'mid') and deleted_at is null;
select set_config('request.jwt.claim.sub', (select v from t_q where k = 'u'), false);
set role authenticated;
select test.eq(pg_temp.scan()->>'reason', 'membership', 'her plan ended: the app says so');
reset role;
select test.eq(pg_temp.screen() like '%: your membership isn''t active. Please see the front desk.', true, 'and the screen sends her to the desk');
update public.subscriptions set start_date = app.today(:studio), base_end_date = app.today(:studio) + 27 where member_id = (select v::uuid from t_q where k = 'mid') and deleted_at is null;
update public.biometric_devices set active = false where id = :dev;
select set_config('request.jwt.claim.sub', '', false);
\echo 'door screen: ok'
