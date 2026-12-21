-- Database tests: the business report and its Monday email (part 69). Runs after 70.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261221000085_business_report.sql

-- Programmes, methods and sources, in a few names.
select test.eq(app.report_program('Advanced Training · 4 weeks (28 days)', 'WEB-ADVANCED-4W', 'gym'), 'Advanced Training', 'a website plan: its program');
select test.eq(app.report_program('VIP Coaching [3 Months]', 'YD-42741', 'pt'), 'VIP Coaching', 'YDL VIP');
select test.eq(app.report_program('Elite Training [4 Weeks]', 'YD-42749', 'pt'), 'Elite Coaching', 'YDL Elite');
select test.eq(app.report_program('[ALT] 1 Month P.T', 'YD-43978', 'pt'), 'Personal training', 'YDL personal training');
select test.eq(app.report_program('3 Months S.P (Cardio)', 'YD-43974', 'pt'), 'Semi-private', 'YDL semi-private');
select test.eq(app.report_program('1 Month G.N.T', 'YD-43967', 'gym'), 'Group training', 'YDL group');
select test.eq(app.report_program('Free Trail', 'YD-45758', 'trial'), 'Trial', 'a trial');
select test.eq(app.report_program('Cardio & Strengthening (1 Month)', 'YD-43951', 'gym'), 'General gym', 'the general gym');
select test.eq(app.report_program('Access Plus', 'YD-45957', 'gym'), 'Access Plus', 'Access Plus on its own');
select test.eq(app.report_method('RazorPay') || app.report_method('Google Pay') || app.report_method('CASH') || app.report_method('Debit Card') || app.report_method('Cheque'),
  'RazorpayUPICashCardBank transfer', 'payment methods');
select test.eq(app.report_source(' justdial ') || '|' || app.report_source(null) || '|' || app.report_source('Website') || '|' || app.report_source('walk in'),
  'Justdial|Not recorded|Website|Walk-in', 'sources');

-- Only the owner sees it.
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.fails($$select public.business_report('00000000-0000-4000-8000-000000000001', current_date - 30, current_date)$$, 'Only the owner', 'the front desk can''t');
reset role;
set role anon;
select test.fails($$select public.business_report('00000000-0000-4000-8000-000000000001', current_date - 30, current_date)$$, 'permission denied', 'visitors can''t');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails($$select public.business_report('00000000-0000-4000-8000-000000000001', current_date, current_date - 1)$$, 'Choose the dates', 'dates the wrong way round');
select test.fails($$select public.business_report('00000000-0000-4000-8000-000000000001', current_date - 500, current_date)$$, 'At most 400 days', 'too long');
create temp table t_rep as select public.business_report(:studio, current_date - 90, current_date) r;
reset role;
select set_config('request.jwt.claim.sub', '', false);

select test.eq((select string_agg(x->>'key', ',' order by o) from t_rep, jsonb_array_elements(r->'tables') with ordinality y(x, o)),
  'active,reconcile,expiries,outstanding,inactive,collected,refunds,sales,leads,justdial,attendance', 'every table, in order');
-- Counts and totals only: no names or phone numbers anywhere.
select test.eq((select r::text !~ '[6-9][0-9]{9}' and r::text not like '%@example%' from t_rep), true, 'no phone numbers or email addresses');
-- The active-client total is the reconciliation's, and the reconciliation adds up.
select test.eq((select (t->'rows'->-1->>2)::int from t_rep, jsonb_array_elements(r->'tables') t where t->>'key' = 'active'),
  (select (t->'rows'->6->>1)::int from t_rep, jsonb_array_elements(r->'tables') t where t->>'key' = 'reconcile'), 'active total = reconciliation');
select test.eq((select sum((x->>1)::int)::int from t_rep, jsonb_array_elements(r->'tables') t, jsonb_array_elements(t->'rows') with ordinality y(x, o)
                where t->>'key' = 'reconcile' and o <= 6),
  (select (t->'rows'->6->>1)::int from t_rep, jsonb_array_elements(r->'tables') t where t->>'key' = 'reconcile'), 'running plans less what is left out = active clients');
