-- Database tests: parts 54–55, the entrance and exit QR codes. Runs after 41 (same client and device).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set dev '''7e000000-0000-4000-8000-000000000037'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests put older door functions back; these are the current ones.
\ir ../migrations/20261211000068_door_check_out.sql
\ir ../migrations/20261211000069_door_exit_qr.sql
create temp table t_o (k text primary key, v text);
grant all on t_o to anon, authenticated;
insert into t_o select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_o select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
update public.studios set settings = jsonb_set(settings, '{door}', coalesce(settings->'door', '{}')
  || '{"code": "entrancecode0123456789", "exit_code": "exitcode0123456789ab", "device_id": null, "window": true, "near_meters": null}') where id = :studio;
update public.biometric_devices set active = true, last_seen_at = now() where id = :dev;
update public.members set entry_times = 'all_day' where phone = '9703188981';
update public.subscriptions set status = 'live', start_date = app.today(:studio), base_end_date = app.today(:studio) + 27, cancelled_at = null
where member_id = (select v::uuid from t_o where k = 'mid') and deleted_at is null;
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
delete from public.device_operations where device_id = :dev or operation = 'open_door';
create function pg_temp.scan(p_exit boolean default false) returns jsonb language sql as $$
  select public.door_check_in(jsonb_build_object('code', case when p_exit then 'exitcode0123456789ab' else 'entrancecode0123456789' end)) $$;
grant execute on function pg_temp.scan(boolean) to authenticated;
create function pg_temp.att() returns public.attendance language sql as $$
  select a.* from public.attendance a where a.member_id = (select v::uuid from t_o where k = 'mid') and a.date = app.today('00000000-0000-4000-8000-000000000001')
  order by a.check_in desc limit 1 $$;
create function pg_temp.opens() returns int language sql as $$
  select count(*)::int from public.device_operations where device_id = '7e000000-0000-4000-8000-000000000037' and operation = 'open_door' $$;
create function pg_temp.age(p interval) returns void language sql as $$   -- she came in p ago (and the device has moved on)
  update public.attendance set check_in = now() - p where id = (pg_temp.att()).id;
  update public.device_operations set created_at = now() - interval '1 minute' where device_id = '7e000000-0000-4000-8000-000000000037' $$;
create function pg_temp.me() returns void language sql as $$ select set_config('request.jwt.claim.sub', (select v from t_o where k = 'u'), false) $$;

select test.eq(public.door_info('exitcode0123456789ab')->>'exit', 'true', 'the exit QR is known as the exit');
select test.eq(public.door_info('entrancecode0123456789')->>'exit', 'false', 'and the entrance QR as the entrance');

-- In at the entrance; the entrance never checks out ------------------------------------------------------------------------------
select pg_temp.me(); set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'in', 'she scans the entrance QR: checked in');
select test.eq(pg_temp.scan()->>'action', 'in', 'again (the door was slow): the same entry');
reset role;
select test.eq(pg_temp.opens(), 1, 'the door opens once');
select pg_temp.age(interval '62 minutes');
select pg_temp.me(); set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'in', 'an hour later the entrance QR still only opens the door');
reset role;
select test.eq((pg_temp.att()).check_out, null::timestamptz, 'and doesn''t check her out');

-- Out at the exit, nothing asked ------------------------------------------------------------------------------------------------------
select pg_temp.me(); set role authenticated;
select pg_temp.scan(true) as out1 \gset
reset role;
select test.eq((:'out1'::jsonb)->>'action' || '|' || ((:'out1'::jsonb)->>'minutes') || '|' || ((:'out1'::jsonb)->>'door'), 'out|62|true',
  'the exit QR checks her out, with her minutes, and opens the door');
select test.eq(((pg_temp.att()).check_out > now() - interval '5 seconds') || '|' || (pg_temp.att()).check_out_source, 'true|qr', 'her check-out is recorded');
select test.eq((select payload->>'action' from public.device_operations where device_id = :dev and operation = 'open_door' order by created_at desc limit 1), 'out',
  'the door log knows it was a leaving');
select (pg_temp.att()).check_out as out_at \gset
select pg_temp.me(); set role authenticated;
select test.eq(pg_temp.scan(true)->>'action', 'out', 'scanning the exit again at once: the same exit');
reset role;
select test.eq((pg_temp.att()).check_out, :'out_at'::timestamptz, 'her check-out time stays');

-- Back for her bottle within 15 minutes, by the entrance: in again, whatever the time ----------------------------------------------
update public.attendance set check_out = now() - interval '5 minutes' where id = (pg_temp.att()).id;
update public.members set entry_times = 'timed' where phone = '9703188981';
select pg_temp.me(); set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'back', 'five minutes after leaving she comes back in, even outside her start time');
reset role;
select test.eq(((pg_temp.att()).check_out is null) || '|' || ((pg_temp.att()).door_in_at is not null), 'true|true', 'the visit carries on');
select pg_temp.me(); set role authenticated;
select test.eq(pg_temp.scan(true)->>'action', 'out', 'and out again by the exit');
reset role;
update public.members set entry_times = 'all_day' where phone = '9703188981';

-- Leaving is never held up: an ended plan, or outside her time ------------------------------------------------------------------------
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
select pg_temp.me(); set role authenticated;
select pg_temp.scan();
reset role;
select pg_temp.age(interval '30 minutes');
update public.subscriptions set start_date = app.today(:studio) - 40, base_end_date = app.today(:studio) - 1 where member_id = (select v::uuid from t_o where k = 'mid') and deleted_at is null;
update public.members set entry_times = 'timed' where phone = '9703188981';
select pg_temp.me(); set role authenticated;
select test.eq(pg_temp.scan(true)->>'action', 'out', 'her plan ended while she trained, and it isn''t her time: she still gets out');
reset role;
update public.subscriptions set start_date = app.today(:studio), base_end_date = app.today(:studio) + 27 where member_id = (select v::uuid from t_o where k = 'mid') and deleted_at is null;
update public.members set entry_times = 'all_day' where phone = '9703188981';

-- Closed by the hourly auto check-out while she trained on: the exit gives the real time, no question --------------------------------
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
select pg_temp.me(); set role authenticated;
select pg_temp.scan();
reset role;
select pg_temp.age(interval '120 minutes');
select test.eq(app.auto_checkout(:studio) >= 1, true, 'the hourly auto check-out closes her visit at 90 minutes');
select pg_temp.me(); set role authenticated;
select pg_temp.scan(true) as out2 \gset
reset role;
select test.eq((:'out2'::jsonb)->>'action' || '|' || ((:'out2'::jsonb)->>'minutes'), 'out|120', 'the exit QR checks her out straight away, with her real 120 minutes');
select test.eq((pg_temp.att()).check_out_source, 'qr', 'the real time replaces the guess');

-- No visit today (came in behind someone): the door still opens, nothing is made up ---------------------------------------------------
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
update public.device_operations set created_at = now() - interval '1 minute' where device_id = :dev;
select pg_temp.me(); set role authenticated;
select pg_temp.scan(true) as out3 \gset
reset role;
select test.eq((:'out3'::jsonb)->>'action' || '|' || ((:'out3'::jsonb)->>'door') || '|' || coalesce((:'out3'::jsonb)->>'checked_out_at', 'none'), 'out|true|none',
  'no check-in today: the exit opens the door and records nothing');
select test.eq((select count(*) from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio))::int, 0, 'no visit is invented');

-- Staff: in at the entrance, out at the exit --------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
insert into t_o select 'sid', app.my_staff_id(:studio)::text;
delete from public.staff_attendance where staff_id = (select v::uuid from t_o where k = 'sid') and date = app.today(:studio);
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'in', 'the owner scans in');
reset role;
update public.staff_attendance set check_in = now() - interval '3 hours' where staff_id = (select v::uuid from t_o where k = 'sid') and date = app.today(:studio);
update public.device_operations set created_at = now() - interval '1 minute' where device_id = :dev;
set role authenticated;
select test.eq(pg_temp.scan()->>'action', 'in', 'the entrance QR again: just the door');
select test.eq(pg_temp.scan(true)->>'action', 'out', 'the exit QR: out at the end of the day');
reset role;
select test.eq((select count(*) from public.staff_attendance where staff_id = (select v::uuid from t_o where k = 'sid') and date = app.today(:studio) and check_out is not null)::int, 1,
  'their day is closed');

-- New codes: the exit alone, or both ---------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_door(:studio, '{"new_exit_code": true}') as s1 \gset
reset role;
select test.eq((:'s1'::jsonb)->>'code' || '|' || ((:'s1'::jsonb)->>'exit_code' <> 'exitcode0123456789ab')::text, 'entrancecode0123456789|true', 'a new exit QR leaves the entrance QR alone');
select test.eq(public.door_info('exitcode0123456789ab'), null::jsonb, 'the old exit QR stops working');
set role authenticated;
select public.save_door(:studio, '{"new_code": true}') as s2 \gset
reset role;
select test.eq(((:'s2'::jsonb)->>'code' <> 'entrancecode0123456789') || '|' || ((:'s2'::jsonb)->>'exit_code' <> (:'s1'::jsonb)->>'exit_code') || '|' || length((:'s2'::jsonb)->>'exit_code'),
  'true|true|20', '"New QRs" makes both again');

update public.members set entry_times = null where phone = '9703188981';
delete from public.attendance where member_id = (select v::uuid from t_o where k = 'mid') and date = app.today(:studio);
update public.biometric_devices set active = false where id = :dev;
select set_config('request.jwt.claim.sub', '', false);
\echo 'door check-out: ok'
