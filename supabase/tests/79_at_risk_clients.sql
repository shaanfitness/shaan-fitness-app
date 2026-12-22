-- Database tests: at-risk clients (part 77). Runs after 78. Everything here is rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000093_at_risk_clients.sql
\ir ../migrations/20261222000093_at_risk_clients.sql
begin;
create temp table t_r (k text primary key, v text);
grant all on t_r to anon, authenticated;
-- A member with a running gym plan, the only plan they have.
insert into t_r select 'sub', s.id::text from public.subscriptions s join public.members m on m.id = s.member_id
where s.studio_id = :studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind = 'gym'
  and app.subscription_state(s) = 'active' and m.active and m.kind = 'member' and not m.app_only and m.deleted_at is null
order by s.created_at limit 1;
insert into t_r select 'mid', member_id::text from public.subscriptions where id = (select v::uuid from t_r where k = 'sub');
update public.subscriptions set cancelled_at = now() where member_id = (select v::uuid from t_r where k = 'mid') and id <> (select v::uuid from t_r where k = 'sub');
update public.subscriptions set start_date = app.today(:studio) - 30, base_end_date = app.today(:studio) + 27, batch_id = null where id = (select v::uuid from t_r where k = 'sub');
update public.members set absence_from = null where id = (select v::uuid from t_r where k = 'mid');
update public.studios set settings = jsonb_set(settings, '{door,miss_you_from}', to_jsonb(app.today(:studio) - 60)) where id = :studio;
delete from public.client_risk;
delete from public.attendance where member_id = (select v::uuid from t_r where k = 'mid');
create function pg_temp.came(p_days int) returns void language sql as $$
  delete from public.attendance where member_id = (select v::uuid from t_r where k = 'mid');
  insert into public.attendance (studio_id, member_id, date, check_in, source, status)
  select '00000000-0000-4000-8000-000000000001', (select v::uuid from t_r where k = 'mid'), d::date, d, 'manual', 'present'
  from (select d from generate_series(app.today('00000000-0000-4000-8000-000000000001') - 20, app.today('00000000-0000-4000-8000-000000000001') - 1, interval '1 day') d
        where app.missed_days('00000000-0000-4000-8000-000000000001', '{1,2,3,4,5,6}', d::date, app.today('00000000-0000-4000-8000-000000000001')) = p_days
          and extract(isodow from d) <> 7 order by d desc limit 1) x;
$$;
create function pg_temp.risk() returns public.client_risk language sql as $$
  select * from public.client_risk where member_id = (select v::uuid from t_r where k = 'mid') and resolved_at is null $$;
create function pg_temp.alerts() returns int language sql as $$
  select count(*)::int from public.staff_alerts where member_id = (select v::uuid from t_r where k = 'mid') and kind = 'risk' $$;

-- Three training days away: at risk, and the desk is told once.
select pg_temp.came(3);
select app.run_risk_check(:studio) >= 1;
select test.eq((select level || '|' || (reasons->0->>'code') from pg_temp.risk()), '2|away', 'three training days away: at risk');
select test.eq((select reasons->0->>'text' like 'Away 3 training days (last came %' from pg_temp.risk()), true, 'with when they last came');
select test.eq(pg_temp.alerts(), 1, 'an alert on the bell');
select app.run_risk_check(:studio) >= 1;
select test.eq(pg_temp.alerts(), 1, 'only once');
-- Seven: urgent, a second alert.
select pg_temp.came(7);
select app.run_risk_check(:studio) >= 1;
select test.eq((select level from pg_temp.risk())::int, 3, 'seven away: urgent');
select test.eq(pg_temp.alerts(), 2, 'more at risk: told again');
-- The list, and "talked to them".
insert into t_r select 'rid', id::text from pg_temp.risk();
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select count(*) from jsonb_array_elements(public.at_risk_clients(:studio)->'open') x where x->'member'->>'id' = (select v from t_r where k = 'mid'))::int, 1,
  'the owner sees them on the list');
