-- Shaan Fitness · part 31: fixes from the owner's checks (8 Dec), and clients' own workout and diet plans.
--
-- * A session ends at the end of the client's start time, however late they came in: someone on the 4 PM time who
--   enters at 4:12 still ends at 5:30, and the "ends soon" reminder follows that. (Before, a check-in without its start
--   time attached, as from the fingerprint machine, counted 90 minutes from the check-in.)
-- * The front desk's "Send on WhatsApp" for a password link goes through the gym's connected WhatsApp.
-- * Clients build their own workout plan (goal, days, muscles; sets, reps, kg) and their own diet plan (meals from the
--   food list, with calories and protein). One plan to follow at a time: theirs, or back to their coach's in one tap.
--   A week's sets by muscle for the app.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. When a session ends
-- ---------------------------------------------------------------------------------------------------------------------
-- The start time they came for: the check-in's own, else the one of their plans whose time the check-in falls in (from
-- an hour before it starts to its end), the nearest start. Coaching windows (Elite, VIP) end the usual session length
-- after the check-in, within the window. With no start time at all: the usual session length after the check-in.
create or replace function app.session_end(a public.attendance)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  v_tz text; v_ci int; b record; v_pick record; v_gap int; v_best int; v_mins int := coalesce((app.door_settings(a.studio_id)->>'session_minutes')::int, 90);
  v_end timestamptz;
begin
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = a.studio_id;
  v_ci := app.minute_of((a.check_in at time zone v_tz)::time);
  for b in select distinct x.id, x.start_time, x.end_time, x.days, x.id = a.batch_id as own
           from public.batches x
           where x.end_time > x.start_time and (
             x.id = a.batch_id
             or x.id = (select s.batch_id from public.subscriptions s where s.id = a.subscription_id)
             or x.id in (select s.batch_id from public.subscriptions s where s.member_id = a.member_id and s.deleted_at is null and s.cancelled_at is null
                           and s.status = 'live' and a.date between s.start_date and s.end_date and s.batch_id is not null)) loop
    continue when not (b.own or (extract(isodow from a.date)::smallint = any (b.days) and v_ci between app.minute_of(b.start_time) - 60 and app.minute_of(b.end_time)));
    v_gap := case when b.own then -1 else abs(v_ci - app.minute_of(b.start_time)) end;
    if v_best is null or v_gap < v_best then v_pick := b; v_best := v_gap; end if;
  end loop;
  if v_best is null then return a.check_in + make_interval(mins => v_mins); end if;
  v_end := (a.date + v_pick.end_time) at time zone v_tz;
  if app.batch_is_window(v_pick.id) then return least(a.check_in + make_interval(mins => v_mins), v_end); end if;
  if v_end <= a.check_in then return a.check_in + make_interval(mins => v_mins); end if;
  return v_end;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. The password link, sent through the gym's WhatsApp
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.client_login_link_send(p_member uuid, p_token text, p_site text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; cl app.client_logins; v_url text; v_text text; v_id uuid;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the front desk can send password links'; end if;
  select * into cl from app.client_logins
  where member_id = m.id and link_hash = encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex') order by created_at desc limit 1;
  if cl.user_id is null or cl.link_until < now() then
    raise exception 'That link has changed. Make a new password link.';
  end if;
  -- Not connected: nothing is queued (it would go out later, after the desk sent it from their phone).
  if not app.channel_ready(m.studio_id, 'whatsapp') then return jsonb_build_object('queued', false, 'connected', false); end if;
  v_url := rtrim(coalesce(nullif(p_site, ''), 'https://www.shaanfitness.com'), '/') || '/set-password/' || p_token;
  v_text := 'Hi ' || coalesce(m.first_name, m.full_name) || ', here is your Shaan Fitness app link. Open it, choose your password, '
    || 'and sign in with your mobile number. It works once, for 3 days: ' || v_url;
  v_id := app.queue_site_message(m, 'whatsapp', 'account', v_text, null, 'pwlink:' || left(cl.link_hash, 24));
  return jsonb_build_object('queued', v_id is not null, 'connected', true);
end $$;
revoke all on function public.client_login_link_send(uuid, text, text) from public, anon;
grant execute on function public.client_login_link_send(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Clients' own plans
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.workout_plans add column if not exists owner_member_id uuid references public.members(id) on delete cascade;
alter table public.diet_plans add column if not exists owner_member_id uuid references public.members(id) on delete cascade;

-- A number kept between two limits; nothing stays nothing.
create or replace function app.clamp_num(v numeric, lo numeric, hi numeric)
returns numeric language sql immutable strict set search_path = '' as $$ select least(greatest(v, lo), hi) $$;

create or replace function app.my_member_row()
returns public.members language sql stable security definer set search_path = '' as $$
  select m.* from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1;
$$;

-- Save the client's own workout plan: {id?, name, goal, level, weekdays: [1..7], items: [{day, exercise_id, exercise_name,
-- body_part, exercise_type, sets, reps, time, time_unit, weight_kg, rest_secs, notes}]}. Day n is the n-th training day of the week.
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
    insert into public.workout_plan_items (studio_id, plan_id, day, seq, exercise_id, exercise_name, exercise_type, body_part, sets, reps, time, time_unit, weight_kg, rest_secs, notes)
    values (m.studio_id, v_id, least(greatest(coalesce((i->>'day')::int, 1), 1), cardinality(v_days)), v_n,
      (select e.id from public.exercises e where e.id = nullif(i->>'exercise_id', '')::uuid and (e.studio_id is null or e.studio_id = m.studio_id)),
      left(coalesce(nullif(trim(i->>'exercise_name'), ''), 'Exercise'), 120), nullif(i->>'exercise_type', ''), nullif(i->>'body_part', ''),
      app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 100)::int, app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      app.clamp_num(nullif(i->>'time', '')::numeric, 0, 9999), case when i->>'time_unit' in ('secs', 'mins', 'hours') then i->>'time_unit' else 'secs' end,
      app.clamp_num(nullif(i->>'weight_kg', '')::numeric, 0, 9999), app.clamp_num(nullif(i->>'rest_secs', '')::numeric, 0, 3600)::int, left(nullif(i->>'notes', ''), 300));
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

