-- Shaan Fitness · part 35: a diet made from you. The client's details (age, sex, height, weight, activity, goal and pace,
-- how they eat, diet style, foods to avoid, cuisines, meals a day, fasting) give daily targets (calories, protein, carbs,
-- fat, fibre, water) and a diet the app builds from the food list; the targets are also what Track measures against.
-- Diet plans can have a different menu for each day of the week.

alter table public.member_goals add column if not exists protein_g int check (protein_g is null or protein_g between 10 and 500);
alter table public.member_goals add column if not exists carbs_g int check (carbs_g is null or carbs_g between 0 and 1000);
alter table public.member_goals add column if not exists fats_g int check (fats_g is null or fats_g between 5 and 400);
alter table public.member_goals add column if not exists fibre_g int check (fibre_g is null or fibre_g between 5 and 100);

create table if not exists public.member_diet_profiles (
  member_id uuid primary key references public.members(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  age int check (age between 10 and 100),
  activity text not null default 'light' check (activity in ('sedentary', 'light', 'moderate', 'active', 'athlete')),
  goal text not null default 'maintain' check (goal in ('lose', 'maintain', 'muscle', 'gain')),
  pace text not null default 'steady' check (pace in ('slow', 'steady', 'fast')),
  eats text not null default 'anything' check (eats in ('anything', 'nonveg', 'pescatarian', 'egg', 'veg', 'vegan', 'jain', 'halal')),
  style text not null default 'balanced' check (style in ('balanced', 'highprotein', 'lowcarb', 'keto', 'mediterranean', 'lowgi', 'paleo')),
  avoid text[] not null default '{}',
  cuisines text[] not null default '{}',
  meals int not null default 4 check (meals between 3 and 6),
  fasting boolean not null default false,
  special text not null default 'none' check (special in ('none', 'pregnant', 'breastfeeding')),
  target_kg numeric(5,1) check (target_kg is null or target_kg between 25 and 300),
  updated_at timestamptz not null default now()
);
alter table public.member_diet_profiles enable row level security;
drop policy if exists member_diet_profiles_read on public.member_diet_profiles;
create policy member_diet_profiles_read on public.member_diet_profiles for select to authenticated using (app.sees_member(member_id) or app.is_self(member_id));
grant select on public.member_diet_profiles to authenticated;

-- What the diet maker starts from: their details as the gym has them, their diet profile and their targets.
create or replace function public.my_diet_profile()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then return null; end if;
  return jsonb_build_object(
    'dob', m.date_of_birth, 'gender', m.gender,
    'weight', (select x.weight_kg from public.measurements x where x.member_id = m.id and x.weight_kg is not null order by x.measured_on desc, x.created_at desc limit 1),
    'height', (select x.height_cm from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc, x.created_at desc limit 1),
    'profile', (select to_jsonb(p) - 'member_id' - 'studio_id' from public.member_diet_profiles p where p.member_id = m.id),
    'goals', (select to_jsonb(g) - 'member_id' - 'studio_id' from public.member_goals g where g.member_id = m.id));
end $$;
revoke all on function public.my_diet_profile() from public, anon;
grant execute on function public.my_diet_profile() to authenticated;

-- Save their details and targets: {age, gender, height, weight, activity, goal, pace, eats, style, avoid, cuisines, meals,
-- fasting, special, target_kg, targets: {calories, protein, carbs, fats, fibre, water_ml}}. A new height or weight is
-- recorded as today's measurement (it shows in Progress).
create or replace function public.my_diet_profile_save(p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare
  m public.members := app.my_member_row(); v_today date; v_w numeric := nullif(p->>'weight', '')::numeric; v_h numeric := nullif(p->>'height', '')::numeric;
  v_lw numeric; v_lh numeric; t jsonb := coalesce(p->'targets', '{}'::jsonb);
begin
  if m.id is null then raise exception 'Sign in as a member to save your details'; end if;
  if v_w is not null and (v_w < 25 or v_w > 300) then raise exception 'Weight should be between 25 and 300 kg'; end if;
  if v_h is not null and (v_h < 100 or v_h > 250) then raise exception 'Height should be between 100 and 250 cm'; end if;
  v_today := app.today(m.studio_id);
  if p->>'gender' in ('male', 'female', 'other') and m.gender is distinct from p->>'gender' then
    update public.members set gender = p->>'gender' where id = m.id;
  end if;
  select x.weight_kg into v_lw from public.measurements x where x.member_id = m.id and x.weight_kg is not null order by x.measured_on desc, x.created_at desc limit 1;
  select x.height_cm into v_lh from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc, x.created_at desc limit 1;
  if (v_w is not null and v_w is distinct from v_lw) or (v_h is not null and v_h is distinct from v_lh) then
    if exists (select 1 from public.measurements x where x.member_id = m.id and x.measured_on = v_today) then
      update public.measurements set weight_kg = coalesce(v_w, weight_kg), height_cm = coalesce(v_h, height_cm) where member_id = m.id and measured_on = v_today;
    else
      insert into public.measurements (studio_id, member_id, measured_on, weight_kg, height_cm, note) values (m.studio_id, m.id, v_today, v_w, v_h, 'From the diet maker');
    end if;
  end if;
  insert into public.member_diet_profiles as d (member_id, studio_id, age, activity, goal, pace, eats, style, avoid, cuisines, meals, fasting, special, target_kg, updated_at)
  values (m.id, m.studio_id, nullif(p->>'age', '')::int, coalesce(p->>'activity', 'light'), coalesce(p->>'goal', 'maintain'), coalesce(p->>'pace', 'steady'),
    coalesce(p->>'eats', 'anything'), coalesce(p->>'style', 'balanced'),
    coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(p->'avoid', '[]')) x where x in ('gluten', 'dairy', 'nuts', 'peanut', 'soy', 'egg', 'fish', 'shellfish')), '{}'),
    coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(p->'cuisines', '[]')) x where x in ('south', 'north', 'global')), '{}'),
    coalesce(nullif(p->>'meals', '')::int, 4), coalesce((p->>'fasting')::boolean, false), coalesce(p->>'special', 'none'), nullif(p->>'target_kg', '')::numeric, now())
  on conflict (member_id) do update set age = excluded.age, activity = excluded.activity, goal = excluded.goal, pace = excluded.pace, eats = excluded.eats,
    style = excluded.style, avoid = excluded.avoid, cuisines = excluded.cuisines, meals = excluded.meals, fasting = excluded.fasting, special = excluded.special,
    target_kg = excluded.target_kg, updated_at = now();
  if nullif(t->>'calories', '') is not null then
    insert into public.member_goals as g (member_id, studio_id, calories, protein_g, carbs_g, fats_g, fibre_g, water_ml, updated_at)
    values (m.id, m.studio_id, app.clamp_num((t->>'calories')::numeric, 800, 6000)::int, app.clamp_num(nullif(t->>'protein', '')::numeric, 10, 500)::int,
      app.clamp_num(nullif(t->>'carbs', '')::numeric, 0, 1000)::int, app.clamp_num(nullif(t->>'fats', '')::numeric, 5, 400)::int,
      app.clamp_num(nullif(t->>'fibre', '')::numeric, 5, 100)::int, coalesce(app.clamp_num(nullif(t->>'water_ml', '')::numeric, 500, 10000)::int, 3000), now())
    on conflict (member_id) do update set calories = excluded.calories, protein_g = excluded.protein_g, carbs_g = excluded.carbs_g, fats_g = excluded.fats_g,
      fibre_g = excluded.fibre_g, water_ml = coalesce(app.clamp_num(nullif(t->>'water_ml', '')::numeric, 500, 10000)::int, g.water_ml), updated_at = now();
  end if;
