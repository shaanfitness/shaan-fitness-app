-- Database tests: pay part now to hold a seat, the rest by a date (part 68). Runs after 69.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests put back older booking functions: this part's versions again.
\ir ../migrations/20261221000084_booking_deposits.sql
\ir ../fixtures/razorpay-mock.sql
update public.online_bookings set created_at = created_at - interval '1 hour';
update public.studios set settings = settings #- '{booking,programs}' where id = :studio;
update public.studios set settings = jsonb_set(settings, '{booking}', coalesce(settings->'booking', '{}'::jsonb) || '{"mobile_otp": false}') where id = :studio;

-- The starting rule: Advanced Training, 4 weeks, ₹2,000 now, the rest by 4 Jan 2027, for January starts.
select test.eq((select (settings->'booking'->'deposits'->0)::text from public.studios where id = :studio),
  '{"to": "2027-01-31", "due": "2027-01-04", "from": "2027-01-01", "term": "4w", "active": true, "amount": 2000, "program": "advanced"}',
  'Advanced Training in January: ₹2,000 now, the rest by 4 Jan');

-- The owner's rules are checked when saved.
select test.fails($$select app.clean_deposits('[{"program": "advanced", "term": "4w", "amount": 0, "due": "2027-01-04"}]')$$, 'more than 0', 'a deposit of nothing');
select test.fails($$select app.clean_deposits('[{"program": "advanced", "term": "4w", "amount": 2000}]')$$, 'balance is due', 'no due date');
select test.fails($$select app.clean_deposits('[{"program": "advanced", "term": "4w", "amount": 2000, "due": "soon"}]')$$, 'Check the deposit', 'a date that isn''t one');
select test.fails($$select app.clean_deposits('[{"program": "", "term": "4w", "amount": 2000, "due": "2027-01-04"}]')$$, 'Choose the program', 'no program');
select test.fails($$select app.clean_deposits('[{"program": "advanced", "term": "4w", "amount": 2000, "due": "2027-01-04", "from": "2027-01-31", "to": "2027-01-01"}]')$$,
  'end before', 'start dates the wrong way round');

-- For these tests: start dates 3 to 7 weeks away, the balance due 23 days from today.
create temp table t_d (k text primary key, v text);
grant all on t_d to anon, authenticated;
insert into t_d select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'advanced' and start_time = '06:15';
insert into t_d select 'start', (select d::date from generate_series(current_date + 26, current_date + 34, interval '1 day') d where extract(isodow from d) <> 7 limit 1)::text;
insert into t_d select 'late', (select d::date from generate_series(current_date + 52, current_date + 58, interval '1 day') d where extract(isodow from d) <> 7 limit 1)::text;
insert into t_d select 'due', (current_date + 23)::text;

select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.save_booking_settings(:studio, jsonb_build_object('deposits', jsonb_build_array(
  jsonb_build_object('program', 'advanced', 'term', '4w', 'amount', '2000', 'due', current_date + 23, 'from', current_date + 21, 'to', current_date + 50),
  jsonb_build_object('program', 'elite', 'term', '4w', 'amount', 3000, 'due', current_date + 23, 'active', false))));
reset role;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails($$select public.save_booking_settings('00000000-0000-4000-8000-000000000001', '{"deposits": []}')$$, 'Only the owner', 'only the owner sets deposits');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select test.eq((select jsonb_array_length(settings->'booking'->'deposits') from public.studios where id = :studio), 2, 'saved: two rules');

-- The website sees the rules that are on.
set role anon;
select test.eq((select string_agg((d->>'program') || '/' || (d->>'term') || ':' || (d->>'amount'), ',') from jsonb_array_elements(public.booking_catalog(null)->'deposits') d),
  'advanced/4w:2000', 'the website sees the rules that are on');
reset role;

create or replace function pg_temp.book(p_phone text, p_start text, p_deposit boolean) returns jsonb language sql as $$
  select public.booking_start(jsonb_build_object('slot_id', (select v from t_d where k = 'slot'), 'term', '4w', 'start', p_start,
    'name', 'Deposit Deepa', 'phone', p_phone, 'email', 'deepa@example.com', 'agree', true, 'deposit', p_deposit)) $$;
create or replace function pg_temp.pay(p jsonb, p_pay text) returns jsonb language sql as $$
  select public.booking_confirm(jsonb_build_object('token', p->>'token', 'order_id', p->>'order_id', 'payment_id', p_pay,
    'signature', app.hmac_hex((p->>'order_id') || '|' || p_pay, 'local_mock_secret_0123456789'))) $$;
