-- Shaan Fitness · database update (up to 20261209000060_social_follows)
-- Paste everything into Supabase → SQL Editor → New query, then click Run.
-- Safe to run more than once: parts the database already has are skipped.
begin;

do $guard$ begin
  if to_regclass('app.schema_migrations') is null then raise exception 'This database is not set up yet. Run setup-all.sql instead.'; end if;
  if not exists (select 1 from app.schema_migrations where version = '20261209000054_justdial') then
    raise exception 'This update needs % first. Ask Claude for the right update file.', '20261209000054_justdial'; end if;
end $guard$;

-- ===== 20261209000055_desk_time_move =====
do $bu20261209000055$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000055_desk_time_move') then raise notice 'already has 20261209000055_desk_time_move'; return; end if;
  execute $u20261209000055$
-- Part 41 (9 Dec 2026): the front desk moves a client to another start time.
--
-- Clients move themselves only between times that cost the same as theirs (part 29). Every other move goes through the
-- desk: Client profile › Start time › Move. The desk sees every start time of the client's program, with the seats left
-- for the rest of their plan, its price for the plan's length and the difference from the client's time. A difference
-- is collected with Quick Billing; nothing is billed by itself. The seat, batch, door window, reminders and the device's
-- time period follow the move. The client gets an app notice and a WhatsApp. Each move is kept in time_changes, with
-- who made it.

alter table public.time_changes add column if not exists changed_by uuid references public.staff(id) on delete set null;
alter table public.time_changes add column if not exists note text;
alter table public.time_changes add column if not exists price_from numeric;
alter table public.time_changes add column if not exists price_to numeric;

-- The length a plan was sold for, as a term of a program's booking settings (as app.time_options_for finds it).
create or replace function app.plan_term(p_studio uuid, p_program text, p_start date, p_end date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb := app.booking_settings(p_studio); prog jsonb; t jsonb; v_days int := p_end - p_start + 1;
begin
  select p into prog from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) p
  where p->>'code' = p_program limit 1;
  if prog is null then return null; end if;
  select x into t from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) x
  where (x->>'days')::int = v_days limit 1;
  return coalesce(app.booking_term(prog, t->>'code'), app.booking_term(prog, 'd' || v_days), app.booking_term(prog, '1m'),
                  (select x from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) x limit 1));
end $$;
revoke all on function app.plan_term(uuid, text, date, date) from public, anon, authenticated;

-- The client's plan whose start time the desk sets: running first, then one starting later; one with a time first.
create or replace function app.desk_timed_plan(p_member uuid)
returns public.subscriptions language sql stable security definer set search_path = '' as $$
  select s.* from public.subscriptions s
  where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind <> 'trial'
    and app.subscription_state(s) in ('active', 'pending', 'frozen')
  order by (app.subscription_state(s) = 'active') desc, (s.batch_id is not null) desc, s.start_date, s.end_date desc limit 1;
$$;
revoke all on function app.desk_timed_plan(uuid) from public, anon, authenticated;

