-- Shaan Fitness · part 32: the exercise library in plans, training yourself with what you have, packaged foods by barcode,
-- and the fitness tools on for every client who signs in.
--
-- * A plan's exercise can point at the app's exercise library (library_key), for its moving figure and how-to.
-- * Workouts a client does on their own (a quick workout made from their goal, time and equipment) are saved as sessions:
--   they count in the week's sets by muscle and as a day trained.
-- * Packaged foods: a barcode on the gym's food list. A client adds a product only by scanning its barcode (the check digit
--   must be right); the app fills it from Open Food Facts when it knows the product, otherwise from the label.
-- * Adding food, goals, plans and workout tracking are on for every client.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Plans and the exercise library
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.workout_plan_items add column if not exists library_key text;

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
    insert into public.workout_plan_items (studio_id, plan_id, day, seq, exercise_id, exercise_name, exercise_type, body_part, sets, reps, time, time_unit, weight_kg, rest_secs, notes, library_key)
    values (m.studio_id, v_id, least(greatest(coalesce((i->>'day')::int, 1), 1), cardinality(v_days)), v_n,
      (select e.id from public.exercises e where e.id = nullif(i->>'exercise_id', '')::uuid and (e.studio_id is null or e.studio_id = m.studio_id)),
      left(coalesce(nullif(trim(i->>'exercise_name'), ''), 'Exercise'), 120), nullif(i->>'exercise_type', ''), nullif(i->>'body_part', ''),
      app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 100)::int, app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      app.clamp_num(nullif(i->>'time', '')::numeric, 0, 9999), case when i->>'time_unit' in ('secs', 'mins', 'hours') then i->>'time_unit' else 'secs' end,
      app.clamp_num(nullif(i->>'weight_kg', '')::numeric, 0, 9999), app.clamp_num(nullif(i->>'rest_secs', '')::numeric, 0, 3600)::int, left(nullif(i->>'notes', ''), 300),
      left(nullif(i->>'library_key', ''), 60));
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

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Workouts done on your own
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.workout_sessions (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  date date not null,
  title text not null check (length(trim(title)) > 0),
  focus text,
  goal text,
  equipment text[] not null default '{}',
  minutes int check (minutes is null or minutes between 1 and 300),
  items jsonb not null default '[]'::jsonb,     -- [{key, name, part, sets, reps, secs, kg}]
  created_at timestamptz not null default now()
);
create index if not exists workout_sessions_member_idx on public.workout_sessions (member_id, date desc);
alter table public.workout_sessions enable row level security;
drop policy if exists workout_sessions_read on public.workout_sessions;
create policy workout_sessions_read on public.workout_sessions for select to authenticated using (app.sees_member(member_id) or app.is_self(member_id));
grant select on public.workout_sessions to authenticated;

-- Save a finished workout: {title, focus, goal, equipment: [], minutes, items: [{key, name, part, sets, reps, secs, kg}]}.
create or replace function public.my_session_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_id uuid; v_items jsonb;
begin
  if m.id is null then raise exception 'Sign in as a member to save your workout'; end if;
  if jsonb_typeof(p->'items') is distinct from 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'Do at least one exercise'; end if;
  if jsonb_array_length(p->'items') > 60 then raise exception 'At most 60 exercises in a workout'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'key', left(i->>'key', 60), 'name', left(coalesce(nullif(trim(i->>'name'), ''), 'Exercise'), 120), 'part', left(i->>'part', 40),
      'sets', app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 50)::int, 'reps', app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      'secs', app.clamp_num(nullif(i->>'secs', '')::numeric, 0, 7200)::int, 'kg', app.clamp_num(nullif(i->>'kg', '')::numeric, 0, 999))), '[]'::jsonb)
  into v_items from jsonb_array_elements(p->'items') i;
  insert into public.workout_sessions (studio_id, member_id, date, title, focus, goal, equipment, minutes, items)
  values (m.studio_id, m.id, app.today(m.studio_id), left(coalesce(nullif(trim(p->>'title'), ''), 'Workout'), 80), left(p->>'focus', 40), left(p->>'goal', 40),
    coalesce((select array_agg(left(x, 30)) from jsonb_array_elements_text(coalesce(p->'equipment', '[]')) x), '{}'),
    app.clamp_num(nullif(p->>'minutes', '')::numeric, 1, 300)::int, v_items)
  returning id into v_id;
  return v_id;
