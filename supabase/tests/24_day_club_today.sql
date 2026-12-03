-- Database tests: Day Club starts today (part 19). Runs after 23_razorpay_relay.sql on the same database.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Room for more bookings below.
-- Part 19 again (23 ran part 18's booking_start over it), then Razorpay's stand-in (23 put the real one back).
\ir ../migrations/20261203000032_day_club_today.sql
\ir ../fixtures/razorpay-mock.sql
update public.online_bookings set created_at = created_at - interval '1 hour';

-- The studio's clock and calendar stand in: "today" is a Monday-to-Saturday day, the time is set by each test.
create table app.clock_mock (d date, t time);
insert into app.clock_mock values (case when extract(isodow from current_date) = 7 then current_date + 1 else current_date end, '09:00');
create or replace function app.today(p_studio uuid) returns date language sql stable set search_path = '' as $$ select d from app.clock_mock $$;
create or replace function app.now_time(p_studio uuid) returns time language sql stable set search_path = '' as $$ select t from app.clock_mock $$;
create temp table t_d (k text primary key, v text);
grant all on t_d to anon, authenticated;
insert into t_d select 'today', d::text from app.clock_mock;
insert into t_d select 'next', (case when extract(isodow from d + 1) = 7 then d + 2 else d + 1 end)::text from app.clock_mock;
insert into t_d select 's1000', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '10:00';
insert into t_d select 's1100', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '11:00';
grant select on app.clock_mock to anon, authenticated;

-- 9 AM: Day Club can start today; coaching from the next open day ------------------------------------------------------
set role anon;
select test.eq((select p->'window'->>'min' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'dayclub'),
  (select v from t_d where k = 'today'), 'Day Club can start today');
select test.eq((select p->'window'->>'min' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'advanced'),
  (select v from t_d where k = 'next'), 'coaching starts the next open day, so the coach can plan the first session');
select test.eq((select p->'window'->>'min' >= '2027-01-01' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'club5am'),
  true, 'the 5AM Club keeps its own earliest start (1 January 2027)');
select test.eq((select (s->>'left')::int > 0 and not (s->>'passed')::boolean
  from jsonb_array_elements(public.booking_availability(jsonb_build_object('program', 'dayclub', 'term', '1m', 'start', (select v from t_d where k = 'today')))->'slots') s
  where s->>'start' = '10:00'), true, 'at 9 AM, today''s 10 AM has seats');
reset role;

-- 10:30 AM: 10 AM has begun ------------------------------------------------------------------------------------------------
update app.clock_mock set t = '10:30';
set role anon;
select test.eq((select string_agg(s->>'start' || '=' || (s->>'left') || '/' || (s->>'passed'), ',' order by s->>'start')
  from jsonb_array_elements(public.booking_availability(jsonb_build_object('program', 'dayclub', 'term', '1m', 'start', (select v from t_d where k = 'today')))->'slots') s
  where s->>'start' in ('10:00', '10:30', '11:00')), '10:00=0/true,10:30=0/true,11:00=10/false', 'at 10:30, today''s 10:00 and 10:30 have begun; 11:00 is open');
select test.eq((select string_agg(s->>'passed', ',')
  from jsonb_array_elements(public.booking_availability(jsonb_build_object('program', 'dayclub', 'term', '1m', 'start', (select v from t_d where k = 'next')))->'slots') s
  where s->>'start' = '10:00'), 'false', 'on a later day, 10 AM is open');
select test.fails(format($$select public.booking_start(jsonb_build_object('slot_id', %L, 'term', '1m', 'start', %L, 'name', 'Late Latha', 'phone', '9703188901', 'agree', true))$$,
  (select v from t_d where k = 's1000'), (select v from t_d where k = 'today')), 'has already started today', 'a time that has begun today can''t be booked for today');
select test.eq((select r->>'mode' || '|' || (r->>'order_id' like 'order_%')::text
  from (select public.booking_start(jsonb_build_object('slot_id', (select v from t_d where k = 's1100'), 'term', '1m', 'start', (select v from t_d where k = 'today'),
    'name', 'Today Teja', 'phone', '9703188902', 'agree', true)) r) x), 'pay|true', 'a later time today can be booked and paid');
reset role;
select test.eq((select (start_date = (select v from t_d where k = 'today')::date)::text || '|' || (end_date - start_date + 1)::text from public.online_bookings where phone = '9703188902'),
  'true|28', 'the membership starts today and runs 28 days');

-- 11 PM: today is over, so Day Club starts the next open day -------------------------------------------------------------
update app.clock_mock set t = '23:00';
set role anon;
select test.eq((select p->'window'->>'min' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'dayclub'),
  (select v from t_d where k = 'next'), 'after the last time today, Day Club starts the next open day');
reset role;

-- The real clock again.
create or replace function app.today(p_studio uuid)
returns date language sql stable security definer set search_path = '' as $$
  select (now() at time zone coalesce((select s.timezone from public.studios s where s.id = p_studio), 'Asia/Kolkata'))::date;
$$;
\ir ../migrations/20261203000032_day_club_today.sql
drop table app.clock_mock;

select 'day club today: ok';
