-- Database tests: Day Club all day, the booking funnel, where visitors came from, "send me my plan" (part 14).
-- Runs after 20_online_booking.sql on the same database (Razorpay's stand-in and test keys are already there).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
create temp table t_f (k text primary key, v text);
grant all on t_f to anon, authenticated;
insert into t_f select 'slot_day_1600', id::text from public.online_slots where studio_id = '00000000-0000-4000-8000-000000000001' and program = 'dayclub' and start_time = '16:00';
insert into t_f select 'slot_elite_eve', id::text from public.online_slots where studio_id = '00000000-0000-4000-8000-000000000001' and program = 'elite' and label = 'Evening';
-- Day Club on sale and starting now, for these tests.
update public.studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'dayclub'
  then p || '{"sale_from": null, "start_from": null}'::jsonb else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p))
where id = :studio;

-- Day Club: 13 start times, 10 AM to 6 PM, 10 seats each -------------------------------------------------------------
select test.eq((select string_agg(to_char(start_time, 'HH24:MI'), ',' order by start_time) from public.online_slots where studio_id = :studio and program = 'dayclub' and active),
  '10:00,10:30,11:00,11:30,14:00,14:30,15:00,15:30,16:00,16:30,17:00,17:30,18:00', 'Day Club starts every 30 minutes from 10 AM to 6 PM, with a break at 1');
select test.eq((select string_agg(distinct capacity::text, ',') from public.online_slots where studio_id = :studio and program = 'dayclub'), '10', '10 members per start time');
select test.eq((select string_agg(to_char(end_time, 'HH24:MI'), ',' order by start_time) from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time >= '16:00'),
  '17:30,18:00,18:30,19:00,19:30', 'each one 90 minutes, the last ending 7:30 PM');
select test.eq((select prices->>'1m' from public.online_slots where id = (select v from t_f where k = 'slot_day_1600')::uuid), '1499', '4 PM is priced like 3:30 PM');
select test.eq((select count(*) from public.online_slots where studio_id = :studio and program = 'evening' and active)::int, 0, 'no separate Evening start times');
set role anon;
select test.eq((select count(*) from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'evening')::int, 0, 'Evening is not sold on its own');
select test.eq((select p->>'format' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'dayclub'),
  '90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM', 'Day Club says its new hours');
select test.eq(jsonb_array_length(public.booking_availability('{"program": "dayclub", "term": "1m"}')->'slots'), 13, 'and offers all 13 times');

-- The funnel ----------------------------------------------------------------------------------------------------------------------
select public.booking_track('{"session": "sess-instagram-0001", "event": "open", "source": {"utm_source": "Instagram", "utm_campaign": "dec-reel", "ref": "l.instagram.com"}}');
select public.booking_track('{"session": "sess-instagram-0001", "event": "open"}');
select public.booking_track('{"session": "sess-instagram-0001", "event": "consult", "program": "elite"}');
select public.booking_track('{"session": "sess-instagram-0001", "event": "paid"}');
select public.booking_track('{"session": "short", "event": "open"}');
select public.booking_track('{"session": "sess-google-000002", "event": "open", "source": {"gclid": "abc"}}');
select public.booking_track('{"session": "sess-direct-000003", "event": "open", "source": {"utm_source": "<script>alert(1)</script>"}}');
select test.fails($$select * from public.booking_events$$, 'permission denied', 'visitors can''t read the funnel');
reset role;
select test.eq((select count(*) from public.booking_events where session = 'sess-instagram-0001' and event = 'open')::int, 1, 'a step repeated is counted once');
select test.eq((select count(*) from public.booking_events where session = 'sess-instagram-0001' and event = 'paid')::int, 0, 'the website can''t claim a payment');
select test.eq((select count(*) from public.booking_events where session = 'short')::int, 0, 'only real session ids');
select test.eq((select source->>'utm_source' || '|' || (source->>'utm_campaign') || '|' || (source->>'ref') from public.booking_events where session = 'sess-instagram-0001' and event = 'open'),
  'instagram|dec-reel|l.instagram.com', 'where they came from is kept, cleaned');
select test.eq((select app.source_name(source) from public.booking_events where session = 'sess-google-000002'), 'google ads', 'an ad click names its network');
select test.eq((select source->>'utm_source' from public.booking_events where session = 'sess-direct-000003'), 'scriptalert1/script', 'and odd characters are dropped');
select test.eq(app.source_name('{"ref": "www.google.co.in"}'), 'google', 'search');
select test.eq(app.source_name('{"ref": "lm.facebook.com"}'), 'facebook.com', 'social');
select test.eq(app.source_name(null), 'direct', 'and direct');

-- A paid booking carries its source and session to the end -----------------------------------------------------------------------
set role anon;
select public.booking_start(jsonb_build_object('slot_id', (select v from t_f where k = 'slot_elite_eve'), 'term', '4w', 'name', 'Funnel Farah', 'phone', '9703166601', 'agree', true,
  'session', 'sess-instagram-0001', 'source', jsonb_build_object('utm_source', 'instagram', 'utm_campaign', 'dec-reel'),
  'consult', jsonb_build_object('summary', 'Goal: Lose fat and feel lighter.'))) as pay \gset
