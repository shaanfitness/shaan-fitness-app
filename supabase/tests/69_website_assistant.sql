-- Database tests: part 67 (the website assistant's switch, limits, log and owner card).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261220000083_website_assistant.sql
update public.studios set settings = settings - 'assistant' where id = :studio;
delete from app.assistant_chats;
create temp table t_a (k text primary key, v text);
grant all on t_a to anon, authenticated;

-- A question and its answer -----------------------------------------------------------------------------------------------------
set role anon;
select test.eq(public.assistant_config(null)->>'enabled', 'true', 'on to start');
insert into t_a select 'id', public.assistant_begin('{"session": "sess-aaaa-1111", "who": "abc123", "question": "  Where   are you?  ", "lang": "en", "page": "/contact"}')->>'id';
select public.assistant_end(jsonb_build_object('id', (select v from t_a where k = 'id'), 'session', 'sess-aaaa-1111', 'answer', 'Near D-Mart, Kakinada.', 'engine', 'facts'));
-- Only once, and only by the same session.
select public.assistant_end(jsonb_build_object('id', (select v from t_a where k = 'id'), 'session', 'sess-aaaa-1111', 'answer', 'Changed', 'engine', 'facts'));
reset role;
select test.eq((select question || '|' || answer || '|' || engine || '|' || lang from app.assistant_chats), 'Where are you?|Near D-Mart, Kakinada.|facts|en', 'kept with its answer');
set role anon;
select test.eq(public.assistant_begin('{"session": "sess-aaaa-1111", "question": "   "}')->>'reason', 'empty', 'an empty question');
select test.eq(public.assistant_begin('{"session": "x", "question": "Hi"}')->>'reason', 'empty', 'no session');

-- Limits: per person (by session or network) and for the gym ---------------------------------------------------------------------
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(public.assistant_save(:studio, '{"enabled": true, "daily": 4, "per_person": 2, "notes": "Steam is on Saturdays."}')->>'per_person', '2', 'the owner sets the limits');
reset role;
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select test.eq(public.assistant_begin('{"session": "sess-aaaa-1111", "who": "abc123", "question": "Fees?"}')->>'ok', 'true', 'second question');
select test.eq(public.assistant_begin('{"session": "sess-aaaa-1111", "who": "abc123", "question": "Timings?"}')->>'reason', 'limit', 'a third from the same person');
select test.eq(public.assistant_begin('{"session": "sess-bbbb-2222", "who": "abc123", "question": "Timings?"}')->>'reason', 'limit', 'same network, new session');
select test.eq(public.assistant_begin('{"session": "sess-cccc-3333", "who": "def456", "question": "Timings?"}')->>'ok', 'true', 'someone else');
select test.eq(public.assistant_begin('{"session": "sess-dddd-4444", "who": "fff999", "question": "Parking?"}')->>'ok', 'true', 'the fourth today');
select test.eq(public.assistant_begin('{"session": "sess-eeee-5555", "who": "aaa111", "question": "Parking?"}')->>'reason', 'busy', 'the gym''s daily limit');
select test.eq(public.assistant_config(null)->>'notes', 'Steam is on Saturdays.', 'the owner''s notes reach the assistant');

-- Switched off -------------------------------------------------------------------------------------------------------------------
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.assistant_save(:studio, '{"enabled": false}');
reset role;
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select test.eq(public.assistant_config(null)->>'enabled', 'false', 'off');
select test.eq(public.assistant_begin('{"session": "sess-ffff-6666", "who": "bbb222", "question": "Hi"}')->>'reason', 'off', 'no questions while off');
select test.fails($$select * from app.assistant_chats$$, 'permission denied', 'visitors can''t read the log');

-- The owner's card ----------------------------------------------------------------------------------------------------------------
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select (a->>'today')::int || '|' || jsonb_array_length(a->'chats') || '|' || (a->'chats'->-1->>'a') from public.assistant_admin(:studio) a),
  '4|4|Near D-Mart, Kakinada.', 'today''s questions with their answers');
reset role;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails($$select public.assistant_admin('00000000-0000-4000-8000-000000000001')$$, 'Only the owner', 'the desk can''t');
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- Older than 30 days: gone.
update app.assistant_chats set created_at = now() - interval '31 days' where question = 'Where are you?';
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.assistant_save(:studio, '{"enabled": true, "daily": 400, "per_person": 25}');
reset role;
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select public.assistant_begin('{"session": "sess-gggg-7777", "who": "ccc333", "question": "Hello"}');
reset role;
select test.eq((select count(*)::int from app.assistant_chats where question = 'Where are you?'), 0, 'kept for 30 days');
update public.studios set settings = settings - 'assistant' where id = :studio;
\echo 'website assistant: ok'