create or replace function public.desk_times(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members; s public.subscriptions; cur public.online_slots; b public.batches; v_today date; v_from date;
        v_end date; t jsonb; v_cur_price numeric;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the owner and the front desk can move start times'; end if;
  s := app.desk_timed_plan(m.id);
  if s.id is null then return jsonb_build_object('plan', null); end if;
  v_today := app.today(m.studio_id);
  v_from := greatest(v_today, s.start_date);
  v_end := coalesce(s.base_end_date, s.end_date);
  if s.batch_id is not null then
    select * into b from public.batches where id = s.batch_id;
    select * into cur from public.online_slots where batch_id = s.batch_id order by active desc, created_at limit 1;
  end if;
  if cur.id is not null then
    t := app.plan_term(m.studio_id, cur.program, s.start_date, v_end);
    v_cur_price := case when t is null then null else app.slot_price(cur.prices, t) end;
  end if;
  return jsonb_build_object(
    'plan', jsonb_build_object('id', s.id, 'name', (select p.name from public.plans p where p.id = s.plan_id), 'starts', s.start_date, 'ends', s.end_date,
                               'term', t->>'label', 'state', app.subscription_state(s)),
    'current', case when b.id is null then null else jsonb_build_object(
      'slot', cur.id, 'name', b.name, 'start', to_char(b.start_time, 'HH24:MI'), 'end', to_char(b.end_time, 'HH24:MI'), 'price', v_cur_price) end,
    'trained_today', exists (select 1 from public.attendance a where a.member_id = m.id and a.date = v_today and a.status = 'present'),
    'options', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', o.id, 'program', o.program, 'program_name', pr.name, 'label', o.label,
          'start', to_char(o.start_time, 'HH24:MI'), 'end', to_char(o.end_time, 'HH24:MI'),
          'current', o.id = cur.id, 'filled', o.restricted,
          'left', case when o.id = cur.id then null else greatest(o.capacity - app.slot_taken(o.id, v_from, s.end_date), 0) end,
          'price', op.price, 'same', o.id = any (coalesce(s.time_options, '{}')) or (v_cur_price is not null and op.price = v_cur_price),
          'diff', case when v_cur_price is null or op.price is null then null else op.price - v_cur_price end)
        order by pr.ord, o.start_time)
      from public.online_slots o
      left join lateral (select p->>'name' as name, ord from jsonb_array_elements(app.booking_settings(m.studio_id)->'programs') with ordinality x(p, ord)
                         where p->>'code' = o.program limit 1) pr on true
      left join lateral (select case when tt is null then null else app.slot_price(o.prices, tt) end as price
                         from (select coalesce(case when o.program = cur.program then t end,
                                               app.plan_term(m.studio_id, o.program, s.start_date, v_end)) as tt) z) op on true
      where o.studio_id = m.studio_id and (o.active or o.id = cur.id) and (cur.id is null or o.program = cur.program)), '[]'::jsonb),
    'history', coalesce((
      select jsonb_agg(jsonb_build_object('at', c.created_at, 'from', c.from_text, 'to', c.to_text, 'by', st.full_name, 'note', c.note,
                                          'price_from', c.price_from, 'price_to', c.price_to) order by c.created_at desc)
      from (select * from public.time_changes where member_id = m.id order by created_at desc limit 5) c
      left join public.staff st on st.id = c.changed_by), '[]'::jsonb));
end $$;
revoke all on function public.desk_times(uuid) from public, anon;
grant execute on function public.desk_times(uuid) to authenticated;

