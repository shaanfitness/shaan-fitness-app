-- Database tests: part 49 (the device's own log: the exit button, the menu and settings). Runs after 40 (its device).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set dev '''7e000000-0000-4000-8000-000000000037'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261210000063_device_log.sql
update public.biometric_devices set active = true, last_seen_at = now() where id = :dev;
delete from public.device_events where device_id = :dev;
insert into public.device_users (device_id, studio_id, pin, name, on_device, updated_at)
values (:dev, :studio, '1', 'Front desk admin', true, now()) on conflict (device_id, pin) do update set name = excluded.name;

-- The device sends its log: two exit-button presses, the menu opened by admin 1, a setting changed, a person and a finger.
select public.device_upload('ENTRYTIME0001', 'OPERLOG',
  'OPLOG 53' || E'\t0\t' || to_char(now() at time zone 'Asia/Kolkata' - interval '2 days', 'YYYY-MM-DD HH24:MI:SS') || E'\t0\t0\t0\t0' || E'\n'
  || 'OPLOG 53' || E'\t0\t' || to_char(now() at time zone 'Asia/Kolkata' - interval '1 day', 'YYYY-MM-DD HH24:MI:SS') || E'\t0\t0\t0\t0' || E'\n'
  || 'OPLOG 4' || E'\t1\t' || to_char(now() at time zone 'Asia/Kolkata' - interval '3 hours', 'YYYY-MM-DD HH24:MI:SS') || E'\t0\t0\t0\t0' || E'\n'
  || 'OPLOG 5' || E'\t1\t' || to_char(now() at time zone 'Asia/Kolkata' - interval '3 hours' + interval '1 minute', 'YYYY-MM-DD HH24:MI:SS') || E'\t12\t0\t0\t0' || E'\n'
  || 'OPLOG 99' || E'\tbad line' || E'\n'
  || E'USER PIN=777\tName=Log test\tPri=0\tPasswd=\tCard=\tGrp=1\tTZ=0000000000000000' || E'\n', '900');
select test.eq((select count(*)::int from public.device_events where device_id = :dev), 4, 'four log lines kept; a broken one skipped');
select test.eq((select count(*)::int from public.device_users where device_id = :dev and pin = '777'), 1, 'people in the same upload are still kept');
-- Reset OP Stamp: the device sends the same log again; nothing doubles.
select public.device_upload('ENTRYTIME0001', 'OPERLOG',
  'OPLOG 53' || E'\t0\t' || to_char(now() at time zone 'Asia/Kolkata' - interval '1 day', 'YYYY-MM-DD HH24:MI:SS') || E'\t0\t0\t0\t0' || E'\n', '900');
select test.eq((select count(*)::int from public.device_events where device_id = :dev), 4, 'the same log sent again doesn''t double');
select test.eq((select objs::text from public.device_events where device_id = :dev and code = 5), '{12,0,0,0}', 'the setting''s details are kept');

-- The desk reads it, with the admin's name; others can't.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select string_agg(code::text || ':' || coalesce(admin_name, '-'), ',' order by at desc) from public.device_log(:dev, 10)),
  '5:Front desk admin,4:Front desk admin,53:-,53:-', 'the log, newest first, with who opened the menu');
select test.eq((select (s->>'exit_7d')::int = 2 and (s->>'exit_last')::timestamptz > now() - interval '25 hours' and (s->>'settings_last')::timestamptz > now() - interval '4 hours'
                from public.device_log_summary(:dev) s), true, 'the summary: exit button twice this week, settings changed today');
select test.eq((select count(*)::int from public.device_events where device_id = :dev), 4, 'the desk can read the log');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000003', false);   -- a coach, not the desk
set role authenticated;
select test.eq((select count(*)::int from public.device_log('7e000000-0000-4000-8000-000000000037', 10)), 0, 'someone who isn''t the desk gets nothing');
reset role;
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select test.fails($$select * from public.device_log('7e000000-0000-4000-8000-000000000037', 10)$$, 'permission', 'the public can''t call it');
reset role;
