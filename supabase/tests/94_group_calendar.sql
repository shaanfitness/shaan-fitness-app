-- Database tests: group calendars for coached groups (part 89). Runs after 20_online_booking.sql on the same database.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261227000108_group_calendar.sql
\ir ../migrations/20261227000108_group_calendar.sql
begin;

-- The calendar's arithmetic: Advanced Training from Mon 4 Jan 2027, a week between groups ---------------------------------
create temp table g_prog as select '{"code": "advanced", "family": "coaching", "kind": "gym", "flexible": true, "pricing": {"day": 0.16, "week": 0.4},
  "group": {"first": "2027-01-04", "gap_weeks": 1},
  "terms": [{"code": "1d", "label": "1 day", "days": 1, "auto": true, "sale": "on"}, {"code": "1w", "label": "1 week", "days": 7, "auto": true, "sale": "on"},
            {"code": "4w", "label": "4 weeks", "days": 28, "price": 4999, "sale": "on"}, {"code": "12w", "label": "12 weeks", "days": 84, "price": 13999, "sale": "on"}]}'::jsonb as p;
create function pg_temp.problem(p_term text, p_start date, p_today date) returns text language sql as $$
  select app.group_start_problem(p, app.booking_term(p, p_term), p_start, p_today) from g_prog $$;
select test.eq((select app.group_info(p)->>'len' || '|' || (app.group_info(p)->>'cycle') from g_prog), '84|91', 'groups of 12 weeks, every 13 weeks');
select test.eq((select app.group_next_start(app.group_info(p), date '2026-12-28') from g_prog), date '2027-01-04', 'the first group: Mon 4 Jan');
select test.eq((select app.group_next_start(app.group_info(p), date '2027-01-05') from g_prog), date '2027-04-05', 'the next: Mon 5 Apr');

-- Before 4 Jan: 12 weeks or 4 weeks, from 4 Jan.
select test.eq(pg_temp.problem('12w', '2027-01-04', '2026-12-27'), null, '12 weeks from 4 Jan');
select test.eq(pg_temp.problem('4w', '2027-01-04', '2026-12-27'), null, '4 weeks from 4 Jan');
select test.eq(pg_temp.problem('12w', '2027-01-11', '2026-12-27'), '12 weeks start on a group''s first day: Monday 5 Apr.', 'not 12 weeks mid-group');
select test.eq(pg_temp.problem('1w', '2027-01-11', '2026-12-27'), 'Until the group starts on Monday 4 Jan, book 12 weeks or 4 weeks from that day.', 'no week before the group has begun');
select test.eq(pg_temp.problem('1d', '2026-12-30', '2026-12-27'), 'Until the group starts on Monday 4 Jan, book 12 weeks or 4 weeks from that day.', 'nor a day before it');
-- 4 weeks: at a block only.
select test.eq(pg_temp.problem('4w', '2027-02-01', '2027-01-10'), null, '4 weeks from 1 Feb');
select test.eq(pg_temp.problem('4w', '2027-03-01', '2027-01-10'), null, 'and from 1 Mar');
select test.eq(pg_temp.problem('4w', '2027-01-11', '2027-01-10'), '4 weeks start at the beginning of a 4-week block of the group, like Monday 1 Feb.', 'no 4 weeks between blocks');
select test.eq(pg_temp.problem('4w', '2027-03-29', '2027-03-20'), '4 weeks start at the beginning of a 4-week block of the group, like Monday 5 Apr.', 'none in the week between groups');
select test.eq(pg_temp.problem('4w', '2027-04-05', '2027-03-20'), null, 'the next group''s first block');
-- Once the group runs: a day, a week or their own length, finishing by the group's end (or within the week between).
select test.eq(pg_temp.problem('1w', '2027-01-11', '2027-01-05'), null, 'a week mid-group');
select test.eq(pg_temp.problem('1d', '2027-03-27', '2027-01-05'), null, 'a day near the end');
select test.eq(pg_temp.problem('1w', '2027-03-25', '2027-03-20'), '1 week from 25 Mar would run past Sunday 28 Mar, when this group ends. Pick a shorter length or another start.', 'a week can''t cross the group''s end');
select test.eq(pg_temp.problem('1w', '2027-03-29', '2027-03-20'), null, 'a week in the week between groups');
select test.eq(pg_temp.problem('d14', '2027-03-15', '2027-03-10'), null, 'their own length, to the group''s last day');
select test.eq(pg_temp.problem('d17', '2027-03-15', '2027-03-10') like '17 days from 15 Mar would run past Sunday 28 Mar%', true, 'but not past it');
-- Prices: a day ₹799, a week ₹1,999, own lengths in between; a longer stay never costs more a day.
select test.eq((select app.slot_price('{}', app.booking_term(p, '1d')) || '|' || app.slot_price('{}', app.booking_term(p, '1w')) || '|' || app.slot_price('{}', app.booking_term(p, 'd14'))
  || '|' || app.slot_price('{}', app.booking_term(p, 'd21')) || '|' || app.slot_price('{}', app.booking_term(p, 'd42')) from g_prog), '799|1999|2999|3999|7249',
  '1 day ₹799, 1 week ₹1,999, 2 weeks ₹2,999, 3 weeks ₹3,999, 6 weeks ₹7,249');

