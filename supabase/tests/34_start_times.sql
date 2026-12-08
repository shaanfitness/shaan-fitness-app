-- Database tests: start times (part 29). The reminder before a session starts; the door QR only around the client's
-- start time, and the front desk letting them in at another time; moving to another start time with the same price;
-- "we miss you" after three missed training days; only Day Club and coaching on sale. Runs after 30–33.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Old general plans, to see them taken off sale (and coaching kept).
insert into public.plans (studio_id, name, kind, tenure_value, tenure_unit, price, show_in_app) values
  (:studio, 'Test Signature 1 Month', 'gym', 1, 'months', 2999, true),
  (:studio, 'Test Strengthening 3 Months', 'gym', 3, 'months', 3999, true),
  (:studio, 'Test Advanced Training 1 Month', 'gym', 1, 'months', 5999, true);
\ir ../migrations/20261208000043_start_times.sql
create temp table t_s (k text primary key, v text);
grant all on t_s to anon, authenticated;

-- Only Day Club and coaching on sale ------------------------------------------------------------------------------------
select test.eq((select string_agg(p->>'code', ',' order by p->>'code') from jsonb_array_elements(public.booking_catalog(null)->'programs') p),
  'advanced,dayclub,elite,vip', 'the website sells Day Club and the coaching programs only');
select test.eq((select count(*) from public.online_slots where program = 'club5am' and active)::int, 0, 'the 5AM Club''s start time is off');
select test.eq((select string_agg(name || ':' || active || ':' || show_in_app, ',' order by name) from public.plans where name like 'Test %'),
  'Test Advanced Training 1 Month:true:true,Test Signature 1 Month:false:false,Test Strengthening 3 Months:false:false',
  'old general plans are off the app and the desk list; coaching stays');
select test.eq((select count(*) from public.online_slots where active and batch_id is null)::int, 0, 'every start time on sale has its batch');

-- The client: Anitha (from test 29), on Day Club at 11:30 AM for 28 days from today ------------------------------------
insert into t_s select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_s select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_s select 'code', settings->'door'->>'code' from public.studios where id = :studio;
insert into t_s select 'tz_now', to_char(now() at time zone 'Asia/Kolkata', 'HH24:MI');
insert into t_s select 's' || to_char(start_time, 'HH24MI'), id::text from public.online_slots where program = 'dayclub' and studio_id = :studio;
update public.subscriptions set deleted_at = now()
where member_id = (select v::uuid from t_s where k = 'mid') and id <> (select id from public.subscriptions where member_id = (select v::uuid from t_s where k = 'mid')
                                                                         and deleted_at is null order by created_at limit 1);
insert into t_s select 'sub', id::text from public.subscriptions where member_id = (select v::uuid from t_s where k = 'mid') and deleted_at is null;
update public.subscriptions set status = 'live', start_date = app.today(:studio), base_end_date = app.today(:studio) + 27, time_options = null,
  batch_id = app.slot_batch((select v::uuid from t_s where k = 's1130')), sessions_total = null
where id = (select v::uuid from t_s where k = 'sub');
select test.eq((select time_options from public.subscriptions where id = (select v::uuid from t_s where k = 'sub')),
  array[(select v::uuid from t_s where k = 's1130'), (select v::uuid from t_s where k = 's1200'), (select v::uuid from t_s where k = 's1400')],
  'sold at ₹999 a month: 11:30 AM, 12 noon and 2 PM are the times it can move between');
delete from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio);

-- A start time near now, for the door and the reminder (a batch of her own, every day).
create function pg_temp.at_minutes(p int) returns time language sql as $$
  select ((now() at time zone 'Asia/Kolkata')::time + make_interval(mins => p))::time $$;
insert into public.batches (studio_id, name, start_time, end_time, days, capacity)
values (:studio, 'Test now', '06:00', '07:00', '{1,2,3,4,5,6,7}', 10);
insert into t_s select 'bnow', id::text from public.batches where name = 'Test now';
create function pg_temp.set_start(p int) returns void language sql as $$
  update public.batches set start_time = pg_temp.at_minutes(p),
    end_time = case when pg_temp.at_minutes(p) + interval '80 minutes' > pg_temp.at_minutes(p) then pg_temp.at_minutes(p) + interval '80 minutes' else '23:59'::time end
  where name = 'Test now';
  update public.subscriptions set batch_id = (select id from public.batches where name = 'Test now'), time_options = '{}'
  where member_id = (select m.id from public.members m where m.phone = '9703188981') and deleted_at is null $$;