end $$;
revoke all on function public.my_session_save(jsonb) from public, anon;
grant execute on function public.my_session_save(jsonb) to authenticated;

-- Sets this week by muscle: exercises ticked off in plans, and workouts done on your own.
create or replace function public.my_muscle_week()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_from date;
begin
  if m.id is null then return '[]'::jsonb; end if;
  v_from := date_trunc('week', app.today(m.studio_id))::date;
  return coalesce((select jsonb_agg(jsonb_build_object('part', x.part, 'sets', x.sets) order by x.sets desc, x.part) from (
    select part, sum(sets)::int as sets from (
      select coalesce(nullif(trim(i.body_part), ''), nullif(trim(e.body_part), ''), 'Other') as part, coalesce(l.sets_done, i.sets, 1) as sets
      from public.workout_logs l
      join public.workout_plan_items i on i.id = l.item_id
      left join public.exercises e on e.id = i.exercise_id
      where l.member_id = m.id and l.date >= v_from
      union all
      select coalesce(nullif(trim(it->>'part'), ''), 'Other'), coalesce(nullif(it->>'sets', '')::int, 1)
      from public.workout_sessions s, jsonb_array_elements(s.items) it
      where s.member_id = m.id and s.date >= v_from) y
    group by part) x), '[]'::jsonb);
end $$;
revoke all on function public.my_muscle_week() from public, anon;
grant execute on function public.my_muscle_week() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Packaged foods by barcode
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.foods add column if not exists barcode text;
alter table public.foods add column if not exists brand text;
alter table public.foods add column if not exists source text not null default 'gym';
alter table public.foods add column if not exists image_url text;
alter table public.foods add column if not exists serving_qty numeric(8,2);
alter table public.foods add column if not exists serving_label text;
alter table public.foods add column if not exists added_by_member uuid references public.members(id) on delete set null;
do $$ begin
  alter table public.foods add constraint foods_source_check check (source in ('gym', 'member', 'off'));
exception when duplicate_object then null; end $$;
create unique index if not exists foods_barcode_uq on public.foods (coalesce(studio_id, '00000000-0000-0000-0000-000000000000'::uuid), barcode) where barcode is not null;

-- EAN-8, UPC-A (12), EAN-13 and GTIN-14: digits only, and the last digit is the GS1 check digit.
create or replace function app.barcode_ok(p text)
returns boolean language plpgsql immutable set search_path = '' as $$
declare v int := 0; n int; d int;
begin
  if p is null or p !~ '^[0-9]+$' or length(p) not in (8, 12, 13, 14) then return false; end if;
  n := length(p);
  for i in 1 .. n - 1 loop
    d := substr(p, n - i, 1)::int;
    v := v + case when i % 2 = 1 then d * 3 else d end;
  end loop;
  return (10 - v % 10) % 10 = substr(p, n, 1)::int;
end $$;

