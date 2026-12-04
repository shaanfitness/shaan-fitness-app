-- Database tests: booking and paying online (part 13). Razorpay's API is the stand-in from fixtures/razorpay-mock.sql.
-- Runs after the earlier tests on the same database; uses the main studio.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../fixtures/razorpay-mock.sql
-- The studio's clock stands at 11 PM in these tests: today's times have all begun, so every program starts tomorrow at the
-- earliest (24_day_club_today.sql tests the daytime).
create or replace function app.now_time(p_studio uuid) returns time language sql stable set search_path = '' as $$ select time '23:00' $$;
create temp table t_b (k text primary key, v text);
grant all on t_b to anon, authenticated;
-- GST off to start with (an earlier test turned it on); its own test below turns it on.
insert into t_b select 'gst', coalesce(settings->'gst', 'null'::jsonb)::text from public.studios where id = :studio;
update public.studios set settings = settings - 'gst' where id = :studio;
insert into t_b select 'slot_vip_night', id::text from public.online_slots where studio_id = '00000000-0000-4000-8000-000000000001' and program = 'vip' and label = 'Night';
insert into t_b select 'slot_elite_eve', id::text from public.online_slots where studio_id = '00000000-0000-4000-8000-000000000001' and program = 'elite' and label = 'Evening';
insert into t_b select 'slot_adv_615', id::text from public.online_slots where studio_id = '00000000-0000-4000-8000-000000000001' and program = 'advanced' and start_time = '06:15';
insert into t_b select 'slot_adv_730', id::text from public.online_slots where studio_id = '00000000-0000-4000-8000-000000000001' and program = 'advanced' and start_time = '07:30';
insert into t_b select 'slot_day_1130', id::text from public.online_slots where studio_id = '00000000-0000-4000-8000-000000000001' and program = 'dayclub' and start_time = '11:30';

-- What the website gets before Razorpay is set up ------------------------------------------------------------------
set role anon;
select test.eq((public.booking_catalog()->>'enabled')::boolean, true, 'online booking is on');
select test.eq((public.booking_catalog()->>'pay')::boolean, false, 'but payments are not ready without Razorpay keys');
select test.eq(jsonb_array_length(public.booking_catalog()->'programs'), 5, 'five programs: three coaching, the 5AM Club and Day Club');
select test.eq(jsonb_array_length(public.booking_catalog()->'slots'), 37, 'the timetable: 37 start times');
select test.eq((select string_agg(s->>'start', ',' order by s->>'start') from jsonb_array_elements(public.booking_catalog()->'slots') s where s->>'program' = 'advanced'),
  '06:15,07:30,08:45,19:30', 'group coaching at 6:15, 7:30 and 8:45 AM and 7:30 PM');
select test.eq((select (s->'prices'->>'1m')::int from jsonb_array_elements(public.booking_catalog()->'slots') s where s->>'program' = 'dayclub' and s->>'start' = '11:30'),
  999, '11:30 AM Day Club is ₹999 a month');
select test.eq((select (s->>'capacity')::int from jsonb_array_elements(public.booking_catalog()->'slots') s where s->>'program' = 'club5am'), 14, '14 seats in the 5AM Club');
select test.eq((select (t->>'days')::int from jsonb_array_elements(public.booking_catalog()->'programs') p, jsonb_array_elements(p->'terms') t
  where p->>'code' = 'dayclub' and t->>'code' = '3m'), 84, 'a month is 28 days: 3 months is 84');
select test.eq((select (t->>'price')::int || '/' || (t->>'sessions') || '/' || (t->>'extension_days') from jsonb_array_elements(public.booking_catalog()->'programs') p, jsonb_array_elements(p->'terms') t
  where p->>'code' = 'vip' and t->>'code' = '4w'), '14999/12/14', 'VIP: ₹14,999 for 12 sessions in 4 weeks, up to 2 weeks extension');
select test.eq((select (p->'window'->>'min')::date < date '2027-01-01' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'dayclub'),
  true, 'Day Club starts now, not on 1 January 2027');
select test.eq((select (p->'window'->>'min')::date >= date '2027-01-01' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'club5am'),
  true, 'the 5AM Club still starts on 1 January 2027');