-- The usual times keep this test away from midnight; around it, only the parts that don't depend on the clock run.
select (now() at time zone 'Asia/Kolkata')::time between '00:20' and '20:20' as clock_ok \gset
\if :clock_ok
-- "Your session starts soon" ----------------------------------------------------------------------------------------------
select pg_temp.set_start(20);
select app.run_start_reminders() >= 1;
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_s where k = 'mid') and title = 'Your session starts soon')::int, 1,
  '30 minutes before her start time: a notice in the app');
select test.eq((select scope || '|' || (body like '%your session today starts at%') || '|' || (body like '%Scan the door QR between%')
                from public.messages where member_id = (select v::uuid from t_s where k = 'mid') and dedupe_key like 'start:%'), 'website|true|true',
  'and a WhatsApp with the door times');
select app.run_start_reminders() >= 0;
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_s where k = 'mid') and title = 'Your session starts soon')::int, 1,
  'only once a day');

-- The door: only around the start time ---------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
insert into t_s select 'r1', public.door_check_in(jsonb_build_object('code', (select v from t_s where k = 'code')))::text;
reset role;
select test.eq((select v::jsonb->>'reason' || '|' || (v::jsonb->>'today') || '|' || (v::jsonb->>'start' = app.clock_text(pg_temp.at_minutes(20)))
                from t_s where k = 'r1'), 'time|true|true', '20 minutes early: not her time yet, with her start time');
select test.eq((select count(*) from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio))::int, 0,
  'not checked in');
select test.eq((select kind || '|' || (ref_id::text = (select v::jsonb->>'request' from t_s where k = 'r1')) from public.staff_alerts
                where member_id = (select v::uuid from t_s where k = 'mid') and kind = 'door' and done_at is null), 'door|true', 'the front desk is told she is at the door');
-- The desk sees her waiting and lets her in.
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((public.door_waiting(:studio)->0->>'id'), (select v::jsonb->>'request' from t_s where k = 'r1'), 'the desk sees who is waiting');
insert into t_s select 'a1', public.door_answer((select (v::jsonb->>'request')::uuid from t_s where k = 'r1'), true)::text;
reset role;
select test.eq((select v::jsonb->>'status' || '|' || (v::jsonb->>'door') from t_s where k = 'a1'), 'let_in|true', 'let in: the door opens');
select test.eq((select count(*) || '|' || min(source) || '|' || (min(marked_by::text) is not null)
                from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio)), '1|manual|true',
  'and she is checked in, by the desk');
select test.eq((select count(*) from public.staff_alerts where member_id = (select v::uuid from t_s where k = 'mid') and kind = 'door' and done_at is null)::int, 0,
  'the notification closes');
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
select test.eq(public.door_request_status((select (v::jsonb->>'request')::uuid from t_s where k = 'r1'))->>'status', 'let_in', 'her phone sees she was let in');
select test.eq((public.door_check_in(jsonb_build_object('code', (select v from t_s where k = 'code')))->>'ok')::boolean, true,
  'back in during her session: yes');
reset role;

-- Inside the window (10 minutes before the start): straight in.
delete from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio);
update public.device_operations set created_at = created_at - interval '1 minute' where operation = 'open_door';
select pg_temp.set_start(10);
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
select test.eq((public.door_check_in(jsonb_build_object('code', (select v from t_s where k = 'code')))->>'ok')::boolean, true, '10 minutes before her start: in');
reset role;
select test.eq((select string_agg(source, ',') from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio)), 'qr',
  'checked in from the QR');
