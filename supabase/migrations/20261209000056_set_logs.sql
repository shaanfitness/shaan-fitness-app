-- Part 42 (9 Dec 2026): the workout logger. Every set a client does is kept: kg × reps (or seconds), from their plan
-- (Plan › Workout › Log sets) and from Train now. The app shows what they did last time and their personal bests
-- (heaviest set, best estimated 1-rep max, most reps), celebrates a new best, and draws each exercise's history.
-- My analysis' weekly volume counts the logged sets.

create table if not exists public.set_logs (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  date date not null,
  ex_key text not null,                 -- the exercise's name, lower case: the same exercise in plans and Train now
  ex_name text not null check (length(trim(ex_name)) > 0),
  part text,
  set_no int not null check (set_no between 1 and 50),
  kg numeric(6,2) check (kg is null or kg between 0 and 999),
  reps int check (reps is null or reps between 0 and 1000),
  secs int check (secs is null or secs between 0 and 7200),
  item_id uuid references public.workout_plan_items(id) on delete set null,
  session_id uuid references public.workout_sessions(id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists set_logs_member_ex_idx on public.set_logs (member_id, ex_key, date desc);
create index if not exists set_logs_member_date_idx on public.set_logs (member_id, date desc);
alter table public.set_logs enable row level security;
drop policy if exists set_logs_read on public.set_logs;
create policy set_logs_read on public.set_logs for select to authenticated using (app.is_self(member_id) or app.sees_member(member_id));
revoke all on public.set_logs from anon, authenticated;
grant select on public.set_logs to authenticated;

create or replace function app.ex_key(p text)
returns text language sql immutable set search_path = '' as $$ select lower(regexp_replace(trim(coalesce(p, '')), '\s+', ' ', 'g')) $$;

-- Estimated 1-rep max (Epley), only from sets of 1 to 15 reps with weight.
create or replace function app.e1rm(p_kg numeric, p_reps int)
returns numeric language sql immutable set search_path = '' as $$
  select case when p_kg > 0 and p_reps between 1 and 15 then round(p_kg * (1 + p_reps / 30.0), 1) end $$;

-- A client's bests for one exercise, from every set except those this call is about to replace.
create or replace function app.ex_best(p_member uuid, p_key text, p_skip_today date default null, p_skip_session uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'kg', max(kg) filter (where kg > 0 and coalesce(reps, 0) > 0),
    'e1rm', max(app.e1rm(kg, reps)),
    'reps', max(reps) filter (where coalesce(kg, 0) = 0),
    'secs', max(secs))
  from public.set_logs
  where member_id = p_member and ex_key = p_key
    and not (p_skip_today is not null and date = p_skip_today and session_id is null)
    and (p_skip_session is null or session_id is distinct from p_skip_session);
$$;
revoke all on function app.ex_best(uuid, text, date, uuid) from public, anon, authenticated;

-- What's new against the old bests (only when there were sets before: a first time isn't a best yet).
create or replace function app.ex_new_bests(p_old jsonb, p_new jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'kg', case when (p_old->>'kg')::numeric > 0 and (p_new->>'kg')::numeric > (p_old->>'kg')::numeric then (p_new->>'kg')::numeric end,
    'e1rm', case when (p_old->>'e1rm')::numeric > 0 and (p_new->>'e1rm')::numeric > (p_old->>'e1rm')::numeric then (p_new->>'e1rm')::numeric end,
    'reps', case when (p_old->>'reps')::int > 0 and (p_new->>'reps')::int > (p_old->>'reps')::int then (p_new->>'reps')::int end,
    'secs', case when (p_old->>'secs')::int > 0 and (p_new->>'secs')::int > (p_old->>'secs')::int then (p_new->>'secs')::int end));
$$;

-- The sets of a list of sets as stored: [{kg, reps, secs}] (empty sets dropped).
create or replace function app.clean_sets(p jsonb)
returns table (set_no int, kg numeric, reps int, secs int) language sql immutable set search_path = '' as $$
  select (row_number() over (order by x.o))::int, x.kg, x.reps, x.secs
  from (
    select o, app.clamp_num(nullif(s->>'kg', '')::numeric, 0, 999) as kg, app.clamp_num(nullif(s->>'reps', '')::numeric, 0, 1000)::int as reps,
           app.clamp_num(nullif(s->>'secs', '')::numeric, 0, 7200)::int as secs
    from jsonb_array_elements(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) with ordinality a(s, o)
  ) x
  where coalesce(x.kg, 0) > 0 or coalesce(x.reps, 0) > 0 or coalesce(x.secs, 0) > 0
  order by x.o
  limit 30;
