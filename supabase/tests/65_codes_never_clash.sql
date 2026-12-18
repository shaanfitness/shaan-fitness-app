-- Database tests: part 63, a new bill or receipt number skips numbers already in use (YDL's history, the yearly restart).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261218000079_codes_never_clash.sql

begin;
-- YDL's numbering: SFG/00001/25-26, restarting each year, with a fixed ending.
update public.studios set settings = settings
  || jsonb_build_object('invoice', coalesce(settings->'invoice', '{}'::jsonb) || '{"mode": "automatic", "width": 5, "zero_fill": true, "restart": "year", "prefix": "SFG/", "suffix": "/25-26", "start": 1}'::jsonb)
  || jsonb_build_object('receipt', coalesce(settings->'receipt', '{}'::jsonb) || '{"mode": "automatic", "width": 5, "zero_fill": true, "restart": "year", "prefix": "SFG-R/", "suffix": "/25-26", "start": 1}'::jsonb)
where id = (select id from public.studios order by created_at limit 1);
delete from app.counters where studio_id = (select id from public.studios order by created_at limit 1) and key in ('invoice:2031', 'receipt:2031');

-- Bills 1 to 3 of the series were made in YDL (another year): the next year's first bill takes 4, not 1.
update public.subscriptions set invoice_no = 'SFG/0000' || n || '/25-26'
from (select id, row_number() over (order by created_at, id) as n from public.subscriptions
      where studio_id = (select id from public.studios order by created_at limit 1) limit 3) x
where public.subscriptions.id = x.id;
select test.eq(app.next_code((select id from public.studios order by created_at limit 1), 'invoice', '2031-01-02'), 'SFG/00004/25-26',
  'the first bill of a new year skips the numbers YDL used');
select test.eq(app.next_code((select id from public.studios order by created_at limit 1), 'invoice', '2031-01-03'), 'SFG/00005/25-26',
  'and the next one carries on');

-- Receipts the same way.
update public.payments set receipt_no = 'SFG-R/00001/25-26'
where id = (select id from public.payments where studio_id = (select id from public.studios order by created_at limit 1) order by created_at, id limit 1);
select test.eq(app.next_code((select id from public.studios order by created_at limit 1), 'receipt', '2031-01-02'), 'SFG-R/00002/25-26',
  'a receipt number in use is skipped too');

-- A free number is still the very next one.
select test.eq(app.code_taken((select id from public.studios order by created_at limit 1), 'invoice', 'SFG/99999/25-26'), false, 'an unused number is free');
rollback;
\echo 'codes never clash: ok'

-- A client brought over from YDL today, with a running plan and no check-ins here: no "we miss you" for the days before.
select id as studio from public.studios order by created_at limit 1 \gset
select extract(isodow from app.today(:'studio')) <> 7 and not app.is_holiday(:'studio', app.today(:'studio')) as open_today \gset
\if :open_today
begin;
create temp table t_a as
  select s.id as sub, s.member_id as mid from public.subscriptions s join public.members m on m.id = s.member_id and m.active and m.deleted_at is null
  where s.studio_id = :'studio' and s.kind in ('gym', 'pt') and s.status = 'live' and s.deleted_at is null and s.cancelled_at is null
  order by s.created_at limit 1;
select test.eq((select count(*) from t_a)::int, 1, 'a client with a plan to try it on');
update public.studios set settings = settings || jsonb_build_object('door', coalesce(settings->'door', '{}'::jsonb) || jsonb_build_object('miss_you', true, 'miss_you_from', app.today(:'studio') - 60)) where id = :'studio';
update public.subscriptions set start_date = app.today(:'studio') - 30, base_end_date = app.today(:'studio') + 27 where id = (select sub from t_a);
update public.subscriptions set deleted_at = now() where member_id = (select mid from t_a) and id <> (select sub from t_a);
delete from public.attendance where member_id = (select mid from t_a);
delete from public.freezes where subscription_id = (select sub from t_a);
delete from public.member_nudges where member_id = (select mid from t_a);
update public.members set absence_from = app.today(:'studio') where id = (select mid from t_a);
select app.run_absence_messages() >= 0;
select test.eq((select count(*) from public.member_nudges where member_id = (select mid from t_a))::int, 0,
  'no absence message for the days before the client came over');
-- The same client, in the app all along: counted as before.
update public.members set absence_from = null where id = (select mid from t_a);
select app.run_absence_messages() >= 1;
select test.eq((select count(*) from public.member_nudges where member_id = (select mid from t_a) and kind = 'absent7')::int, 1,
  'without that date the missed days count as before');
rollback;
\endif
\echo 'absence from: ok'
