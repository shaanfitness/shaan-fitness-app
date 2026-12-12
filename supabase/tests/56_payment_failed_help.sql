-- Database tests: when a client's bank stops an online payment (part 53).
-- Runs after the booking tests on the same database (Razorpay's stand-in and test keys are already there).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
create temp table t_f (k text primary key, v text);
grant all on t_f to anon, authenticated;
insert into t_f select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '10:00';
-- The next day the gym is open (it's closed on Sundays).
insert into t_f values ('d1', (app.today(:studio) + case when extract(dow from app.today(:studio) + 1) = 0 then 2 else 1 end)::text);
-- WhatsApp is down here (as on the live site now), so the booking doesn't wait for a WhatsApp code.
insert into app.channel_faults (studio_id, channel, error) values (:studio, 'whatsapp', 'test') on conflict (studio_id, channel) do update set last_at = now();
update public.studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(p - 'sale_from') from jsonb_array_elements(app.booking_settings(id)->'programs') p))
where id = :studio;

set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_f where k = 'slot'), 'term', '1m', 'start', (select v from t_f where k = 'd1'), 'name', 'Meena Kumari', 'phone', '9703177001',
  'agree', true, 'session', 'sess-failed-00001')) as bk \gset
select test.eq((:'bk'::jsonb)->>'mode', 'pay', 'payment starts');

-- Her bank stops it ------------------------------------------------------------------------------------------------------------
select test.eq(public.booking_failed(jsonb_build_object('token', (:'bk'::jsonb)->>'token',
  'description', 'Your payment has been declined by your bank due to a security reason.', 'reason', 'payment_risk_check_failed'))->>'ok', 'true', 'the website tells us');
reset role;
select test.eq((select status || '|' || fail_count || '|' || last_error || '|' || (hold_until > now() + interval '14 minutes')::text
  from public.online_bookings where token = (:'bk'::jsonb)->>'token'),
  'held|1|Payment failed: Your payment has been declined by your bank due to a security reason. [payment_risk_check_failed]|true',
  'kept with the bank''s reason; the seat stays hers while she tries another way');
select test.eq((select count(*) from public.staff_alerts a join public.online_bookings b on b.id = a.ref_id
  where b.token = (:'bk'::jsonb)->>'token' and a.kind = 'booking' and a.done_at is null and a.title = 'Meena Kumari''s bank stopped the payment for Day Club')::int, 1,
  'the front desk hears at once, not when the hold runs out');
