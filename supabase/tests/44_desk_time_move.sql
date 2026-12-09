-- Database tests: part 41 (the front desk moves a client to another start time). Runs after 43.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000055_desk_time_move.sql
create temp table t_d (k text primary key, v text);
grant all on t_d to anon, authenticated;

-- Anitha on Day Club at 11:30 AM (₹999 a month), 28 days from today --------------------------------------------------------
insert into t_d select 'mid', m.id::text from public.members m where m.phone = '9703188981';
insert into t_d select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_d select 's' || to_char(start_time, 'HH24MI'), id::text from public.online_slots where program = 'dayclub' and studio_id = :studio;
insert into t_d select 'adv', id::text from public.online_slots where program = 'advanced' and studio_id = :studio and active order by start_time limit 1;
update public.online_slots set active = true, restricted = false, capacity = 10, prices = prices || '{"1m": 999}' where id = (select v::uuid from t_d where k = 's1130');
update public.online_slots set active = true, restricted = false, capacity = 10, prices = prices || '{"1m": 1499}' where id = (select v::uuid from t_d where k = 's1000');
update public.online_slots set active = true, restricted = false, capacity = 10 where id = (select v::uuid from t_d where k = 's1200');
insert into t_d select 'sub', id::text from public.subscriptions where member_id = (select v::uuid from t_d where k = 'mid') and deleted_at is null
  order by created_at limit 1;
update public.subscriptions set status = 'live', cancelled_at = null, start_date = app.today(:studio), base_end_date = app.today(:studio) + 27,
  time_options = null, batch_id = app.slot_batch((select v::uuid from t_d where k = 's1130'))
where id = (select v::uuid from t_d where k = 'sub');
delete from public.attendance where member_id = (select v::uuid from t_d where k = 'mid') and date = app.today(:studio);
delete from public.time_changes where member_id = (select v::uuid from t_d where k = 'mid');

-- Only the owner and the front desk ----------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_d where k = 'u'), false);
set role authenticated;
select test.fails(format($$select public.desk_times(%L)$$, (select v from t_d where k = 'mid')), 'owner and the front desk', 'a client can''t open the desk''s list');
select test.fails(format($$select public.desk_move_time(%L, %L)$$, (select v from t_d where k = 'mid'), (select v from t_d where k = 's1000')),
  'owner and the front desk', 'or move anyone');
reset role;

-- What the desk sees ---------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((public.desk_times((select v::uuid from t_d where k = 'mid'))->'current'->>'start'), '11:30', 'her time: 11:30 AM');
select test.eq((public.desk_times((select v::uuid from t_d where k = 'mid'))->'current'->>'price')::numeric, 999::numeric, 'at ₹999 for her length');
select test.eq((select count(*) from jsonb_array_elements(public.desk_times((select v::uuid from t_d where k = 'mid'))->'options') o
                where o->>'program' <> 'dayclub')::int, 0, 'only Day Club''s times');
select test.eq((select (o->>'diff')::numeric || '|' || (o->>'same') || '|' || (o->>'left')
                from jsonb_array_elements(public.desk_times((select v::uuid from t_d where k = 'mid'))->'options') o where o->>'start' = '10:00'),
  '500|false|' || (10 - app.slot_taken((select v::uuid from t_d where k = 's1000'), app.today(:studio), app.today(:studio) + 27)),
  '10 AM: ₹500 more, not the same price, with its seats left');
select test.eq((select o->>'same' from jsonb_array_elements(public.desk_times((select v::uuid from t_d where k = 'mid'))->'options') o where o->>'start' = '12:00'),
  'true', '12 noon: the same price');

-- Moves that can't happen --------------------------------------------------------------------------------------------------
select test.fails(format($$select public.desk_move_time(%L, %L)$$, (select v from t_d where k = 'mid'), (select v from t_d where k = 'adv')),
  'another program', 'a coaching time is a program change, not a time move');