grant execute on function pg_temp.book(text, text, boolean) to anon;

-- Who pays the deposit: Razorpay is asked for ₹2,000; who pays in full, ₹4,999.
set role anon;
insert into t_d select 'a', pg_temp.book('9641735271', (select v from t_d where k = 'start'), true)::text;
insert into t_d select 'b', pg_temp.book('9641735272', (select v from t_d where k = 'start'), false)::text;
select test.eq(((select v from t_d where k = 'a')::jsonb->>'amount')::bigint, 200000::bigint, 'the deposit: Razorpay is asked for ₹2,000');
select test.eq(((select v from t_d where k = 'b')::jsonb->>'amount')::bigint, 499900::bigint, 'in full: ₹4,999');
-- Not offered: a start date outside the rule's dates.
select test.fails($$select pg_temp.book('9641735273', (select v from t_d where k = 'late'), true)$$, 'Paying part now', 'a start date the deposit isn''t for');
reset role;
select test.eq((select amount::text || '|' || full_price::text || '|' || balance_due::text from public.online_bookings where phone = '9641735271'),
  '2000.00|4999.00|' || (select v from t_d where k = 'due'), 'the booking keeps the deposit, the price and the due date');
select test.eq((select full_price is null and balance_due is null from public.online_bookings where phone = '9641735272'), true, 'paid in full: no balance');
select test.eq((select body->'notes'->>'deposit' from app.rzp_mock_log where body->'notes'->>'booking' = (select id::text from public.online_bookings where phone = '9641735271')),
  'Balance 2999 due by ' || to_char((select v from t_d where k = 'due')::date, 'FMDD Mon YYYY'), 'the Razorpay order says what is still due');
