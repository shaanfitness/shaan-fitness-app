-- Database tests: Day Club's full timetable, actual and offer prices, by-request times, and the sender (part 16).
-- Runs after 21_booking_funnel.sql on the same database (Razorpay's stand-in and test keys are already there).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
create temp table t_d (k text primary key, v text);
grant all on t_d to anon, authenticated;
insert into t_d select 'day_0615', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '06:15';
insert into t_d select 'day_1930', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '19:30';
insert into t_d select 'day_1200', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '12:00';

-- The timetable --------------------------------------------------------------------------------------------------------------
select test.eq((select string_agg(to_char(start_time, 'HH24:MI'), ',' order by start_time) from public.online_slots where studio_id = :studio and program = 'dayclub' and restricted),
  '06:15,07:30,08:45,18:30,19:00,19:30', 'early mornings and 6:30 to 7:30 PM are by request');
select test.eq((select string_agg(to_char(end_time - start_time, 'HH24:MI'), ',' order by start_time) from public.online_slots
  where studio_id = :studio and program = 'dayclub' and start_time in ('06:15', '07:30', '08:45', '10:00', '19:30')), '01:00,01:00,01:00,01:30,01:30',
  'the early mornings are an hour, the rest 90 minutes');
select test.eq((select prices->>'1m' from public.online_slots where id = (select v from t_d where k = 'day_1200')::uuid), '999', '12 noon is new, at ₹999');
select test.eq((select count(*) from public.online_slots where studio_id = :studio and program = 'dayclub' and (list_prices->>'1m')::int = 2999)::int, 20,
  'every Day Club time has its actual price, ₹2,999 a month');
select test.eq((select string_agg(distinct program || ':' || capacity, ',' order by program || ':' || capacity) from public.online_slots
  where studio_id = :studio and program in ('advanced', 'elite', 'vip', 'dayclub')), 'advanced:8,dayclub:10,elite:6,vip:2', 'seats: group 8, Elite 6, VIP 2, Day Club 10');
select test.eq((select p->>'format' from jsonb_array_elements(app.booking_settings(:studio)->'programs') p where p->>'code' = 'dayclub'),
  '90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM', 'Day Club says its hours (part 17)');
select test.eq((select string_agg(distinct prices->>'1m', ',') from public.online_slots where studio_id = :studio and program = 'dayclub' and restricted), '2999',
  'the filled times are ₹2,999 a month, mornings too (part 17)');

set role anon;
select test.eq((select (s->>'restricted')::boolean and (s->'list_prices'->>'1m')::int = 2999 from jsonb_array_elements(public.booking_catalog()->'slots') s
  where s->>'program' = 'dayclub' and s->>'start' = '06:15'), true, 'the website knows a time is filled, and its price');
select test.eq((select (s->>'restricted')::text || '|' || (s->>'left') || '|' || (s->>'price') from jsonb_array_elements(public.booking_availability(
  '{"program": "dayclub", "term": "1m"}')->'slots') s where s->>'start' = '06:15'), 'true|0|2999', 'a filled time shows no seats, at ₹2,999');
select test.fails(format($$select public.booking_start(jsonb_build_object('slot_id', %L, 'term', '1m', 'name', 'Ravi Teja', 'phone', '9703140001', 'agree', true))$$,
  (select v from t_d where k = 'day_0615')), 'is full', 'a filled time can''t be booked');
select test.fails(format($$select public.booking_request(jsonb_build_object('slot_id', %L, 'term', '1m', 'name', 'Ravi Teja', 'phone', '9703140001'))$$,
  (select v from t_d where k = 'day_0615')), 'is full', 'or requested');
select test.fails(format($$select public.booking_request(jsonb_build_object('slot_id', %L, 'term', '1m', 'name', 'Ravi Teja', 'phone', '9703140001'))$$,
  (select v from t_d where k = 'day_1200')), 'right away', 'an open time is booked, not requested');
reset role;

-- Before booking opens, a time can be chosen as a request ----------------------------------------------------------------------
update public.studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'dayclub'
  then p || jsonb_build_object('sale_from', (current_date + 20)::text) else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p))