$$;

-- Last time, today and the bests, for the exercises on screen: {"<key>": {last: {date, sets}, today: [...], best: {...}}}.
create or replace function public.my_exercise_stats(p_names text[])
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_today date;
begin
  if m.id is null then return '{}'::jsonb; end if;
  v_today := app.today(m.studio_id);
  return coalesce((
    select jsonb_object_agg(k.key, jsonb_build_object(
      'last', (select jsonb_build_object('date', l.date, 'sets', jsonb_agg(jsonb_build_object('kg', l.kg, 'reps', l.reps, 'secs', l.secs) order by l.created_at, l.set_no))
               from public.set_logs l
               where l.member_id = m.id and l.ex_key = k.key
                 and l.date = (select max(x.date) from public.set_logs x where x.member_id = m.id and x.ex_key = k.key and x.date < v_today)
               group by l.date),
      'today', coalesce((select jsonb_agg(jsonb_build_object('kg', l.kg, 'reps', l.reps, 'secs', l.secs) order by l.created_at, l.set_no)
                         from public.set_logs l where l.member_id = m.id and l.ex_key = k.key and l.date = v_today and l.session_id is null), '[]'::jsonb),
      'best', app.ex_best(m.id, k.key)))
    from (select distinct app.ex_key(n) as key from unnest(coalesce(p_names, '{}')) n where app.ex_key(n) <> '' limit 80) k
    where exists (select 1 from public.set_logs l where l.member_id = m.id and l.ex_key = k.key)), '{}'::jsonb);
end $$;
revoke all on function public.my_exercise_stats(text[]) from public, anon;
grant execute on function public.my_exercise_stats(text[]) to authenticated;

-- Save today's sets of one exercise from the plan: {name, part, item_id, sets: [{kg, reps, secs}]}. They replace today's
-- sets of that exercise (from the plan), and tick it off in the plan. Returns its stats and any new bests.
create or replace function public.my_sets_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_today date; v_key text; v_name text; v_item uuid; v_old jsonb; v_n int;
begin
  if m.id is null then raise exception 'Sign in as a member to log your sets'; end if;
  v_name := left(nullif(trim(p->>'name'), ''), 120);
  if v_name is null then raise exception 'Which exercise?'; end if;
  v_key := app.ex_key(v_name);
  v_today := app.today(m.studio_id);
  v_item := nullif(p->>'item_id', '')::uuid;
  if v_item is not null and not exists (
      select 1 from public.workout_plan_items i join public.member_workouts w on w.plan_id = i.plan_id and w.member_id = m.id where i.id = v_item) then
    v_item := null;
  end if;
  v_old := app.ex_best(m.id, v_key);   -- against everything kept before this save, so editing today's sets doesn't celebrate twice
  delete from public.set_logs where member_id = m.id and ex_key = v_key and date = v_today and session_id is null;
  insert into public.set_logs (studio_id, member_id, date, ex_key, ex_name, part, set_no, kg, reps, secs, item_id)
  select m.studio_id, m.id, v_today, v_key, v_name, left(nullif(trim(p->>'part'), ''), 40), s.set_no, s.kg, s.reps, s.secs, v_item
  from app.clean_sets(p->'sets') s;
  get diagnostics v_n = row_count;
  if v_item is not null and v_n > 0 then
    insert into public.workout_logs (studio_id, member_id, item_id, date, sets_done, reps_done, weight_kg)
    select m.studio_id, m.id, v_item, v_today, count(*), max(reps), max(kg) from public.set_logs
    where member_id = m.id and ex_key = v_key and date = v_today and session_id is null
    on conflict (member_id, item_id, date) do update set sets_done = excluded.sets_done, reps_done = excluded.reps_done, weight_kg = excluded.weight_kg;
  end if;
  return jsonb_build_object('saved', v_n, 'stats', public.my_exercise_stats(array[v_name])->v_key,
                            'new', case when v_n > 0 then app.ex_new_bests(v_old, app.ex_best(m.id, v_key)) else '{}'::jsonb end);
end $$;
revoke all on function public.my_sets_save(jsonb) from public, anon;
grant execute on function public.my_sets_save(jsonb) to authenticated;

