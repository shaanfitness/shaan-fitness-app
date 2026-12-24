-- Database tests: the members list's kept facts (part 84). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests run older parts again; part 84 runs after them on the live database too. Twice: it runs again safely.
\ir ../migrations/20261224000102_member_facts.sql
\ir ../migrations/20261224000102_member_facts.sql
begin;
create temp table t_f (k text primary key, v text);
grant all on t_f to anon, authenticated;
create or replace function pg_temp.same() returns bigint language sql as $$
  select count(*) from (
    select member_id, studio_id, live_status, current_subscription_id, current_plan_id, current_plan_name, current_service_ids, current_start_date, current_end_date,
      subscription_count, had_trial, on_trial, last_check_in, checkins_total, checked_in_now, last_follow_up_note, last_follow_up_at, next_follow_up_at
    from app.member_facts_calc
    except
    select member_id, studio_id, live_status, current_subscription_id, current_plan_id, current_plan_name, current_service_ids, current_start_date, current_end_date,
      subscription_count, had_trial, on_trial, last_check_in, checkins_total, checked_in_now, last_follow_up_note, last_follow_up_at, next_follow_up_at
    from public.member_facts) z $$;

-- 1. Every member has their facts, and they match working them out again.
select test.eq((select count(*) from public.member_facts), (select count(*) from app.member_facts_calc), 'a row for each member');
select test.eq(pg_temp.same(), 0::bigint, 'the kept facts match');

-- 2. They stay right as things change: a new member, a plan sold, a check-in, a follow-up, a freeze, a plan ending.
insert into public.members (studio_id, kind, first_name, last_name, phone) values (:studio, 'member', 'Facts', 'Test', '9000012345') returning id as fm \gset
select test.eq((select live_status from public.member_facts where member_id = :'fm'), (select live_status from app.member_facts_calc where member_id = :'fm'), 'a new member has facts');
insert into public.subscriptions (studio_id, member_id, plan_id, start_date, selling_price)
values (:studio, :'fm', '00000000-0000-4000-8000-0000000000b1', app.today(:studio), 4999) returning id as fs \gset
select test.eq((select current_subscription_id from public.member_facts where member_id = :'fm'), :'fs'::uuid, 'a plan sold shows at once');
select test.eq(pg_temp.same(), 0::bigint, 'still matching after a sale');
insert into public.attendance (studio_id, member_id, date, check_in, status) values (:studio, :'fm', app.today(:studio), now(), 'present');
select test.eq((select checked_in_now from public.member_facts where member_id = :'fm'), true, 'checked in now');
update public.attendance set check_out = now() where member_id = :'fm';
select test.eq((select checked_in_now from public.member_facts where member_id = :'fm'), false, 'checked out');
insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes) values (:studio, :'fm', 'Enquiry', now() + interval '2 days', 'open', 'Phone', 'Call about the plan');
select test.eq((select last_follow_up_note from public.member_facts where member_id = :'fm'), 'Call about the plan', 'a follow-up shows');
update public.subscriptions set start_date = app.today(:studio) - 60, base_end_date = app.today(:studio) - 31 where id = :'fs';
select test.eq((select current_subscription_id is distinct from :'fs'::uuid or live_status <> 'active' from public.member_facts where member_id = :'fm'), true, 'an ended plan shows as ended');
select test.eq(pg_temp.same(), 0::bigint, 'still matching after the plan ended');
delete from public.attendance where member_id = :'fm';
select test.eq((select checkins_total from public.member_facts where member_id = :'fm'), 0::bigint, 'a check-in removed');

update public.members set deleted_at = now() where id = :'fm';
select test.eq((select count(*) from public.member_facts where member_id = :'fm'), 0::bigint, 'a deleted client has no facts');
update public.members set deleted_at = null where id = :'fm';
select test.eq((select count(*) from public.member_facts where member_id = :'fm'), 1::bigint, 'brought back: facts again');
select test.eq((select count(*) from public.member_facts), (select count(*) from app.member_facts_calc), 'still a row for each member');

-- 3. Yesterday's facts are worked out again by the hourly job.
update public.member_facts set computed_on = app.today(:studio) - 1, live_status = 'inactive' where member_id = :'fm';
select test.eq(app.refresh_stale_member_facts() >= 1, true, 'stale facts refreshed');
select test.eq(pg_temp.same(), 0::bigint, 'and match again');

-- 4. The members list reads the kept facts, with the same rules on who sees what.
select test.eq((select count(*) from public.member_overview where studio_id = :studio), (select count(*) from public.members where studio_id = :studio and deleted_at is null), 'the list has everyone');
select set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000005', false);
set role authenticated;
select test.eq((select count(*) from public.member_facts) <= 1, true, 'a member sees only their own facts');
reset role;
select set_config('request.jwt.claim.sub', '', false);
set role anon;
select test.fails($$select count(*) from public.member_facts$$, '%permission denied%', 'not signed in: nothing');
reset role;

-- 5. Today is worked out once per statement, the same each time.
select test.eq((select count(distinct app.today(:studio)) from generate_series(1, 500)), 1::bigint, 'today is the same');
select test.eq(app.today(:studio), (now() at time zone 'Asia/Kolkata')::date, 'and right');
rollback;
select 'member facts: ok';