-- Switching to paying in full makes a new order (not the deposit's again).
set role anon;
insert into t_d select 'a2', pg_temp.book('9641735271', (select v from t_d where k = 'start'), false)::text;
select test.eq(((select v from t_d where k = 'a2')::jsonb->>'amount')::bigint, 499900::bigint, 'changing to in full: a new order for ₹4,999');
insert into t_d select 'a3', pg_temp.book('9641735271', (select v from t_d where k = 'start'), true)::text;
reset role;
select test.eq(((select v from t_d where k = 'a3')::jsonb->>'amount')::bigint, 200000::bigint, 'and back to the deposit: ₹2,000');

-- The deposit is paid: the bill is the whole plan, the payment the deposit, the rest a balance due.
select pg_temp.pay((select v::jsonb from t_d where k = 'a3'), 'pay_DEP001') is not null;
select test.eq((select b.status || '|' || s.total_amount::text || '|' || p.amount::text || '|' || o.balance_amount::text || '|' || s.balance_due_date::text
  from public.online_bookings b join public.subscriptions s on s.id = b.subscription_id join public.payments p on p.id = b.payment_id
  join public.subscription_overview o on o.id = s.id where b.rzp_payment_id = 'pay_DEP001'),
  'paid|4999.00|2000.00|2999.00|' || (select v from t_d where k = 'due'), 'the bill is ₹4,999, ₹2,000 paid, ₹2,999 due by the date');
select test.eq((select count(*)::int from public.subscription_overview o join public.online_bookings b on b.subscription_id = o.id
  where b.rzp_payment_id = 'pay_DEP001' and o.balance_amount > 0 and o.deleted_at is null and o.cancelled_at is null), 1, 'it is in the Balance Due Register');
select test.eq((select (f.due_at at time zone 'Asia/Kolkata')::date::text || '|' || f.expected_amount::text from public.follow_ups f
  join public.online_bookings b on b.subscription_id = f.subscription_id
  where b.rzp_payment_id = 'pay_DEP001' and f.type = 'Balance due' and f.status = 'open'),
  ((select v from t_d where k = 'due')::date - 2)::text || '|2999.00', 'the front desk is reminded two days before it is due');
select test.eq((select m.body like '%Deposit received: Rs. 2000%Balance: Rs. 2999, due by%' from public.messages m join public.online_bookings b on m.dedupe_key = 'bill:' || b.subscription_id
  where b.rzp_payment_id = 'pay_DEP001'), true, 'the WhatsApp receipt says the deposit, the balance and when');
select test.eq((select m.html like '%Deposit%Balance%Rs. 2,999 due by%' and m.subject like '%receipt%' from public.messages m join public.online_bookings b on m.dedupe_key = 'online:' || b.id
  where b.rzp_payment_id = 'pay_DEP001'), true, 'so does the email');
select test.eq((select f.notes like '%Deposit Rs. 2000 paid by Razorpay; balance Rs. 2999 due by%' from public.follow_ups f join public.online_bookings b on b.subscription_id = f.subscription_id
  where b.rzp_payment_id = 'pay_DEP001' and f.type = 'Confirmation Calls'), true, 'the welcome call knows about the balance');
set role anon;
select test.eq((select (r->>'amount')::numeric || '|' || (r->>'full_price')::numeric || '|' || (r->>'balance_left')::numeric || '|' || (r->>'balance_due')
  from (select public.booking_receipt((select v::jsonb->>'token' from t_d where k = 'a3')) r) x),
  '2000.00|4999.00|2999.00|' || (select v from t_d where k = 'due'), 'the receipt shows the deposit, the price and the balance');
reset role;
-- The seat is taken once the deposit is paid.
select test.eq(app.slot_taken((select v from t_d where k = 'slot')::uuid, (select v from t_d where k = 'start')::date, (select v from t_d where k = 'start')::date + 27) >= 1, true,
  'the deposit holds the seat');

-- The front desk takes the balance: the follow-up closes and the receipt says nothing is left.
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((select (x->>'balance_left')::numeric from jsonb_array_elements(public.online_booking_list(:studio, 'paid', 50)) x where x->>'phone' = '9641735271'),
  2999.00, 'the bookings list shows the balance');
select public.record_payment(jsonb_build_object('subscription_id', (select subscription_id from public.online_bookings where rzp_payment_id = 'pay_DEP001'),
  'amount', 2999, 'mode', 'UPI')) is not null;
reset role;
select set_config('request.jwt.claim.sub', '', false);
select test.eq((select count(*)::int from public.follow_ups f join public.online_bookings b on b.subscription_id = f.subscription_id
  where b.rzp_payment_id = 'pay_DEP001' and f.type = 'Balance due' and f.status = 'open'), 0, 'balance paid: the follow-up is done');
set role anon;
select test.eq((public.booking_receipt((select v::jsonb->>'token' from t_d where k = 'a3'))->>'balance_left')::numeric, 0::numeric, 'and the receipt says nothing is left');
reset role;

-- Paid in full: as before.
select pg_temp.pay((select v::jsonb from t_d where k = 'b'), 'pay_FULL01') is not null;
select test.eq((select s.total_amount::text || '|' || p.amount::text || '|' || o.balance_amount::text from public.online_bookings b join public.subscriptions s on s.id = b.subscription_id
  join public.payments p on p.id = b.payment_id join public.subscription_overview o on o.id = s.id where b.rzp_payment_id = 'pay_FULL01'),
  '4999.00|4999.00|0.00', 'paid in full: no balance');
select test.eq((select m.body like '%Payment received: Rs. 4999%' from public.messages m join public.online_bookings b on m.dedupe_key = 'bill:' || b.subscription_id
  where b.rzp_payment_id = 'pay_FULL01'), true, 'and the usual receipt');

-- Too late: once the due date is today or past, only paying in full is offered.
update public.studios set settings = jsonb_set(settings, '{booking,deposits}', jsonb_build_array(jsonb_build_object('program', 'advanced', 'term', '4w',
  'amount', 2000, 'due', current_date, 'from', current_date + 21, 'to', current_date + 50, 'active', true))) where id = :studio;
select test.eq(app.booking_deposit(:studio, app.booking_settings(:studio), 'advanced', '4w', (select v from t_d where k = 'start')::date, 4999), null::jsonb, 'past the due date: no deposit');
set role anon;
select test.eq(jsonb_array_length(public.booking_catalog(null)->'deposits'), 0, 'and the website offers none');
reset role;
-- The balance is due the day before the start at the latest; a deposit as big as the price isn't one.
select test.eq((app.booking_deposit(:studio, jsonb_build_object('deposits', jsonb_build_array(jsonb_build_object('program', 'advanced', 'term', '4w', 'amount', 2000,
  'due', current_date + 90))), 'advanced', '4w', current_date + 30, 4999)->>'due')::date, current_date + 29, 'due the day before the start at the latest');
select test.eq(app.booking_deposit(:studio, jsonb_build_object('deposits', jsonb_build_array(jsonb_build_object('program', 'advanced', 'term', '4w', 'amount', 4999,
  'due', current_date + 9))), 'advanced', '4w', current_date + 30, 4999), null::jsonb, 'a deposit as big as the price is not offered');
update public.studios set settings = settings #- '{booking,deposits}' where id = :studio;
select 'booking deposits: ok';