-- Save the client's own diet plan: {id?, name, goal, calories_target, items: [{meal, meal_time, food_id, item_name, quantity,
-- unit, calories, protein, fats, carbs, fibre}]} (the same every day).
create or replace function public.my_diet_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_id uuid := nullif(p->>'id', '')::uuid; i jsonb; v_n int := 0;
begin
  if m.id is null then raise exception 'Sign in as a member to make your plan'; end if;
  if nullif(trim(coalesce(p->>'name', '')), '') is null then raise exception 'Give your plan a name'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'Add at least one food'; end if;
  if jsonb_array_length(p->'items') > 150 then raise exception 'At most 150 foods in a plan'; end if;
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
    values (m.studio_id, v_id, 0, left(coalesce(nullif(trim(i->>'meal'), ''), 'Meal'), 40), nullif(i->>'meal_time', '')::time, v_n,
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

-- The client's own plans (to open in the builder), whether they follow them now, and the coach's plan they can go back to.
create or replace function public.my_own_plans()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then return null; end if;
  return jsonb_build_object(
    'workout', (select jsonb_build_object('id', w.id, 'name', w.name, 'goal', w.goal, 'level', w.level,
                  'active', exists (select 1 from public.member_workouts x where x.plan_id = w.id and x.member_id = m.id and x.active),
                  'weekdays', (select to_jsonb(x.weekdays) from public.member_workouts x where x.plan_id = w.id and x.member_id = m.id order by x.created_at desc limit 1),
                  'items', (select coalesce(jsonb_agg(to_jsonb(i) order by i.day, i.seq), '[]'::jsonb) from public.workout_plan_items i where i.plan_id = w.id))
                from public.workout_plans w where w.owner_member_id = m.id order by w.updated_at desc limit 1),
    'diet', (select jsonb_build_object('id', d.id, 'name', d.name, 'goal', d.goal, 'calories_target', d.calories_target,
               'active', exists (select 1 from public.member_diets x where x.plan_id = d.id and x.member_id = m.id and x.active),
               'items', (select coalesce(jsonb_agg(to_jsonb(i) order by i.seq), '[]'::jsonb) from public.diet_plan_items i where i.plan_id = d.id))
             from public.diet_plans d where d.owner_member_id = m.id order by d.updated_at desc limit 1),
    'coach_workout', (select jsonb_build_object('plan_id', x.plan_id, 'name', p.name, 'active', x.active)
                      from public.member_workouts x join public.workout_plans p on p.id = x.plan_id
                      where x.member_id = m.id and x.assigned_by is not null and p.active order by x.created_at desc limit 1),
    'coach_diet', (select jsonb_build_object('plan_id', x.plan_id, 'name', p.name, 'active', x.active)
                   from public.member_diets x join public.diet_plans p on p.id = x.plan_id
                   where x.member_id = m.id and x.assigned_by is not null and p.active order by x.created_at desc limit 1));
end $$;
revoke all on function public.my_own_plans() from public, anon;
grant execute on function public.my_own_plans() to authenticated;

-- Follow one of their plans again: their own, or the last one their coach gave them.
create or replace function public.my_plan_follow(p_kind text, p_plan uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_row uuid;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if p_kind = 'workout' then
    select x.id into v_row from public.member_workouts x join public.workout_plans p on p.id = x.plan_id
    where x.member_id = m.id and x.plan_id = p_plan and p.active and (p.owner_member_id = m.id or x.id = (
      select y.id from public.member_workouts y where y.member_id = m.id and y.assigned_by is not null order by y.created_at desc limit 1))
    order by x.created_at desc limit 1;
    if v_row is null then raise exception 'Plan not found'; end if;
    update public.member_workouts set active = false, end_date = app.today(m.studio_id) where member_id = m.id and active and id <> v_row;
    update public.member_workouts set active = true, end_date = null where id = v_row;
  elsif p_kind = 'diet' then
    select x.id into v_row from public.member_diets x join public.diet_plans p on p.id = x.plan_id
    where x.member_id = m.id and x.plan_id = p_plan and p.active and (p.owner_member_id = m.id or x.id = (
      select y.id from public.member_diets y where y.member_id = m.id and y.assigned_by is not null order by y.created_at desc limit 1))
    order by x.created_at desc limit 1;
    if v_row is null then raise exception 'Plan not found'; end if;
    update public.member_diets set active = false, end_date = app.today(m.studio_id) where member_id = m.id and active and id <> v_row;
    update public.member_diets set active = true, end_date = null where id = v_row;
  else
    raise exception 'Choose a workout or diet plan';
  end if;
end $$;
revoke all on function public.my_plan_follow(text, uuid) from public, anon;
grant execute on function public.my_plan_follow(text, uuid) to authenticated;

-- Sets done this week by muscle (exercises ticked off in any of their plans), for the app.
create or replace function public.my_muscle_week()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_from date;
begin
  if m.id is null then return '[]'::jsonb; end if;
  v_from := date_trunc('week', app.today(m.studio_id))::date;
  return coalesce((select jsonb_agg(jsonb_build_object('part', x.part, 'sets', x.sets) order by x.sets desc, x.part) from (
    select coalesce(nullif(trim(i.body_part), ''), nullif(trim(e.body_part), ''), 'Other') as part, sum(coalesce(l.sets_done, i.sets, 1))::int as sets
    from public.workout_logs l
    join public.workout_plan_items i on i.id = l.item_id
    left join public.exercises e on e.id = i.exercise_id
    where l.member_id = m.id and l.date >= v_from
    group by 1) x), '[]'::jsonb);
end $$;
revoke all on function public.my_muscle_week() from public, anon;
grant execute on function public.my_muscle_week() to authenticated;
