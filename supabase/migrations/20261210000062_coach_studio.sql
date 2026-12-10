-- Part 48 (10 Dec 2026): the coach studio.
--
-- * A coaching brief for each client, kept by their coach: assessment, injuries (area, side, how bad), health conditions,
--   blood report values, habits and notes. The client's care team (owner, their coach, their doctor) and the client
--   themselves can read it; the coach and owner keep it.
-- * Coaches make a workout or a diet for one client (generated from the brief, then changed as they like) and send it
--   with a start and an end date and a note. The plan is the client's alone (kept out of the gym's library).
-- * On the end date the plan is taken away from the client by itself, and the client is told; 3 days before, the client
--   gets a heads-up. The coach sees every client's plans and when they end.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. The coaching brief
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.client_briefs (
  member_id uuid primary key references public.members(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  assessment jsonb not null default '{}'::jsonb,   -- {level, experience, pushups, plank_secs, squat, flexibility, resting_hr, bp, goal, notes}
  injuries jsonb not null default '[]'::jsonb,     -- [{area, side, severity, since, notes}]
  conditions text[] not null default '{}',         -- diabetes, hypertension, hypothyroid, pcos, ...
  labs jsonb not null default '{}'::jsonb,         -- {marker: {value, on}}
  habits jsonb not null default '{}'::jsonb,       -- {sleep, water, alcohol, smoking, eating_out, eats, meals, activity, equipment}
  notes text,
  updated_by uuid references public.staff(id) on delete set null,
  updated_at timestamptz not null default now(),
  check (jsonb_typeof(injuries) = 'array' and jsonb_typeof(labs) = 'object' and jsonb_typeof(habits) = 'object' and jsonb_typeof(assessment) = 'object')
);
alter table public.client_briefs enable row level security;
drop policy if exists client_briefs_read on public.client_briefs;
create policy client_briefs_read on public.client_briefs for select to authenticated using (app.trains_member(member_id) or app.is_self(member_id)
  or app.in_care_team(member_id, array['coach', 'doctor']::public.care_role[]));
revoke all on public.client_briefs from anon, authenticated;
grant select on public.client_briefs to authenticated;

create or replace function public.coach_brief_save(p_member uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; v_conditions text[];
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.trains_member(p_member) then raise exception 'You can''t change this client''s brief'; end if;
  if jsonb_typeof(coalesce(p->'injuries', '[]')) <> 'array' or jsonb_array_length(coalesce(p->'injuries', '[]')) > 20 then raise exception 'At most 20 injuries'; end if;
  select coalesce(array_agg(distinct left(lower(x), 30)), '{}') into v_conditions from jsonb_array_elements_text(coalesce(p->'conditions', '[]')) x where x ~ '^[a-z_]{2,30}$';
  insert into public.client_briefs (member_id, studio_id, assessment, injuries, conditions, labs, habits, notes, updated_by, updated_at)
  values (m.id, m.studio_id, coalesce(p->'assessment', '{}'), coalesce(p->'injuries', '[]'), v_conditions, coalesce(p->'labs', '{}'), coalesce(p->'habits', '{}'),
          left(nullif(trim(coalesce(p->>'notes', '')), ''), 2000), app.my_staff_id(m.studio_id), now())
  on conflict (member_id) do update set assessment = excluded.assessment, injuries = excluded.injuries, conditions = excluded.conditions, labs = excluded.labs,
    habits = excluded.habits, notes = excluded.notes, updated_by = excluded.updated_by, updated_at = now();
  return (select to_jsonb(b) from public.client_briefs b where b.member_id = m.id);
end $$;
revoke all on function public.coach_brief_save(uuid, jsonb) from public, anon;
grant execute on function public.coach_brief_save(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Plans for one client, with an end date
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.workout_plans add column if not exists for_member_id uuid references public.members(id) on delete cascade;
alter table public.diet_plans add column if not exists for_member_id uuid references public.members(id) on delete cascade;
alter table public.workout_plan_items add column if not exists rpe smallint check (rpe is null or rpe between 1 and 10);
alter table public.workout_plan_items add column if not exists tempo text check (tempo is null or length(tempo) <= 12);
alter table public.member_workouts add column if not exists expires_on date;
alter table public.member_workouts add column if not exists coach_note text;
alter table public.member_diets add column if not exists expires_on date;
alter table public.member_diets add column if not exists coach_note text;
alter table public.diet_plans add column if not exists macros jsonb;   -- {protein, carbs, fats, fibre, water_ml}

-- p: {name, goal, level, weekdays: [1..7], start, ends, note, instructions, items: [{day, exercise_name, library_key, body_part, exercise_type,
--     sets, reps, time, time_unit, weight_kg, rest_secs, rpe, tempo, notes}]}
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
                                           library_key, rpe, tempo)
    values (m.studio_id, v_id, least(greatest(coalesce((i->>'day')::int, 1), 1), cardinality(v_days)), v_n,
      left(coalesce(nullif(trim(i->>'exercise_name'), ''), 'Exercise'), 120), nullif(i->>'exercise_type', ''), nullif(i->>'body_part', ''),
      app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 100)::int, app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      app.clamp_num(nullif(i->>'time', '')::numeric, 0, 9999), case when i->>'time_unit' in ('secs', 'mins', 'hours') then i->>'time_unit' else 'secs' end,
      app.clamp_num(nullif(i->>'weight_kg', '')::numeric, 0, 9999), app.clamp_num(nullif(i->>'rest_secs', '')::numeric, 0, 3600)::int, left(nullif(trim(coalesce(i->>'notes', '')), ''), 300),
      left(nullif(i->>'library_key', ''), 60), app.clamp_num(nullif(i->>'rpe', '')::numeric, 1, 10)::int, left(nullif(trim(coalesce(i->>'tempo', '')), ''), 12));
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

-- p: {name, goal, calories, macros: {protein, carbs, fats, fibre, water_ml}, start, ends, note, instructions,
--     items: [{weekday, meal, meal_time, food_id, item_name, quantity, unit, calories, protein, fats, carbs, fibre}]}
create or replace function public.coach_diet_save(p_member uuid, p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; v_id uuid; i jsonb; v_n int := 0; v_start date; v_end date; v_staff uuid; v_kcal int := nullif(p->>'calories', '')::int;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.trains_member(p_member) or not app.may_plan(m.studio_id, 'allow_diet') then raise exception 'You can''t give this client a diet'; end if;
  v_staff := app.my_staff_id(m.studio_id);
  if jsonb_typeof(p->'items') is distinct from 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'Add at least one food'; end if;
  if jsonb_array_length(p->'items') > 500 then raise exception 'At most 500 foods in a plan'; end if;
  v_start := coalesce(nullif(p->>'start', '')::date, app.today(m.studio_id));
  v_end := nullif(p->>'ends', '')::date;
  if v_end is null or v_end < v_start then raise exception 'Choose an end date on or after the start'; end if;
  if v_end > v_start + 366 then raise exception 'A plan can run for a year at most'; end if;
  if v_kcal is not null and v_kcal not between 800 and 6000 then raise exception 'Calories between 800 and 6,000 a day'; end if;
  insert into public.diet_plans (studio_id, name, goal, calories_target, for_member_id, is_public, instructions, trainer_id, created_by, macros)
  values (m.studio_id, left(coalesce(nullif(trim(p->>'name'), ''), 'Diet for ' || m.first_name), 80), coalesce(nullif(p->>'goal', ''), 'General Fitness'), v_kcal, m.id, false,
          left(nullif(trim(coalesce(p->>'instructions', '')), ''), 3000), v_staff, v_staff, case when jsonb_typeof(p->'macros') = 'object' then p->'macros' end)
  returning id into v_id;
  for i in select * from jsonb_array_elements(p->'items') loop
    v_n := v_n + 1;
    insert into public.diet_plan_items (studio_id, plan_id, weekday, meal, meal_time, seq, food_id, item_name, quantity, unit, calories, protein, fats, carbs, fibre)
    values (m.studio_id, v_id, case when i->>'weekday' ~ '^[0-7]$' then (i->>'weekday')::smallint else 0 end, left(coalesce(nullif(trim(i->>'meal'), ''), 'Meal'), 40),
      nullif(i->>'meal_time', '')::time, v_n,
      (select f.id from public.foods f where f.id = nullif(i->>'food_id', '')::uuid and (f.studio_id is null or f.studio_id = m.studio_id)),
      left(coalesce(nullif(trim(i->>'item_name'), ''), 'Food'), 120), case when nullif(i->>'quantity', '')::numeric > 0 then app.clamp_num((i->>'quantity')::numeric, 0, 99999) end,
      nullif(i->>'unit', ''), app.clamp_num(coalesce(nullif(i->>'calories', '')::numeric, 0), 0, 99999), app.clamp_num(coalesce(nullif(i->>'protein', '')::numeric, 0), 0, 9999),
      app.clamp_num(coalesce(nullif(i->>'fats', '')::numeric, 0), 0, 9999), app.clamp_num(coalesce(nullif(i->>'carbs', '')::numeric, 0), 0, 9999),
      app.clamp_num(coalesce(nullif(i->>'fibre', '')::numeric, 0), 0, 9999));
  end loop;
  update public.member_diets set active = false, end_date = least(coalesce(end_date, app.today(m.studio_id)), app.today(m.studio_id)) where member_id = m.id and active;
  insert into public.member_diets (studio_id, member_id, plan_id, start_date, assigned_by, expires_on, coach_note)
  values (m.studio_id, m.id, v_id, v_start, v_staff, v_end, left(nullif(trim(coalesce(p->>'note', '')), ''), 1000));
  if v_kcal is not null then
    insert into public.member_goals (studio_id, member_id, calories, protein_g, carbs_g, fats_g, fibre_g)
    values (m.studio_id, m.id, v_kcal, nullif(p#>>'{macros,protein}', '')::numeric, nullif(p#>>'{macros,carbs}', '')::numeric, nullif(p#>>'{macros,fats}', '')::numeric,
            nullif(p#>>'{macros,fibre}', '')::numeric)
    on conflict (member_id) do update set calories = excluded.calories, protein_g = coalesce(excluded.protein_g, public.member_goals.protein_g),
      carbs_g = coalesce(excluded.carbs_g, public.member_goals.carbs_g), fats_g = coalesce(excluded.fats_g, public.member_goals.fats_g),
      fibre_g = coalesce(excluded.fibre_g, public.member_goals.fibre_g);
  end if;
  insert into public.notifications (studio_id, member_id, title, body)
  values (m.studio_id, m.id, 'A new diet from your coach', coalesce((select full_name from public.staff where id = v_staff), 'Your coach') || ' made you a diet plan, from '
          || to_char(v_start, 'FMDD Mon') || ' to ' || to_char(v_end, 'FMDD Mon') || '. Open Plan › Diet.');
  return v_id;
end $$;
revoke all on function public.coach_diet_save(uuid, jsonb) from public, anon;
grant execute on function public.coach_diet_save(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Plans end by themselves
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.expire_coach_plans()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r record; v_n int := 0;
begin
  for r in select 'workout' as kind, w.id, w.member_id, w.studio_id, w.expires_on from public.member_workouts w
           where w.active and w.expires_on is not null and w.expires_on < app.today(w.studio_id)
           union all
           select 'diet', d.id, d.member_id, d.studio_id, d.expires_on from public.member_diets d
           where d.active and d.expires_on is not null and d.expires_on < app.today(d.studio_id) loop
    if r.kind = 'workout' then update public.member_workouts set active = false, end_date = r.expires_on where id = r.id;
    else update public.member_diets set active = false, end_date = r.expires_on where id = r.id; end if;
    insert into public.notifications (studio_id, member_id, title, body)
    values (r.studio_id, r.member_id, 'Your ' || r.kind || ' plan has ended',
            'The ' || r.kind || ' plan from your coach ended on ' || to_char(r.expires_on, 'FMDD Mon') || '. Ask your coach for your next one.');
    v_n := v_n + 1;
  end loop;
  -- A heads-up 3 days before.
  for r in select 'workout' as kind, w.id, w.member_id, w.studio_id, w.expires_on from public.member_workouts w
           where w.active and w.expires_on = app.today(w.studio_id) + 3
           union all
           select 'diet', d.id, d.member_id, d.studio_id, d.expires_on from public.member_diets d
           where d.active and d.expires_on = app.today(d.studio_id) + 3 loop
    insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'plan_end', r.kind || ':' || r.id)
    on conflict do nothing;
    if found then
      insert into public.notifications (studio_id, member_id, title, body)
      values (r.studio_id, r.member_id, 'Your ' || r.kind || ' plan ends in 3 days',
              'Your coach''s ' || r.kind || ' plan runs until ' || to_char(r.expires_on, 'FMDD Mon') || '. Finish strong, and talk to your coach about what comes next.');
    end if;
  end loop;
  return v_n;
end $$;
revoke all on function app.expire_coach_plans() from public, anon, authenticated;

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-plan-expiry';
      perform cron.schedule('shaan-plan-expiry', '20 * * * *', 'select app.expire_coach_plans()');
    exception when others then raise notice 'Plan end dates not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. What the coach and the client see
-- ---------------------------------------------------------------------------------------------------------------------
-- The coach's clients: everyone they train, with their plans and when they end.
create or replace function public.coach_clients()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_staff uuid; v_studio uuid;
begin
  select s.id, s.studio_id into v_staff, v_studio from public.staff s where s.user_id = (select auth.uid()) and s.active
  order by case s.role when 'owner' then 0 when 'coach' then 1 else 2 end limit 1;
  if v_staff is null then raise exception 'Only the team can see this'; end if;
  return coalesce((select jsonb_agg(x order by x->>'sort', x->>'name') from (
    select jsonb_build_object('id', m.id, 'name', m.full_name, 'first', m.first_name, 'photo', m.photo_url, 'phone', m.phone,
      'plan', (select p.name from public.subscriptions s join public.plans p on p.id = s.plan_id where s.member_id = m.id and s.deleted_at is null
               and app.subscription_state(s) = 'active' order by s.end_date desc limit 1),
      'workout', (select jsonb_build_object('name', wp.name, 'ends', w.expires_on, 'mine', w.assigned_by = v_staff, 'coach', w.assigned_by is not null)
                  from public.member_workouts w join public.workout_plans wp on wp.id = w.plan_id where w.member_id = m.id and w.active limit 1),
      'diet', (select jsonb_build_object('name', dp.name, 'ends', d.expires_on, 'mine', d.assigned_by = v_staff, 'coach', d.assigned_by is not null)
               from public.member_diets d join public.diet_plans dp on dp.id = d.plan_id where d.member_id = m.id and d.active limit 1),
      'brief', exists (select 1 from public.client_briefs b where b.member_id = m.id),
      'flags', (select coalesce(jsonb_array_length(b.injuries), 0) + coalesce(cardinality(b.conditions), 0) from public.client_briefs b where b.member_id = m.id),
      'sort', case when exists (select 1 from public.member_workouts w where w.member_id = m.id and w.active) then '1' else '0' end) as x
    from public.members m
    where m.studio_id = v_studio and m.deleted_at is null and m.kind = 'member' and app.trains_member(m.id)
      and exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and app.subscription_state(s) in ('active', 'pending', 'frozen'))
    limit 400) y), '[]'::jsonb);
end $$;
revoke all on function public.coach_clients() from public, anon;
grant execute on function public.coach_clients() to authenticated;

-- The client's plans from their coach: who, the note, the dates and the days left; and one that ended in the last week.
create or replace function public.my_coach_plans()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_today date;
begin
  if m.id is null then return null; end if;
  v_today := app.today(m.studio_id);
  return jsonb_build_object(
    'workout', (select jsonb_build_object('plan_id', w.plan_id, 'name', p.name, 'start', w.start_date, 'ends', w.expires_on, 'note', w.coach_note, 'instructions', p.instructions,
                  'coach', st.full_name, 'coach_photo', st.photo_url, 'title', coalesce(nullif(st.designation, ''), 'Coach'))
                from public.member_workouts w join public.workout_plans p on p.id = w.plan_id left join public.staff st on st.id = w.assigned_by
                where w.member_id = m.id and w.active and w.assigned_by is not null limit 1),
    'diet', (select jsonb_build_object('plan_id', d.plan_id, 'name', p.name, 'start', d.start_date, 'ends', d.expires_on, 'note', d.coach_note, 'instructions', p.instructions,
               'macros', p.macros, 'calories', p.calories_target, 'coach', st.full_name, 'coach_photo', st.photo_url, 'title', coalesce(nullif(st.designation, ''), 'Coach'))
             from public.member_diets d join public.diet_plans p on p.id = d.plan_id left join public.staff st on st.id = d.assigned_by
             where d.member_id = m.id and d.active and d.assigned_by is not null limit 1),
    'ended', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
      select jsonb_build_object('kind', 'workout', 'name', p.name, 'ended', w.expires_on, 'coach', st.full_name) as x
      from public.member_workouts w join public.workout_plans p on p.id = w.plan_id left join public.staff st on st.id = w.assigned_by
      where w.member_id = m.id and not w.active and w.expires_on between v_today - 7 and v_today and w.end_date = w.expires_on
        and not exists (select 1 from public.member_workouts y where y.member_id = m.id and y.active and y.assigned_by is not null)
      union all
      select jsonb_build_object('kind', 'diet', 'name', p.name, 'ended', d.expires_on, 'coach', st.full_name)
      from public.member_diets d join public.diet_plans p on p.id = d.plan_id left join public.staff st on st.id = d.assigned_by
      where d.member_id = m.id and not d.active and d.expires_on between v_today - 7 and v_today and d.end_date = d.expires_on
        and not exists (select 1 from public.member_diets y where y.member_id = m.id and y.active and y.assigned_by is not null)) z));
end $$;
revoke all on function public.my_coach_plans() from public, anon;
grant execute on function public.my_coach_plans() to authenticated;

-- "Back to my coach's plan" works only while the coach's plan hasn't ended.
create or replace function public.my_plan_follow(p_kind text, p_plan uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_row uuid; v_today date;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  v_today := app.today(m.studio_id);
  if p_kind = 'workout' then
    select x.id into v_row from public.member_workouts x join public.workout_plans p on p.id = x.plan_id
    where x.member_id = m.id and x.plan_id = p_plan and p.active and (p.owner_member_id = m.id or x.id = (
      select y.id from public.member_workouts y where y.member_id = m.id and y.assigned_by is not null order by y.created_at desc limit 1))
    order by x.created_at desc limit 1;
    if v_row is null then raise exception 'Plan not found'; end if;
    if exists (select 1 from public.member_workouts x where x.id = v_row and x.expires_on < v_today) then
      raise exception 'That plan from your coach has ended. Ask your coach for your next one.';
    end if;
    update public.member_workouts set active = false, end_date = v_today where member_id = m.id and active and id <> v_row;
    update public.member_workouts set active = true, end_date = null where id = v_row;
  elsif p_kind = 'diet' then
    select x.id into v_row from public.member_diets x join public.diet_plans p on p.id = x.plan_id
    where x.member_id = m.id and x.plan_id = p_plan and p.active and (p.owner_member_id = m.id or x.id = (
      select y.id from public.member_diets y where y.member_id = m.id and y.assigned_by is not null order by y.created_at desc limit 1))
    order by x.created_at desc limit 1;
    if v_row is null then raise exception 'Plan not found'; end if;
    if exists (select 1 from public.member_diets x where x.id = v_row and x.expires_on < v_today) then
      raise exception 'That plan from your coach has ended. Ask your coach for your next one.';
    end if;
    update public.member_diets set active = false, end_date = v_today where member_id = m.id and active and id <> v_row;
    update public.member_diets set active = true, end_date = null where id = v_row;
  else
    raise exception 'Choose a workout or diet plan';
  end if;
end $$;
revoke all on function public.my_plan_follow(text, uuid) from public, anon;
grant execute on function public.my_plan_follow(text, uuid) to authenticated;
