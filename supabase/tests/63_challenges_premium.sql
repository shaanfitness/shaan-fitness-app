-- Database tests: part 61, the 66 Days Challenge folder with App Premium (66 days of habits and the hybrid plan).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests re-apply part 60, so apply this part (and its content) again.
\ir ../migrations/20261213000075_challenges_premium.sql
\ir ../migrations/20261213000076_challenge_content.sql
create temp table t_h (k text primary key, v text);
grant all on t_h to anon, authenticated;
-- Fatima (Kuwait) bought App Premium in test 62; Leo (UK) has the free level.
insert into t_h select 'fatima', user_id::text from public.members where email = 'fatima@example.com';
insert into t_h select 'leo', user_id::text from public.members where email = 'leo@example.com';
insert into t_h select 'fatima_m', id::text from public.members where email = 'fatima@example.com';
select test.eq(app.has_premium((select v from t_h where k = 'fatima_m')::uuid), true, 'Fatima has App Premium');

-- Without App Premium: the outline, not the days ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_h where k = 'leo'), false);
set role authenticated;
select test.eq((select (p->>'locked') || ' ' || jsonb_array_length(p->'days') || ' ' || jsonb_array_length(p->'outline') from public.challenge_program('hybrid66') p), 'true 0 66',
  'locked: 66 days in outline, none in full');
select test.eq(public.challenge_program('hybrid66')->'outline'->0->>'sub', 'DB Military Press, Chest Press Machine', 'the outline names the first moves');
select test.eq(public.challenge_program('hybrid66')->'outline'->0 ? 'b', false, 'but not the sessions');
select test.eq((select (f->>'locked') || ' ' || (f->'plans'->0->>'name') from public.challenge_folder() f), 'true 66-Day Hybrid Challenge', 'the folder lists the plan, locked');
select test.fails($$select public.my_challenge_start('hybrid66')$$, 'part of App Premium', 'the plan can''t be started');
select test.fails($$select public.my_habits66_join(array['walk_work', 'protein_goal', 'prayer'])$$, 'part of App Premium', 'nor the habits');
select test.fails($$select * from public.challenge_programs$$, 'permission denied', 'the plan table isn''t readable directly');
reset role;
set role anon;
select test.fails($$select public.challenge_program('hybrid66')$$, 'permission denied', 'signed out: nothing');
reset role;

-- With App Premium: every day in full -------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_h where k = 'fatima'), false);
set role authenticated;
select test.eq((select (p->>'locked') || ' ' || jsonb_array_length(p->'days') from public.challenge_program('hybrid66') p), 'false 66', 'unlocked: all 66 days');
select test.eq(public.challenge_program('hybrid66')->'days'->1->'b'->2->'x'->0->>'test', 'squat', 'Day 2 has its max test');
select test.eq(public.my_challenge_day('hybrid66', 2)->>'days_done', '2', 'she ticks a day of the plan');

-- 66 days of habits ----------------------------------------------------------------------------------------------------------
select test.eq(public.my_habits66() is null, true, 'not joined yet');
select test.fails($$select public.my_habits66_join(array['walk_work', 'protein_goal'])$$, 'three habits', 'three habits');
select test.fails($$select public.my_habits66_join(array['walk_work', 'run20', 'prayer'])$$, 'one habit for training', 'one in each area');
select test.fails($$select public.my_habits66_join(array['walk_work', 'protein_goal', 'juggling'])$$, 'from the list', 'only habits from the list');
select test.eq((select (h->>'day') || ' ' || (h->'picks')::text || ' ' || (h->>'started_on' = h->>'today')::text
  from public.my_habits66_join(array['walk_work', 'protein_goal', 'prayer'], 'Asia/Kolkata') h), '1 ["walk_work", "protein_goal", "prayer"] true', 'joined: Day 1, her three habits');