-- Add a packaged food (only with its barcode): {barcode, name, brand, unit: g|ml|piece, basis: 100|serving, serving_qty,
-- serving_label, calories, protein, carbs, fats, fibre, is_veg, source: member|off, image_url}. Returns the food's id (the one
-- already on the list, if the barcode is there).
create or replace function public.food_add_packaged(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid; v_member uuid; v_code text := regexp_replace(coalesce(p->>'barcode', ''), '\s', '', 'g'); v_id uuid; v_name text;
  v_unit text := case when p->>'unit' in ('g', 'ml', 'piece') then p->>'unit' else 'g' end;
  v_serv numeric := nullif(p->>'serving_qty', '')::numeric; v_k numeric; v_qty numeric;
begin
  select m.studio_id, m.id into v_studio, v_member from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1;
  if v_studio is null then
    select s.studio_id into v_studio from public.staff s where s.user_id = (select auth.uid()) and s.active order by s.created_at limit 1;
  end if;
  if v_studio is null then raise exception 'Sign in to add a food'; end if;
  if not app.barcode_ok(v_code) then raise exception 'Scan the product''s barcode to add it'; end if;
  select f.id into v_id from public.foods f where f.barcode = v_code and (f.studio_id = v_studio or f.studio_id is null) order by f.studio_id nulls last limit 1;
  if v_id is not null then return v_id; end if;
  v_name := left(trim(concat_ws(' ', nullif(trim(p->>'brand'), ''), nullif(trim(p->>'name'), ''))), 110);
  if coalesce(nullif(trim(p->>'name'), ''), '') = '' then raise exception 'Type the product''s name'; end if;
  if nullif(p->>'calories', '') is null then raise exception 'Type the calories from the label'; end if;
  -- Kept per 100 g/ml (per 1 piece for pieces); a label read per serving is worked back.
  if v_unit = 'piece' then v_qty := 1; v_k := 1;
  else
    v_qty := 100;
    v_k := case when p->>'basis' = 'serving' then (case when coalesce(v_serv, 0) > 0 then 100 / v_serv else null end) else 1 end;
    if v_k is null then raise exception 'Type the serving size in % to use the label''s per-serving numbers', v_unit; end if;
  end if;
  if exists (select 1 from public.foods f where coalesce(f.studio_id, '00000000-0000-0000-0000-000000000000'::uuid) = v_studio and lower(f.name) = lower(v_name)) then
    v_name := left(v_name, 100) || ' · ' || right(v_code, 4);
  end if;
  insert into public.foods (studio_id, name, quantity, unit, calories, protein, fats, carbs, fibre, is_veg, is_verified, active, barcode, brand, source, image_url,
    serving_qty, serving_label, added_by_member)
  values (v_studio, v_name, v_qty, v_unit,
    round(app.clamp_num((p->>'calories')::numeric * v_k, 0, 9999), 1), round(app.clamp_num(coalesce(nullif(p->>'protein', '')::numeric, 0) * v_k, 0, 999), 1),
    round(app.clamp_num(coalesce(nullif(p->>'fats', '')::numeric, 0) * v_k, 0, 999), 1), round(app.clamp_num(coalesce(nullif(p->>'carbs', '')::numeric, 0) * v_k, 0, 999), 1),
    round(app.clamp_num(coalesce(nullif(p->>'fibre', '')::numeric, 0) * v_k, 0, 999), 1),
    coalesce((p->>'is_veg')::boolean, true), false, true, v_code, nullif(left(trim(p->>'brand'), 60), ''),
    case when p->>'source' = 'off' then 'off' else 'member' end,
    case when p->>'image_url' ~ '^https://images\.openfoodfacts\.org/' then left(p->>'image_url', 300) end,
    case when v_unit <> 'piece' and coalesce(v_serv, 0) > 0 then v_serv end, nullif(left(trim(p->>'serving_label'), 40), ''), v_member)
  returning id into v_id;
  return v_id;
end $$;
revoke all on function public.food_add_packaged(jsonb) from public, anon;
grant execute on function public.food_add_packaged(jsonb) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. The fitness tools for every client who signs in
-- ---------------------------------------------------------------------------------------------------------------------
update public.studios s set settings = jsonb_set(coalesce(s.settings, '{}'::jsonb), '{app}', coalesce(s.settings->'app', '{}'::jsonb)
  || '{"can_add_food": true, "can_set_goal": true, "is_woplan_allowed": true, "allow_workout": true, "show_diary": true}'::jsonb);