reset role;
select test.eq((select count(*) from public.online_slots where studio_id = :studio)::int, 37, 'the studio has the timetable');
select test.eq(app.seed_online_slots(:studio), 0, 'seeding again adds nothing');

-- Live seats ----------------------------------------------------------------------------------------------------------------
set role anon;
select public.booking_availability('{"program": "elite", "term": "4w"}')->>'start' as d0 \gset
reset role;
select test.eq(extract(isodow from :'d0'::date) <> 7 and :'d0'::date > (select app.today(:studio)), true, 'the first start date is after today and not a Sunday');
set role anon;
select test.eq((select string_agg((s->>'left') || '/' || (s->>'price'), ',') from jsonb_array_elements(public.booking_availability(
  jsonb_build_object('program', 'advanced', 'term', '12w', 'start', :'d0'))->'slots') s), '8/13999,8/13999,8/13999,8/13999', 'four group times, 8 seats each, ₹13,999 for 12 weeks');
select test.eq((select string_agg((s->>'price') || '~' || (s->>'general_price'), ',' order by s->>'start') from jsonb_array_elements(public.booking_availability(
  '{"program": "dayclub", "term": "1m"}')->'slots') s where s->>'start' between '17:00' and '18:00'), '1999~2999,2499~2999,2999~2999', 'evening prices by start time, with the general price to strike through');
select test.fails($$select public.booking_availability(jsonb_build_object('program', 'elite', 'term', '4w', 'start', (current_date + (7 - extract(isodow from current_date)::int + 7))::text))$$,
  'closed on Sundays', 'Sundays are closed');
select test.fails($$select public.booking_availability('{"program": "elite", "term": "4w", "start": "2020-01-01"}')$$, 'Pick a start date between', 'no start date in the past');
select test.fails($$select public.booking_availability('{"program": "elite", "term": "2w"}')$$, 'Choose a plan length', 'only lengths that exist');
select test.fails($$select public.booking_availability('{"program": "nope", "term": "4w"}')$$, 'Choose a program', 'only programs that exist');

-- Before Razorpay: a booking becomes a request for the front desk ------------------------------------------------------
select test.eq(public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_vip_night'), 'term', '4w', 'start', :'d0',
  'name', 'Request Person', 'phone', '9703111111', 'agree', true, 'consult', jsonb_build_object('summary', 'Goal: lose fat. Knee pain.')))->>'mode',
  'request', 'without Razorpay the booking is sent as a request');
reset role;
select test.eq((select f.type || '|' || f.expected_amount from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703111111'),
  'Ready To Sign Up|14999.00', 'the front desk gets a call to make, with the amount');
select test.eq((select position('Online payments are not set up yet' in f.notes) > 0 and position('Knee pain' in f.notes) > 0
  from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703111111'), true, 'saying what they chose and what they told us');
select test.eq((select count(*) from public.staff_alerts where studio_id = :studio and kind = 'booking' and title like 'Request Person wants to book%')::int, 1, 'and a notification');
select test.eq((select count(*) from app.rzp_mock_log)::int, 0, 'Razorpay was not called');

-- The owner connects Razorpay (test mode) ----------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :desk, false);
select test.fails($$select public.save_booking_settings('00000000-0000-4000-8000-000000000001', '{"key_id": "rzp_test_ABCDEFGH12"}')$$, 'Only the owner', 'the front desk can''t');
select test.fails($$select public.set_studio_secret('00000000-0000-4000-8000-000000000001', 'razorpay_key_secret', 'abcdefghijklmnopqrstuvwx')$$, 'Only the owner', '… nor set the secret');
select test.eq((public.booking_admin(:studio)->>'pay')::boolean, false, 'the front desk can see the setup');
select set_config('request.jwt.claim.sub', :owner, false);
select test.fails($$select public.save_booking_settings('00000000-0000-4000-8000-000000000001', '{"key_id": "pk_live_123"}')$$, 'rzp_test_', 'only a Razorpay Key Id');
select test.fails($$select public.set_studio_secret('00000000-0000-4000-8000-000000000001', 'razorpay_key_secret', 'short')$$, 'doesn''t look like', 'and a real-looking secret');
select public.save_booking_settings(:studio, '{"key_id": "rzp_test_LOCALMOCK123"}');
select public.set_studio_secret(:studio, 'razorpay_key_secret', 'local_mock_secret_0123456789');
select public.set_studio_secret(:studio, 'razorpay_webhook_secret', 'local_webhook_secret');
select test.eq((public.booking_admin(:studio)->>'pay')::boolean, true, 'payments are ready');
select test.eq(public.booking_admin(:studio)->'secrets' ? 'razorpay_key_secret', true, 'the secret shows as set …');
select test.eq(position('local_mock_secret' in public.booking_admin(:studio)::text), 0, '… never its value');
reset role;
set role anon;
select test.eq(public.booking_catalog()->>'mode', 'test', 'the website knows it is test mode');
select test.fails($$select * from public.online_bookings$$, 'permission denied', 'visitors can''t read bookings');
select test.fails($$select public.booking_admin('00000000-0000-4000-8000-000000000001')$$, 'permission denied', '… or the setup');

-- Elite Coaching, paid at checkout -------------------------------------------------------------------------------------
select test.fails($$select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_elite_eve'), 'term', '4w', 'name', 'Asha Rani', 'phone', '9703122222'))$$,
  'membership rules', 'the rules must be accepted');
select test.fails($$select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_elite_eve'), 'term', '4w', 'name', 'Asha Rani', 'phone', '12345', 'agree', true))$$,
  '10-digit', 'a real mobile number');
select test.fails($$select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_elite_eve'), 'term', '4w', 'name', 'Asha Rani', 'phone', '9703122222', 'email', 'not-an-email', 'agree', true))$$,
  'email', 'and a real email, when given');
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_elite_eve'), 'term', '4w', 'start', :'d0',
  'name', '  Asha   Rani ', 'phone', '+91 97031 22222', 'email', 'Asha@Example.com', 'agree', true, 'recommended', 'elite',
  'consult', jsonb_build_object('answers', jsonb_build_object('goal', 'fat_loss'), 'summary', 'Goal: lose fat. Back pain.'))) as pay \gset