select test.fails($$select public.my_habits66_join(array['walk30', 'water2', 'read10'])$$, 'already on the 66 Days Challenge', 'joining twice is refused');
insert into t_h select 'today', public.my_habits66()->>'today';
select test.eq(public.my_habits66_tick((select v from t_h where k = 'today')::date, 'walk_work')->'ticks'->(select v from t_h where k = 'today'), '["walk_work"]'::jsonb, 'a habit ticked');
select test.fails($$select public.my_habits66_tick((select v from t_h where k = 'today')::date, 'read10')$$, 'isn''t one of your habits', 'only her habits');
select test.fails($$select public.my_habits66_tick((select v from t_h where k = 'today')::date - 3, 'walk_work')$$, 'today', 'not days ago');
select test.eq(public.my_habits66_tick((select v from t_h where k = 'today')::date, 'protein_goal')->>'days_done', '0', 'two of three: the day isn''t done yet');
select test.eq(public.my_habits66_tick((select v from t_h where k = 'today')::date, 'prayer')->>'days_done', '1', 'all three: a day done');
select test.eq(public.my_habits66_tick((select v from t_h where k = 'today')::date, 'prayer', false)->>'days_done', '0', 'unticked: not done');

-- The daily reminder.
select test.eq(public.my_habits66_remind('21:00', 'Asia/Kolkata')->>'remind_at', '21:00', 'a reminder at 9 PM');
select test.fails($$select public.my_habits66_remind('25:00')$$, 'like 21:00', 'a real time');
reset role;
update public.challenge_runs set remind_at = '00:00' where code = 'habits66' and member_id = (select v from t_h where k = 'fatima_m')::uuid;
select test.eq(app.run_habit_reminders() >= 1, true, 'time has come and a habit is left: a notice');
select test.eq((select title from public.notifications where member_id = (select v from t_h where k = 'fatima_m')::uuid order by created_at desc limit 1), 'Day 1 of 66', 'it says which day');
select test.eq(app.run_habit_reminders(), 0, 'once a day');
update public.challenge_runs set reminded_on = null where code = 'habits66' and member_id = (select v from t_h where k = 'fatima_m')::uuid;
select set_config('request.jwt.claim.sub', (select v from t_h where k = 'fatima'), false);
set role authenticated;
select public.my_habits66_tick((select v from t_h where k = 'today')::date, 'prayer');
reset role;
select test.eq(app.run_habit_reminders(), 0, 'all ticked: no notice');

-- After 66 days she can join again; and start again any time.
update public.challenge_runs set started_on = started_on - 70 where code = 'habits66' and member_id = (select v from t_h where k = 'fatima_m')::uuid;
select set_config('request.jwt.claim.sub', (select v from t_h where k = 'fatima'), false);
set role authenticated;
select test.eq(public.my_habits66()->>'over', 'true', '66 days have passed');
select test.eq((select (h->>'day') || ' ' || (h->>'days_done') from public.my_habits66_join(array['walk30', 'water2', 'read10'], 'Asia/Kolkata') h), '1 0', 'a new run, Day 1');
select test.eq((select (h->'picks')::text from public.my_habits66_join(array['steps10k', 'sleep8', 'gratitude'], null, true) h), '["steps10k", "sleep8", "gratitude"]', 'start again with new habits');
reset role;
select test.eq(app.local_today('Not/AZone') = (now() at time zone 'Asia/Kolkata')::date, true, 'an unknown time zone falls back to India');

-- The team sees both.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq(public.challenge_stats(:studio, 'habits66')->>'started', '1', 'the team sees who joined the habits');
reset role;

-- App Premium ends: the progress stays, the days lock.
update public.app_premium set ends_on = current_date - 1, starts_on = least(starts_on, current_date - 1) where member_id = (select v from t_h where k = 'fatima_m')::uuid;
select set_config('request.jwt.claim.sub', (select v from t_h where k = 'fatima'), false);
set role authenticated;
select test.eq(public.challenge_program('hybrid66')->>'locked', 'true', 'Premium over: the plan locks');
select test.eq(public.my_challenge('hybrid66')->>'days_done', '2', 'her plan progress is kept');
select test.fails(format($$select public.my_habits66_tick(%L::date, 'steps10k')$$, (select v from t_h where k = 'today')), 'part of App Premium', 'ticking needs Premium again');
reset role;
select set_config('request.jwt.claim.sub', '', false);
\echo 'challenges premium: ok'