-- The studio's Advanced Training with a calendar: its first group a Monday a week or more ahead -------------------------
select (app.today(:studio) + 7 + ((8 - extract(isodow from app.today(:studio) + 7)::int) % 7))::date as g1 \gset
update public.studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'advanced'
  then p || jsonb_build_object('group', jsonb_build_object('first', :'g1', 'gap_weeks', 1)) else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p))
where id = :studio;
select id as adv_slot from public.online_slots where program = 'advanced' and active and studio_id = :studio limit 1 \gset
set role anon;
select test.fails(format($$select public.booking_start(jsonb_build_object('slot_id', '%s', 'term', '12w', 'start', '%s', 'name', 'Group Person', 'phone', '9703144401', 'agree', true))$$,
  :'adv_slot', (date :'g1' + 7)),
  'start on a group''s first day', 'the website can''t book 12 weeks off the calendar');
select test.fails(format($$select public.booking_start(jsonb_build_object('slot_id', '%s', 'term', '4w', 'start', '%s', 'name', 'Group Person', 'phone', '9703144401', 'agree', true))$$,
  :'adv_slot', (date :'g1' + 14)),
  'beginning of a 4-week block', 'nor 4 weeks between blocks');
select test.eq(public.booking_start(jsonb_build_object('slot_id', :'adv_slot',
  'term', '12w', 'start', :'g1', 'name', 'Group Person', 'phone', '9703144401', 'agree', true))->>'mode' in ('request', 'pay'), true, '12 weeks from the group''s first day goes through');
reset role;
-- The next group can be pre-booked even past the usual window.
update public.studios set settings = jsonb_set(settings, '{booking,programs}', (select jsonb_agg(case when p->>'code' = 'advanced'
  then p || jsonb_build_object('group', jsonb_build_object('first', (date :'g1' + 98)::text, 'gap_weeks', 1)) else p end) from jsonb_array_elements(app.booking_settings(id)->'programs') p))
where id = :studio;
select test.eq((select (app.booking_window(:studio, app.booking_program(app.booking_settings(:studio), 'advanced'), app.booking_settings(:studio))->>'max')::date >= date :'g1' + 98),
  true, 'the booking window reaches the group''s first day');
select test.eq((select (app.booking_window(:studio, app.booking_program(app.booking_settings(:studio), 'elite'), app.booking_settings(:studio))->>'max')::date < date :'g1' + 98),
  true, 'other programs keep the usual window');

-- Saving programs: a coached group keeps its calendar and short lengths; personal training doesn't -----------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select public.save_booking_settings(:studio, jsonb_build_object('programs', (select jsonb_agg(case
    when p->>'code' = 'advanced' then p || jsonb_build_object('group', jsonb_build_object('first', '2027-01-04', 'gap_weeks', '1'), 'flexible', true,
      'terms', (select jsonb_agg(t) from (select '{"code": "1d", "label": "1 day", "days": "1", "sale": "on", "auto": true}'::jsonb t
                union all select t from jsonb_array_elements(p->'terms') t where t->>'code' <> '1d') x))
    when p->>'code' = 'elite' then p || jsonb_build_object('group', jsonb_build_object('first', '2027-01-04'), 'flexible', true,
      'terms', (select jsonb_agg(t) from (select '{"code": "1d", "label": "1 day", "days": "1", "sale": "on", "auto": true, "price": "999"}'::jsonb t
                union all select t from jsonb_array_elements(p->'terms') t where t->>'code' <> '1d') x))
    else p end) from jsonb_array_elements(app.booking_settings(:studio)->'programs') p)));
reset role;
select test.eq((select (p->'group'->>'first') || '|' || (p->>'flexible') || '|' || (select (t->>'auto') from jsonb_array_elements(p->'terms') t where t->>'code' = '1d')
  from jsonb_array_elements(app.booking_settings(:studio)->'programs') p where p->>'code' = 'advanced'), '2027-01-04|true|true', 'Advanced Training keeps its calendar, own lengths and a day pass');
select test.eq((select coalesce(p->>'group', 'none') || '|' || (p->>'flexible') || '|' || (select (t->>'auto') from jsonb_array_elements(p->'terms') t where t->>'code' = '1d')
  from jsonb_array_elements(app.booking_settings(:studio)->'programs') p where p->>'code' = 'elite'), 'none|false|false', 'personal training has no calendar or system-priced lengths');
set role authenticated;
select test.fails($$select public.save_booking_settings('00000000-0000-4000-8000-000000000001', jsonb_build_object('programs', (select jsonb_agg(case when p->>'code' = 'advanced'
  then p || '{"group": {"first": "2027-01-05"}}'::jsonb else p end) from jsonb_array_elements(app.booking_settings('00000000-0000-4000-8000-000000000001')->'programs') p)))$$,
  'A group starts on a Monday', 'a group starts on a Monday');
reset role;

-- Part 89 gave the studio's Advanced Training its calendar only when it had none (here the test set one first) ---------
select test.eq(has_function_privilege('anon', 'app.online_booking_group_check()', 'execute'), false, 'the check isn''t callable from the website');
rollback;