-- 3 hours later than now: no; the desk says no.
delete from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio);
update public.device_operations set created_at = created_at - interval '1 minute' where operation = 'open_door';
update public.door_requests set created_at = created_at - interval '11 minutes';
select pg_temp.set_start(180);
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
insert into t_s select 'r2', public.door_check_in(jsonb_build_object('code', (select v from t_s where k = 'code')))::text;
reset role;
select test.eq((select v::jsonb->>'reason' from t_s where k = 'r2'), 'time', 'three hours early: not her time');
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq(public.door_answer((select (v::jsonb->>'request')::uuid from t_s where k = 'r2'), false)->>'status', 'declined', 'the desk can say no');
reset role;
select test.eq((select count(*) from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio))::int, 0, 'not checked in');
-- With the window off: any time.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails($$select public.save_door('00000000-0000-4000-8000-000000000001', '{"late_minutes": 200}')$$, '5 to 90', 'late minutes are checked');
select (public.save_door(:studio, '{"window": false}')->>'window') = 'false';
reset role;
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
select test.eq((public.door_check_in(jsonb_build_object('code', (select v from t_s where k = 'code')))->>'ok')::boolean, true, 'window off: in at any time');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select (public.save_door(:studio, '{"window": true}')->>'window') = 'true';
reset role;
\endif
select test.eq(app.batch_is_window(app.slot_batch((select id from public.online_slots where studio_id = :studio and program = 'elite' order by start_time limit 1))), true,
  'an Elite window counts as a coaching window (in until 30 minutes before it closes)');
select test.eq(app.batch_is_window((select v::uuid from t_s where k = 'bnow')), false, 'a Day Club time does not');

-- Moving to another start time -------------------------------------------------------------------------------------------
delete from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio);
update public.subscriptions set batch_id = app.slot_batch((select v::uuid from t_s where k = 's1130')), time_options = null
where id = (select v::uuid from t_s where k = 'sub');
-- A later price change: 11 AM costs ₹999 now, but didn't when she bought.
update public.online_slots set prices = prices || '{"1m": 999}' where id = (select v::uuid from t_s where k = 's1100');
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
select test.eq((select string_agg((o->>'start') || ':' || coalesce(o->>'current', ''), ',') from jsonb_array_elements(public.my_times()->'options') o),
  '11:30:true,12:00:false,14:00:false', 'her app offers the times that cost the same when she bought');
select test.eq((select (o->>'left')::int from jsonb_array_elements(public.my_times()->'options') o where o->>'start' = '12:00'), 10, 'with the seats left');
select test.fails(format($$select public.change_my_time(%L)$$, (select v from t_s where k = 's1100')),
  'different price', '11 AM costs the same only now: through the front desk');
select test.fails(format($$select public.change_my_time(%L)$$, (select v from t_s where k = 's1000')),
  'different price', '10 AM costs more: through the front desk');
reset role;
insert into public.attendance (studio_id, member_id, date, check_in, source, status) values (:studio, (select v::uuid from t_s where k = 'mid'), app.today(:studio), now(), 'manual', 'present');
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
select test.fails(format($$select public.change_my_time(%L)$$, (select v from t_s where k = 's1200')),
  'from tomorrow', 'trained today: from tomorrow');
reset role;
delete from public.attendance where member_id = (select v::uuid from t_s where k = 'mid') and date = app.today(:studio);
update public.online_slots set restricted = true where id = (select v::uuid from t_s where k = 's1400');
insert into t_s select 'taken1200', app.slot_taken((select v::uuid from t_s where k = 's1200'), app.today(:studio), app.today(:studio) + 27)::text;
insert into t_s select 'taken1130', app.slot_taken((select v::uuid from t_s where k = 's1130'), app.today(:studio), app.today(:studio) + 27)::text;
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'u'), false);
set role authenticated;
select test.fails(format($$select public.change_my_time(%L)$$, (select v from t_s where k = 's1400')),
  'full', 'a full time can''t be chosen');
select test.eq((public.change_my_time((select v::uuid from t_s where k = 's1200'))->>'start'), '12:00', 'she moves to 12 noon');
reset role;
update public.online_slots set restricted = false where id = (select v::uuid from t_s where k = 's1400');
select test.eq((select batch_id = (select batch_id from public.online_slots where id = (select v::uuid from t_s where k = 's1200'))
                from public.subscriptions where id = (select v::uuid from t_s where k = 'sub')), true, 'her plan is on the 12 noon batch now');
select test.eq((select count(*) from public.batch_members where member_id = (select v::uuid from t_s where k = 'mid')
                and batch_id = (select batch_id from public.online_slots where id = (select v::uuid from t_s where k = 's1130')))::int, 0, 'and off 11:30');
