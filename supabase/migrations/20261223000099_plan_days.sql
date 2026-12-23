-- Part 82 (2): the coach moves a sent workout's days (Monday's session should be Tuesday's). Each training day keeps its
-- exercises and goes to the weekday the coach picks; the client's app counts Day 1 from the first weekday, so the days
-- are numbered in weekday order again. A plan shared with other clients only takes new weekdays in the same order.

create or replace function public.coach_workout_days(p_member uuid, p_days int[])
returns smallint[] language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; w public.member_workouts; pl public.workout_plans; n int; v_map int[]; v_new smallint[]; v_names text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.trains_member(p_member) or not app.may_plan(m.studio_id, 'allow_workout') then raise exception 'You can''t change this client''s workout'; end if;
  select * into w from public.member_workouts where member_id = m.id and active for update;
  if w.id is null then raise exception '% has no workout to change', m.first_name; end if;
  select * into pl from public.workout_plans where id = w.plan_id;
  n := cardinality(w.weekdays);
  if coalesce(cardinality(p_days), 0) <> n then raise exception 'Choose a weekday for each of the % training days', n; end if;
  if exists (select 1 from unnest(p_days) x where x is null or x not between 1 and 7) or (select count(distinct x) from unnest(p_days) x) <> n then
    raise exception 'Each training day needs its own weekday';
  end if;
  -- v_map[k]: the day (in the old order) that becomes Day k.
  select array_agg(o::int order by wd), array_agg(wd::smallint order by wd) into v_map, v_new from unnest(p_days) with ordinality t(wd, o);
  if v_map <> (select array_agg(g order by g) from generate_series(1, n) g) then
    if pl.for_member_id is distinct from m.id or pl.days_per_week <> n then
      raise exception 'This plan is shared with other clients, so its days keep their order. Make % a plan of their own to move them', m.first_name;
    end if;
    update public.workout_plan_items i set day = u.k
    from unnest(v_map) with ordinality u(o, k)
    where i.plan_id = pl.id and i.day = u.o;
  end if;
  update public.member_workouts set weekdays = v_new where id = w.id;
  v_names := (select string_agg((array['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])[x], ', ' order by x) from unnest(v_new) x);
  insert into public.notifications (studio_id, member_id, title, body)
  values (m.studio_id, m.id, 'Your training days changed', coalesce(split_part((select full_name from public.staff where id = app.my_staff_id(m.studio_id)), ' ', 1), 'Your coach')
          || ' moved your workout days to ' || v_names || '. Open Plan › Workout.');
  return v_new;
end $$;

revoke all on function public.coach_workout_days(uuid, int[]) from public, anon;
grant execute on function public.coach_workout_days(uuid, int[]) to authenticated;
