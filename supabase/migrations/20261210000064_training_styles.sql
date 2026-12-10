-- Shaan Fitness · part 50: training styles and equipment.
--
-- * Plans keep each exercise's block: "Warm-up", "Strength", "Metcon · AMRAP 12 min", "Hyrox intervals · 4 rounds" …, so a
--   Hyrox, CrossFit or hybrid session reads as it's done. Saved by the client's own plans and the coach studio.
-- * The gym's own equipment (settings.training.kit), set from the coach studio by the team: the "Our gym" choice in every
--   workout maker then offers only what the gym has.

alter table public.workout_plan_items add column if not exists block text;
alter table public.workout_plan_items drop constraint if exists workout_plan_items_block_len;
alter table public.workout_plan_items add constraint workout_plan_items_block_len check (block is null or length(block) <= 80);

create or replace function public.my_workout_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_id uuid := nullif(p->>'id', '')::uuid; v_days smallint[]; i jsonb; v_n int := 0;
begin
  if m.id is null then raise exception 'Sign in as a member to make your plan'; end if;
  if nullif(trim(coalesce(p->>'name', '')), '') is null then raise exception 'Give your plan a name'; end if;
  select coalesce(array_agg(distinct x::smallint order by x::smallint), '{}') into v_days from jsonb_array_elements_text(coalesce(p->'weekdays', '[]')) x where x ~ '^[1-7]$';
  if cardinality(v_days) = 0 then raise exception 'Choose your training days'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'Add at least one exercise'; end if;
  if jsonb_array_length(p->'items') > 120 then raise exception 'At most 120 exercises in a plan'; end if;
  if v_id is not null and not exists (select 1 from public.workout_plans w where w.id = v_id and w.owner_member_id = m.id) then raise exception 'Plan not found'; end if;
  if v_id is null then
    insert into public.workout_plans (studio_id, name, goal, level, days_per_week, owner_member_id, is_public, instructions)
    values (m.studio_id, left(trim(p->>'name'), 80), coalesce(nullif(p->>'goal', ''), 'General Fitness'), coalesce(nullif(p->>'level', ''), 'General'), cardinality(v_days), m.id, false, null)
    returning id into v_id;
  else
    update public.workout_plans set name = left(trim(p->>'name'), 80), goal = coalesce(nullif(p->>'goal', ''), goal), level = coalesce(nullif(p->>'level', ''), level),
      days_per_week = cardinality(v_days), updated_at = now() where id = v_id;
    delete from public.workout_plan_items where plan_id = v_id;
  end if;
  for i in select * from jsonb_array_elements(p->'items') loop
    v_n := v_n + 1;
    insert into public.workout_plan_items (studio_id, plan_id, day, seq, exercise_id, exercise_name, exercise_type, body_part, sets, reps, time, time_unit, weight_kg, rest_secs, notes, library_key, block)
    values (m.studio_id, v_id, least(greatest(coalesce((i->>'day')::int, 1), 1), cardinality(v_days)), v_n,
      (select e.id from public.exercises e where e.id = nullif(i->>'exercise_id', '')::uuid and (e.studio_id is null or e.studio_id = m.studio_id)),
      left(coalesce(nullif(trim(i->>'exercise_name'), ''), 'Exercise'), 120), nullif(i->>'exercise_type', ''), nullif(i->>'body_part', ''),
      app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 100)::int, app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      app.clamp_num(nullif(i->>'time', '')::numeric, 0, 9999), case when i->>'time_unit' in ('secs', 'mins', 'hours') then i->>'time_unit' else 'secs' end,
      app.clamp_num(nullif(i->>'weight_kg', '')::numeric, 0, 9999), app.clamp_num(nullif(i->>'rest_secs', '')::numeric, 0, 3600)::int, left(nullif(i->>'notes', ''), 300),
      left(nullif(i->>'library_key', ''), 60), left(nullif(trim(coalesce(i->>'block', '')), ''), 80));
  end loop;
  -- One plan to follow at a time: theirs now. A coach's plan is kept, and they can go back to it (my_plan_follow).
  update public.member_workouts set active = false, end_date = app.today(m.studio_id) where member_id = m.id and active and plan_id <> v_id;
  if exists (select 1 from public.member_workouts w where w.member_id = m.id and w.plan_id = v_id) then
    update public.member_workouts set active = true, end_date = null, weekdays = v_days, goal = coalesce(nullif(p->>'goal', ''), goal) where member_id = m.id and plan_id = v_id;
  else
    insert into public.member_workouts (studio_id, member_id, plan_id, weekdays, start_date, goal, level, assigned_by)
    values (m.studio_id, m.id, v_id, v_days, app.today(m.studio_id), nullif(p->>'goal', ''), nullif(p->>'level', ''), null);
  end if;
  return v_id;
end $$;

revoke all on function public.my_workout_save(jsonb) from public, anon;
grant execute on function public.my_workout_save(jsonb) to authenticated;

