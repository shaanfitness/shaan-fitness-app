-- Part 58: the 5AM Club back on the website, with its own tab in the booking pop-up (owner, 13 Dec 2026).
-- Its 5:00 AM start time and every length from 1 day to 12 months go on sale, at the prices already set (1 month ₹1,999,
-- 3 months ₹4,999, 6 months ₹8,999, 12 months ₹14,999; 1 day and 1 week from the 1-month price). Day Club keeps 6 and
-- 12 months shown but not sold. Its earliest start date (1 January 2027) stays as it was set.
-- Runs once per gym: switching the 5AM Club off again in the dashboard isn't undone by pasting this file again.

do $five$
declare st record; v_programs jsonb;
begin
  for st in select s.id, s.settings from public.studios s where not coalesce((s.settings->'booking'->>'five_am_back')::boolean, false) loop
    v_programs := app.booking_settings(st.id)->'programs';
    if jsonb_typeof(v_programs) <> 'array'
       or not exists (select 1 from jsonb_array_elements(v_programs) p where p->>'code' = 'club5am' and jsonb_typeof(p->'terms') = 'array') then
      continue;
    end if;
    v_programs := (select jsonb_agg(case when p->>'code' = 'club5am' then p || jsonb_build_object('active', true, 'terms', (
                     select jsonb_agg(case when t->>'code' in ('6m', '12m') then t || '{"sale": "on"}'::jsonb else t end order by o2)
                     from jsonb_array_elements(p->'terms') with ordinality y(t, o2)))
                   else p end order by o)
                   from jsonb_array_elements(v_programs) with ordinality x(p, o));
    update public.studios s set settings = jsonb_set(coalesce(s.settings, '{}'::jsonb), '{booking}',
      coalesce(s.settings->'booking', '{}'::jsonb) || jsonb_build_object('programs', v_programs, 'five_am_back', true))
    where s.id = st.id;
    update public.online_slots o set active = true, updated_at = now() where o.studio_id = st.id and o.program = 'club5am' and not o.active;
  end loop;
end $five$;