select test.eq((:'pay'::jsonb)->>'mode', 'pay', 'with Razorpay set up, the booking opens checkout');
select test.eq(((:'pay'::jsonb)->>'amount')::bigint, 799900::bigint, 'for ₹7,999, in paise');
select test.eq((:'pay'::jsonb)->>'key', 'rzp_test_LOCALMOCK123', 'with the public Key Id');
select test.eq((:'pay'::jsonb)->'prefill'->>'contact', '+919703122222', 'their number filled in');
select test.eq(left((:'pay'::jsonb)->>'order_id', 6), 'order_', 'and a Razorpay order');
reset role;
select test.eq((select (body->>'amount')::bigint from app.rzp_mock_log where path = '/orders' order by id desc limit 1), 799900::bigint, 'the order was made for the right amount');
select test.eq((select status || '|' || name || '|' || phone || '|' || email || '|' || (hold_until > now() + interval '14 minutes')::text from public.online_bookings where token = (:'pay'::jsonb)->>'token'),
  'held|Asha Rani|9703122222|asha@example.com|true', 'the seat is held for 15 minutes');
set role anon;
select test.eq(public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_elite_eve'), 'term', '4w', 'start', :'d0',
  'name', 'Asha Rani', 'phone', '9703122222', 'agree', true))->>'order_id', (:'pay'::jsonb)->>'order_id', 'pressing Pay again gets the same order');
reset role;
select test.eq((select count(*) from app.rzp_mock_log where path = '/orders')::int, 1, 'no second order');
set role anon;
select test.eq((select (s->>'left')::int from jsonb_array_elements(public.booking_availability(jsonb_build_object('program', 'elite', 'term', '4w', 'start', :'d0'))->'slots') s
  where s->>'label' = 'Evening'), 5, 'the held seat is taken: 5 of 6 left');

select test.fails(format($$select public.booking_confirm(jsonb_build_object('token', %L, 'order_id', %L, 'payment_id', 'pay_FAKE1', 'signature', 'deadbeef'))$$,
  (:'pay'::jsonb)->>'token', (:'pay'::jsonb)->>'order_id'), 'could not verify', 'a wrong signature is refused');
select test.fails(format($$select public.booking_confirm(jsonb_build_object('token', %L, 'order_id', 'order_other', 'payment_id', 'pay_FAKE1', 'signature', 'x'))$$,
  (:'pay'::jsonb)->>'token'), 'does not match', 'so is another order');
