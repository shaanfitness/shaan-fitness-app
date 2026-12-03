-- Database tests: no founding-member offer (part 20). Runs after 24_day_club_today.sql on the same database.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- The earlier tests set up a Day Club founding offer; part 20 again switches it off.
select test.eq((select app.booking_settings(:studio)->'founding'->>'program'), 'dayclub', 'before: a Day Club founding offer is set up');
\ir ../migrations/20261203000033_no_founding_offer.sql
select test.eq((select jsonb_typeof(app.booking_settings(:studio)->'founding')), 'null', 'the founding offer is switched off');
select test.eq((select jsonb_typeof(app.default_booking()->'founding')), 'null', 'and new studios start without one');
set role anon;
select test.eq((public.booking_catalog()->'founding'->>'active')::boolean, false, 'the website shows no founding offer');
reset role;
select 'no founding offer: ok';
