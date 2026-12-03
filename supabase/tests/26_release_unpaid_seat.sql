-- Database tests: closing the payment window gives the seat back (part 21). Runs after 25_no_founding_offer.sql.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Part 21 again (24 ran part 19's booking_start over it), with Razorpay's stand-in.
\ir ../migrations/20261203000034_release_unpaid_seat.sql
\ir ../fixtures/razorpay-mock.sql
update public.online_bookings set created_at = created_at - interval '1 hour';
create temp table t_s (k text primary key, v text);
grant all on t_s to anon, authenticated;
insert into t_s select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '16:00';
-- A Wednesday well inside the booking window, away from the other tests' bookings.
insert into t_s select 'start', (date_trunc('week', current_date + 21)::date + 2)::text;
create or replace function pg_temp.left16() returns int language sql as $$
  select (s->>'left')::int from jsonb_array_elements(public.booking_availability(jsonb_build_object('program', 'dayclub', 'term', '1m',
    'start', (select v from t_s where k = 'start')))->'slots') s where s->>'start' = '16:00' $$;
create or replace function pg_temp.book(p_name text, p_phone text) returns jsonb language sql as $$
  select public.booking_start(jsonb_build_object('slot_id', (select v from t_s where k = 'slot'), 'term', '1m', 'start', (select v from t_s where k = 'start'),
    'name', p_name, 'phone', p_phone, 'agree', true)) $$;
grant execute on function pg_temp.left16(), pg_temp.book(text, text) to anon;

set role anon;
insert into t_s select 'free', pg_temp.left16()::text;
insert into t_s select 'a', pg_temp.book('Release Rekha', '9703188951')::text;
select test.eq(pg_temp.left16(), (select v::int - 1 from t_s where k = 'free'), 'pressing Pay holds the seat while paying');
select test.eq((public.booking_release(jsonb_build_object('token', (select v::jsonb->>'token' from t_s where k = 'a')))->>'released')::boolean, true,
  'closing the payment window gives the seat back');
select test.eq(pg_temp.left16(), (select v::int from t_s where k = 'free'), '… at once');
select test.eq((public.booking_release(jsonb_build_object('token', 'not-a-real-token-0000000000000000'))->>'released')::boolean, false, 'an unknown link releases nothing');
insert into t_s select 'a2', pg_temp.book('Release Rekha', '9703188951')::text;
select test.eq((select (a.v::jsonb->>'token') = (b.v::jsonb->>'token') and (a.v::jsonb->>'order_id') = (b.v::jsonb->>'order_id') from t_s a, t_s b where a.k = 'a' and b.k = 'a2'),
  true, 'paying again re-uses the same booking and order');
select test.eq(pg_temp.left16(), (select v::int - 1 from t_s where k = 'free'), '… and holds the seat again');
select test.eq((public.booking_release(jsonb_build_object('token', (select v::jsonb->>'token' from t_s where k = 'a')))->>'released')::boolean, true, 'closed again');
reset role;
-- Meanwhile someone else takes the last seat.
update public.online_slots set capacity = app.slot_taken((select v::uuid from t_s where k = 'slot'), (select v::date from t_s where k = 'start'),
  (select v::date + 27 from t_s where k = 'start')) + 1 where id = (select v::uuid from t_s where k = 'slot');
set role anon;
select pg_temp.book('Other Omkar', '9703188952') is not null;
select test.fails($$select pg_temp.book('Release Rekha', '9703188951')$$, 'just filled up', 'if the seat went to someone else meanwhile, it says so');
reset role;
update public.online_slots set capacity = 10 where id = (select v::uuid from t_s where k = 'slot');
select test.eq((select status from public.online_bookings where phone = '9703188951'), 'held', 'the released booking waits for the 5-minute check with Razorpay');
select 'release unpaid seat: ok';