select test.eq((select from_text || ' > ' || to_text from public.time_changes where member_id = (select v::uuid from t_s where k = 'mid')), '11:30 AM > 12:00 PM',
  'the change is kept');
select test.eq((select count(*) from public.staff_alerts where member_id = (select v::uuid from t_s where k = 'mid') and kind = 'time')::int, 1, 'and the desk is told');
select test.eq((app.slot_taken((select v::uuid from t_s where k = 's1200'), app.today(:studio), app.today(:studio) + 27) - (select v::int from t_s where k = 'taken1200'))
             || '|' || (app.slot_taken((select v::uuid from t_s where k = 's1130'), app.today(:studio), app.today(:studio) + 27) - (select v::int from t_s where k = 'taken1130')),
  '1|-1', 'her seat moved with her');
update public.online_slots set prices = prices || '{"1m": 1199}' where id = (select v::uuid from t_s where k = 's1100');

-- "We miss you" ------------------------------------------------------------------------------------------------------------
select extract(isodow from app.today(:studio)) <> 7 as open_today \gset
\if :open_today
update public.studios set settings = jsonb_set(settings, '{door,miss_you_from}', to_jsonb(app.today(:studio) - 60)) where id = :studio;
update public.subscriptions set start_date = app.today(:studio) - 30, base_end_date = app.today(:studio) + 27 where id = (select v::uuid from t_s where k = 'sub');
delete from public.attendance where member_id = (select v::uuid from t_s where k = 'mid');
-- She last came on the day that leaves exactly 3 training days (Monday to Saturday) missed before today.
insert into t_s select 'last3', (select d::date from generate_series(app.today(:studio) - 10, app.today(:studio) - 1, interval '1 day') d
  where app.missed_days(:studio, '{1,2,3,4,5,6}', d::date, app.today(:studio)) = 3 and extract(isodow from d) <> 7 order by d desc limit 1)::text;
insert into public.attendance (studio_id, member_id, date, check_in, source, status)
values (:studio, (select v::uuid from t_s where k = 'mid'), (select v::date from t_s where k = 'last3'), now() - interval '4 days', 'manual', 'present');
select app.run_absence_messages() >= 1;
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_s where k = 'mid') and title = 'We miss you')::int, 1,
  'three training days missed: "we miss you" in the app');
select test.eq((select scope || '|' || source || '|' || (body like '%If something is holding you back%') from public.messages
                where member_id = (select v::uuid from t_s where k = 'mid') and dedupe_key like 'absent:%'), 'website|irregular|true', 'and on WhatsApp');
select app.run_absence_messages() >= 0;
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_s where k = 'mid') and title = 'We miss you')::int, 1,
  'once for this absence');
-- Seven missed: the second message and a call for the desk.
update public.attendance set date = (select d::date from generate_series(app.today(:studio) - 14, app.today(:studio) - 1, interval '1 day') d
  where app.missed_days(:studio, '{1,2,3,4,5,6}', d::date, app.today(:studio)) = 7 and extract(isodow from d) <> 7 order by d desc limit 1)
where member_id = (select v::uuid from t_s where k = 'mid');
select app.run_absence_messages() >= 1;
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_s where k = 'mid') and title = 'We miss you')::int, 2,
  'seven missed: a second message');
select test.eq((select count(*) from public.follow_ups where member_id = (select v::uuid from t_s where k = 'mid') and type = 'Irregular Member' and status = 'open')::int, 1,
  'and the front desk gets a call to make');
-- Came back: nothing.
insert into public.attendance (studio_id, member_id, date, check_in, source, status)
values (:studio, (select v::uuid from t_s where k = 'mid'), app.today(:studio) - 1, now() - interval '1 day', 'manual', 'present');
select app.run_absence_messages() >= 0;
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_s where k = 'mid') and title = 'We miss you')::int, 2,
  'came back yesterday: no message');
-- Off: nothing.
delete from public.attendance where member_id = (select v::uuid from t_s where k = 'mid');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select (public.save_door(:studio, '{"miss_you": false}')->>'miss_you') = 'false';
reset role;
select test.eq(app.run_absence_messages(), 0, '"we miss you" off: nothing');
\endif
select set_config('request.jwt.claim.sub', '', false);
select 'start times: ok';