reset role;
select app.hmac_hex(((:'pay'::jsonb)->>'order_id') || '|pay_ELITE001', 'local_mock_secret_0123456789') as sig \gset
set role anon;
select test.eq(public.booking_confirm(jsonb_build_object('token', (:'pay'::jsonb)->>'token', 'order_id', (:'pay'::jsonb)->>'order_id',
  'payment_id', 'pay_ELITE001', 'signature', :'sig'))->>'status', 'paid', 'the right signature makes it paid');
select test.eq(public.booking_confirm(jsonb_build_object('token', (:'pay'::jsonb)->>'token', 'order_id', (:'pay'::jsonb)->>'order_id',
  'payment_id', 'pay_ELITE001', 'signature', :'sig'))->>'status', 'paid', 'confirming twice is fine');
reset role;
select test.eq((select kind || '|' || (member_code is not null)::text || '|' || first_name || '|' || last_name || '|' || email || '|' || source_promotion
  from public.members where phone = '9703122222'), 'member|true|Asha|Rani|asha@example.com|Website', 'a new member, with a member number');
select test.eq((select position('Back pain' in notes) > 0 from public.members where phone = '9703122222'), true, 'what they told us is on their record');
select test.eq((select count(*) from public.members where phone = '9703122222')::int, 1, 'one client');
select test.eq((select s.kind || '|' || s.selling_price || '|' || s.total_amount || '|' || s.sessions_total || '|' || (s.end_date - s.start_date) || '|' || (s.invoice_no is not null)::text
  from public.subscriptions s join public.members m on m.id = s.member_id where m.phone = '9703122222'), 'pt|7999.00|7999.00|12|27|true',
  'a personal-training subscription: ₹7,999, 12 sessions, 28 days, with an invoice number');
select test.eq((select p.name || '|' || p.plan_code || '|' || p.show_in_app from public.plans p join public.subscriptions s on s.plan_id = p.id join public.members m on m.id = s.member_id
  where m.phone = '9703122222'), 'Elite Coaching · 4 weeks (28 days)|WEB-ELITE-4W|false', 'billed on the online plan, kept out of the app''s plan list');
select test.eq((select x.amount || '|' || x.mode || '|' || x.reference || '|' || (x.receipt_no is not null)::text from public.payments x join public.members m on m.id = x.member_id
  where m.phone = '9703122222'), '7999.00|RazorPay|pay_ELITE001|true', 'a paid receipt for the Razorpay payment');
select test.eq((select app.sub_balance(s.id) from public.subscriptions s join public.members m on m.id = s.member_id where m.phone = '9703122222'), 0::numeric, 'nothing left to pay');
select test.eq((select b.status || '|' || b.paid_via || '|' || (b.receipt_no = x.receipt_no)::text || '|' || (b.invoice_no is not null)::text
  from public.online_bookings b join public.payments x on x.id = b.payment_id where b.token = (:'pay'::jsonb)->>'token'), 'paid|checkout|true|true', 'the booking points to it all');
select test.eq((select count(*) from public.messages m join public.members x on x.id = m.member_id where x.phone = '9703122222' and m.channel = 'whatsapp')::int, 1,
  'one WhatsApp: the receipt, instead of the usual new-bill message');
select test.eq((select position('/booking/receipt/' || ((:'pay'::jsonb)->>'token') in m.body) > 0 from public.messages m join public.members x on x.id = m.member_id
  where x.phone = '9703122222' and m.channel = 'whatsapp'), true, 'with the receipt link');
select test.eq((select m.to_address || '|' || m.status from public.messages m join public.members x on x.id = m.member_id where x.phone = '9703122222' and m.channel = 'email'),
  'asha@example.com|queued', 'and the receipt by email, waiting for the email sender');