-- Train now: the finished workout, now with each exercise's sets ("log": [{kg, reps, secs}]) kept as set logs.
create or replace function public.my_session_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_id uuid; v_items jsonb; v_today date;
begin
  if m.id is null then raise exception 'Sign in as a member to save your workout'; end if;
  if jsonb_typeof(p->'items') is distinct from 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'Do at least one exercise'; end if;
  if jsonb_array_length(p->'items') > 60 then raise exception 'At most 60 exercises in a workout'; end if;
  v_today := app.today(m.studio_id);
  select coalesce(jsonb_agg(jsonb_build_object(
      'key', left(i->>'key', 60), 'name', left(coalesce(nullif(trim(i->>'name'), ''), 'Exercise'), 120), 'part', left(i->>'part', 40),
      'sets', app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 50)::int, 'reps', app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      'secs', app.clamp_num(nullif(i->>'secs', '')::numeric, 0, 7200)::int,
      'kg', coalesce(app.clamp_num(nullif(i->>'kg', '')::numeric, 0, 999), (select max(s.kg) from app.clean_sets(i->'log') s)))), '[]'::jsonb)
  into v_items from jsonb_array_elements(p->'items') i;
  insert into public.workout_sessions (studio_id, member_id, date, title, focus, goal, equipment, minutes, items)
  values (m.studio_id, m.id, v_today, left(coalesce(nullif(trim(p->>'title'), ''), 'Workout'), 80), left(p->>'focus', 40), left(p->>'goal', 40),
    coalesce((select array_agg(left(x, 30)) from jsonb_array_elements_text(coalesce(p->'equipment', '[]')) x), '{}'),
    app.clamp_num(nullif(p->>'minutes', '')::numeric, 1, 300)::int, v_items)
  returning id into v_id;
  insert into public.set_logs (studio_id, member_id, date, ex_key, ex_name, part, set_no, kg, reps, secs, session_id)
  select m.studio_id, m.id, v_today, app.ex_key(i->>'name'), left(trim(i->>'name'), 120), left(nullif(trim(i->>'part'), ''), 40), s.set_no, s.kg, s.reps, s.secs, v_id
  from jsonb_array_elements(p->'items') i, app.clean_sets(i->'log') s
  where app.ex_key(i->>'name') <> '' and not coalesce((i->>'warm')::boolean, false);
  return v_id;
end $$;
revoke all on function public.my_session_save(jsonb) from public, anon;
grant execute on function public.my_session_save(jsonb) to authenticated;

-- The new bests a saved Train now workout set: [{name, kg, e1rm, reps, secs}].
create or replace function public.my_session_bests(p_session uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null or not exists (select 1 from public.workout_sessions where id = p_session and member_id = m.id) then return '[]'::jsonb; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('name', x.name) || x.nb order by x.name)
    from (select k.name, app.ex_new_bests(app.ex_best(m.id, k.key, null, p_session), app.ex_best(m.id, k.key)) as nb
          from (select distinct on (ex_key) ex_key as key, ex_name as name from public.set_logs where session_id = p_session) k) x
    where x.nb <> '{}'::jsonb), '[]'::jsonb);
end $$;
revoke all on function public.my_session_bests(uuid) from public, anon;
grant execute on function public.my_session_bests(uuid) to authenticated;