select public.at_risk_handle((select v::uuid from t_r where k = 'rid'), 'talked', 'Called: back on Monday');
select public.at_risk_handle((select v::uuid from t_r where k = 'rid'), 'snooze', null, 3);
select test.fails($$select public.at_risk_handle((select v::uuid from t_r where k = 'rid'), 'delete')$$, 'Unknown action', 'only the known actions');
reset role;
select test.eq((select handled_note from pg_temp.risk()), 'Called: back on Monday', 'the note is kept');
select test.eq((select count(*) from public.staff_alerts where member_id = (select v::uuid from t_r where k = 'mid') and kind = 'risk' and done_at is null)::int, 0,
  'and the alerts are done');
select test.eq((select snooze_until - app.today(:studio) from pg_temp.risk()), 3, 'snoozed for 3 days');
-- Came back: off the list, as a win.
select pg_temp.came(0);
insert into public.attendance (studio_id, member_id, date, check_in, source, status)
values (:studio, (select v::uuid from t_r where k = 'mid'), app.today(:studio), now(), 'manual', 'present');
select app.run_risk_check(:studio) >= 0;
select test.eq((select count(*) from public.client_risk where member_id = (select v::uuid from t_r where k = 'mid') and resolved_how = 'came back')::int, 1,
  'came back: a win');
select test.eq((select count(*) from public.client_risk where member_id = (select v::uuid from t_r where k = 'mid') and resolved_at is null)::int, 0, 'nothing open');
-- Never came since the plan started.
delete from public.attendance where member_id = (select v::uuid from t_r where k = 'mid');
update public.subscriptions set start_date = app.today(:studio) - 10 where id = (select v::uuid from t_r where k = 'sub');
select app.run_risk_check(:studio) >= 1;
select test.eq((select level || '|' || (reasons->0->>'code') from pg_temp.risk()), '3|never', 'never came since the plan started: urgent');
-- Coming but the plan ends in 2 days with nothing after it.
update public.client_risk set resolved_at = now(), resolved_how = 'cleared' where member_id = (select v::uuid from t_r where k = 'mid') and resolved_at is null;
update public.subscriptions set start_date = app.today(:studio) - 26, base_end_date = app.today(:studio) + 2 where id = (select v::uuid from t_r where k = 'sub');
insert into public.attendance (studio_id, member_id, date, check_in, source, status)
values (:studio, (select v::uuid from t_r where k = 'mid'), app.today(:studio), now(), 'manual', 'present');
select app.run_risk_check(:studio) >= 1;
select test.eq((select level || '|' || (reasons->0->>'code') from pg_temp.risk()), '2|ending', 'ends in 2 days, not renewed: at risk');
-- Slowing down: 5 a week for 8 weeks, then 1 visit in the last 2 weeks.
update public.client_risk set resolved_at = now(), resolved_how = 'cleared' where member_id = (select v::uuid from t_r where k = 'mid') and resolved_at is null;
update public.subscriptions set start_date = app.today(:studio) - 80, base_end_date = app.today(:studio) + 40 where id = (select v::uuid from t_r where k = 'sub');
delete from public.attendance where member_id = (select v::uuid from t_r where k = 'mid');
select set_config('app.importing', 'on', true) is not null;   -- past visits: they don't use up the plan's sessions
insert into public.attendance (studio_id, member_id, date, check_in, source, status)
select :studio, (select v::uuid from t_r where k = 'mid'), d::date, d, 'manual', 'present'
from generate_series(app.today(:studio) - 69, app.today(:studio) - 15, interval '1 day') d where extract(isodow from d) between 1 and 5;
select set_config('app.importing', '', true) is not null;
insert into public.attendance (studio_id, member_id, date, check_in, source, status)
values (:studio, (select v::uuid from t_r where k = 'mid'), app.today(:studio) - 1, now() - interval '1 day', 'manual', 'present');
select app.run_risk_check(:studio) >= 0;
select test.eq((select level || '|' || (reasons->0->>'code') from pg_temp.risk()), '1|slowing', 'coming much less than usual: to watch');
-- The plan ended: off the list as lost.
update public.subscriptions set start_date = app.today(:studio) - 40, base_end_date = app.today(:studio) - 1 where id = (select v::uuid from t_r where k = 'sub');
select app.run_risk_check(:studio) >= 0;
select test.eq((select count(*) from public.client_risk where member_id = (select v::uuid from t_r where k = 'mid') and resolved_how = 'plan ended')::int, 1,
  'plan ended: off the list');
rollback;
select 'at-risk clients: ok';