reset role;
select app.hmac_hex(((:'pay'::jsonb)->>'order_id') || '|pay_FUNNEL1', 'local_mock_secret_0123456789') as sig \gset
set role anon;
select public.booking_confirm(jsonb_build_object('token', (:'pay'::jsonb)->>'token', 'order_id', (:'pay'::jsonb)->>'order_id', 'payment_id', 'pay_FUNNEL1', 'signature', :'sig'));
reset role;
select test.eq((select session || '|' || app.source_name(source) from public.online_bookings where token = (:'pay'::jsonb)->>'token'), 'sess-instagram-0001|instagram', 'the booking keeps its session and source');
select test.eq((select string_agg(event || ':' || coalesce(amount::text, '-'), ',' order by id) from public.booking_events where session = 'sess-instagram-0001'),
  'open:-,consult:-,pay:7999.00,paid:7999.00', 'the funnel runs from open to paid, with the money');
select test.eq((select position('Came from: instagram.' in f.notes) > 0 from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703166601' and f.type = 'Confirmation Calls'),
  true, 'the front desk sees where they came from');
set role anon;
select test.eq((public.booking_catalog()->>'booked_week')::int >= 1, true, 'the website can say how many booked this week');
reset role;

-- "Send me my plan" ------------------------------------------------------------------------------------------------------------
set role anon;
select test.fails($$select public.booking_plan_lead('{"name": "Priya", "phone": "123", "recommended": "elite"}')$$, '10-digit', 'a real number');
select test.fails($$select public.booking_plan_lead('{"name": "Priya", "phone": "9703166602", "recommended": "nope"}')$$, 'Choose a program', 'a real program');
select test.eq(public.booking_plan_lead(jsonb_build_object('name', 'Priya 99 http://spam.example', 'phone', '+91 97031 66602', 'recommended', 'elite', 'session', 'sess-lead-0000004',
  'consult', jsonb_build_object('summary', 'Goal: Get fitter.'), 'source', jsonb_build_object('utm_source', 'whatsapp')))->>'ok', 'true', 'a visitor asks for their plan');
reset role;
select test.eq((select kind || '|' || first_name from public.members where phone = '9703166602'), 'enquiry|Priya', 'they become an enquiry');
select test.eq((select m.body like '%Elite Coaching%' and m.body like '%/book?plan=elite%' and m.body not like '%spam%' and m.body not like '%99%'
  from public.messages m join public.members x on x.id = m.member_id where x.phone = '9703166602' and m.channel = 'whatsapp' and m.dedupe_key like 'plan:%'), true,
  'the plan goes to their WhatsApp with the booking link, and nothing they typed but their name');
select test.eq((select position('Asked for their plan on WhatsApp: Elite Coaching recommended. Goal: Get fitter. Came from: whatsapp.' in f.notes) > 0
  from public.follow_ups f join public.members x on x.id = f.member_id where x.phone = '9703166602'), true, 'and the front desk is asked to call');
set role anon;
select public.booking_plan_lead('{"name": "Priya", "phone": "9703166602", "recommended": "vip"}');
select public.booking_plan_lead('{"name": "Priya", "phone": "9703166602", "recommended": "advanced"}');
select test.eq(public.booking_plan_lead('{"website": "x", "phone": "9703166603", "recommended": "elite"}')->>'ok', 'true', 'robots get a polite answer');
reset role;
select test.eq((select count(*) from public.follow_ups f join public.members x on x.id = f.member_id where x.phone = '9703166602' and f.notes like 'Asked for their plan%')::int, 1,
  'one call a day for one number …');
select test.eq((select count(*) from public.messages m join public.members x on x.id = m.member_id where x.phone = '9703166602' and m.dedupe_key like 'plan:%')::int, 1,
  '… and one message');
select test.eq((select count(*) from public.members where phone = '9703166603')::int, 0, 'nothing saved for robots');
select test.eq((select count(*) from public.booking_events where session = 'sess-lead-0000004' and event = 'lead')::int, 1, 'the funnel counts the lead');

-- The dashboard's funnel ---------------------------------------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :desk, false);
select public.booking_funnel(:studio, 30) as f \gset
select test.eq(((:'f'::jsonb)->'steps'->>'open')::int >= 3, true, 'sessions that opened booking');
select test.eq(((:'f'::jsonb)->'steps'->>'paid')::int >= 1, true, 'and that paid');
select test.eq(((:'f'::jsonb)->'paid'->>'revenue')::numeric >= 7999, true, 'with the money');
select test.eq((select (s->>'bookings')::int >= 1 and (s->>'revenue')::numeric >= 7999 and (s->>'visits')::int >= 1 from jsonb_array_elements((:'f'::jsonb)->'sources') s where s->>'source' = 'instagram'),
  true, 'Instagram: visits, bookings and revenue');
select test.eq((select count(*) from jsonb_array_elements(public.online_booking_list(:studio)) b where b->>'source' = 'instagram')::int >= 1, true, 'the bookings list shows the source');
select set_config('request.jwt.claim.sub', '', false);
reset role;
set role anon;
select test.fails($$select public.booking_funnel('00000000-0000-4000-8000-000000000001', 30)$$, 'permission denied', 'visitors can''t see the funnel');
reset role;

select 'booking funnel: ok';

-- The name (part 15) -------------------------------------------------------------------------------------------------------------
set role anon;
select test.eq((select p->>'name' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'dayclub'), 'Day Club', 'it is called Day Club');
reset role;
select test.eq((select count(*) from public.plans where name like 'SF Day Club%')::int + (select count(*) from public.online_bookings where program_name = 'SF Day Club')::int, 0, 'nowhere SF Day Club');
select 'day club name: ok';