reset role;
update public.online_slots set active = false where id = (select v::uuid from t_d where k = 's1200');
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails(format($$select public.desk_move_time(%L, %L)$$, (select v from t_d where k = 'mid'), (select v from t_d where k = 's1200')),
  'turned off', 'a turned-off time');
reset role;
update public.online_slots set active = true where id = (select v::uuid from t_d where k = 's1200');
update public.online_slots set capacity = app.slot_taken(id, app.today(:studio), app.today(:studio) + 27) where id = (select v::uuid from t_d where k = 's1000');
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails(format($$select public.desk_move_time(%L, %L)$$, (select v from t_d where k = 'mid'), (select v from t_d where k = 's1000')),
  'full', 'a full time');
reset role;
update public.online_slots set capacity = 10 where id = (select v::uuid from t_d where k = 's1000');

-- The desk moves her to 10 AM (₹500 more) -------------------------------------------------------------------------------------
insert into t_d select 'taken1000', app.slot_taken((select v::uuid from t_d where k = 's1000'), app.today(:studio), app.today(:studio) + 27)::text;
insert into public.attendance (studio_id, member_id, date, check_in, source, status, batch_id)
values (:studio, (select v::uuid from t_d where k = 'mid'), app.today(:studio), now(), 'manual', 'present', null);
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((public.desk_move_time((select v::uuid from t_d where k = 'mid'), (select v::uuid from t_d where k = 's1000'), 'Paid ₹500 more')->'current'->>'start'),
  '10:00', 'the desk moves her, even after she trained today');
reset role;
select test.eq((select batch_id = (select batch_id from public.online_slots where id = (select v::uuid from t_d where k = 's1000'))
                from public.subscriptions where id = (select v::uuid from t_d where k = 'sub')), true, 'her plan is on the 10 AM batch');
select test.eq((select count(*) from public.batch_members where member_id = (select v::uuid from t_d where k = 'mid')
                and batch_id = (select batch_id from public.online_slots where id = (select v::uuid from t_d where k = 's1130')))::int, 0, 'and off 11:30');
select test.eq((app.slot_taken((select v::uuid from t_d where k = 's1000'), app.today(:studio), app.today(:studio) + 27) - (select v::int from t_d where k = 'taken1000')),
  1, 'her seat moved with her');
select test.eq((select (select v::uuid from t_d where k = 's1000') = any (time_options) and not ((select v::uuid from t_d where k = 's1130') = any (time_options))
                from public.subscriptions where id = (select v::uuid from t_d where k = 'sub')), true,
  'in the app she can now move between the times that cost the same as 10 AM');
select test.eq((select from_text || ' > ' || to_text || '|' || price_from || '>' || price_to || '|' || (changed_by is not null) || '|' || note
                from public.time_changes where member_id = (select v::uuid from t_d where k = 'mid')),
  '11:30 AM > 10:00 AM|999>1499|true|Paid ₹500 more', 'the move is kept, with the prices, who made it and the note');
select test.eq((select count(*) from public.notifications where member_id = (select v::uuid from t_d where k = 'mid') and title = 'Your start time changed'
                and body like '%is now 10:00 AM (it was 11:30 AM)%')::int, 1, 'she gets an app notice');
select test.eq((select count(*) from public.messages where member_id = (select v::uuid from t_d where k = 'mid') and source = 'session'
                and dedupe_key like 'time-move:%')::int, 1, 'and a WhatsApp');
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((public.desk_times((select v::uuid from t_d where k = 'mid'))->'history'->0->>'to'), '10:00 AM', 'the desk sees the move in her history');
select test.eq((public.desk_move_time((select v::uuid from t_d where k = 'mid'), (select v::uuid from t_d where k = 's1000'))->'current'->>'start'),
  '10:00', 'moving to the time she has changes nothing');
reset role;
select test.eq((select count(*) from public.time_changes where member_id = (select v::uuid from t_d where k = 'mid'))::int, 1, 'and keeps no second record');
delete from public.attendance where member_id = (select v::uuid from t_d where k = 'mid') and date = app.today(:studio);
select set_config('request.jwt.claim.sub', '', false);