select test.eq((select f.type from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703122222'), 'Confirmation Calls', 'the front desk calls to welcome them');
select test.eq((select count(*) from public.staff_alerts where studio_id = :studio and kind = 'booking' and title = 'Asha Rani booked Elite Coaching online')::int, 1, 'and is told');
set role anon;
select test.eq((select r->>'status' || '|' || (r->>'member_code' is not null)::text || '|' || (r->>'phone') || '|' || (r->>'amount')::numeric
  from public.booking_receipt((:'pay'::jsonb)->>'token') r), 'paid|true|97••••••22|7999.00', 'the receipt page shows it, with the number hidden');
select test.eq(public.booking_receipt('short'), null::jsonb, 'a made-up link shows nothing');
reset role;

-- The same person again, with the number written differently: same client -----------------------------------------
set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_elite_eve'), 'term', '4w', 'start', (:'d0'::date + 28)::text,
  'name', 'Asha R', 'phone', '097031 22222', 'agree', true)) as pay2 \gset
reset role;
select app.hmac_hex(((:'pay2'::jsonb)->>'order_id') || '|pay_ELITE002', 'local_mock_secret_0123456789') as sig2 \gset
set role anon;
select public.booking_confirm(jsonb_build_object('token', (:'pay2'::jsonb)->>'token', 'order_id', (:'pay2'::jsonb)->>'order_id', 'payment_id', 'pay_ELITE002', 'signature', :'sig2'));
reset role;
select test.eq((select count(*) from public.members where app.same_phone(phone, '9703122222'))::int, 1, 'a renewal stays on the same client');
select test.eq((select count(*) from public.subscriptions s join public.members m on m.id = s.member_id where m.phone = '9703122222')::int, 2, 'with a second subscription');
select test.eq((select first_name from public.members where phone = '9703122222'), 'Asha', 'their name on record is kept');

-- Razorpay's webhook ----------------------------------------------------------------------------------------------------------
set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_adv_615'), 'term', '4w', 'start', :'d0',
  'name', 'Webhook Wanda', 'phone', '9703133333', 'agree', true)) as pay3 \gset
reset role;
select jsonb_build_object('event', 'payment.captured', 'payload', jsonb_build_object('payment', jsonb_build_object('entity', jsonb_build_object(
  'id', 'pay_WEB001', 'order_id', (:'pay3'::jsonb)->>'order_id', 'amount', 499900, 'status', 'captured', 'method', 'upi'))))::text as hook \gset
select app.hmac_hex(:'hook', 'local_webhook_secret') as hooksig \gset
set role anon;
select test.eq(public.razorpay_webhook(:'hook', 'not-the-signature'), 'bad signature', 'a webhook without the right signature changes nothing');
reset role;
select app.hmac_hex(replace(:'hook', '499900', '100'), 'local_webhook_secret') as hooksig_small \gset
set role anon;
select test.eq(public.razorpay_webhook(replace(:'hook', '499900', '100'), :'hooksig_small'), 'amount differs', 'a payment of another amount is not accepted');
select test.eq(public.razorpay_webhook(:'hook', :'hooksig'), 'ok', 'Razorpay''s signed webhook is accepted');
select test.eq(public.razorpay_webhook(:'hook', :'hooksig'), 'ok', 'and again, harmlessly');
select test.eq(public.razorpay_webhook('{"event": "payment.captured", "payload": {}}', 'x'), 'ignored', 'anything else is ignored');
reset role;
select test.eq((select status || '|' || paid_via || '|' || rzp_method || '|' || (captured_at is not null)::text from public.online_bookings where token = (:'pay3'::jsonb)->>'token'),
  'paid|webhook|upi|true', 'paid by the webhook, money captured');
select test.eq((select count(*) from public.subscriptions s join public.members m on m.id = s.member_id where m.phone = '9703133333')::int, 1, 'one subscription');
select test.eq((select s.kind || '|' || coalesce(s.sessions_total::text, 'open') from public.subscriptions s join public.members m on m.id = s.member_id where m.phone = '9703133333'),
  'gym|open', 'group coaching: a gym subscription at their time, six days a week');

-- The 5-minute check: a payment found at Razorpay, and a hold that ran out -----------------------------------------------
set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_adv_615'), 'term', '4w', 'start', :'d0',
  'name', 'Sweep Sam', 'phone', '9703144444', 'agree', true)) as pay4 \gset
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_adv_615'), 'term', '4w', 'start', :'d0',
  'name', 'Gone Gopal', 'phone', '9703155555', 'agree', true, 'consult', jsonb_build_object('summary', 'Goal: strength.'))) as pay5 \gset
