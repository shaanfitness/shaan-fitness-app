-- Part 45 (9 Dec 2026): saved meals. A client saves the foods of one meal of a day (say today's breakfast) as a meal of
-- their own, and adds it again later in one tap, to any meal. Quick add (calories, with macros if they know them) and
-- recent foods are in the app alone (they use the food log as it is).

create table if not exists public.saved_meals (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 60),
  items jsonb not null check (jsonb_typeof(items) = 'array'),   -- [{food_id, recipe_id, name, quantity, unit, calories, protein, carbs, fats, fibre}]
  created_at timestamptz not null default now()
);
create index if not exists saved_meals_member_idx on public.saved_meals (member_id, created_at desc);
alter table public.saved_meals enable row level security;
drop policy if exists saved_meals_read on public.saved_meals;
create policy saved_meals_read on public.saved_meals for select to authenticated using (app.is_self(member_id) or app.sees_member(member_id));
revoke all on public.saved_meals from anon, authenticated;
grant select on public.saved_meals to authenticated;

-- Save the foods logged for one meal on one day as a meal of their own. Returns its id.
create or replace function public.my_meal_save(p_name text, p_date date, p_meal text)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_items jsonb; v_id uuid;
begin
  if m.id is null then raise exception 'Sign in as a member to save a meal'; end if;
  if nullif(trim(coalesce(p_name, '')), '') is null then raise exception 'Give the meal a name'; end if;
  select jsonb_agg(jsonb_build_object('food_id', l.food_id, 'recipe_id', l.recipe_id, 'name', l.name, 'quantity', l.quantity, 'unit', l.unit,
                                      'calories', l.calories, 'protein', l.protein, 'carbs', l.carbs, 'fats', l.fats, 'fibre', l.fibre) order by l.created_at)
  into v_items from public.food_logs l where l.member_id = m.id and l.date = p_date and l.meal = p_meal;
  if v_items is null then raise exception 'Nothing is logged for % that day', p_meal; end if;
  if jsonb_array_length(v_items) > 30 then raise exception 'At most 30 foods in a meal'; end if;
  if (select count(*) from public.saved_meals where member_id = m.id) >= 50 then raise exception 'You have 50 saved meals. Delete one first.'; end if;
  insert into public.saved_meals (studio_id, member_id, name, items) values (m.studio_id, m.id, left(trim(p_name), 60), v_items) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.my_meal_save(text, date, text) from public, anon;
grant execute on function public.my_meal_save(text, date, text) to authenticated;

-- Add a saved meal's foods to a day's meal. Foods from the gym's list are scaled from the list (as when added one by
-- one); the rest keep the numbers they were saved with. Returns how many were added.
create or replace function public.my_meal_log(p_id uuid, p_date date, p_meal text)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); s public.saved_meals; v_n int;
begin
  if m.id is null then raise exception 'Sign in as a member to add a meal'; end if;
  select * into s from public.saved_meals where id = p_id and member_id = m.id;
  if s.id is null then raise exception 'Saved meal not found'; end if;
  insert into public.food_logs (studio_id, member_id, date, meal, food_id, recipe_id, name, quantity, unit, calories, protein, carbs, fats, fibre)
  select m.studio_id, m.id, p_date, coalesce(nullif(trim(p_meal), ''), 'Meal'),
         case when exists (select 1 from public.foods f where f.id = (i->>'food_id')::uuid) then (i->>'food_id')::uuid end,
         case when exists (select 1 from public.recipes r where r.id = (i->>'recipe_id')::uuid) then (i->>'recipe_id')::uuid end,
         coalesce(nullif(i->>'name', ''), 'Food'), nullif(i->>'quantity', '')::numeric, i->>'unit',
         coalesce((i->>'calories')::numeric, 0), coalesce((i->>'protein')::numeric, 0), coalesce((i->>'carbs')::numeric, 0),
         coalesce((i->>'fats')::numeric, 0), coalesce((i->>'fibre')::numeric, 0)
  from jsonb_array_elements(s.items) i;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function public.my_meal_log(uuid, date, text) from public, anon;
grant execute on function public.my_meal_log(uuid, date, text) to authenticated;

create or replace function public.my_meal_delete(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  delete from public.saved_meals where id = p_id and member_id = m.id;
end $$;
revoke all on function public.my_meal_delete(uuid) from public, anon;
grant execute on function public.my_meal_delete(uuid) to authenticated;
