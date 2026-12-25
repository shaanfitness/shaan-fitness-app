-- Database tests: phone notifications (part 86). The website's relay is stood in for; rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000002'''
\set muser '''10000000-0000-4000-8000-000000000005'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261225000105_push.sql
\ir ../migrations/20261225000105_push.sql
begin;
-- The website stand-in: makes keys, and answers 201 for each message (410 for a phone that's gone).
create table public.t_push_calls (path text, body jsonb, at timestamptz default clock_timestamp());
create or replace function app.push_http(p_studio uuid, p_path text, p_body text, p_timeout_ms int default 12000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into public.t_push_calls (path, body) values (p_path, p_body::jsonb);
  if p_path = '/push/keys' then
    return jsonb_build_object('status', 200, 'body', jsonb_build_object('public', 'B' || repeat('A', 86), 'private', repeat('k', 43))::text);
  end if;
  return jsonb_build_object('status', 200, 'body', jsonb_build_object('results',
    (select jsonb_agg(jsonb_build_object('status', case when m->>'endpoint' like '%gone%' then 410 else 201 end)) from jsonb_array_elements(p_body::jsonb->'messages') m))::text);
end $$;
create or replace function pg_temp.sub(p_end text) returns jsonb language sql as $$
  select jsonb_build_object('endpoint', 'https://fcm.googleapis.com/fcm/send/' || p_end, 'keys', jsonb_build_object('p256dh', 'B' || repeat('x', 86), 'auth', repeat('a', 22)), 'device', 'Android · Chrome') $$;
select id as mid from public.members where user_id = :muser and deleted_at is null limit 1 \gset

-- 1. The gym's keys are made once; a client turns notifications on.
select set_config('request.jwt.claim.sub', :muser, false) is not null;
set role authenticated;
select test.eq(public.push_config()->>'public_key', 'B' || repeat('A', 86), 'the public key for the browser');
select test.eq(public.push_config()->>'public_key', 'B' || repeat('A', 86), 'the same key again');
select public.push_subscribe(pg_temp.sub('rohit-phone')) is not null;
select public.push_subscribe(pg_temp.sub('rohit-phone')) is not null;
select test.eq((public.push_config()->>'devices')::int, 1, 'one phone, however often it says hello');
select test.eq((select count(*) from public.push_subscriptions), 1::bigint, 'a client sees only their own phones');
select test.fails($$select public.push_subscribe('{"endpoint": "http://x"}')$$, '%no notification address%', 'a bad address is refused');
reset role;
select test.eq((select count(*) from public.t_push_calls where path = '/push/keys'), 1::bigint, 'keys made once');
select test.eq((select count(*) from public.studio_secrets where studio_id = :studio and key like 'push_vapid_%'), 2::bigint, 'kept with the studio''s secrets');
set role anon;
select test.fails($$select public.push_config()$$, '%permission denied%', 'not signed in: nothing');
reset role;

-- 2. An app notification reaches the phone within the minute.
insert into public.notifications (studio_id, member_id, title, body) values (:studio, :'mid', 'Your plan starts tomorrow', 'See you at 6:15 AM.');
select test.eq((select count(*) from app.push_outbox where sent_at is null and kind = 'app'), 1::bigint, 'waiting in the outbox');
select test.eq(app.push_flush(), 1, 'sent');
select test.eq((select body->'messages'->0->'payload'->>'title' || '|' || (body->'messages'->0->'payload'->>'url') || '|' || (body->'vapid'->>'subject')
  from public.t_push_calls where path = '/push/send' order by at desc limit 1), 'Your plan starts tomorrow|/app/notifications|https://www.shaanfitness.com', 'title, link and the gym as sender');
select test.eq((select result from app.push_outbox where kind = 'app' order by id desc limit 1), '201', 'the push service took it');
select test.eq(app.push_flush(), 0, 'nothing twice');
-- A chat notice opens the chat.
insert into public.notifications (studio_id, member_id, title, body) values (:studio, :'mid', 'New message from Sabir', 'See you at 6.');
select test.eq((select kind || ' ' || url from app.push_outbox order by id desc limit 1), 'chat /app/chat', 'a message opens the chat');

-- 3. The owner's phone: the door that didn't open comes at once and stays; other alerts with the minute.
select set_config('request.jwt.claim.sub', :owner, false) is not null;
set role authenticated;
select public.push_subscribe(pg_temp.sub('owner-phone')) is not null;
reset role;
select app.add_alert(:studio, 'door', null, 'Open the door for Rohit: it didn''t open', 'The door device hasn''t checked in since 6:02 AM.', '/centers/biometric', null);
select test.eq((select sent_at is not null and urgent from app.push_outbox where kind = 'door' order by id desc limit 1), true, 'the door alert went at once');
select test.eq((select m->>'urgency' || ' ' || (m->'payload'->>'urgent') || ' ' || (m->>'ttl') from public.t_push_calls c, jsonb_array_elements(c.body->'messages') m
  where c.path = '/push/send' and m->'payload'->>'kind' = 'door' order by c.at desc limit 1), 'high true 600', 'urgent, stays on screen, and not delivered late');
select app.add_alert(:studio, 'lead', null, 'New Justdial lead: Ravi', 'Call now', '/enquiries', null);
select test.eq((select sent_at is null from app.push_outbox where kind = 'alert' order by id desc limit 1), true, 'an ordinary alert waits for the minute');
-- Turned off: none of that kind.
select set_config('request.jwt.claim.sub', :owner, false) is not null;
set role authenticated;
select public.push_prefs_save(array['alert', 'nonsense']);
select test.eq(public.push_config()->'off', '["alert"]'::jsonb, 'only real kinds kept');
reset role;
select app.add_alert(:studio, 'lead', null, 'Another lead', 'Call now', '/enquiries', null);
select test.eq((select count(*) from app.push_outbox where title = 'Another lead'), 0::bigint, 'turned off: not sent');

-- 4. A coach's "For you", and a client's chat message to the team.
insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
select :studio, s.id, 'CLASSBOOKED', :'mid', 'Rohit booked 6:15 AM', 'Tomorrow', '/coach' from public.staff s where s.user_id = :owner and s.role = 'coach' limit 1;
select test.eq((select count(*) from app.push_outbox where kind = 'coach' and user_id = :owner), 1::bigint, 'the coach hears of the booking');
insert into public.dm_threads (studio_id, a, b, started_by, accepted)
select :studio, least(app.person_key(:'mid', null), app.person_key(null, s.id)), greatest(app.person_key(:'mid', null), app.person_key(null, s.id)), app.person_key(:'mid', null), true
from public.staff s where s.user_id = :owner and s.role = 'owner' limit 1 returning id as th \gset
insert into public.dm_messages (thread_id, studio_id, sender, body) values (:'th', :studio, app.person_key(:'mid', null), 'Can I move to 7:30 tomorrow?');
select test.eq((select kind || ' ' || url || ' ' || body from app.push_outbox where kind = 'chat' and user_id = :owner order by id desc limit 1),
  'chat /chat/' || :'th' || ' Can I move to 7:30 tomorrow?', 'the team member gets the message');

-- 5. A phone that's gone is dropped; the test button; nobody with a phone, nothing queued.
select set_config('request.jwt.claim.sub', :muser, false) is not null;
set role authenticated;
select public.push_subscribe(pg_temp.sub('gone-phone')) is not null;
reset role;
insert into public.notifications (studio_id, member_id, title, body) values (:studio, :'mid', 'Hello', 'x');
select app.push_flush() >= 1;
select test.eq((select count(*) from public.push_subscriptions where endpoint like '%gone-phone'), 0::bigint, 'a phone the push service says is gone is removed');
select set_config('request.jwt.claim.sub', :muser, false) is not null;
set role authenticated;
select test.eq((public.push_test()->>'sent')::int, 1, 'the test reaches the phone');
select public.push_test(); select public.push_test(); select public.push_test(); select public.push_test();
select test.fails($$select public.push_test()$$, '%Five tests%', 'five tests in ten minutes at most');
select public.push_unsubscribe('https://fcm.googleapis.com/fcm/send/rohit-phone');
select test.eq((public.push_config()->>'devices')::int, 0, 'turned off on this phone');
reset role;
insert into public.notifications (studio_id, member_id, title, body) values (:studio, :'mid', 'Nobody listening', 'x');
select test.eq((select count(*) from app.push_outbox where title = 'Nobody listening'), 0::bigint, 'no phone: nothing queued');
rollback;
select 'phone notifications: ok';