select test.eq((select count(distinct s.member_id)::int from public.subscriptions s join public.members m on m.id = s.member_id
                where s.studio_id = :studio and app.subscription_state(s) in ('active', 'frozen') and s.kind <> 'trial'
                  and m.deleted_at is null and m.active and not m.app_only),
  (select (t->'rows'->6->>1)::int from t_rep, jsonb_array_elements(r->'tables') t where t->>'key' = 'reconcile'), 'the same as the subscriptions running today');
-- Money collected: the total is the receipts' total.
select test.eq((select (t->'rows'->-1->>4)::numeric from t_rep, jsonb_array_elements(r->'tables') t where t->>'key' = 'collected'),
  (select round(coalesce(sum(amount), 0)) from public.payments where studio_id = :studio and kind = 'payment' and status = 'paid'
     and receipt_date between current_date - 90 and current_date), 'collected = receipts in the dates');
select test.eq((select sum((x->>4)::numeric) from t_rep, jsonb_array_elements(r->'tables') t, jsonb_array_elements(t->'rows') x
                where t->>'key' = 'collected' and x->>0 <> 'All'),
  (select (t->'rows'->-1->>4)::numeric from t_rep, jsonb_array_elements(r->'tables') t where t->>'key' = 'collected'), 'the rows add up to the total');
-- Balances: the same as the Balance Due Register.
select test.eq((select coalesce(sum((x->>4)::numeric), 0) from t_rep, jsonb_array_elements(r->'tables') t, jsonb_array_elements(t->'rows') x where t->>'key' = 'outstanding'),
  (select coalesce(sum(round(b)), 0) from (select sum(balance_amount) b from public.subscription_overview where studio_id = :studio and deleted_at is null and cancelled_at is null
     and not member_deleted and kind <> 'trial' and balance_amount > 0.009
     group by app.report_program(plan_name, plan_code, kind), end_date < app.today(studio_id)) z), 'balances = the Balance Due Register');
select test.eq((select bool_and((x->>4)::numeric = (x->>5)::numeric + (x->>6)::numeric + (x->>7)::numeric + (x->>8)::numeric)
                from t_rep, jsonb_array_elements(r->'tables') t, jsonb_array_elements(t->'rows') x where t->>'key' = 'outstanding'), true, 'the age buckets add up');

-- The dashboard's headline counts the same clients: a deactivated client drops out of both.
begin;
create temp table t_dash (k text primary key, v int);
grant all on t_dash to authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_dash select 'before', (public.dashboard_summary(:studio)->>'active_members')::int;
select test.eq((select v from t_dash where k = 'before'),
  (select (t->'rows'->6->>1)::int from t_rep, jsonb_array_elements(r->'tables') t where t->>'key' = 'reconcile'), 'the dashboard''s active members = the report''s');
reset role;
update public.members set active = false where id = (select member_id from app.report_running(:studio, app.today(:studio)) where excluded is null limit 1);
set role authenticated;
select test.eq((public.dashboard_summary(:studio)->>'active_members')::int, (select v from t_dash where k = 'before') - 1, 'deactivated: out of the dashboard''s count');
reset role;
rollback;
select set_config('request.jwt.claim.sub', '', false);

-- The Monday email: not until the gym's email is connected; then once a week, with the tables.
begin;
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select false $$;
select test.eq(app.business_report_email(:studio), 'email not connected', 'no email until it is connected');
rollback;
begin;
create or replace function app.channel_ready(p_studio uuid, p_channel text) returns boolean language sql stable as $$ select true $$;
update public.studios set email = 'owner-report@example.com' where id = :studio;
select test.eq(app.business_report_email(:studio), 'queued', 'Monday: last week''s report is queued');
select test.eq(app.business_report_email(:studio), 'already sent', 'once a week');
select test.eq((select m.subject like '%weekly report%' and m.html like '%Active clients today%' and m.html like '%Money collected%' and m.to_address = 'owner-report@example.com'
                  and m.source = 'report' and m.member_id is null and m.dedupe_key = 'report:' || (app.today(:studio) - extract(isodow from app.today(:studio))::int - 6)
                from public.messages m where m.source = 'report'), true, 'to the gym''s email, with the tables, for Monday to Sunday');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.business_report_email_set(:studio, false);
reset role;
delete from public.messages where source = 'report';
select test.eq(app.business_report_email(:studio), 'off', 'switched off: nothing sent');
rollback;
select set_config('request.jwt.claim.sub', '', false);
select 'business report: ok';
