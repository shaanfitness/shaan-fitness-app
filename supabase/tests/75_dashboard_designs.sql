-- Database tests: the numbers behind the dashboard designs (part 73). Runs after 74.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000089_dashboard_designs.sql

-- A new enquiry today, and today's numbers before and after it.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
create temp table t_before as select public.dashboard_designs(:studio) d;
reset role;
insert into public.members (studio_id, kind, first_name, phone, enquiry_code, enquiry_date, lead_status)
values (:studio, 'enquiry', 'Design Dhanush', '9641735305', 'EN-700000005', app.today(:studio), 'open');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
create temp table t_after as select public.dashboard_designs(:studio) d;
select test.eq((select jsonb_array_length(d->'days') from t_after), 14, 'fourteen days');
select test.eq((select jsonb_array_length(d->'months') from t_after), 6, 'six months');
select test.eq((select (d->'days'->13->>'date') from t_after), (select app.today(:studio)::text), 'the last day is today');
select test.eq((select (a.d->'today_counts'->>'enquiries')::int - (b.d->'today_counts'->>'enquiries')::int from t_after a, t_before b), 1, 'today''s enquiry is counted');
select test.eq((select (a.d->'funnel'->>'prospects')::int - (b.d->'funnel'->>'prospects')::int from t_after a, t_before b), 1, 'and is a prospect');
select test.eq((select count(*)::int from t_after, jsonb_array_elements(d->'lists'->'enquiries') e where e->>'full_name' = 'Design Dhanush'), 1, 'and is in the latest enquiries');
select test.eq((select jsonb_typeof(d->'compare'->'collected') from t_after), 'array', 'this month against last month');

-- The front desk gets it too (as the person asking); visitors don't.
select set_config('request.jwt.claim.sub', :desk, false);
select test.eq((select jsonb_typeof(public.dashboard_designs(:studio))), 'object', 'the front desk sees the designs');
reset role;
set role anon;
select test.fails($$select public.dashboard_designs('00000000-0000-4000-8000-000000000001')$$, 'permission denied', 'visitors can''t');
reset role;
select test.eq((select array_to_string(proconfig, ',') like '%jit=off%' from pg_proc where proname = 'dashboard_designs')::text, 'true', 'no JIT for it');
select set_config('request.jwt.claim.sub', '', false);
select 'dashboard designs: ok';