where id = :studio;
set role anon;
select public.booking_request(jsonb_build_object('slot_id', (select v from t_d where k = 'day_1200'), 'term', '1m', 'name', 'Ravi Teja', 'phone', '+91 97031 40001',
  'email', 'Ravi@Example.com', 'session', 'sess-request-00001', 'source', jsonb_build_object('utm_source', 'instagram', 'utm_campaign', 'dayclub999'))) as rq \gset
select test.eq((:'rq'::jsonb)->>'mode', 'request', 'the request is taken');
reset role;
select test.eq((select status || '|' || amount || '|' || general_price || '|' || (plan->>'request') || '|' || (lead_at is not null)::text from public.online_bookings
  where token = (:'rq'::jsonb)->>'token'), 'requested|999.00|2999.00|presale|true', 'kept as a request with its price, and the front desk told');
select test.eq((select kind || '|' || source_promotion || '|' || email from public.members where phone = '9703140001'), 'enquiry|Website|ravi@example.com',
  'the person is an enquiry from the website');
select test.eq((select f.notes like 'Chose a time on the website before booking opened: Day Club (1 month), Day Club · 12:00 PM–1:30 PM%Came from: instagram.%when booking opens%'
  from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703140001'), true, 'the front desk''s call says what they chose');
select test.eq((select count(*) from public.staff_alerts where studio_id = :studio and title = 'Ravi Teja chose Day Club before booking opened')::int, 1, 'and an alert');
select test.eq((select scope || '|' || (body like 'Hi Ravi, welcome to %Website: https://www.shaanfitness.com%Day Club, from Rs. 999 a month: https://www.shaanfitness.com/day-club%')::text
  from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703140001' and x.channel = 'whatsapp'), 'website|true',
  'the welcome on WhatsApp: the app, the website and Day Club');
select test.eq((select x.to_address || '|' || x.scope || '|' || (x.html like '%<h1%Welcome to %Visit our website%')::text
  from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703140001' and x.channel = 'email'), 'ravi@example.com|website|true',
  'and by email, designed');
select test.eq((select count(*) from public.booking_events where session = 'sess-request-00001' and event = 'lead')::int, 1, 'the funnel counts it as a lead');
set role anon;
select test.eq(public.booking_request(jsonb_build_object('slot_id', (select v from t_d where k = 'day_1200'), 'term', '3m', 'name', 'Ravi Teja', 'phone', '9703140001'))->>'token',
  (:'rq'::jsonb)->>'token', 'asking again for the same time updates the same request');
reset role;
select test.eq((select term || '|' || amount from public.online_bookings where token = (:'rq'::jsonb)->>'token'), '3m|2699.00', 'with the new length and price');
select test.eq((select count(*) from public.follow_ups f join public.members m on m.id = f.member_id where m.phone = '9703140001')::int, 1, 'and no second call');
set role anon;
select public.booking_request(jsonb_build_object('slot_id', (select v from t_d where k = 'day_1200'), 'term', '1m', 'name', 'Lakshmi', 'phone', '9703140002')) as pre \gset
select test.eq(public.booking_request(jsonb_build_object('slot_id', (select v from t_d where k = 'day_1200'), 'term', '1m', 'name', 'Robot', 'phone', '9703140003', 'website', 'x'))->>'token',
  null, 'robots get nothing');
select test.fails(format($$select public.booking_request(jsonb_build_object('slot_id', %L, 'term', '1m', 'name', 'A', 'phone', '9703140004'))$$,
  (select v from t_d where k = 'day_1200')), 'Enter your name', 'a name is needed');
reset role;
select test.eq((select status || '|' || (plan->>'request') from public.online_bookings where token = (:'pre'::jsonb)->>'token'), 'requested|presale', 'a second person''s request');
update public.studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'dayclub'
  then p || '{"sale_from": null}'::jsonb else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p))
where id = :studio;

-- The dashboard sets by-request, the actual price and the price paid ----------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select public.save_online_slots(:studio, (select jsonb_agg(jsonb_build_object('id', s->>'id', 'program', s->>'program', 'label', s->>'label', 'start', s->>'start',
  'end', s->>'end', 'capacity', s->'capacity', 'prices', s->'prices', 'note', s->>'note', 'batch_id', s->>'batch_id', 'active', s->'active',
  'restricted', case when s->>'program' = 'dayclub' and s->>'start' = '19:30' then false else (s->>'restricted')::boolean end,
  'list_prices', case when s->>'program' = 'dayclub' and s->>'start' = '12:00' then '{"1m": "3499", "3m": ""}'::jsonb else s->'list_prices' end))
  from jsonb_array_elements(public.booking_admin(:studio)->'slots') s));
select test.eq((select (s->>'restricted')::text || '|' || (s->'list_prices')::text from jsonb_array_elements(public.booking_admin(:studio)->'slots') s
  where s->>'program' = 'dayclub' and s->>'start' = '12:00'), 'false|{"1m": 3499}', 'the actual price is saved (empty ones left out)');
select test.eq((select restricted from public.online_slots where id = (select v from t_d where k = 'day_1930')::uuid), false, '7:30 PM opened to everyone');
select test.eq((select restricted from public.online_slots where id = (select v from t_d where k = 'day_0615')::uuid), true, 'the others stay filled');
select test.fails($$select public.save_online_slots('00000000-0000-4000-8000-000000000001', '[{"program": "dayclub", "label": "X", "start": "10:00", "end": "11:00", "capacity": 2, "list_prices": {"1m": "abc"}}]')$$,
  'Prices must be numbers', 'prices must be numbers');
select test.eq((public.booking_admin(:studio)->'channels'->>'whatsapp')::boolean, false, 'the dashboard sees WhatsApp is not connected yet');
select set_config('request.jwt.claim.sub', '', false);
reset role;

-- Paid online: the receipt with the app links, on WhatsApp and by email ---------------------------------------------------------
select test.eq((select string_agg(distinct x.scope || '|' || (x.body like '%Receipt %/booking/receipt/%Get the % app:%Android: https://play.google.com/%')::text, ',')
  from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703122222' and x.channel = 'whatsapp' and x.source = 'bill'), 'website|true',
  'the receipt on WhatsApp, with the app to install');
select test.eq((select string_agg(distinct (x.html like '%Payment received. Welcome, Asha!%Receipt%Rs. 7,999%Elite Coaching · 4 weeks%Android app%/booking/receipt/%View and download your receipt%')::text, ',')
  from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703122222' and x.channel = 'email'), 'true', 'and the receipt by email, designed');

-- The sender ---------------------------------------------------------------------------------------------------------------------
select test.eq(app.urlencode('a b&c=₹1'), 'a%20b%26c%3D%E2%82%B91', 'form fields are percent-encoded in UTF-8');
create table app.http_mock_log (id bigserial primary key, method text, url text, headers jsonb, type text, body text);
create or replace function app.http_call(p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 10000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into app.http_mock_log (method, url, headers, type, body) values (p_method, p_url, p_headers, p_type, p_body);
  if p_url like 'https://api.ultramsg.com/%' then
    if p_body like '%to=%2B919703140002%' then return jsonb_build_object('status', 200, 'body', '{"error": "Phone number is not on WhatsApp"}'); end if;
    return jsonb_build_object('status', 200, 'body', '{"sent": "true", "message": "ok", "id": 7}');
  elsif p_url like 'https://api.green-api.com/%' then return jsonb_build_object('status', 200, 'body', '{"idMessage": "GREEN1"}');
  elsif p_url like 'https://graph.facebook.com/%' then return jsonb_build_object('status', 200, 'body', '{"messages": [{"id": "wamid.1"}]}');
  elsif p_url like '%/mail/send' then return jsonb_build_object('status', 200, 'body', '{"ok": true, "id": "<m1@shaanfitness>"}');
  end if;
  return jsonb_build_object('status', 404, 'body', 'not found');
end $$;

-- An automatic message YDL sends today, a test, and one that waited too long.
insert into public.messages (studio_id, channel, member_id, to_address, body, source, dedupe_key)
select :studio, 'whatsapp', id, '919703199991', 'Happy birthday', 'birthday', 'birthday:test22' from public.members where phone = '9703140001';
insert into public.messages (studio_id, channel, to_address, body, source) values (:studio, 'whatsapp', '919703199992', 'Test message', 'test');
insert into public.messages (studio_id, channel, to_address, body, source, scope, created_at, send_after)
values (:studio, 'whatsapp', '919703199993', 'Old one', 'single', 'website', now() - interval '3 days', now() - interval '3 days');

select test.eq(app.run_message_sender(), 0, 'nothing goes out while nothing is connected');
select test.eq((select status from public.messages where dedupe_key = 'birthday:test22'), 'skipped', 'YDL''s kind of message is skipped while YDL sends them');
select test.eq((select status from public.messages where body = 'Old one'), 'skipped', 'a message that waited more than 2 days is not sent by itself');
select test.eq((select status from public.messages where body = 'Test message'), 'queued', 'a test waits for the connection');

update public.studios set settings = jsonb_set(settings, '{whatsapp}', coalesce(settings->'whatsapp', '{}'::jsonb)
  || '{"provider": "ultramsg", "instance_id": "instance123"}'::jsonb) where id = :studio;
insert into public.studio_secrets (studio_id, key, value) values (:studio, 'whatsapp_token', 'tok_secret') on conflict (studio_id, key) do update set value = excluded.value;
update public.studios set settings = jsonb_set(settings, '{email}', coalesce(settings->'email', '{}'::jsonb)
  || '{"host": "smtp.gmail.com", "port": 465, "security": "SSL", "username": "shaanfitnessgym@gmail.com", "sender_name": "Shaan Fitness"}'::jsonb) where id = :studio;
insert into public.studio_secrets (studio_id, key, value) values (:studio, 'smtp_password', 'app-pass-1234') on conflict (studio_id, key) do update set value = excluded.value;
select test.eq(app.channel_state(:studio)->>'whatsapp' || '|' || (app.channel_state(:studio)->>'email'), 'true|true', 'both connected');

select app.run_message_sender(200) as sent \gset
select test.eq(:sent > 0, true, 'the waiting messages go out');
select test.eq((select status || '|' || provider_id from public.messages where body = 'Test message'), 'sent|7', 'the test went out');
select test.eq((select count(*) from app.http_mock_log where url = 'https://api.ultramsg.com/instance123/messages/chat' and type = 'application/x-www-form-urlencoded'
  and body like 'token=tok_secret&to=%2B919703199992&body=Test%20message')::int, 1, 'to UltraMsg, with the token and the number');
select test.eq((select x.status from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703140001' and x.channel = 'whatsapp' and x.source = 'enquiry'),
  'sent', 'the welcome went out');
select test.eq((select x.status || '|' || x.error from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703140002' and x.channel = 'whatsapp'
  and x.source = 'enquiry' and x.dedupe_key like 'enquiry:%'), 'failed|Phone number is not on WhatsApp', 'a failure keeps the service''s reason');
select test.eq((select string_agg(distinct x.status || '|' || x.provider_id, ',') from public.messages x join public.members m on m.id = x.member_id where m.phone = '9703122222' and x.channel = 'email'),
  'sent|<m1@shaanfitness>', 'the receipt emails went out');
select test.eq((select (body::jsonb->>'host') || '|' || (body::jsonb->>'port') || '|' || (body::jsonb->>'secure') || '|' || (body::jsonb->>'user') || '|' || (body::jsonb->>'from_name')
  || '|' || (body::jsonb->>'to') || '|' || (body::jsonb->>'html' like '<!doctype html>%')::text from app.http_mock_log
  where url = 'https://www.shaanfitness.com/mail/send' and body::jsonb->>'to' = 'asha@example.com' order by id limit 1),
  'smtp.gmail.com|465|ssl|shaanfitnessgym@gmail.com|Shaan Fitness|asha@example.com|true', 'through the website''s mail relay, from the studio''s mailbox');
select test.eq((select count(*) from public.messages where studio_id = :studio and status in ('queued', 'sending') and channel in ('whatsapp', 'email'))::int, 0, 'nothing left waiting');
select test.eq(app.run_message_sender(), 0, 'running again sends nothing twice');

-- Green API and Meta's Cloud API.
update public.studios set settings = jsonb_set(settings, '{whatsapp,provider}', '"greenapi"') where id = :studio;
insert into public.messages (studio_id, channel, to_address, body, source) values (:studio, 'whatsapp', '9703199994', 'Green test', 'test');
select app.run_message_sender();
select test.eq((select status || '|' || provider_id from public.messages where body = 'Green test'), 'sent|GREEN1', 'Green API');
select test.eq((select body::jsonb->>'chatId' from app.http_mock_log where url like 'https://api.green-api.com/waInstanceinstance123/sendMessage/tok_secret'),
  '919703199994@c.us', 'a 10-digit number gets India''s code');
update public.studios set settings = jsonb_set(settings, '{whatsapp,provider}', '"cloud_api"') where id = :studio;
insert into public.messages (studio_id, channel, to_address, body, source) values (:studio, 'whatsapp', '919703199995', 'Cloud test', 'test');
select app.run_message_sender();
select test.eq((select status || '|' || provider_id from public.messages where body = 'Cloud test'), 'sent|wamid.1', 'Cloud API');
select test.eq((select headers->>'Authorization' from app.http_mock_log where url like 'https://graph.facebook.com/%'), 'Bearer tok_secret', 'with the token as a bearer');

-- "All automatic messages": the owner's switch.
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select test.fails($$select public.save_message_settings('00000000-0000-4000-8000-000000000001', 'whatsapp', '{"send_scope": "some"}')$$, 'Choose which messages', 'only two choices');
select public.save_message_settings(:studio, 'whatsapp', '{"send_scope": "all"}');
select test.eq((public.message_channels(:studio)->>'scope'), 'all', 'the owner chose all');
select set_config('request.jwt.claim.sub', :desk, false);
select test.eq((select count(*) from jsonb_array_elements(public.online_booking_list(:studio)) b
  where b->>'name' = 'Ravi Teja' and not (b->>'restricted')::boolean and jsonb_array_length(b->'messages') = 2)::int, 1, 'the bookings list shows the request and its messages');
select test.eq((select e->>'wanted' || '|' || (e->'messages'->0->>'status') from jsonb_array_elements(public.online_enquiry_list(:studio, 30)) e where e->>'phone' = '9703140001'),
  'Day Club · 3 months · Day Club · 12:00 PM–1:30 PM|sent', 'the enquiries list: what they wanted, and the welcome sent');
select test.fails($$select public.save_message_settings('00000000-0000-4000-8000-000000000001', 'whatsapp', '{"send_scope": "website"}')$$, 'permission', 'the front desk can''t switch it');
select set_config('request.jwt.claim.sub', '', false);
reset role;
insert into public.messages (studio_id, channel, member_id, to_address, body, source, dedupe_key)
select :studio, 'whatsapp', id, '919703199996', 'Happy birthday again', 'birthday', 'birthday:test22b' from public.members where phone = '9703140001';
select app.run_message_sender();
select test.eq((select status from public.messages where dedupe_key = 'birthday:test22b'), 'sent', 'then automatic messages go out too');
set role anon;
select test.fails($$select public.message_channels('00000000-0000-4000-8000-000000000001')$$, 'permission denied', 'visitors can''t see the message settings');
select test.fails($$select app.run_message_sender()$$, 'permission denied', 'or send');
reset role;

select 'day club and sender: ok';