select test.eq((select f.notes like 'Tried to pay on the website, but their bank stopped the payment (Your payment has been declined by your bank%): Day Club (1 month)%Call now: reassure them%'
  from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703177001' and f.status = 'open'), true, 'with a call task that says what happened');
set role anon;
select public.booking_failed(jsonb_build_object('token', (:'bk'::jsonb)->>'token', 'description', 'Payment failed', 'reason', 'payment_failed')) as f2 \gset
reset role;
select test.eq((select fail_count from public.online_bookings where token = (:'bk'::jsonb)->>'token'), 2, 'a second try is counted');
select test.eq((select count(*) from public.staff_alerts a join public.online_bookings b on b.id = a.ref_id where b.token = (:'bk'::jsonb)->>'token')::int, 1, 'but the desk isn''t told twice');
update public.online_bookings set created_at = now() - interval '58 minutes', hold_until = now() + interval '1 minute' where token = (:'bk'::jsonb)->>'token';
set role anon;
select public.booking_failed(jsonb_build_object('token', (:'bk'::jsonb)->>'token', 'description', 'Payment failed')) as f3 \gset
reset role;
select test.eq((select hold_until <= created_at + interval '60 minutes' from public.online_bookings where token = (:'bk'::jsonb)->>'token'), true,
  'failing again can''t keep a seat for ever (an hour from the start at most)');

-- Pay at the studio -------------------------------------------------------------------------------------------------------------
set role anon;
select public.booking_pay_later(jsonb_build_object('token', (:'bk'::jsonb)->>'token')) as pl \gset
select test.eq((:'pl'::jsonb)->>'status', 'pay_later', 'she chooses to pay at the studio');
reset role;
select test.eq((select status || '|' || (pay_later_at is not null)::text || '|' || (hold_until > now() + interval '23 hours')::text from public.online_bookings
  where token = (:'bk'::jsonb)->>'token'), 'held|true|true', 'the seat is kept for a day, and a late payment would still count');
select test.eq((select app.slot_taken(slot_id, start_date, end_date) - app.slot_taken(slot_id, start_date, end_date, id) from public.online_bookings
  where token = (:'bk'::jsonb)->>'token'), 1, 'her seat is counted as taken');
select test.eq((select count(*) from public.staff_alerts a join public.online_bookings b on b.id = a.ref_id
  where b.token = (:'bk'::jsonb)->>'token' and a.title = 'Meena Kumari will pay at the studio for Day Club' and a.body like '%Their seat is kept until%')::int, 1,
  'the desk is told she''ll pay at the studio');
set role anon;
select test.eq(public.booking_pay_later(jsonb_build_object('token', (:'bk'::jsonb)->>'token'))->>'status', 'pay_later', 'pressing it again changes nothing');
reset role;
select test.eq((select count(*) from public.staff_alerts a join public.online_bookings b on b.id = a.ref_id where b.token = (:'bk'::jsonb)->>'token')::int, 2, 'no third alert');

-- A booking that never failed can't skip paying; a failure Razorpay reports by webhook reaches the desk too -----------------------
set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_f where k = 'slot'), 'term', '1m', 'start', (select v from t_f where k = 'd1'), 'name', 'Kiran Babu', 'phone', '9703177002',
  'agree', true)) as bk2 \gset
select test.fails(format($$select public.booking_pay_later(jsonb_build_object('token', %L))$$, (:'bk2'::jsonb)->>'token'), 'can''t be changed here',
  'no failed payment: no pay-later');
select test.eq(public.booking_failed(jsonb_build_object('token', 'short'))->>'ok', 'false', 'a made-up token does nothing');
reset role;
update public.online_bookings set last_error = 'Payment failed: Payment was unsuccessful as the bank declined it' where token = (:'bk2'::jsonb)->>'token';
select test.eq((select count(*) from public.staff_alerts a join public.online_bookings b on b.id = a.ref_id
  where b.token = (:'bk2'::jsonb)->>'token' and a.title = 'Kiran Babu''s bank stopped the payment for Day Club')::int, 1, 'Razorpay''s webhook failure alerts the desk too');

-- She pays after all: the alert and the call task close by themselves ----------------------------------------------------------------
select app.hmac_hex(((:'bk'::jsonb)->>'order_id') || '|pay_FAILTHENOK1',
  (select value from public.studio_secrets where studio_id = :studio and key = 'razorpay_key_secret')) as sig \gset
set role anon;
select test.eq(public.booking_confirm(jsonb_build_object('token', (:'bk'::jsonb)->>'token', 'order_id', (:'bk'::jsonb)->>'order_id',
  'payment_id', 'pay_FAILTHENOK1', 'signature', :'sig'))->>'status', 'paid', 'a card payment goes through');
reset role;
select test.eq((select count(*) from public.staff_alerts a join public.online_bookings b on b.id = a.ref_id
  where b.token = (:'bk'::jsonb)->>'token' and a.done_at is null and (a.title like '%bank stopped%' or a.title like '%pay at the studio%'))::int, 0,
  'the desk''s alerts about the failed payment close');
select test.eq((select count(*) from public.staff_alerts a join public.online_bookings b on b.id = a.ref_id
  where b.token = (:'bk'::jsonb)->>'token' and a.done_at is null and a.title = 'Meena Kumari booked Day Club online')::int, 1, 'and the usual "booked online" alert comes');
select test.eq((select string_agg(distinct f.status, ',') from public.follow_ups f join public.members m on m.id = f.member_id
  where m.phone = '9703177001' and f.source = 'system' and f.type = 'Ready To Sign Up'), 'successful', 'and the call task is marked successful');

delete from app.channel_faults where studio_id = :studio and error = 'test';