reset role;
insert into app.rzp_mock_payments values ('pay_SWEEP01', (:'pay4'::jsonb)->>'order_id', 'authorized', 499900, 'card');
update public.online_bookings set hold_until = now() - interval '5 minutes' where token in ((:'pay4'::jsonb)->>'token', (:'pay5'::jsonb)->>'token');
select test.eq(app.run_booking_sweep() >= 2, true, 'the check runs');
select test.eq((select status || '|' || paid_via from public.online_bookings where token = (:'pay4'::jsonb)->>'token'), 'paid|sweep', 'a payment found at Razorpay makes the member');
select test.eq((select status || '|' || (lead_at is not null)::text from public.online_bookings where token = (:'pay5'::jsonb)->>'token'), 'expired|true', 'an unpaid hold runs out');
select test.eq((select position('didn''t finish paying' in f.notes) > 0 and position('Goal: strength.' in f.notes) > 0 from public.follow_ups f join public.members m on m.id = f.member_id
  where m.phone = '9703155555' and f.type = 'Ready To Sign Up'), true, 'and the front desk is asked to call them');
update public.online_bookings set last_checked_at = null where token = (:'pay4'::jsonb)->>'token';
select app.run_booking_sweep();
select test.eq((select (captured_at is not null)::text || '|' || rzp_method from public.online_bookings where token = (:'pay4'::jsonb)->>'token'), 'true|card',
  'money left authorized is captured');
select test.eq((select status from app.rzp_mock_payments where id = 'pay_SWEEP01'), 'captured', 'at Razorpay');

-- The receipt page checks a payment still being confirmed ----------------------------------------------------------------
set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_adv_615'), 'term', '12w', 'start', :'d0',
  'name', 'Check Chitra', 'phone', '9703166666', 'agree', true)) as pay6 \gset
select test.eq(public.booking_check((:'pay6'::jsonb)->>'token')->>'status', 'held', 'nothing paid yet');
reset role;
insert into app.rzp_mock_payments values ('pay_CHECK01', (:'pay6'::jsonb)->>'order_id', 'captured', 1399900, 'netbanking');
update public.online_bookings set last_checked_at = null where token = (:'pay6'::jsonb)->>'token';
set role anon;
select test.eq(public.booking_check((:'pay6'::jsonb)->>'token')->>'status', 'paid', 'once Razorpay has it, the page shows paid');
reset role;

-- Seats run out ------------------------------------------------------------------------------------------------------------
set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_vip_night'), 'term', '4w', 'start', :'d0', 'name', 'Vip One', 'phone', '9703177771', 'agree', true)) as v1 \gset
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_vip_night'), 'term', '4w', 'start', :'d0', 'name', 'Vip Two', 'phone', '9703177772', 'agree', true));
select test.fails(format($$select public.booking_start(jsonb_build_object('slot_id', %L, 'term', '4w', 'start', %L, 'name', 'Vip Three', 'phone', '9703177773', 'agree', true))$$,
  (select v from t_b where k = 'slot_vip_night'), :'d0'), 'just filled up', 'the third person can''t take a seat that is held');
select test.eq((select (s->>'left')::int from jsonb_array_elements(public.booking_availability(jsonb_build_object('program', 'vip', 'term', '4w', 'start', :'d0'))->'slots') s
  where s->>'label' = 'Night'), 0, 'and sees it full');
select test.eq((select (s->>'left')::int from jsonb_array_elements(public.booking_availability(jsonb_build_object('program', 'vip', 'term', '4w', 'start', (:'d0'::date + 28)::text))->'slots') s
  where s->>'label' = 'Night'), 2, 'four weeks later the seats are free again');
reset role;
-- Vip One's hold ran out and a third person took the seat; then Vip One's payment arrives: kept, flagged.
update public.online_bookings set hold_until = now() - interval '1 minute' where token = (:'v1'::jsonb)->>'token';
set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_vip_night'), 'term', '4w', 'start', :'d0', 'name', 'Vip Three', 'phone', '9703177773', 'agree', true));
reset role;
select app.hmac_hex(((:'v1'::jsonb)->>'order_id') || '|pay_LATE01', 'local_mock_secret_0123456789') as sig_late \gset
set role anon;
select test.eq(public.booking_confirm(jsonb_build_object('token', (:'v1'::jsonb)->>'token', 'order_id', (:'v1'::jsonb)->>'order_id', 'payment_id', 'pay_LATE01', 'signature', :'sig_late'))->>'status',
  'paid', 'a payment after the hold ran out is still accepted');