create or replace function public.desk_move_time(p_member uuid, p_slot uuid, p_note text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; s public.subscriptions; sl public.online_slots; cur public.online_slots; v_batch uuid; v_today date;
        v_from date; v_end date; v_from_text text; t jsonb; v_price_from numeric; v_price_to numeric; v_change uuid; v_text text;
        v_when text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the owner and the front desk can move start times'; end if;
  s := app.desk_timed_plan(m.id);
  if s.id is null then raise exception '% has no running plan to give a start time to.', m.first_name; end if;
  v_today := app.today(m.studio_id);
  v_from := greatest(v_today, s.start_date);
  v_end := coalesce(s.base_end_date, s.end_date);
  if s.batch_id is not null then
    select * into cur from public.online_slots where batch_id = s.batch_id order by active desc, created_at limit 1;
  end if;
  if cur.id = p_slot then return public.desk_times(m.id); end if;
  select * into sl from public.online_slots where id = p_slot and studio_id = m.studio_id;
  if sl.id is null then raise exception 'That start time isn''t one of this gym''s.'; end if;
  if not sl.active then raise exception 'That start time is turned off. Turn it on in Online booking first.'; end if;
  if cur.id is not null and sl.program <> cur.program then
    raise exception 'That start time belongs to another program. To change the program, use Upgrade or DownGrade.';
  end if;
  perform 1 from public.online_slots where id = p_slot for update;   -- one move into a time at a time
  if app.slot_taken(p_slot, v_from, s.end_date) >= sl.capacity then
    raise exception 'That start time is full on some days of their plan. Pick another, or add seats to it in Online booking.';
  end if;
  t := app.plan_term(m.studio_id, sl.program, s.start_date, v_end);
  v_price_to := case when t is null then null else app.slot_price(sl.prices, t) end;
  v_price_from := case when t is null or cur.id is null then null else app.slot_price(cur.prices, t) end;
  v_from_text := app.clock_text(coalesce(cur.start_time, (select start_time from public.batches where id = s.batch_id)));
  v_batch := app.slot_batch(p_slot);
  update public.subscriptions
  set batch_id = v_batch,
      -- a same-price move keeps the times bought with the plan; any other move takes the new time's same-price times
      time_options = case when p_slot = any (coalesce(s.time_options, '{}')) then s.time_options else null end
  where id = s.id;
  update public.online_bookings set slot_id = p_slot, batch_id = v_batch where subscription_id = s.id and status = 'paid';
  if s.batch_id is not null and not exists (
      select 1 from public.subscriptions x where x.member_id = m.id and x.batch_id = s.batch_id and x.id <> s.id and x.deleted_at is null
        and x.cancelled_at is null and x.status = 'live' and x.end_date >= v_today) then
    delete from public.batch_members where batch_id = s.batch_id and member_id = m.id;
  end if;
  insert into public.batch_members (batch_id, member_id, studio_id) values (v_batch, m.id, m.studio_id) on conflict do nothing;
  insert into public.time_changes (studio_id, member_id, subscription_id, from_slot, to_slot, from_text, to_text, changed_by, note, price_from, price_to)
  values (m.studio_id, m.id, s.id, cur.id, sl.id, v_from_text, app.clock_text(sl.start_time), app.my_staff_id(m.studio_id),
          nullif(trim(coalesce(p_note, '')), ''), v_price_from, v_price_to)
  returning id into v_change;
  v_when := case when v_from > v_today then ' from ' || to_char(v_from, 'FMDD Mon') else '' end;
  v_text := 'Hi ' || coalesce(nullif(m.first_name, ''), 'there') || ', your start time at '
    || coalesce((select name from public.studios where id = m.studio_id), 'the gym') || ' is now ' || app.clock_text(sl.start_time) || v_when
    || coalesce(' (it was ' || v_from_text || ')', '') || '. Your reminders and the door QR follow your new time. See you then!';
  insert into public.notifications (studio_id, member_id, title, body) values (m.studio_id, m.id, 'Your start time changed', v_text);
  perform app.queue_site_message(m, 'whatsapp', 'session', v_text, null, 'time-move:' || v_change);
  return public.desk_times(m.id);
end $$;
revoke all on function public.desk_move_time(uuid, uuid, text) from public, anon;
grant execute on function public.desk_move_time(uuid, uuid, text) to authenticated;
$u20261209000055$;
  insert into app.schema_migrations (version) values ('20261209000055_desk_time_move');
end $bu20261209000055$;

-- ===== 20261209000056_set_logs =====
do $bu20261209000056$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000056_set_logs') then raise notice 'already has 20261209000056_set_logs'; return; end if;
  execute $u20261209000056$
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
$u20261209000056$;
  insert into app.schema_migrations (version) values ('20261209000056_set_logs');
end $bu20261209000056$;

-- ===== 20261209000057_food_checks =====
do $bu20261209000057$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000057_food_checks') then raise notice 'already has 20261209000057_food_checks'; return; end if;
  execute $u20261209000057$
-- Part 43 (9 Dec 2026): the gym checks the packaged foods clients add by barcode. A new client food goes to the desk's
-- notifications ("Food to check"), and Diets › Foods has a "Waiting for a check" tab with the barcode, brand, label
-- values and who added it, to verify, correct or remove.

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time', 'lead', 'food'));

create or replace function app.alert_new_food()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_who text;
begin
  if new.studio_id is null or new.source not in ('member', 'off') or new.is_verified then return null; end if;
  select m.full_name into v_who from public.members m where m.id = new.added_by_member;
  begin
    perform app.add_alert(new.studio_id, 'food', new.added_by_member, 'Food to check: ' || new.name,
      coalesce(v_who || ' added it by barcode', 'Added by barcode') || coalesce(' (' || new.barcode || ')', '') || '. Check its label values, then verify it.',
      '/diets/foods?tab=check', new.id);
  exception when check_violation then null;   -- a database without the "food" kind yet: the food is still added
  end;
  return null;
end $$;
drop trigger if exists foods_alert_new on public.foods;
create trigger foods_alert_new after insert on public.foods for each row execute function app.alert_new_food();

-- Verifying or removing a client food closes its notification.
create or replace function app.food_alert_done()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(old.studio_id) where kind = 'food' and ref_id = old.id and done_at is null;
  elsif new.is_verified then
    update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(new.studio_id) where kind = 'food' and ref_id = new.id and done_at is null;
  end if;
  return null;
end $$;
drop trigger if exists foods_alert_done on public.foods;
create trigger foods_alert_done after update of is_verified or delete on public.foods for each row execute function app.food_alert_done();
$u20261209000057$;
  insert into app.schema_migrations (version) values ('20261209000057_food_checks');
end $bu20261209000057$;

-- ===== 20261209000058_training_days =====
do $bu20261209000058$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000058_training_days') then raise notice 'already has 20261209000058_training_days'; return; end if;
  execute $u20261209000058$
-- Part 44 (9 Dec 2026): the days a client trained, for streaks and the daily, weekly and monthly views in Plan ›
-- Progress. A day counts when they checked in at the gym (fingerprint, card, door QR or the desk), ticked or logged
-- an exercise in their plan, or saved a Train now workout.

create or replace function public.my_training_days(p_days int default 400)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_today date; v_from date;
begin
  if m.id is null then return jsonb_build_object('today', null, 'days', '[]'::jsonb); end if;
  v_today := app.today(m.studio_id);
  v_from := v_today - least(greatest(coalesce(p_days, 400), 7), 800);
  return jsonb_build_object('today', v_today, 'from', v_from, 'days', coalesce((
    select jsonb_agg(jsonb_build_object('d', x.d, 'gym', x.gym, 'workout', x.wo) order by x.d)
    from (
      select d, bool_or(gym) as gym, bool_or(not gym) as wo from (
        select a.date as d, true as gym from public.attendance a where a.member_id = m.id and a.status = 'present' and a.date between v_from and v_today
        union all select l.date, false from public.workout_logs l where l.member_id = m.id and l.date between v_from and v_today
        union all select s.date, false from public.workout_sessions s where s.member_id = m.id and s.date between v_from and v_today
        union all select s.date, false from public.set_logs s where s.member_id = m.id and s.date between v_from and v_today) y
      group by d) x), '[]'::jsonb));
end $$;
revoke all on function public.my_training_days(int) from public, anon;
grant execute on function public.my_training_days(int) to authenticated;
$u20261209000058$;
  insert into app.schema_migrations (version) values ('20261209000058_training_days');
end $bu20261209000058$;

-- ===== 20261209000059_saved_meals =====
do $bu20261209000059$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000059_saved_meals') then raise notice 'already has 20261209000059_saved_meals'; return; end if;
  execute $u20261209000059$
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
$u20261209000059$;
  insert into app.schema_migrations (version) values ('20261209000059_saved_meals');
end $bu20261209000059$;

-- ===== 20261209000060_social_follows =====
do $bu20261209000060$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000060_social_follows') then raise notice 'already has 20261209000060_social_follows'; return; end if;
  execute $u20261209000060$
-- Part 46 (9 Dec 2026): follow people in the gym's community. Profiles show followers and following and a Follow
-- button; the community has "Everyone" and "Following" (the people you follow, and you). Follows are kept by profile key,
-- so no record ids reach other members.

create table if not exists public.social_follows (
  studio_id uuid not null references public.studios(id) on delete cascade,
  follower text not null,
  followee text not null,
  created_at timestamptz not null default now(),
  primary key (studio_id, follower, followee),
  check (follower <> followee)
);
create index if not exists social_follows_followee_idx on public.social_follows (studio_id, followee);
alter table public.social_follows enable row level security;
revoke all on public.social_follows from anon, authenticated;

create or replace function app.my_person_key(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when me ? 'staff' then app.person_key(null, (me->>'staff')::uuid) when me ? 'member' then app.person_key((me->>'member')::uuid, null) end
  from (select app.me_in(p_studio) as me) x;
$$;
revoke all on function app.my_person_key(uuid) from public, anon, authenticated;

-- A profile key of someone in this gym (a member who hasn't left, or a team member).
create or replace function app.person_exists(p_studio uuid, p_key text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when left(p_key, 1) = 's' then exists (select 1 from public.staff st where st.studio_id = p_studio and app.person_key(null, st.id) = p_key)
              else exists (select 1 from public.members m where m.studio_id = p_studio and m.deleted_at is null and app.person_key(m.id, null) = p_key) end;
$$;
revoke all on function app.person_exists(uuid, text) from public, anon, authenticated;

create or replace function public.social_follow(p_studio uuid, p_person text, p_on boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio);
begin
  if v_me is null then raise exception 'Not a member of this gym'; end if;
  if p_person is null or p_person = v_me then raise exception 'You can''t follow yourself'; end if;
  if not app.person_exists(p_studio, p_person) then raise exception 'Profile not found'; end if;
  if p_on then
    insert into public.social_follows (studio_id, follower, followee) values (p_studio, v_me, p_person) on conflict do nothing;
  else
    delete from public.social_follows where studio_id = p_studio and follower = v_me and followee = p_person;
  end if;
  return jsonb_build_object('followed', p_on, 'followers', (select count(*) from public.social_follows where studio_id = p_studio and followee = p_person));
end $$;
revoke all on function public.social_follow(uuid, text, boolean) from public, anon;
grant execute on function public.social_follow(uuid, text, boolean) to authenticated;

-- The "Following" feed: the posts of the people you follow, and yours (as social_feed shows them).
create or replace function public.social_following_feed(p_studio uuid, p_before timestamptz default null, p_limit int default 20)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio);
begin
  if not app.in_studio(p_studio) then raise exception 'Not a member of this gym'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'at') desc) from (
    select jsonb_build_object('id', p.id, 'author', app.person(p_studio, p.author_member_id, p.author_staff_id), 'body', p.body,
      'media', coalesce(p.media, case when p.media_path is not null and p.media_type = 'image' then jsonb_build_array(jsonb_build_object('path', p.media_path)) else '[]'::jsonb end),
      'likes', (select count(*) from public.post_claps c where c.post_id = p.id),
      'liked', exists (select 1 from public.post_claps c where c.post_id = p.id and c.user_id = (select auth.uid())),
      'comments', (select count(*) from public.post_comments c where c.post_id = p.id and c.deleted_at is null),
      'status', p.status, 'at', p.created_at) x
    from public.community_posts p
    where p.studio_id = p_studio and p.deleted_at is null and p.challenge_id is null
      and (p.status = 'active' or app.is_self(p.author_member_id) or (p.author_staff_id is not null and p.author_staff_id = app.my_staff_id(p_studio)))
      and (p_before is null or p.created_at < p_before)
      and (app.person_key(p.author_member_id, p.author_staff_id) = v_me
           or exists (select 1 from public.social_follows f where f.studio_id = p_studio and f.follower = v_me
                        and f.followee = app.person_key(p.author_member_id, p.author_staff_id)))
    order by p.created_at desc
    limit least(greatest(coalesce(p_limit, 20), 1), 60)) y), '[]'::jsonb);
end $$;
revoke all on function public.social_following_feed(uuid, timestamptz, int) from public, anon;
grant execute on function public.social_following_feed(uuid, timestamptz, int) to authenticated;

-- Profiles: followers, following, and whether you follow them.
create or replace function public.social_follow_counts(p_studio uuid, p_person text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio); v_key text := coalesce(p_person, v_me);
begin
  if v_me is null then raise exception 'Not a member of this gym'; end if;
  return jsonb_build_object(
    'followers', (select count(*) from public.social_follows where studio_id = p_studio and followee = v_key),
    'following', (select count(*) from public.social_follows where studio_id = p_studio and follower = v_key),
    'followed', exists (select 1 from public.social_follows where studio_id = p_studio and follower = v_me and followee = v_key));
end $$;
revoke all on function public.social_follow_counts(uuid, text) from public, anon;
grant execute on function public.social_follow_counts(uuid, text) to authenticated;
$u20261209000060$;
  insert into app.schema_migrations (version) values ('20261209000060_social_follows');
end $bu20261209000060$;

commit;

select (select max(version) from app.schema_migrations) as latest,
       (select count(*) from public.plans where active) as active_plans,
       (select count(*) from public.batches where active) as active_batches,
       'Shaan Fitness database is up to date' as status;