end $$;
revoke all on function public.my_diet_profile_save(jsonb) from public, anon;
grant execute on function public.my_diet_profile_save(jsonb) to authenticated;

-- Their own diet plan, now with a menu for each day of the week if they want one (weekday 1-7; 0 = every day).
create or replace function public.my_diet_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_id uuid := nullif(p->>'id', '')::uuid; i jsonb; v_n int := 0;
begin
  if m.id is null then raise exception 'Sign in as a member to make your plan'; end if;
  if nullif(trim(coalesce(p->>'name', '')), '') is null then raise exception 'Give your plan a name'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'Add at least one food'; end if;
  if jsonb_array_length(p->'items') > 400 then raise exception 'At most 400 foods in a plan'; end if;
  if v_id is not null and not exists (select 1 from public.diet_plans d where d.id = v_id and d.owner_member_id = m.id) then raise exception 'Plan not found'; end if;
  if v_id is null then
    insert into public.diet_plans (studio_id, name, goal, calories_target, owner_member_id, is_public, instructions)
    values (m.studio_id, left(trim(p->>'name'), 80), coalesce(nullif(p->>'goal', ''), 'General Fitness'), nullif(p->>'calories_target', '')::int, m.id, false, null)
    returning id into v_id;
  else
    update public.diet_plans set name = left(trim(p->>'name'), 80), goal = coalesce(nullif(p->>'goal', ''), goal), calories_target = nullif(p->>'calories_target', '')::int,
      updated_at = now() where id = v_id;
    delete from public.diet_plan_items where plan_id = v_id;
  end if;
  for i in select * from jsonb_array_elements(p->'items') loop
    v_n := v_n + 1;
    insert into public.diet_plan_items (studio_id, plan_id, weekday, meal, meal_time, seq, food_id, item_name, quantity, unit, calories, protein, fats, carbs, fibre)
    values (m.studio_id, v_id, case when i->>'weekday' ~ '^[0-7]$' then (i->>'weekday')::smallint else 0 end, left(coalesce(nullif(trim(i->>'meal'), ''), 'Meal'), 40), nullif(i->>'meal_time', '')::time, v_n,
      (select f.id from public.foods f where f.id = nullif(i->>'food_id', '')::uuid and (f.studio_id is null or f.studio_id = m.studio_id)),
      left(coalesce(nullif(trim(i->>'item_name'), ''), 'Food'), 120), case when nullif(i->>'quantity', '')::numeric > 0 then app.clamp_num((i->>'quantity')::numeric, 0, 99999) end, nullif(i->>'unit', ''),
      app.clamp_num(coalesce(nullif(i->>'calories', '')::numeric, 0), 0, 99999), app.clamp_num(coalesce(nullif(i->>'protein', '')::numeric, 0), 0, 9999),
      app.clamp_num(coalesce(nullif(i->>'fats', '')::numeric, 0), 0, 9999), app.clamp_num(coalesce(nullif(i->>'carbs', '')::numeric, 0), 0, 9999),
      app.clamp_num(coalesce(nullif(i->>'fibre', '')::numeric, 0), 0, 9999));
  end loop;
  update public.member_diets set active = false, end_date = app.today(m.studio_id) where member_id = m.id and active and plan_id <> v_id;
  if exists (select 1 from public.member_diets d where d.member_id = m.id and d.plan_id = v_id) then
    update public.member_diets set active = true, end_date = null where member_id = m.id and plan_id = v_id;
  else
    insert into public.member_diets (studio_id, member_id, plan_id, start_date, assigned_by) values (m.studio_id, m.id, v_id, app.today(m.studio_id), null);
  end if;
  if coalesce(nullif(p->>'calories_target', '')::int, 0) between 800 and 6000 then
    insert into public.member_goals (studio_id, member_id, calories) values (m.studio_id, m.id, (p->>'calories_target')::int)
    on conflict (member_id) do update set calories = excluded.calories;
  end if;
  return v_id;
end $$;

revoke all on function public.my_diet_save(jsonb) from public, anon;
grant execute on function public.my_diet_save(jsonb) to authenticated;
