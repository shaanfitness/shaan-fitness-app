-- Database tests: part 58, the 5AM Club back on the website.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- As on the live site since 8 Dec: the 5AM Club and its start time off, 6 and 12 months shown but not sold.
update public.studios st set settings = jsonb_set(st.settings, '{booking}', (coalesce(st.settings->'booking', '{}'::jsonb) - 'five_am_back')
  || jsonb_build_object('programs', (select jsonb_agg(case when p->>'code' = 'club5am' then p || jsonb_build_object('active', false, 'terms',
       (select jsonb_agg(case when t->>'code' in ('6m', '12m') then t || '{"sale": "shown"}'::jsonb else t end order by o2) from jsonb_array_elements(p->'terms') with ordinality y(t, o2)))
     else p end order by o) from jsonb_array_elements(app.booking_settings(st.id)->'programs') with ordinality x(p, o))))
where st.id = :studio;
update public.online_slots set active = false where studio_id = :studio and program = 'club5am';
select test.eq((select count(*) from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'club5am')::int, 0, 'before: the 5AM Club isn''t on the website');

\ir ../migrations/20261213000072_five_am_club.sql
select test.eq((select count(*) from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'club5am')::int, 1, 'after: the 5AM Club is on the website');
select test.eq((select string_agg(t->>'code' || ':' || coalesce(t->>'sale', 'on'), ' ' order by o) from jsonb_array_elements(public.booking_catalog()->'programs') p,
  jsonb_array_elements(p->'terms') with ordinality y(t, o) where p->>'code' = 'club5am'), '1d:on 1w:on 1m:on 3m:on 6m:on 12m:on', 'every length from 1 day to 12 months on sale');
select test.eq((select string_agg(t->>'code' || ':' || coalesce(t->>'sale', 'on'), ' ' order by o) from jsonb_array_elements(public.booking_catalog()->'programs') p,
  jsonb_array_elements(p->'terms') with ordinality y(t, o) where p->>'code' = 'dayclub' and t->>'code' in ('6m', '12m')), '6m:shown 12m:shown', 'Day Club''s 6 and 12 months stay as they were');
select test.eq((select (s->'prices')::text from jsonb_array_elements(public.booking_catalog()->'slots') s where s->>'program' = 'club5am'),
  '{"1d": 439, "1m": 1999, "1w": 899, "3m": 4999, "6m": 8999, "12m": 14999}', 'its 5:00 AM time is on sale at its prices');
select test.eq((select (s->'list_prices')::text from jsonb_array_elements(public.booking_catalog()->'slots') s where s->>'program' = 'club5am'),
  '{"1d": 659, "1w": 1349}', 'the actual 1 day and 1 week prices come from the actual 1-month price');
select test.eq((select p->>'start_from' from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'club5am'), '2027-01-01', 'its earliest start stays 1 January');

-- The owner switches it off again; pasting the update again doesn't switch it back on.
update public.studios st set settings = jsonb_set(st.settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'club5am' then p || '{"active": false}'::jsonb else p end order by o)
  from jsonb_array_elements(app.booking_settings(st.id)->'programs') with ordinality x(p, o))) where st.id = :studio;
update public.online_slots set active = false where studio_id = :studio and program = 'club5am';
\ir ../migrations/20261213000072_five_am_club.sql
select test.eq((select count(*) from jsonb_array_elements(public.booking_catalog()->'programs') p where p->>'code' = 'club5am')::int, 0, 'a second paste leaves the owner''s choice alone');
select test.eq((select count(*) from public.online_slots where studio_id = :studio and program = 'club5am' and active)::int, 0, 'and the start time stays off');
\echo '5am club: ok'
