-- Shaan Fitness · database update (up to 20261225000105_push)
-- Paste everything into Supabase → SQL Editor → New query, then click Run.
-- Safe to run more than once: parts the database already has are skipped.
begin;

do $guard$ begin
  if to_regclass('app.schema_migrations') is null then raise exception 'This database is not set up yet. Run setup-all.sql instead.'; end if;
  if not exists (select 1 from app.schema_migrations where version = '20261225000105_push') then
    raise exception 'This update needs % first. Ask Claude for the right update file.', '20261225000105_push'; end if;
end $guard$;

commit;

select (select max(version) from app.schema_migrations) as latest,
       (select count(*) from public.plans where active) as active_plans,
       (select count(*) from public.batches where active) as active_batches,
       'Shaan Fitness database is up to date' as status;