-- One exercise's history, newest first (up to 60 days it was done): date, sets, heaviest set, volume, best 1-rep max.
create or replace function public.my_exercise_history(p_name text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_key text := app.ex_key(p_name);
begin
  if m.id is null then return '[]'::jsonb; end if;
  return coalesce((
    select jsonb_agg(d.j order by d.date desc) from (
      select l.date, jsonb_build_object('date', l.date,
        'sets', jsonb_agg(jsonb_build_object('kg', l.kg, 'reps', l.reps, 'secs', l.secs) order by l.created_at, l.set_no),
        'top_kg', max(l.kg), 'volume', round(sum(coalesce(l.kg, 0) * coalesce(l.reps, 0)), 1), 'e1rm', max(app.e1rm(l.kg, l.reps)),
        'reps', max(l.reps), 'secs', max(l.secs)) as j
      from public.set_logs l where l.member_id = m.id and l.ex_key = v_key
      group by l.date order by l.date desc limit 60) d), '[]'::jsonb);
end $$;
revoke all on function public.my_exercise_history(text) from public, anon;
grant execute on function public.my_exercise_history(text) to authenticated;

-- Personal bests, for My analysis: every exercise with weight, heaviest first by best 1-rep max.
create or replace function public.my_bests()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then return '[]'::jsonb; end if;
  return coalesce((
    select jsonb_agg(x.j order by x.e1rm desc nulls last, x.name) from (
      select (array_agg(l.ex_name order by l.created_at desc))[1] as name, max(app.e1rm(l.kg, l.reps)) as e1rm,
             jsonb_build_object('name', (array_agg(l.ex_name order by l.created_at desc))[1], 'kg', max(l.kg) filter (where coalesce(l.reps, 0) > 0),
                                'e1rm', max(app.e1rm(l.kg, l.reps)), 'reps', max(l.reps), 'secs', max(l.secs), 'last', max(l.date), 'days', count(distinct l.date)) as j
      from public.set_logs l where l.member_id = m.id group by l.ex_key limit 200) x), '[]'::jsonb);
end $$;
revoke all on function public.my_bests() from public, anon;
grant execute on function public.my_bests() to authenticated;

-- My analysis: the weekly volume and training days count logged sets and Train now workouts too.
create or replace function public.workout_analysis(p_member uuid default null, p_weeks int default 8)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_member uuid; v_studio uuid; v_today date; v_from date;
begin
  if p_member is null then
    select m.id, m.studio_id into v_member, v_studio from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1;
  elsif app.is_self(p_member) or app.sees_member(p_member) then
    select m.id, m.studio_id into v_member, v_studio from public.members m where m.id = p_member;
  end if;
  if v_member is null then raise exception 'Client not found'; end if;
  v_today := app.today(v_studio);
  v_from := date_trunc('week', v_today)::date - 7 * (least(greatest(coalesce(p_weeks, 8), 1), 26) - 1);
  return jsonb_build_object(
    'from', v_from, 'to', v_today,
    'weeks', (
      select coalesce(jsonb_agg(jsonb_build_object('week', w.wk, 'days', coalesce(d.days, 0), 'exercises', coalesce(e.n, 0),
                                                   'volume', round(coalesce(v.vol, 0), 1)) order by w.wk), '[]'::jsonb)
      from (select g::date as wk from generate_series(v_from, v_today, interval '7 days') g) w
      left join (
        select date_trunc('week', x.date)::date as wk, count(distinct x.date)::int as days from (
          select date from public.workout_logs where member_id = v_member and date between v_from and v_today
          union select date from public.workout_sessions where member_id = v_member and date between v_from and v_today
          union select date from public.set_logs where member_id = v_member and date between v_from and v_today) x group by 1) d on d.wk = w.wk
      left join (
        select date_trunc('week', x.date)::date as wk, count(*)::int as n from (
          select l.date from public.workout_logs l where l.member_id = v_member and l.date between v_from and v_today
          union all
          select s.date from public.workout_sessions s, jsonb_array_elements(s.items) it where s.member_id = v_member and s.date between v_from and v_today) x
        group by 1) e on e.wk = w.wk
      left join (
        select date_trunc('week', x.date)::date as wk, sum(x.vol) as vol from (
          select l.date, sum(coalesce(l.kg, 0) * coalesce(l.reps, 0)) as vol
          from public.set_logs l where l.member_id = v_member and l.date between v_from and v_today group by l.date
          union all
          select l.date, sum(coalesce(l.sets_done, i.sets, 1) * coalesce(l.reps_done, i.reps, 0) * coalesce(l.weight_kg, i.weight_kg, 0))
          from public.workout_logs l left join public.workout_plan_items i on i.id = l.item_id
          where l.member_id = v_member and l.date between v_from and v_today
            and not exists (select 1 from public.set_logs s where s.member_id = v_member and s.item_id = l.item_id and s.date = l.date)
          group by l.date) x group by 1) v on v.wk = w.wk),
    'parts', (
      select coalesce(jsonb_agg(jsonb_build_object('part', p.part, 'n', p.n) order by p.n desc, p.part), '[]'::jsonb)
      from (
        select part, count(*)::int as n from (
          select coalesce(nullif(trim(i.body_part), ''), nullif(trim(e.body_part), ''), 'Other') as part
          from public.workout_logs l
          left join public.workout_plan_items i on i.id = l.item_id
          left join public.exercises e on e.id = i.exercise_id
          where l.member_id = v_member and l.date between v_from and v_today
          union all
          select coalesce(nullif(trim(it->>'part'), ''), 'Other')
          from public.workout_sessions s, jsonb_array_elements(s.items) it where s.member_id = v_member and s.date between v_from and v_today) y
        group by 1) p));
end $$;
revoke all on function public.workout_analysis(uuid, int) from public, anon;
grant execute on function public.workout_analysis(uuid, int) to authenticated;