reset role;
select test.eq((select over_capacity from public.online_bookings where token = (:'v1'::jsonb)->>'token'), true, 'and flagged: that time was full');
select test.eq((select position('already full' in f.notes) > 0 from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703177771' and f.type = 'Confirmation Calls'),
  true, 'the front desk is told to offer another time');

-- Members sold at the desk on a linked batch take seats too ----------------------------------------------------------------
select id as batch from public.batches where studio_id = :studio and active order by start_time limit 1 \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select public.save_online_slots(:studio, (select jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label, 'start', to_char(s.start_time, 'HH24:MI'),
  'end', to_char(s.end_time, 'HH24:MI'), 'capacity', s.capacity, 'prices', s.prices, 'note', s.note, 'active', s.active,
  'batch_id', case when s.program = 'advanced' and s.start_time = '07:30' then :'batch' end)) from public.online_slots s where s.studio_id = :studio));
reset role;
select test.eq((select batch_id::text from public.online_slots where id = (select v from t_b where k = 'slot_adv_730')::uuid), :'batch', 'the owner links a start time to a batch');
insert into public.subscriptions (studio_id, member_id, plan_id, kind, start_date, base_end_date, selling_price, batch_id)
select :studio, m.id, (select id from public.plans where studio_id = :studio and kind = 'gym' and active limit 1), 'gym', :'d0'::date - 3, :'d0'::date + 30, 1000, :'batch'
from public.members m where m.phone = '9703111111';
set role anon;
select test.eq((select (s->>'left')::int from jsonb_array_elements(public.booking_availability(jsonb_build_object('program', 'advanced', 'term', '4w', 'start', :'d0'))->'slots') s
  where s->>'start' = '07:30'), 7, 'a member on that batch takes a seat');
reset role;

-- Day Club: on sale from its date; the founding-member offer while places last --------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select public.save_booking_settings(:studio, jsonb_build_object('programs', (select jsonb_agg(case when p->>'code' = 'dayclub'
    then p || jsonb_build_object('sale_from', (current_date + 3)::text, 'start_from', null) else p end) from jsonb_array_elements(app.default_booking()->'programs') p)));
reset role;
set role anon;
select test.fails(format($$select public.booking_start(jsonb_build_object('slot_id', %L, 'term', '1m', 'start', %L, 'name', 'Early Bird', 'phone', '9703188881', 'agree', true))$$,
  (select v from t_b where k = 'slot_day_1130'), :'d0'), 'opens for booking on', 'Day Club can''t be booked before its sale opens');
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select public.save_booking_settings(:studio, jsonb_build_object(
  'founding', jsonb_build_object('program', 'dayclub', 'from', (current_date - 1)::text, 'to', (current_date + 10)::text, 'limit', 1),
  'programs', (select jsonb_agg(case when p->>'code' = 'dayclub' then p || jsonb_build_object('sale_from', null, 'start_from', null,
                 -- (12 months is shown but not sold by default since part 26: on sale here)
                 'terms', (select jsonb_agg(t || '{"sale": "on"}') from jsonb_array_elements(p->'terms') t)) else p end)
               from jsonb_array_elements(app.default_booking()->'programs') p)));
reset role;
set role anon;
select test.eq((public.booking_catalog()->'founding'->>'active')::boolean, true, 'the founding offer is open');
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_day_1130'), 'term', '12m', 'start', :'d0', 'name', 'First Fifty', 'phone', '9703188882', 'agree', true)) as f1 \gset
select test.eq(((:'f1'::jsonb)->>'amount')::bigint, 899900::bigint, '11:30 AM Day Club for 12 months: ₹8,999');
select test.eq((public.booking_catalog()->'founding'->>'left')::int, 0, 'the held booking takes the last founding place');
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_day_1130'), 'term', '1m', 'start', :'d0', 'name', 'Second Comer', 'phone', '9703188883', 'agree', true)) as f2 \gset
reset role;
select test.eq((select string_agg(founding::text, ',' order by created_at) from public.online_bookings where token in ((:'f1'::jsonb)->>'token', (:'f2'::jsonb)->>'token')),
  'true,false', 'only the first gets it');
