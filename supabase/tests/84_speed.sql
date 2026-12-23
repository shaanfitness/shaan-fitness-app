-- Database tests: the row rules ask once per query (part 82).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests run older parts again (which put the old rules back); part 82 runs last on the live database too. Twice: it runs again safely.
\ir ../migrations/20261223000098_speed.sql
\ir ../migrations/20261223000098_speed.sql
select test.eq((select count(*) from pg_policies where schemaname = 'public'
  and (coalesce(qual, '') || ' ' || coalesce(with_check, '')) ~ 'app\.(is_desk|is_staff|is_owner|is_self)\((studio_id|member_id)\)|app\.has_role\(studio_id|app\.in_care_team\(member_id\)')::int, 0,
  'no row rule asks per row for the studio role or the client''s own record');
select test.eq((select qual ~ 'all_clients_studios' from pg_policies where tablename = 'members' and policyname = 'members_read'), true, 'clients: the whole-studio check comes first');
select 'speed: ok';