create or replace function public.coach_workout_save(p_member uuid, p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; v_id uuid; v_days smallint[]; i jsonb; v_n int := 0; v_start date; v_end date; v_staff uuid;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.trains_member(p_member) or not app.may_plan(m.studio_id, 'allow_workout') then raise exception 'You can''t give this client a workout'; end if;
  v_staff := app.my_staff_id(m.studio_id);
  select coalesce(array_agg(distinct x::smallint order by x::smallint), '{}') into v_days from jsonb_array_elements_text(case when jsonb_typeof(p->'weekdays') = 'array' then p->'weekdays' else '[]'::jsonb end) x where x ~ '^[1-7]$';
  if cardinality(v_days) = 0 then raise exception 'Choose the training days'; end if;
  if jsonb_typeof(p->'items') is distinct from 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'Add at least one exercise'; end if;
  if jsonb_array_length(p->'items') > 150 then raise exception 'At most 150 exercises in a plan'; end if;
  v_start := coalesce(nullif(p->>'start', '')::date, app.today(m.studio_id));
  v_end := nullif(p->>'ends', '')::date;
  if v_end is null or v_end < v_start then raise exception 'Choose an end date on or after the start'; end if;
  if v_end > v_start + 366 then raise exception 'A plan can run for a year at most'; end if;
  insert into public.workout_plans (studio_id, name, goal, level, days_per_week, for_member_id, is_public, instructions, trainer_id, created_by)
  values (m.studio_id, left(coalesce(nullif(trim(p->>'name'), ''), 'Workout for ' || m.first_name), 80), coalesce(nullif(p->>'goal', ''), 'General Fitness'),
          coalesce(nullif(p->>'level', ''), 'General'), cardinality(v_days), m.id, false, left(nullif(trim(coalesce(p->>'instructions', '')), ''), 2000), v_staff, v_staff)
  returning id into v_id;
  for i in select * from jsonb_array_elements(p->'items') loop
    v_n := v_n + 1;
    insert into public.workout_plan_items (studio_id, plan_id, day, seq, exercise_name, exercise_type, body_part, sets, reps, time, time_unit, weight_kg, rest_secs, notes,
                                           library_key, rpe, tempo, block)
    values (m.studio_id, v_id, least(greatest(coalesce((i->>'day')::int, 1), 1), cardinality(v_days)), v_n,
      left(coalesce(nullif(trim(i->>'exercise_name'), ''), 'Exercise'), 120), nullif(i->>'exercise_type', ''), nullif(i->>'body_part', ''),
      app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 100)::int, app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      app.clamp_num(nullif(i->>'time', '')::numeric, 0, 9999), case when i->>'time_unit' in ('secs', 'mins', 'hours') then i->>'time_unit' else 'secs' end,
      app.clamp_num(nullif(i->>'weight_kg', '')::numeric, 0, 9999), app.clamp_num(nullif(i->>'rest_secs', '')::numeric, 0, 3600)::int, left(nullif(trim(coalesce(i->>'notes', '')), ''), 300),
      left(nullif(i->>'library_key', ''), 60), app.clamp_num(nullif(i->>'rpe', '')::numeric, 1, 10)::int, left(nullif(trim(coalesce(i->>'tempo', '')), ''), 12),
      left(nullif(trim(coalesce(i->>'block', '')), ''), 80));
  end loop;
  -- One plan to follow at a time: the coach's new one (the client's own plan is kept, as with any coach plan).
  update public.member_workouts set active = false, end_date = least(coalesce(end_date, app.today(m.studio_id)), app.today(m.studio_id)) where member_id = m.id and active;
  insert into public.member_workouts (studio_id, member_id, plan_id, weekdays, start_date, goal, level, assigned_by, expires_on, coach_note)
  values (m.studio_id, m.id, v_id, v_days, v_start, nullif(p->>'goal', ''), nullif(p->>'level', ''), v_staff, v_end, left(nullif(trim(coalesce(p->>'note', '')), ''), 1000));
  insert into public.notifications (studio_id, member_id, title, body)
  values (m.studio_id, m.id, 'A new workout from your coach', coalesce((select full_name from public.staff where id = v_staff), 'Your coach') || ' made you a workout plan, from '
          || to_char(v_start, 'FMDD Mon') || ' to ' || to_char(v_end, 'FMDD Mon') || '. Open Plan › Workout.');
  return v_id;
end $$;

revoke all on function public.coach_workout_save(uuid, jsonb) from public, anon;
grant execute on function public.coach_workout_save(uuid, jsonb) to authenticated;

-- The gym's equipment: a list of the app's equipment codes (dumbbell, sled, skierg …). The team sets it; null clears it.
create or replace function public.gym_kit_save(p_studio uuid, p_kit text[])
returns text[] language plpgsql volatile security definer set search_path = '' as $$
declare v text[];
begin
  if not app.is_staff(p_studio) then raise exception 'Only the gym''s team can set its equipment'; end if;
  select coalesce(array_agg(distinct x order by x), '{}') into v from unnest(coalesce(p_kit, '{}')) x where x ~ '^[a-z_]{2,30}$';
  if cardinality(v) > 60 then raise exception 'Too many items'; end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{training}',
      coalesce(settings->'training', '{}'::jsonb) || jsonb_build_object('kit', case when p_kit is null then 'null'::jsonb else to_jsonb(v) end), true)
  where id = p_studio;
  return v;
end $$;
revoke all on function public.gym_kit_save(uuid, text[]) from public, anon;
grant execute on function public.gym_kit_save(uuid, text[]) to authenticated;
