-- Database tests: part 64, clients are found by mobile through an index.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261218000080_member_phone_index.sql

select test.eq(to_regclass('public.members_import_phone_idx') is not null, true, 'the mobile-number index exists');
begin;
set local enable_seqscan = off;
select test.eq((select count(*) from (select 1 from public.members m where m.studio_id = (select id from public.studios order by created_at limit 1)
  and app.import_phone(m.phone) = '9000000000' and m.deleted_at is null) x)::int >= 0, true, 'a lookup by mobile runs');
create temp table t_plan (line text);
do $$ declare l text; begin
  for l in execute 'explain select 1 from public.members m where m.studio_id = (select id from public.studios order by created_at limit 1) and app.import_phone(m.phone) = ''9000000000'' and m.deleted_at is null' loop
    insert into t_plan values (l);
  end loop; end $$;
select test.eq(exists (select 1 from t_plan where line like '%members_import_phone_idx%'), true, 'the lookup uses the index');
rollback;
\echo 'member phone index: ok'
select test.eq(strpos(pg_get_functiondef('app.import_subscription_row(uuid, jsonb)'::regprocedure), 'pl.created_at, pl.id limit 1') > 0, true,
  'a bill''s plan is picked in a fixed order when two plans share a name');
\echo 'plan pick fixed: ok'
