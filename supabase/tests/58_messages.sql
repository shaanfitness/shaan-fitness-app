-- Database tests: part 56, direct messages.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set ua '''10000000-0000-4000-8000-000000000581'''
\set ub '''10000000-0000-4000-8000-000000000582'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests re-apply older migrations (the alert kinds list among them), so apply this part again.
\ir ../migrations/20261212000070_messages.sql
insert into auth.users (id, phone) values (:ua, '919703150581'), (:ub, '919703150582') on conflict do nothing;
insert into public.members (studio_id, kind, first_name, last_name, phone, user_id) values
  (:studio, 'member', 'Meera', 'Reddy', '9703150581', :ua), (:studio, 'member', 'Kiran', 'Varma', '9703150582', :ub),
  (:studio, 'member', 'Latha', 'Rao', '9703150583', null);
create temp table t_m (k text primary key, v text);
grant all on t_m to anon, authenticated;
insert into t_m select 'a', app.person_key(id, null) from public.members where phone = '9703150581';
insert into t_m select 'b', app.person_key(id, null) from public.members where phone = '9703150582';
insert into t_m select 'c', app.person_key(id, null) from public.members where phone = '9703150583';
insert into t_m select 'amid', id::text from public.members where phone = '9703150581';
insert into t_m select 'bmid', id::text from public.members where phone = '9703150582';
select set_config('request.jwt.claim.sub', :owner, false);
insert into t_m select 's', app.my_person_key(:studio);
create function pg_temp.k(p text) returns text language sql as $$ select v from t_m where k = p $$;
grant execute on function pg_temp.k(text) to authenticated;
create function pg_temp.as_(p uuid) returns void language sql as $$ select set_config('request.jwt.claim.sub', p::text, false) $$;

-- A member writes to the coach: a conversation at once ---------------------------------------------------------------------------
select pg_temp.as_(:ua); set role authenticated;
select test.eq((select count(*) from jsonb_array_elements(public.dm_people(:studio)) p where (p->>'staff')::boolean)::int > 0, true, 'Meera sees the team to message');
select public.dm_send(:studio, pg_temp.k('s'), 'Hi coach, can I swap Thursday''s leg day?') as m1 \gset
select test.eq((:'m1'::jsonb)->>'new', 'true', 'her first message starts the conversation');
select test.eq(public.dm_inbox(:studio)->0->>'pending', 'false', 'a member and the team: no request needed');
reset role;
select pg_temp.as_(:owner); set role authenticated;
select test.eq(public.dm_unread(:studio) >= 1, true, 'the coach has something new');
select public.dm_inbox(:studio)->0 as row1 \gset
select test.eq((:'row1'::jsonb)->'with'->>'name' || '|' || ((:'row1'::jsonb)->>'unread'), 'Meera Reddy|true', 'the team sees her full name, unread');
select test.eq(jsonb_array_length(public.dm_thread(:studio, ((:'row1'::jsonb)->>'id')::uuid)->'messages'), 1, 'opening it shows her message');
select test.eq((select count(*) from jsonb_array_elements(public.dm_inbox(:studio)) r where (r->>'unread')::boolean and r->>'id' = (:'row1'::jsonb)->>'id')::int, 0, 'and marks it read');
select test.eq(public.dm_send(:studio, pg_temp.k('a'), 'Yes, move it to Friday.')->>'new', 'false', 'the coach replies in the same conversation');
reset role;
select test.eq((select title from public.notifications where member_id = pg_temp.k('amid')::uuid order by created_at desc limit 1) like 'New message from %', true,
  'Meera gets an app notification');
select pg_temp.as_(:owner); set role authenticated;
select public.dm_send(:studio, pg_temp.k('a'), 'And bring your shoes.');
reset role;
select test.eq((select count(*) from public.notifications where member_id = pg_temp.k('amid')::uuid and title like 'New message from %')::int, 1,
  'a second message soon after doesn''t notify again');

-- The owner is also a coach: a message to the coach record reaches the owner's chat, and the team list shows them once.
insert into t_m select 's2', app.person_key(null, id) from public.staff where user_id = :owner and studio_id = :studio and role = 'coach' limit 1;
select test.eq((select count(*) from t_m where k = 's2')::int, 1, 'the owner has a coach record too');
select pg_temp.as_(:ua); set role authenticated;
select test.eq(public.dm_send(:studio, pg_temp.k('s2'), 'Is this the same chat?')->>'new', 'false', 'a message to the owner''s coach record goes to the same chat');
select test.eq((select count(*) from jsonb_array_elements(public.dm_people(:studio)) p where p->>'key' in (pg_temp.k('s'), pg_temp.k('s2')))::int, 1, 'the team list shows the owner once');
select test.eq(public.dm_thread(:studio, null, pg_temp.k('s2'))->'with'->>'key', pg_temp.k('s'), 'opening the coach record opens the owner''s chat');
reset role;

-- Member to member: a request when they don't follow -------------------------------------------------------------------------------
select pg_temp.as_(:ua); set role authenticated;
select test.eq(public.dm_thread(:studio, null, pg_temp.k('b'))->>'thread', null, 'no conversation with Kiran yet');
select public.dm_send(:studio, pg_temp.k('b'), 'Hey, are you at the 6 PM slot?');
select test.eq((select r->>'pending' from jsonb_array_elements(public.dm_inbox(:studio)) r where r->'with'->>'key' = pg_temp.k('b')), 'true', 'to Meera it''s a request waiting');
select public.dm_send(:studio, pg_temp.k('b'), 'Want to train together?');
select public.dm_send(:studio, pg_temp.k('b'), 'Let me know!');
select test.fails(format($$select public.dm_send(%L, %L, 'Hello?')$$, :studio, pg_temp.k('b')), 'Wait for them to accept', 'three messages, then she waits');
reset role;
select test.eq((select title from public.notifications where member_id = pg_temp.k('bmid')::uuid order by created_at desc limit 1) like '% wants to send you a message', true,
  'Kiran is told someone wants to message him');
select pg_temp.as_(:ub); set role authenticated;
select public.dm_inbox(:studio) as kin \gset
select test.eq((select r->>'request' || '|' || (r->'with'->>'name') from jsonb_array_elements(:'kin'::jsonb) r), 'true|Meera R.', 'Kiran sees a request, with her first name and initial');
select public.dm_send(:studio, pg_temp.k('a'), 'Yes! 6 PM tomorrow.');
select test.eq((select r->>'request' from jsonb_array_elements(public.dm_inbox(:studio)) r where r->'with'->>'key' = pg_temp.k('a')), 'false', 'replying accepts it');
reset role;
select pg_temp.as_(:ua); set role authenticated;
select test.eq(public.dm_send(:studio, pg_temp.k('b'), 'See you there')->>'new', 'false', 'now she can write freely');
reset role;

-- Followers skip the request; block; report; delete -----------------------------------------------------------------------------------
insert into public.social_follows (studio_id, follower, followee) values (:studio, pg_temp.k('c'), pg_temp.k('a')) on conflict do nothing;
select pg_temp.as_(:ua); set role authenticated;
select test.fails(format($$select public.dm_send(%L, %L, 'Hi Latha')$$, :studio, pg_temp.k('c')), 'hasn''t signed in to the app yet', 'someone without the app can''t be messaged');
reset role;
select pg_temp.as_(:ub); set role authenticated;
select (select r->>'id' from jsonb_array_elements(public.dm_inbox(:studio)) r where r->'with'->>'key' = pg_temp.k('a')) as th \gset
select test.eq(public.dm_set(:'th'::uuid, 'block')->>'blocked_them', 'true', 'Kiran blocks Meera');
reset role;
select pg_temp.as_(:ua); set role authenticated;
select test.fails(format($$select public.dm_send(%L, %L, 'Why?')$$, :studio, pg_temp.k('b')), 'can''t message this person', 'she can''t write to him now');
select test.eq(public.dm_thread(:studio, :'th'::uuid)->>'cant_send', 'You can''t message this person.', 'and her chat says so');
reset role;
select pg_temp.as_(:ub); set role authenticated;
select public.dm_set(:'th'::uuid, 'unblock');
select (public.dm_thread(:studio, :'th'::uuid)->'messages'->0->>'id') as msg \gset
select test.eq(public.dm_message(:'msg'::uuid, 'report', 'Spam')->>'ok', 'true', 'Kiran reports her first message');
reset role;
select test.eq((select count(*) from public.staff_alerts where studio_id = :studio and kind = 'message' and title like '% reported a message from Meera%')::int, 1, 'the desk is told');
select pg_temp.as_(:ub); set role authenticated;
select test.fails(format($$select public.dm_message(%L, 'delete')$$, :'msg'), 'only your own', 'he can''t delete her message');
reset role;
select pg_temp.as_(:ua); set role authenticated;
select test.eq(public.dm_message(:'msg'::uuid, 'delete')->>'ok', 'true', 'she deletes her own message');
select test.eq((select x->>'deleted' || '|' || coalesce(x->>'body', 'none') from jsonb_array_elements(public.dm_thread(:studio, :'th'::uuid)->'messages') x where x->>'id' = :'msg'),
  'true|none', 'it shows as deleted, the text is gone');
select test.eq(public.dm_set(:'th'::uuid, 'hide')->>'id', :'th', 'she removes the conversation from her list');
select test.eq((select count(*) from jsonb_array_elements(public.dm_inbox(:studio)) r where r->>'id' = :'th')::int, 0, 'gone from her list');
reset role;
select pg_temp.as_(:ub); set role authenticated;
select public.dm_send(:studio, pg_temp.k('a'), 'Sorry about earlier!');
reset role;
select pg_temp.as_(:ua); set role authenticated;
select test.eq((select count(*) from jsonb_array_elements(public.dm_inbox(:studio)) r where r->>'id' = :'th')::int, 1, 'a new message brings it back');
reset role;

-- The gym can turn member-to-member messages off ----------------------------------------------------------------------------------------
update public.studios set settings = jsonb_set(settings, '{center,member_messages}', 'false') where id = :studio;
select pg_temp.as_(:ua); set role authenticated;
select test.fails(format($$select public.dm_send(%L, %L, 'Hi')$$, :studio, pg_temp.k('b')), 'turned off', 'members can''t message each other when it''s off');
select test.eq(public.dm_send(:studio, pg_temp.k('s'), 'Coach, still on for Friday?')->>'new', 'false', 'but can still message the team');
select test.eq((select count(*) from jsonb_array_elements(public.dm_people(:studio)) p where not (p->>'staff')::boolean)::int, 0, 'and see only the team to message');
reset role;
update public.studios set settings = settings #- '{center,member_messages}' where id = :studio;

-- Nobody reads other people's conversations ---------------------------------------------------------------------------------------------
select pg_temp.as_(:ub); set role authenticated;
select (select r->>'id' from jsonb_array_elements(public.dm_inbox(:studio)) r where r->'with'->>'key' = pg_temp.k('a')) as kb \gset
reset role;
select (select id from public.dm_threads where started_by = pg_temp.k('a') and (a = pg_temp.k('s') or b = pg_temp.k('s'))) as coach_th \gset
select pg_temp.as_(:ub); set role authenticated;
select test.fails(format($$select public.dm_thread(%L, %L::uuid)$$, :studio, :'coach_th'), 'Conversation not found', 'Kiran can''t open Meera''s chat with the coach');
select test.fails('select count(*) from public.dm_messages', 'permission denied', 'or read the messages table');
reset role;
select set_config('request.jwt.claim.sub', '', false);
\echo 'messages: ok'