select test.eq((select (end_date - start_date + 1) from public.online_bookings where token = (:'f1'::jsonb)->>'token'), 336, '12 months is 336 days');

-- GST on: the price paid is the bill's total --------------------------------------------------------------------------------
update public.studios set settings = settings || '{"gst": {"enabled": true, "rate": 18}}' where id = :studio;
select app.hmac_hex(((:'f2'::jsonb)->>'order_id') || '|pay_GST01', 'local_mock_secret_0123456789') as sig_gst \gset
set role anon;
select public.booking_confirm(jsonb_build_object('token', (:'f2'::jsonb)->>'token', 'order_id', (:'f2'::jsonb)->>'order_id', 'payment_id', 'pay_GST01', 'signature', :'sig_gst'));
reset role;
select test.eq((select s.gst_rate || '|' || (s.total_amount between 998.99 and 999)::text || '|' || app.sub_balance(s.id)
  from public.subscriptions s join public.online_bookings b on b.subscription_id = s.id where b.token = (:'f2'::jsonb)->>'token'), '18.00|true|0.00', 'tax is inside the ₹999, nothing is left due');
update public.studios set settings = settings || jsonb_build_object('gst', (select v::jsonb from t_b where k = 'gst')) where id = :studio;

-- Checks on what the owner saves --------------------------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select test.fails($$select public.save_booking_settings('00000000-0000-4000-8000-000000000001', '{"programs": [{"code": "x y", "name": "A", "family": "coaching", "kind": "gym", "terms": [{"code": "4w", "days": 28, "price": 10}]}]}')$$,
  'program code', 'program codes are simple');
select test.fails($$select public.save_booking_settings('00000000-0000-4000-8000-000000000001', '{"programs": [{"code": "a1", "name": "A", "family": "coaching", "kind": "gym", "terms": [{"code": "4w", "days": 28}]}]}')$$,
  'Give A a price', 'coaching needs a price');
select test.fails($$select public.save_booking_settings('00000000-0000-4000-8000-000000000001', '{"programs": [{"code": "a1", "name": "A", "family": "general", "kind": "gym", "terms": [{"code": "1m", "days": 0}]}]}')$$,
  'between 1 and 400', 'days make sense');
select test.fails($$select public.save_online_slots('00000000-0000-4000-8000-000000000001', '[{"program": "vip", "label": "X", "start": "10:00", "end": "09:00", "capacity": 2}]')$$,
  'ends before it starts', 'a start time ends after it starts');
select test.fails($$select public.save_online_slots('00000000-0000-4000-8000-000000000001', '[{"program": "vip", "label": "X", "start": "10:00", "end": "11:00", "capacity": 0}]')$$,
  'between 1 and 200', 'and has seats');
select test.eq(jsonb_array_length(public.online_booking_list(:studio)) >= 10, true, 'the owner sees the bookings');
select set_config('request.jwt.claim.sub', :desk, false);
select test.eq((select count(*) from public.online_bookings where studio_id = :studio)::int >= 10, true, 'so does the front desk');
select test.eq(public.booking_recheck((select id from public.online_bookings where token = (:'f1'::jsonb)->>'token')), 'held', 'and can check one with Razorpay');
reset role;

-- Robots and repeats ----------------------------------------------------------------------------------------------------------
set role anon;
select test.eq(public.booking_start('{"website": "http://spam"}')->>'token', null::text, 'a robot gets a polite answer and nothing is saved');
select public.booking_start(jsonb_build_object('slot_id', (select v from t_b where k = 'slot_day_1130'), 'term', '1m', 'start', (:'d0'::date + 7 * g)::text,
  'name', 'Busy Bee', 'phone', '9703199999', 'agree', true)) from generate_series(1, 6) g;
select test.fails(format($$select public.booking_start(jsonb_build_object('slot_id', %L, 'term', '1m', 'start', %L, 'name', 'Busy Bee', 'phone', '9703199999', 'agree', true))$$,
  (select v from t_b where k = 'slot_day_1130'), (:'d0'::date + 49)::text), 'several bookings', 'one number can''t start bookings without end');
reset role;
select test.eq((select count(*) from public.online_bookings where phone = '9703199999' and status = 'held')::int, 1, 'each new booking gives back their earlier held seat');

select 'online booking: ok';
