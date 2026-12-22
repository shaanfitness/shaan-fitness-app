-- Database tests: the Growth design (part 78). Runs after 79.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000094_growth_design.sql
\ir ../migrations/20261222000094_growth_design.sql
create temp table t_g (k text primary key, v jsonb);
grant all on t_g to anon, authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_g values ('g', public.dashboard_growth(:studio));
reset role;
select test.eq((select (v->>'target')::int || '|' || (v->>'breakeven')::int from t_g where k = 'g'), '340000|300000', 'the target and break-even to start');
select test.eq((select (v->>'collected')::numeric = (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from public.payments p
  where p.studio_id = :studio and p.status = 'paid' and p.kind in ('payment', 'refund') and p.receipt_date between date_trunc('month', app.today(:studio))::date and app.today(:studio))
  from t_g where k = 'g'), true, 'collected this month as the receipts say');
select test.eq((select (v->>'days_left')::int between 0 and 27 from t_g where k = 'g'), true, 'training days left in the month');
select test.eq((select jsonb_typeof(v->'moves') || '|' || jsonb_typeof(v->'seats') || '|' || jsonb_typeof(v->'sources') || '|' || jsonb_typeof(v->'coaching'->'at_stake') from t_g where k = 'g'),
  'array|array|array|array', 'every part is there');
select test.eq((select coalesce(bool_and((a->>'amount')::numeric >= (b->>'amount')::numeric), true) from t_g, jsonb_array_elements(v->'moves') with ordinality a(a, i)
  join jsonb_array_elements(v->'moves') with ordinality b(b, j) on j = i + 1 where k = 'g'), true, 'moves ranked by money');
select test.eq((select count(*) from t_g, jsonb_array_elements(v->'seats') x where k = 'g' and x->>'program' not in ('advanced', 'elite', 'vip'))::int, 0, 'only coaching seats');
-- The owner changes the target; others can't.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.dashboard_growth_set(:studio, 400000, 310000)->>'target')::int, 400000, 'the owner sets the target');
select test.eq((public.dashboard_growth(:studio)->>'breakeven')::int, 310000, 'and the break-even');
select test.fails($$select public.dashboard_growth_set('00000000-0000-4000-8000-000000000001', 0, 1)$$, 'Enter the target', 'a target above zero');
select public.dashboard_growth_set(:studio, 340000, 300000) is not null;
reset role;
select set_config('request.jwt.claim.sub', (select user_id::text from public.members where email = 'member@example.com'), false);
set role authenticated;
select test.fails($$select public.dashboard_growth('00000000-0000-4000-8000-000000000001')$$, 'Only the owner', 'a client can''t see it');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select 'growth design: ok';
