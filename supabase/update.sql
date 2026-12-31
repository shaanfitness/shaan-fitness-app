-- Shaan Fitness · database update (up to 20261231000113_meta_lead)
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

-- ===== 20261209000061_meta_whatsapp =====
do $bu20261209000061$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000061_meta_whatsapp') then raise notice 'already has 20261209000061_meta_whatsapp'; return; end if;
  execute $u20261209000061$
-- Part 47 (9 Dec 2026): Meta's official WhatsApp (Cloud API) with approved message templates.
--
-- Outside the 24 hours after a client last wrote to the gym, Meta delivers only templates it has approved. Each of the
-- app's automatic WhatsApp messages now goes as its own template, filled in from the message the app wrote:
--   codes (authentication, with a Copy code button), receipts for online payments, the plan the consultation picked,
--   the welcome after a website enquiry, the app link and "your app is ready", the session start and end reminders, a
--   new start time, and "we miss you" (3 and 7 days).
-- Anything else (a message typed by the desk, birthdays and expiry reminders while YDL sends them) goes as plain text,
-- which Meta delivers inside the 24-hour window.
--
-- WhatsApp › QR Manager › Meta: the Phone number ID, the WhatsApp Business Account ID and a permanent access token (in
-- the dashboard, never in chat). "Send the templates to Meta" creates them in the account; Meta reviews them (minutes to
-- a day). Until a template is approved its messages wait in the queue (codes are skipped so nobody is stopped).

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Settings: the WhatsApp Business Account ID
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.default_whatsapp_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "instance_id": null, "number": null, "send_scope": "website", "api_url": null, "waba_id": null,
  "birthday": true, "balance_due": true, "on_expiry": true, "before_expiry": true, "after_expiry": true, "irregular": true,
  "on_enquiry": true, "on_bill": true, "on_paid_balance": false,
  "auto_resend": true, "internationalization": true, "customized_bill": true,
  "salutation": "Dear", "before_expiry_days": 3, "after_expiry_days": 7, "irregular_days": 10,
  "birthday_template": "", "irregular_template": "", "enquiry_template": "", "customized_bill_template": "",
  "suffix_bill": "Feel free to contact us in case of any queries.",
  "suffix_before_expiry": "Renew Immediately to continue using the services.",
  "suffix_after_expiry": "Renew Immediately to continue using the services.",
  "suffix_on_expiry": "Renew Immediately to continue using the services.",
  "suffix_balance_due": "Renew Immediately to continue using the services.",
  "suffix_paid_balance": "Thank you for your payment."
}'::jsonb $$;

-- A template Meta hasn't approved is a fault of the gym's side (codes are then skipped, not refused).
create or replace function app.provider_fault(p_error text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_error, '') = ''
      or p_error ~* '(\m466\M|quota|\m401\M|\m403\M|unauthori|not ?authori|forbidden|timed? ?out|no answer|\m50[0-9]\M|not connected|not set|http extension|not approved|template)';
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. The templates
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists app.wa_templates (
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null,
  status text not null default 'NOT_SENT',     -- NOT_SENT, PENDING, APPROVED, REJECTED, PAUSED, DISABLED, ERROR
  category text,
  meta_id text,
  reason text,
  updated_at timestamptz not null default now(),
  primary key (studio_id, name)
);

-- The app's templates: name, category, body (Meta's {{n}} variables), an example for each variable, and what it's for.
create or replace function app.wa_catalog()
returns jsonb language sql immutable as $$ select '[
  {"name": "sf_code_v1", "category": "AUTHENTICATION", "for": "Codes: booking, sign-in and forgot password", "body": "{{1}} is your verification code.", "example": ["482913"]},
  {"name": "sf_receipt_v1", "category": "UTILITY", "for": "Receipt after paying online",
   "body": "Hi {{1}}, welcome to Shaan Fitness. Payment received: Rs. {{2}} for {{3}}. Your plan starts on {{4}}. Receipt {{5}}: {{6}} We will call you to confirm your first session.",
   "example": ["Ravi", "999", "Day Club (1 month)", "Mon 14 Dec 2026, 11:30 AM", "SFG-R/00045/25-26", "https://www.shaanfitness.com/booking/receipt/abc123"]},
  {"name": "sf_plan_pick_v1", "category": "UTILITY", "for": "The plan the website consultation picked",
   "body": "Hi {{1}}, here is the plan our consultation picked for you at Shaan Fitness: {{2}}. See the live times and prices and book your seat: {{3}} Questions? Reply here and a coach will help.",
   "example": ["Ravi", "Advanced Training: coached group of about 8", "https://www.shaanfitness.com/book?plan=advanced"]},
  {"name": "sf_welcome_v1", "category": "MARKETING", "for": "Welcome after a website enquiry",
   "body": "Hi {{1}}, thank you for your interest in Shaan Fitness. Our team will call you soon. You can also see the plans and start times and book online at https://www.shaanfitness.com/book",
   "example": ["Ravi"]},
  {"name": "sf_app_link_v1", "category": "UTILITY", "for": "App password link from the desk",
   "body": "Hi {{1}}, here is your Shaan Fitness app link. Open it, choose your password, and sign in with your mobile number. It works once, for 3 days: {{2}} See you in the app!",
   "example": ["Ravi", "https://www.shaanfitness.com/set-password/abc123"]},
  {"name": "sf_app_ready_v1", "category": "UTILITY", "for": "App ready (the desk set a password)",
   "body": "Hi {{1}}, your Shaan Fitness app is ready. Sign in at {{2}} with your mobile number and the password the front desk gave you.",
   "example": ["Ravi", "https://www.shaanfitness.com/login"]},
  {"name": "sf_session_start_v1", "category": "UTILITY", "for": "Before the session starts",
   "body": "Hi {{1}}, a reminder from Shaan Fitness: your session today starts at {{2}}. {{3}} See you soon!", "example": ["Ravi", "11:30 AM", "Scan the door QR between 11:15 and 11:45 AM."]},
  {"name": "sf_session_end_v1", "category": "UTILITY", "for": "Session ends soon",
   "body": "Hi {{1}}, your session ends at {{2}}, in about {{3}} minutes. Time to finish your last sets and cool down. See you next time!", "example": ["Ravi", "1:00 PM", "10"]},
  {"name": "sf_time_changed_v1", "category": "UTILITY", "for": "Start time changed by the desk",
   "body": "Hi {{1}}, your start time at Shaan Fitness is now {{2}}. Your reminders and the door QR follow your new time. See you then!", "example": ["Ravi", "10:00 AM (it was 11:30 AM)"]},
  {"name": "sf_miss_you_v1", "category": "MARKETING", "for": "We miss you (3 training days missed)",
   "body": "Hi {{1}}, we have missed you at Shaan Fitness. Your next session is waiting, and every visit counts. If something is holding you back, just reply here. We are with you.", "example": ["Ravi"]},
  {"name": "sf_miss_you_long_v1", "category": "MARKETING", "for": "We miss you (7 training days missed)",
   "body": "Hi {{1}}, it has been a while since we saw you at Shaan Fitness, and we hope you are well. Your coach is ready to help you get back on track, at your pace. If something is holding you back, just reply here. We are with you.",
   "example": ["Ravi"]}
]'::jsonb $$;

-- A template variable as Meta takes it: one line, no tabs, no long runs of spaces, at most 1,000 characters.
create or replace function app.wa_param(p text)
returns text language sql immutable set search_path = '' as $$
  select coalesce(nullif(left(btrim(regexp_replace(regexp_replace(coalesce(p, ''), '[\r\n\t]+', ' ', 'g'), ' {2,}', ' ', 'g')), 1000), ''), '-');
$$;

-- Which template a message goes as, and its variables, read from the message the app wrote: {name, params, code}.
create or replace function app.wa_template_for(x public.messages)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_first text; b text := coalesce(x.body, ''); k text := coalesce(x.dedupe_key, ''); v text[];
begin
  select nullif(trim(m.first_name), '') into v_first from public.members m where m.id = x.member_id;
  v_first := coalesce(v_first, substring(b from '^Hi ([^,\n]{1,40}),'), 'there');
  -- A code (sent at once, never stored).
  if x.member_id is null and b ~ '^[0-9]{4,8} is your ' then
    return jsonb_build_object('name', 'sf_code_v1', 'code', substring(b from '^([0-9]{4,8})'));
  end if;
  if k like 'bill:%' and b ~ 'Payment received: Rs\. ' then
    v := array[substring(b from 'Payment received: Rs\. ([^ \n]+) for '), substring(b from 'Payment received: Rs\. [^ \n]+ for ([^\n]+?)\.\n'),
               substring(b from '\nStarts ([^\n]+?)\.\n'), substring(b from '\nReceipt ([^:\n]*): https?://'), substring(b from '\nReceipt [^:\n]*: (https?://\S+)')];
    if v[1] is null or v[5] is null then return null; end if;
    return jsonb_build_object('name', 'sf_receipt_v1', 'params', jsonb_build_array(v_first, v[1], v[2], v[3], v[4], v[5]));
  end if;
  if k like 'plan:%' and b ~ 'book your seat: https?://' then
    return jsonb_build_object('name', 'sf_plan_pick_v1', 'params', jsonb_build_array(v_first,
      substring(b from 'at Shaan Fitness:\s*\n\s*([^\n]+?)\.?\s*\n'), substring(b from 'book your seat: (https?://\S+)')));
  end if;
  if k like 'enquiry:%' then return jsonb_build_object('name', 'sf_welcome_v1', 'params', jsonb_build_array(v_first)); end if;
  if k like 'pwlink:%' and b ~ 'https?://\S+/set-password/\S+' then
    return jsonb_build_object('name', 'sf_app_link_v1', 'params', jsonb_build_array(v_first, substring(b from '(https?://\S+/set-password/\S+)')));
  end if;
  if k like 'account:%' and b ~ 'Sign in at https?://' then
    return jsonb_build_object('name', 'sf_app_ready_v1', 'params', jsonb_build_array(v_first, substring(b from 'Sign in at (https?://\S+)')));
  end if;
  if k like 'start:%' and b ~ 'starts at [0-9]' then
    return jsonb_build_object('name', 'sf_session_start_v1', 'params', jsonb_build_array(v_first, substring(b from 'starts at ([0-9]{1,2}:[0-9]{2} [AP]M)'),
      coalesce(substring(b from '(Scan the door QR between [^.]+\.)'), 'Come a few minutes early to warm up.')));
  end if;
  if k like 'session:%' and b ~ 'ends at [0-9]' then
    return jsonb_build_object('name', 'sf_session_end_v1', 'params', jsonb_build_array(v_first, substring(b from 'ends at ([0-9]{1,2}:[0-9]{2} [AP]M)'),
      coalesce(substring(b from 'in about ([0-9]+) minutes'), '10')));
  end if;
  if k like 'time-move:%' and b ~ ' is now ' then
    return jsonb_build_object('name', 'sf_time_changed_v1', 'params', jsonb_build_array(v_first, substring(b from ' is now (.+?)\. Your reminders')));
  end if;
  if k like 'absent:%' then
    return jsonb_build_object('name', case when k like '%:7' then 'sf_miss_you_long_v1' else 'sf_miss_you_v1' end, 'params', jsonb_build_array(v_first));
  end if;
  return null;
end $$;
revoke all on function app.wa_template_for(public.messages) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Sending
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.deliver_whatsapp(x public.messages)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare w jsonb; v_tok text; v_inst text; v_to text := regexp_replace(coalesce(x.to_address, ''), '\D', '', 'g'); r jsonb; j jsonb; v_ok boolean;
        t jsonb; v_status text; v_payload jsonb;
begin
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = x.studio_id;
  select value into v_tok from public.studio_secrets where studio_id = x.studio_id and key = 'whatsapp_token';
  v_inst := nullif(trim(coalesce(w->>'instance_id', '')), '');
  if v_tok is null or v_inst is null or coalesce(w->>'provider', 'none') = 'none' then return jsonb_build_object('ok', false, 'wait', true); end if;
  if length(v_to) = 10 then v_to := '91' || v_to; end if;
  if length(v_to) not between 11 and 15 then return jsonb_build_object('ok', false, 'error', 'Not a WhatsApp number: ' || x.to_address); end if;
  if w->>'provider' = 'ultramsg' then
    r := app.wa_http(x.studio_id, 'POST', 'https://api.ultramsg.com/' || v_inst || '/messages/chat', '{}', 'application/x-www-form-urlencoded',
           'token=' || app.urlencode(v_tok) || '&to=' || app.urlencode('+' || v_to) || '&body=' || app.urlencode(x.body), 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and coalesce(j->>'sent', '') = 'true';
    return jsonb_build_object('ok', v_ok, 'id', j->>'id', 'error', case when not v_ok then coalesce(j->>'error', j->>'message', 'UltraMsg ' || (r->>'status') || ': ' || left(r->>'body', 200)) end);
  elsif w->>'provider' = 'greenapi' then
    r := app.wa_http(x.studio_id, 'POST', app.greenapi_url(x.studio_id) || '/waInstance' || v_inst || '/sendMessage/' || v_tok, '{}', 'application/json',
           jsonb_build_object('chatId', v_to || '@c.us', 'message', x.body)::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j->>'idMessage' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j->>'idMessage', 'error', case when not v_ok then coalesce(j->>'message', 'Green API ' || (r->>'status') || ': ' || left(r->>'body', 200)) end);
  elsif w->>'provider' = 'cloud_api' then
    t := app.wa_template_for(x);
    if t is not null then
      select status into v_status from app.wa_templates where studio_id = x.studio_id and name = t->>'name';
      if coalesce(v_status, '') <> 'APPROVED' then
        -- Waits in the queue until Meta approves it (a code can't wait: it is skipped and the client goes on without one).
        return jsonb_build_object('ok', false, 'wait', t->>'name' <> 'sf_code_v1',
          'error', 'The WhatsApp template ' || (t->>'name') || ' is not approved by Meta yet (' || coalesce(v_status, 'NOT_SENT') || ')');
      end if;
      v_payload := jsonb_build_object('messaging_product', 'whatsapp', 'to', v_to, 'type', 'template', 'template', jsonb_build_object(
        'name', t->>'name', 'language', jsonb_build_object('code', 'en'),
        'components', case when t ? 'code' then jsonb_build_array(
            jsonb_build_object('type', 'body', 'parameters', jsonb_build_array(jsonb_build_object('type', 'text', 'text', t->>'code'))),
            jsonb_build_object('type', 'button', 'sub_type', 'url', 'index', '0', 'parameters', jsonb_build_array(jsonb_build_object('type', 'text', 'text', t->>'code'))))
          else jsonb_build_array(jsonb_build_object('type', 'body', 'parameters',
            (select coalesce(jsonb_agg(jsonb_build_object('type', 'text', 'text', app.wa_param(p)) order by o), '[]'::jsonb)
             from jsonb_array_elements_text(t->'params') with ordinality q(p, o)))) end));
    else
      v_payload := jsonb_build_object('messaging_product', 'whatsapp', 'to', v_to, 'type', 'text', 'text', jsonb_build_object('preview_url', true, 'body', x.body));
    end if;
    r := app.wa_http(x.studio_id, 'POST', 'https://graph.facebook.com/v25.0/' || v_inst || '/messages', jsonb_build_object('Authorization', 'Bearer ' || v_tok),
           'application/json', v_payload::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j#>>'{messages,0,id}' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j#>>'{messages,0,id}', 'error', case when not v_ok then
      coalesce(case when j#>>'{error,code}' in ('131047', '131026') then 'Meta delivers typed messages only within 24 hours of the client''s last message to the gym. ' end, '')
      || coalesce(j#>>'{error,error_data,details}', j#>>'{error,message}', 'Cloud API ' || (r->>'status')) end);
  end if;
  return jsonb_build_object('ok', false, 'wait', true);
end $$;
revoke all on function app.deliver_whatsapp(public.messages) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Creating the templates in Meta, and their approval
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.wa_graph(p_studio uuid, p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_tok text; r jsonb;
begin
  select value into v_tok from public.studio_secrets where studio_id = p_studio and key = 'whatsapp_token';
  if v_tok is null then raise exception 'Save the Meta access token first (WhatsApp › QR Manager › Service token)'; end if;
  r := app.wa_http(p_studio, p_method, 'https://graph.facebook.com/v25.0/' || p_path, jsonb_build_object('Authorization', 'Bearer ' || v_tok),
         case when p_body is null then null else 'application/json' end, case when p_body is null then null else p_body::text end, 15000);
  return jsonb_build_object('status', (r->>'status')::int, 'json', app.try_json(r->>'body'));
end $$;
revoke all on function app.wa_graph(uuid, text, text, jsonb) from public, anon, authenticated;

create or replace function app.wa_waba(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select nullif(trim(s.settings->'whatsapp'->>'waba_id'), '') from public.studios s where s.id = p_studio;
$$;

-- Read the templates' approval from Meta.
create or replace function app.wa_templates_refresh(p_studio uuid)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_waba text := app.wa_waba(p_studio); r jsonb; t jsonb; v_n int := 0;
begin
  if v_waba is null then return 0; end if;
  r := app.wa_graph(p_studio, 'GET', v_waba || '/message_templates?fields=name,status,category,language,rejected_reason&limit=200');
  if (r->>'status')::int <> 200 then
    raise exception 'Meta answered %: %', r->>'status', coalesce(r#>>'{json,error,message}', 'no details');
  end if;
  for t in select * from jsonb_array_elements(coalesce(r#>'{json,data}', '[]'::jsonb)) loop
    continue when not exists (select 1 from jsonb_array_elements(app.wa_catalog()) c where c->>'name' = t->>'name');
    continue when coalesce(t->>'language', 'en') <> 'en';
    insert into app.wa_templates (studio_id, name, status, category, meta_id, reason, updated_at)
    values (p_studio, t->>'name', upper(t->>'status'), t->>'category', t->>'id', nullif(t->>'rejected_reason', 'NONE'), now())
    on conflict (studio_id, name) do update set status = excluded.status, category = excluded.category, meta_id = excluded.meta_id,
      reason = excluded.reason, updated_at = now();
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function app.wa_templates_refresh(uuid) from public, anon, authenticated;

-- The owner's list: every template, what it's for, its words and Meta's answer.
create or replace function public.wa_templates(p_studio uuid, p_refresh boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_err text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can manage WhatsApp templates'; end if;
  if p_refresh then
    begin perform app.wa_templates_refresh(p_studio); exception when others then v_err := sqlerrm; end;
  end if;
  return jsonb_build_object('waba', app.wa_waba(p_studio) is not null, 'error', v_err, 'templates', (
    select jsonb_agg(c || jsonb_build_object('status', coalesce(t.status, 'NOT_SENT'), 'reason', t.reason, 'checked', t.updated_at) order by o)
    from jsonb_array_elements(app.wa_catalog()) with ordinality q(c, o)
    left join app.wa_templates t on t.studio_id = p_studio and t.name = c->>'name'));
end $$;
revoke all on function public.wa_templates(uuid, boolean) from public, anon;
grant execute on function public.wa_templates(uuid, boolean) to authenticated;

-- Send the templates Meta doesn't have yet (or rejected ones again, once fixed) for review.
create or replace function public.wa_templates_create(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_waba text := app.wa_waba(p_studio); c jsonb; v_status text; v_body jsonb; r jsonb; v_n int := 0;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can manage WhatsApp templates'; end if;
  if v_waba is null then raise exception 'Save the WhatsApp Business Account ID first'; end if;
  begin perform app.wa_templates_refresh(p_studio); exception when others then null; end;
  for c in select * from jsonb_array_elements(app.wa_catalog()) loop
    select status into v_status from app.wa_templates where studio_id = p_studio and name = c->>'name';
    continue when v_status in ('APPROVED', 'PENDING', 'PAUSED', 'IN_APPEAL');
    if c->>'category' = 'AUTHENTICATION' then
      v_body := jsonb_build_object('name', c->>'name', 'language', 'en', 'category', 'AUTHENTICATION', 'message_send_ttl_seconds', 600, 'components', jsonb_build_array(
        jsonb_build_object('type', 'BODY', 'add_security_recommendation', true),
        jsonb_build_object('type', 'FOOTER', 'code_expiration_minutes', 10),
        jsonb_build_object('type', 'BUTTONS', 'buttons', jsonb_build_array(jsonb_build_object('type', 'OTP', 'otp_type', 'COPY_CODE', 'text', 'Copy code')))));
    else
      v_body := jsonb_build_object('name', c->>'name', 'language', 'en', 'category', c->>'category', 'components', jsonb_build_array(
        jsonb_build_object('type', 'BODY', 'text', c->>'body', 'example', jsonb_build_object('body_text', jsonb_build_array(c->'example')))));
    end if;
    r := app.wa_graph(p_studio, 'POST', v_waba || '/message_templates', v_body);
    insert into app.wa_templates (studio_id, name, status, category, meta_id, reason, updated_at)
    values (p_studio, c->>'name',
      case when (r->>'status')::int between 200 and 299 then upper(coalesce(r#>>'{json,status}', 'PENDING')) else 'ERROR' end,
      coalesce(r#>>'{json,category}', c->>'category'), r#>>'{json,id}',
      case when (r->>'status')::int not between 200 and 299 then left(coalesce(r#>>'{json,error,error_user_msg}', r#>>'{json,error,message}', 'Meta answered ' || (r->>'status')), 300) end, now())
    on conflict (studio_id, name) do update set status = excluded.status, category = excluded.category, meta_id = coalesce(excluded.meta_id, app.wa_templates.meta_id),
      reason = excluded.reason, updated_at = now();
    v_n := v_n + 1;
  end loop;
  return public.wa_templates(p_studio) || jsonb_build_object('sent', v_n);
end $$;
revoke all on function public.wa_templates_create(uuid) from public, anon;
grant execute on function public.wa_templates_create(uuid) to authenticated;

-- Every hour: the approval of templates waiting for Meta.
create or replace function app.wa_templates_tick()
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s uuid;
begin
  for s in select distinct studio_id from app.wa_templates where status in ('PENDING', 'IN_APPEAL') loop
    begin perform app.wa_templates_refresh(s); exception when others then null; end;
  end loop;
end $$;
revoke all on function app.wa_templates_tick() from public, anon, authenticated;

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-wa-templates';
      perform cron.schedule('shaan-wa-templates', '7 * * * *', 'select app.wa_templates_tick()');
    exception when others then
      raise notice 'Template checks not scheduled (%). Press "Check approval" in WhatsApp › QR Manager instead.', sqlerrm;
    end;
  end if;
end $$;
$u20261209000061$;
  insert into app.schema_migrations (version) values ('20261209000061_meta_whatsapp');
end $bu20261209000061$;

-- ===== 20261210000062_coach_studio =====
do $bu20261210000062$ begin
  if exists (select 1 from app.schema_migrations where version = '20261210000062_coach_studio') then raise notice 'already has 20261210000062_coach_studio'; return; end if;
  execute $u20261210000062$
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
$u20261210000062$;
  insert into app.schema_migrations (version) values ('20261210000062_coach_studio');
end $bu20261210000062$;

-- ===== 20261210000063_device_log =====
do $bu20261210000063$ begin
  if exists (select 1 from app.schema_migrations where version = '20261210000063_device_log') then raise notice 'already has 20261210000063_device_log'; return; end if;
  execute $u20261210000063$
-- Shaan Fitness · part 49: the device's own log.
--
-- * The device already reports what happens on it (ZKTeco/eSSL OPLOG lines): the exit button, the door sensor, alarms,
--   the menu being opened, settings changed, restored or reset, the time set, power on and off, enrolments. The app
--   threw these away; now it keeps them, so Biometric Manager can show whether the device sees the exit button at all
--   and whether anyone changed its settings, and when.
-- * Reset OP Stamp makes the device send its stored log again, so the history before this update comes in too.

create table if not exists public.device_events (
  id bigserial primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  device_id uuid not null references public.biometric_devices(id) on delete cascade,
  code int not null,
  admin text not null default '',              -- the device admin's code when an admin did it, else empty
  at timestamptz not null,
  objs text[] not null default '{}',
  created_at timestamptz not null default now(),
  unique (device_id, code, at, admin)
);
create index if not exists device_events_device_at on public.device_events (device_id, at desc);
alter table public.device_events enable row level security;
drop policy if exists device_events_read on public.device_events;
create policy device_events_read on public.device_events for select to authenticated using (app.is_desk(studio_id));
revoke all on public.device_events from anon, authenticated;
grant select on public.device_events to authenticated;

create or replace function public.device_upload(p_serial text, p_table text, p_body text, p_stamp text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare
  d public.biometric_devices := app.device_by_serial(p_serial);
  v_tz text; v_line text; v_f text[]; v_at timestamptz; v_n int := 0; v_kv jsonb; v_pin text;
begin
  if d.id is null then perform public.device_hello(p_serial); return 'OK'; end if;
  if length(coalesce(p_body, '')) > 4000000 then raise exception 'Upload too large'; end if;
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = d.studio_id;
  update public.biometric_devices set last_seen_at = now(), connected_at = coalesce(connected_at, now()) where id = d.id
  returning connected_at into d.connected_at;

  if upper(p_table) = 'ATTLOG' then
    foreach v_line in array string_to_array(replace(coalesce(p_body, ''), E'\r', ''), E'\n') loop
      continue when trim(v_line) = '';
      v_f := string_to_array(v_line, E'\t');
      continue when coalesce(array_length(v_f, 1), 0) < 2 or trim(v_f[1]) = '';
      begin
        v_at := (trim(v_f[2]))::timestamp at time zone v_tz;     -- the device's clock is studio time
      exception when others then continue;
      end;
      continue when v_at > now() + interval '1 day';
      continue when exists (select 1 from public.device_punches p where p.device_id = d.id and p.pin = trim(v_f[1]) and p.punched_at = v_at);
      perform app.device_punch(d, trim(v_f[1]), v_at, nullif(trim(coalesce(v_f[3], '')), '')::int, nullif(trim(coalesce(v_f[4], '')), '')::int);
      v_n := v_n + 1;
    end loop;
    if p_stamp is not null then update public.biometric_devices set att_stamp = left(p_stamp, 40) where id = d.id; end if;

  elsif upper(p_table) = 'OPERLOG' then
    foreach v_line in array string_to_array(replace(coalesce(p_body, ''), E'\r', ''), E'\n') loop
      continue when trim(v_line) = '';
      v_n := v_n + 1;
      if v_line like 'USER %' or (v_line like 'PIN=%' and v_line like '%Name=%') then
        v_kv := app.device_kv(regexp_replace(v_line, '^USER ', ''));
        v_pin := trim(v_kv->>'PIN');
        continue when coalesce(v_pin, '') = '';
        insert into public.device_users (device_id, studio_id, pin, name, card, privilege, grp, tz, tz_device, on_device, updated_at)
        values (d.id, d.studio_id, v_pin, nullif(v_kv->>'Name', ''), nullif(v_kv->>'Card', ''), nullif(v_kv->>'Pri', '')::int,
                case when coalesce(v_kv->>'Grp', '') ~ '^\d{1,3}$' then (v_kv->>'Grp')::int end,
                case when coalesce(v_kv->>'TZ', '') ~ '^[0-9A-Fa-f]{16}$' then upper(v_kv->>'TZ') end,
                case when coalesce(v_kv->>'TZ', '') ~ '^[0-9A-Fa-f]{16}$' then upper(v_kv->>'TZ') end, true, now())
        on conflict (device_id, pin) do update set name = excluded.name, card = excluded.card, privilege = excluded.privilege,
          grp = coalesce(excluded.grp, public.device_users.grp), tz = coalesce(excluded.tz, public.device_users.tz),
          tz_device = coalesce(excluded.tz, public.device_users.tz_device), on_device = true, updated_at = now();
      elsif v_line like 'FP %' then
        v_kv := app.device_kv(regexp_replace(v_line, '^FP ', ''));
        v_pin := trim(v_kv->>'PIN');
        continue when coalesce(v_pin, '') = '' or coalesce(v_kv->>'TMP', '') = '';
        insert into public.device_users (device_id, studio_id, pin, fingers, updated_at)
        values (d.id, d.studio_id, v_pin, jsonb_build_object(coalesce(v_kv->>'FID', '0'),
          jsonb_build_object('size', v_kv->>'Size', 'valid', coalesce(v_kv->>'Valid', '1'), 'tmp', v_kv->>'TMP')), now())
        on conflict (device_id, pin) do update set fingers = public.device_users.fingers || excluded.fingers, updated_at = now();
      elsif v_line like 'OPLOG %' then
        -- OPLOG code \t admin \t time \t obj1..obj4: the exit button, the door, the menu, settings and enrolments.
        v_f := string_to_array(regexp_replace(v_line, '^OPLOG ', ''), E'\t');
        continue when coalesce(array_length(v_f, 1), 0) < 3 or trim(v_f[1]) !~ '^\d{1,4}$';
        begin
          v_at := (trim(v_f[3]))::timestamp at time zone v_tz;
        exception when others then continue;
        end;
        continue when v_at > now() + interval '1 day' or v_at < now() - interval '2 years';
        insert into public.device_events (studio_id, device_id, code, admin, at, objs)
        values (d.studio_id, d.id, trim(v_f[1])::int, case when trim(coalesce(v_f[2], '')) in ('', '0') then '' else left(trim(v_f[2]), 24) end, v_at,
                array_remove(array[nullif(trim(coalesce(v_f[4], '')), ''), nullif(trim(coalesce(v_f[5], '')), ''),
                                   nullif(trim(coalesce(v_f[6], '')), ''), nullif(trim(coalesce(v_f[7], '')), '')], null))
        on conflict do nothing;
      end if;
    end loop;
    if p_stamp is not null then update public.biometric_devices set op_stamp = left(p_stamp, 40) where id = d.id; end if;
  end if;      -- photos and other tables: accepted, not kept
  return 'OK: ' || v_n;
end $$;

-- The log for Biometric Manager, newest first, with the admin's name when the device knows it.
create or replace function public.device_log(p_device uuid, p_limit int default 200)
returns table (id bigint, code int, admin text, admin_name text, at timestamptz, objs text[])
language sql stable security definer set search_path = '' as $$
  select e.id, e.code, nullif(e.admin, ''), u.name, e.at, e.objs
  from public.device_events e
  join public.biometric_devices d on d.id = e.device_id
  left join public.device_users u on u.device_id = e.device_id and e.admin <> '' and u.pin = e.admin
  where e.device_id = p_device and app.is_desk(d.studio_id)
  order by e.at desc, e.id desc
  limit least(greatest(coalesce(p_limit, 200), 1), 1000);
$$;
revoke all on function public.device_log(uuid, int) from public, anon;
grant execute on function public.device_log(uuid, int) to authenticated;

-- When the device last reported the exit button, and the menu or settings being changed.
create or replace function public.device_log_summary(p_device uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'events', count(*),
    'first', min(e.at),
    'exit_last', max(e.at) filter (where e.code = 53),
    'exit_7d', count(*) filter (where e.code = 53 and e.at > now() - interval '7 days'),
    'door_last', max(e.at) filter (where e.code in (54, 29)),
    'settings_last', max(e.at) filter (where e.code in (4, 5, 22, 25, 27, 28, 56, 108, 116)),
    'reset_last', max(e.at) filter (where e.code in (22, 56, 116)))
  from public.device_events e join public.biometric_devices d on d.id = e.device_id
  where e.device_id = p_device and app.is_desk(d.studio_id);
$$;
revoke all on function public.device_log_summary(uuid) from public, anon;
grant execute on function public.device_log_summary(uuid) to authenticated;
$u20261210000063$;
  insert into app.schema_migrations (version) values ('20261210000063_device_log');
end $bu20261210000063$;

-- ===== 20261210000064_training_styles =====
do $bu20261210000064$ begin
  if exists (select 1 from app.schema_migrations where version = '20261210000064_training_styles') then raise notice 'already has 20261210000064_training_styles'; return; end if;
  execute $u20261210000064$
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
$u20261210000064$;
  insert into app.schema_migrations (version) values ('20261210000064_training_styles');
end $bu20261210000064$;

-- ===== 20261210000065_health_check_tiers =====
do $bu20261210000065$ begin
  if exists (select 1 from app.schema_migrations where version = '20261210000065_health_check_tiers') then raise notice 'already has 20261210000065_health_check_tiers'; return; end if;
  execute $u20261210000065$
-- Shaan Fitness · part 51: the health check every client fills, and the app's three levels.
--
-- * Every client answers a full health check in the app (asked at first entry; clients already using the app are asked on
--   their next visit): medical questions (PAR-Q), conditions, spine and joint problems, injuries, medicines, blood report,
--   food (diet, allergies, dislikes, likes, notes) and habits. It is kept with the coach's brief (client_briefs), so the
--   coach studio, the workout and diet makers and the plan check all use it. The answers also fill the old PAR-Q form.
-- * Risk from the answers and BMI: high (needs a doctor's OK; the front desk is told), moderate, low. The app recommends a
--   coaching plan for high risk and Premium or coaching for moderate.
-- * Levels: Basic (free app), Premium (a plan marked "App Premium"), Coaching (a plan with a personal coach, PT, or a plan
--   from a coach that is running).
-- * The coach's answers to the plan check (changed, or kept with a reason) are kept with the plan.

alter table public.client_briefs
  add column if not exists medicines text[] not null default '{}',
  add column if not exists allergies text[] not null default '{}',
  add column if not exists dislikes text[] not null default '{}',
  add column if not exists likes text[] not null default '{}',
  add column if not exists food_notes text,
  add column if not exists answers jsonb not null default '{}'::jsonb,
  add column if not exists risk text,
  add column if not exists checked_at timestamptz;
alter table public.client_briefs drop constraint if exists client_briefs_risk_check;
alter table public.client_briefs add constraint client_briefs_risk_check check (risk is null or risk in ('low', 'moderate', 'high'));

alter table public.plans add column if not exists app_level text;
alter table public.plans drop constraint if exists plans_app_level_check;
alter table public.plans add constraint plans_app_level_check check (app_level is null or app_level in ('premium', 'coaching'));

alter table public.workout_plans add column if not exists review jsonb;
alter table public.diet_plans add column if not exists review jsonb;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time', 'lead', 'food', 'health'));

-- Codes (conditions, medicines): lower-case words with underscores. Words (allergies, dislikes): short plain words.
create or replace function app.clean_codes(p jsonb, p_max int default 40)
returns text[] language sql immutable as $$
  select coalesce(array_agg(distinct x order by x), '{}') from (
    select lower(trim(v)) x from jsonb_array_elements_text(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) v limit 200) s
  where x ~ '^[a-z0-9_]{2,40}$'
$$;
create or replace function app.clean_words(p jsonb)
returns text[] language sql immutable as $$
  select coalesce((array_agg(distinct x order by x))[1:30], '{}') from (
    select lower(regexp_replace(trim(v), '\s+', ' ', 'g')) x from jsonb_array_elements_text(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) v limit 100) s
  where length(x) between 2 and 40 and x !~ '[<>{}]'
$$;

-- The app level: coaching, premium or basic.
create or replace function app.member_tier(p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from public.subscriptions s left join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen')
                   and (s.kind = 'pt' or coalesce(p.includes_personal_coach, false) or p.app_level = 'coaching'))
      or exists (select 1 from public.member_workouts w where w.member_id = p_member and w.active and w.assigned_by is not null and w.expires_on >= current_date)
      or exists (select 1 from public.member_diets d where d.member_id = p_member and d.active and d.assigned_by is not null and d.expires_on >= current_date)
      then 'coaching'
    when exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and p.app_level = 'premium')
      then 'premium'
    else 'basic' end
$$;

-- The member's level and the plans that give more.
create or replace function public.my_app_tier()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then return null; end if;
  return jsonb_build_object(
    'tier', app.member_tier(m.id),
    'premium', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', p.total_price, 'tenure', p.tenure_value, 'unit', p.tenure_unit) order by p.total_price)
                         from public.plans p where p.studio_id = m.studio_id and p.active and p.show_in_app and p.app_level = 'premium'), '[]'::jsonb),
    'coaching', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', p.total_price, 'tenure', p.tenure_value, 'unit', p.tenure_unit) order by p.total_price)
                          from public.plans p where p.studio_id = m.studio_id and p.active and p.show_in_app
                            and (p.includes_personal_coach or p.kind = 'pt' or p.app_level = 'coaching')), '[]'::jsonb));
end $$;
revoke all on function public.my_app_tier() from public, anon;
grant execute on function public.my_app_tier() to authenticated;

-- The member's health check as kept (null: not done yet), with their level.
create or replace function public.my_health_check()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); b public.client_briefs; v_h numeric; v_w numeric;
begin
  if m.id is null then return null; end if;
  select * into b from public.client_briefs where member_id = m.id;
  select x.height_cm into v_h from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc limit 1;
  select x.weight_kg into v_w from public.measurements x where x.member_id = m.id and x.weight_kg is not null order by x.measured_on desc limit 1;
  return jsonb_build_object(
    'checked_at', b.checked_at, 'risk', b.risk, 'tier', app.member_tier(m.id),
    'conditions', coalesce(to_jsonb(b.conditions), '[]'), 'injuries', coalesce(b.injuries, '[]'), 'medicines', coalesce(to_jsonb(b.medicines), '[]'),
    'allergies', coalesce(to_jsonb(b.allergies), '[]'), 'dislikes', coalesce(to_jsonb(b.dislikes), '[]'), 'likes', coalesce(to_jsonb(b.likes), '[]'),
    'food_notes', b.food_notes, 'labs', coalesce(b.labs, '{}'), 'habits', coalesce(b.habits, '{}'), 'answers', coalesce(b.answers, '{}'),
    'assessment', coalesce(b.assessment, '{}'), 'dob', m.date_of_birth, 'gender', m.gender, 'height_cm', v_h, 'weight_kg', v_w);
end $$;
revoke all on function public.my_health_check() from public, anon;
grant execute on function public.my_health_check() to authenticated;

-- The member saves their health check. p: {dob, gender, height_cm, weight_kg, answers: {key: bool}, conditions: [], injuries: [],
-- medicines: [], labs: {}, habits: {}, allergies: [], dislikes: [], likes: [], food_notes, goal}
create or replace function public.my_health_check_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  m public.members := app.my_member_row(); v_answers jsonb := '{}'; k text; v_inj jsonb := '[]'; i jsonb; v_cond text[]; v_meds text[];
  v_h numeric := nullif(p->>'height_cm', '')::numeric; v_w numeric := nullif(p->>'weight_kg', '')::numeric; v_bmi numeric; v_age int; v_risk text := 'low';
  v_red text[] := '{}'; v_labs jsonb := '{}'; v_habits jsonb := '{}';
  v_keys text[] := array['heart', 'chest_pain', 'faint', 'high_bp', 'diabetes', 'asthma', 'surgery', 'pregnant', 'doctor_limit', 'joint_pain', 'medication', 'smoker'];
begin
  if m.id is null then raise exception 'Sign in as a member to fill your health check'; end if;
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'Answer the questions'; end if;
  if v_h is not null and v_h not between 90 and 250 then raise exception 'Height in centimetres, between 90 and 250'; end if;
  if v_w is not null and v_w not between 25 and 300 then raise exception 'Weight in kilograms, between 25 and 300'; end if;
  foreach k in array v_keys loop
    if jsonb_typeof(p->'answers'->k) = 'boolean' then v_answers := v_answers || jsonb_build_object(k, p->'answers'->k); end if;
  end loop;
  if jsonb_typeof(p->'answers'->'diabetes_type') = 'string' and p->'answers'->>'diabetes_type' in ('type1', 'type2', 'unsure') then
    v_answers := v_answers || jsonb_build_object('diabetes_type', p->'answers'->>'diabetes_type');
  end if;
  for i in select * from jsonb_array_elements(case when jsonb_typeof(p->'injuries') = 'array' then p->'injuries' else '[]'::jsonb end) limit 12 loop
    if coalesce(i->>'area', '') ~ '^[a-z_]{2,20}$' then
      v_inj := v_inj || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('area', i->>'area',
        'side', case when i->>'side' in ('left', 'right', 'both') then i->>'side' end,
        'severity', case when i->>'severity' in ('mild', 'moderate', 'severe') then i->>'severity' else 'mild' end,
        'notes', left(nullif(trim(coalesce(i->>'notes', '')), ''), 200))));
    end if;
  end loop;
  v_cond := app.clean_codes(p->'conditions');
  v_meds := app.clean_codes(p->'medicines');
  if jsonb_typeof(p->'labs') = 'object' then
    select coalesce(jsonb_object_agg(key, jsonb_build_object('value', (value->>'value')::numeric, 'on', nullif(value->>'on', ''))), '{}') into v_labs
    from jsonb_each(p->'labs') where key ~ '^[a-z0-9_]{2,20}$' and jsonb_typeof(value) = 'object' and coalesce(value->>'value', '') ~ '^\d{1,5}(\.\d{1,3})?$';
  end if;
  if jsonb_typeof(p->'habits') = 'object' then
    select coalesce(jsonb_object_agg(key, value), '{}') into v_habits from jsonb_each(p->'habits')
    where key in ('sleep', 'water', 'alcohol', 'smoking', 'eating_out', 'eats', 'meals', 'activity', 'tea_coffee', 'stress', 'training_before') and jsonb_typeof(value) in ('string', 'number');
  end if;
  -- Who they are.
  update public.members set date_of_birth = coalesce(nullif(p->>'dob', '')::date, date_of_birth),
    gender = coalesce(case when p->>'gender' in ('male', 'female', 'other') then p->>'gender' end, gender)
  where id = m.id returning * into m;
  if v_h is not null or v_w is not null then
    if exists (select 1 from public.measurements x where x.member_id = m.id and x.measured_on = app.today(m.studio_id)) then
      update public.measurements set height_cm = coalesce(v_h, height_cm), weight_kg = coalesce(v_w, weight_kg) where member_id = m.id and measured_on = app.today(m.studio_id);
    else
      insert into public.measurements (studio_id, member_id, measured_on, height_cm, weight_kg) values (m.studio_id, m.id, app.today(m.studio_id), v_h, v_w);
    end if;
  end if;
  select coalesce(v_h, (select x.height_cm from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc limit 1)),
         coalesce(v_w, (select x.weight_kg from public.measurements x where x.member_id = m.id and x.weight_kg is not null order by x.measured_on desc limit 1)) into v_h, v_w;
  v_bmi := case when v_h > 0 and v_w > 0 then round(v_w / ((v_h / 100) ^ 2), 1) end;
  v_age := case when m.date_of_birth is not null then extract(year from age(m.date_of_birth))::int end;
  -- Red flags: a doctor's OK first.
  if coalesce((v_answers->>'heart')::boolean, false) or 'heart' = any(v_cond) then v_red := array_append(v_red, 'heart'); end if;
  if coalesce((v_answers->>'chest_pain')::boolean, false) then v_red := array_append(v_red, 'chest_pain'); end if;
  if coalesce((v_answers->>'faint')::boolean, false) then v_red := array_append(v_red, 'faint'); end if;
  if coalesce((v_answers->>'doctor_limit')::boolean, false) then v_red := array_append(v_red, 'doctor_limit'); end if;
  if coalesce((v_answers->>'surgery')::boolean, false) or 'recent_surgery' = any(v_cond) then v_red := array_append(v_red, 'surgery'); end if;
  if coalesce((v_answers->>'pregnant')::boolean, false) or 'pregnancy' = any(v_cond) then v_red := array_append(v_red, 'pregnant'); end if;
  if cardinality(v_red) > 0 or v_cond && array['disc_herniation', 'osteoporosis', 'kidney', 'ankylosing_spondylitis', 'hernia', 'vertigo']
     or exists (select 1 from jsonb_array_elements(v_inj) x where x->>'severity' = 'severe') or v_bmi >= 35 or v_bmi < 17
     or (v_answers->>'diabetes_type') = 'type1' then
    v_risk := 'high';
  elsif cardinality(v_cond) > 0 or jsonb_array_length(v_inj) > 0 or cardinality(v_meds) > 0 or v_bmi >= 30 or v_bmi < 18.5 or v_age >= 55
     or coalesce((v_answers->>'high_bp')::boolean, false) or coalesce((v_answers->>'diabetes')::boolean, false) or coalesce((v_answers->>'joint_pain')::boolean, false) then
    v_risk := 'moderate';
  end if;
  insert into public.client_briefs (member_id, studio_id, conditions, injuries, medicines, labs, habits, allergies, dislikes, likes, food_notes, answers, risk, checked_at,
                                    assessment, updated_at)
  values (m.id, m.studio_id, v_cond, v_inj, v_meds, v_labs, v_habits, app.clean_words(p->'allergies'), app.clean_words(p->'dislikes'), app.clean_words(p->'likes'),
          left(nullif(trim(coalesce(p->>'food_notes', '')), ''), 1000), v_answers, v_risk, now(),
          case when nullif(p->>'goal', '') is not null then jsonb_build_object('goal', left(p->>'goal', 200)) else '{}'::jsonb end, now())
  on conflict (member_id) do update set conditions = excluded.conditions, injuries = excluded.injuries, medicines = excluded.medicines,
    labs = public.client_briefs.labs || excluded.labs, habits = public.client_briefs.habits || excluded.habits, allergies = excluded.allergies,
    dislikes = excluded.dislikes, likes = excluded.likes, food_notes = excluded.food_notes, answers = excluded.answers, risk = excluded.risk,
    checked_at = now(), assessment = public.client_briefs.assessment || excluded.assessment, updated_at = now();
  -- The old PAR-Q form, for the desk and the doctor.
  insert into public.member_medical (member_id, studio_id, answers, note, updated_at, filled_by_member_at)
  values (m.id, m.studio_id, jsonb_strip_nulls(jsonb_build_object(
      'heart_problem', v_answers->'heart', 'diabetes', v_answers->'diabetes', 'chest_pain_while_exercise', v_answers->'chest_pain', 'feel_faint', v_answers->'faint',
      'back_pain_or_joints_pain', v_answers->'joint_pain', 'asthma', v_answers->'asthma', 'medication', v_answers->'medication', 'any_surgery', v_answers->'surgery',
      'any_reason_to_modify_exercise', v_answers->'doctor_limit', 'pregnant', v_answers->'pregnant', 'allergies', to_jsonb(cardinality(app.clean_words(p->'allergies')) > 0),
      'medical_problem', to_jsonb(cardinality(v_cond) > 0))), 'From the app health check', now(), now())
  on conflict (member_id) do update set answers = excluded.answers, updated_at = now(), filled_by_member_at = now();
  if cardinality(v_red) > 0 then
    perform app.add_alert(m.studio_id, 'health', m.id, m.full_name || ' needs a doctor''s OK before hard training',
      'Health check: ' || array_to_string(v_red, ', ') || '. Their plans keep to light work until the coach clears them.', '/clients/' || m.id, null);
  end if;
  return jsonb_build_object('risk', v_risk, 'red_flags', to_jsonb(v_red), 'bmi', v_bmi, 'tier', app.member_tier(m.id));
end $$;
revoke all on function public.my_health_check_save(jsonb) from public, anon;
grant execute on function public.my_health_check_save(jsonb) to authenticated;

-- The member's food notes from the diet assistant: allergies, dislikes, likes, notes.
create or replace function public.my_food_prefs_save(p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  insert into public.client_briefs (member_id, studio_id, allergies, dislikes, likes, food_notes, updated_at)
  values (m.id, m.studio_id, app.clean_words(p->'allergies'), app.clean_words(p->'dislikes'), app.clean_words(p->'likes'), left(nullif(trim(coalesce(p->>'food_notes', '')), ''), 1000), now())
  on conflict (member_id) do update set
    allergies = case when p ? 'allergies' then excluded.allergies else public.client_briefs.allergies end,
    dislikes = case when p ? 'dislikes' then excluded.dislikes else public.client_briefs.dislikes end,
    likes = case when p ? 'likes' then excluded.likes else public.client_briefs.likes end,
    food_notes = case when p ? 'food_notes' then excluded.food_notes else public.client_briefs.food_notes end, updated_at = now();
end $$;
revoke all on function public.my_food_prefs_save(jsonb) from public, anon;
grant execute on function public.my_food_prefs_save(jsonb) to authenticated;

-- The coach's answers to the plan check, kept with the plan: [{id, level, text, decision: changed|kept, reason}].
create or replace function public.coach_plan_review_save(p_plan uuid, p_kind text, p_review jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_member uuid;
begin
  if p_kind = 'workout' then select for_member_id into v_member from public.workout_plans where id = p_plan;
  elsif p_kind = 'diet' then select for_member_id into v_member from public.diet_plans where id = p_plan;
  else raise exception 'Unknown plan kind'; end if;
  if v_member is null or not app.trains_member(v_member) then raise exception 'You can''t review this plan'; end if;
  if jsonb_typeof(p_review) is distinct from 'array' or jsonb_array_length(p_review) > 80 or length(p_review::text) > 40000 then raise exception 'Review too long'; end if;
  if exists (select 1 from jsonb_array_elements(p_review) x where x->>'level' in ('critical', 'warning') and x->>'decision' = 'kept' and length(trim(coalesce(x->>'reason', ''))) < 3) then
    raise exception 'Give a reason for each point you keep';
  end if;
  if p_kind = 'workout' then update public.workout_plans set review = p_review where id = p_plan;
  else update public.diet_plans set review = p_review where id = p_plan; end if;
end $$;
revoke all on function public.coach_plan_review_save(uuid, text, jsonb) from public, anon;
grant execute on function public.coach_plan_review_save(uuid, text, jsonb) to authenticated;

-- The coach's client list: "No brief yet" now means the coach hasn't written one (the client's health check makes the row),
-- with whether they've done their health check and its risk.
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
      'brief', exists (select 1 from public.client_briefs b where b.member_id = m.id and b.updated_by is not null),
      'checked', exists (select 1 from public.client_briefs b where b.member_id = m.id and b.checked_at is not null),
      'risk', (select b.risk from public.client_briefs b where b.member_id = m.id),
      'flags', (select coalesce(jsonb_array_length(b.injuries), 0) + coalesce(cardinality(b.conditions), 0) from public.client_briefs b where b.member_id = m.id),
      'sort', case when exists (select 1 from public.member_workouts w where w.member_id = m.id and w.active) then '1' else '0' end) as x
    from public.members m
    where m.studio_id = v_studio and m.deleted_at is null and m.kind = 'member' and app.trains_member(m.id)
      and exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and app.subscription_state(s) in ('active', 'pending', 'frozen'))
    limit 400) y), '[]'::jsonb);
end $$;
revoke all on function public.coach_clients() from public, anon;
grant execute on function public.coach_clients() to authenticated;
$u20261210000065$;
  insert into app.schema_migrations (version) values ('20261210000065_health_check_tiers');
end $bu20261210000065$;

-- ===== 20261210000066_premium_and_plans =====
do $bu20261210000066$ begin
  if exists (select 1 from app.schema_migrations where version = '20261210000066_premium_and_plans') then raise notice 'already has 20261210000066_premium_and_plans'; return; end if;
  execute $u20261210000066$
-- Shaan Fitness · part 52: App Premium as its own product, the old YDL plans off sale, and coach plans with more in them.
--
-- * App Premium is not coaching: the app itself plans more precisely around the client's body, health check and goals
--   (every training style and diet style, diets for their blood test and likes, the best recipes). The owner sets its
--   lengths and prices (Online booking › App Premium); clients buy it in the app with Razorpay, or the desk gives it
--   (cash, UPI, card or free). A new Premium starts when the current one ends.
-- * The plans exported from YDL go off sale and out of the app, once. The website's lengths (Advanced, Elite and VIP
--   Coaching for 4 and 12 weeks, Day Club …) become plans the desk can sell. The owner can turn any plan back on.
-- * Coaching in the app = a coaching plan (Advanced Training, Elite or VIP Coaching, personal training) or a plan from a coach.
-- * Coach plans carry more: the workout's weekly progression; the diet's recipes per meal, supplements, training-day and
--   rest-day targets and workout timing (kept as "extras" with the plan, shown to the client).

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. The old plans off sale (once per studio; the owner can turn plans back on and nothing here undoes that)
-- ---------------------------------------------------------------------------------------------------------------------
do $$
declare s record; prog jsonb; term jsonb;
begin
  for s in select id, settings from public.studios loop
    continue when coalesce(s.settings->'done'->>'plans_52', '') = 'yes';
    for prog in select * from jsonb_array_elements(coalesce(app.booking_settings(s.id)->'programs', '[]'::jsonb)) loop
      continue when coalesce(prog->>'active', 'true') = 'false';
      for term in select * from jsonb_array_elements(coalesce(prog->'terms', '[]'::jsonb)) loop
        continue when coalesce(term->>'sale', 'on') <> 'on' or coalesce(term->>'auto', 'false') = 'true' or coalesce(term->>'flexible', 'false') = 'true'
          or coalesce(nullif(term->>'price', ''), nullif(term->>'general_price', '')) is null;
        begin
          perform app.online_plan(s.id, prog, term);
        exception when others then raise notice 'Plan % % not made: %', prog->>'code', term->>'code', sqlerrm;
        end;
      end loop;
    end loop;
    update public.plans set active = false, show_in_app = false
    where studio_id = s.id and coalesce(plan_code, '') not like 'WEB-%' and (active or show_in_app);
    update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{done}', coalesce(settings->'done', '{}'::jsonb) || '{"plans_52": "yes"}') where id = s.id;
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. App Premium
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.app_premium (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  term_code text not null,
  term_label text not null,
  days int not null check (days between 1 and 800),
  amount numeric(10, 2) not null default 0 check (amount >= 0),
  status text not null default 'pending' check (status in ('pending', 'paid', 'cancelled')),
  method text check (method is null or method in ('online', 'cash', 'upi', 'card', 'free')),
  starts_on date,
  ends_on date,
  rzp_order_id text unique,
  rzp_payment_id text,
  rzp_method text,
  captured_at timestamptz,
  note text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  paid_at timestamptz,
  last_checked_at timestamptz,
  last_error text
);
create index if not exists app_premium_member on public.app_premium (member_id, status, ends_on);
create index if not exists app_premium_studio on public.app_premium (studio_id, created_at desc);
alter table public.app_premium enable row level security;
drop policy if exists app_premium_read on public.app_premium;
create policy app_premium_read on public.app_premium for select to authenticated using (app.is_staff(studio_id));
grant select on public.app_premium to authenticated;

-- The lengths and prices (the owner's, else these to start with).
create or replace function app.premium_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'enabled', coalesce((s.settings->'premium'->>'enabled')::boolean, true),
    'terms', coalesce(s.settings->'premium'->'terms', '[
      {"code": "1m", "label": "1 month", "days": 30, "price": 499},
      {"code": "3m", "label": "3 months", "days": 90, "price": 1299},
      {"code": "12m", "label": "12 months", "days": 365, "price": 3999}]'::jsonb),
    'saved', s.settings->'premium' is not null)
  from public.studios s where s.id = p_studio;
$$;

-- Until when the member has App Premium (null: not now).
create or replace function app.premium_until(p_member uuid)
returns date language sql stable security definer set search_path = '' as $$
  select max(x.ends_on) from public.app_premium x join public.members m on m.id = x.member_id
  where x.member_id = p_member and x.status = 'paid' and x.ends_on >= app.today(m.studio_id)
    and x.starts_on <= app.today(m.studio_id) + 400;
$$;

-- A paid Premium: it starts when the current one ends (or today).
create or replace function app.premium_paid(p_id uuid, p_payment text, p_via text, p_method text default null)
returns public.app_premium language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; v_start date; v_name text;
begin
  select * into r from public.app_premium where id = p_id for update;
  if r.id is null or r.status = 'paid' then return r; end if;
  select greatest(app.today(r.studio_id), coalesce(max(x.ends_on) + 1, app.today(r.studio_id))) into v_start
  from public.app_premium x where x.member_id = r.member_id and x.status = 'paid' and x.ends_on >= app.today(r.studio_id);
  update public.app_premium set status = 'paid', paid_at = now(), starts_on = v_start, ends_on = v_start + r.days - 1,
    method = coalesce(method, 'online'), rzp_payment_id = coalesce(p_payment, rzp_payment_id), rzp_method = coalesce(p_method, rzp_method), last_error = null
  where id = r.id returning * into r;
  select full_name into v_name from public.members where id = r.member_id;
  insert into public.notifications (studio_id, member_id, title, body)
  values (r.studio_id, r.member_id, 'App Premium is on', 'Your App Premium runs until ' || to_char(r.ends_on, 'FMDD Mon YYYY')
          || '. Every training style, diets for your health check and the best recipes are open.');
  if r.amount > 0 then
    perform app.add_alert(r.studio_id, 'plan', r.member_id, v_name || ' bought App Premium',
      r.term_label || ', ₹' || to_char(r.amount, 'FM99,99,999') || ' (' || coalesce(r.method, 'online') || ', via ' || p_via || ').', '/premium', r.id);
  end if;
  return r;
end $$;

-- Makes sure an online payment's money is captured (Razorpay refunds payments left authorized).
create or replace function app.premium_capture(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; x jsonb;
begin
  select * into r from public.app_premium where id = p_id;
  if r.id is null or r.status <> 'paid' or r.captured_at is not null or r.rzp_payment_id is null then return; end if;
  update public.app_premium set last_checked_at = now() where id = r.id;
  x := app.razorpay(r.studio_id, 'GET', '/payments/' || r.rzp_payment_id);
  if x->'body'->>'status' = 'authorized' then
    x := app.razorpay(r.studio_id, 'POST', '/payments/' || r.rzp_payment_id || '/capture', jsonb_build_object('amount', round(r.amount * 100)::bigint, 'currency', 'INR'));
  end if;
  if x->'body'->>'status' = 'captured' then
    update public.app_premium set captured_at = now(), rzp_method = coalesce(rzp_method, x->'body'->>'method') where id = r.id;
  else
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->'body'->>'status', x->>'status', 'no answer'), 300) where id = r.id;
  end if;
end $$;

-- Asks Razorpay about an order not yet paid here; a payment that went through makes it paid.
create or replace function app.premium_poll(p_id uuid, p_via text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; x jsonb; it jsonb;
begin
  select * into r from public.app_premium where id = p_id;
  if r.id is null or r.status <> 'pending' or r.rzp_order_id is null then return r.status; end if;
  update public.app_premium set last_checked_at = now() where id = r.id;
  x := app.razorpay(r.studio_id, 'GET', '/orders/' || r.rzp_order_id || '/payments');
  if coalesce((x->>'status')::int, 0) not between 200 and 299 then
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->>'status'), 300) where id = r.id;
    return r.status;
  end if;
  for it in select * from jsonb_array_elements(coalesce(x->'body'->'items', '[]'::jsonb)) loop
    if it->>'status' in ('captured', 'authorized') and (it->>'amount')::bigint = round(r.amount * 100)::bigint then
      perform app.premium_paid(r.id, it->>'id', p_via, it->>'method');
      perform app.premium_capture(r.id);
      return 'paid';
    end if;
  end loop;
  return r.status;
end $$;

-- The member: Premium's lengths and prices, until when they have it, and whether they can pay online.
create or replace function public.my_premium()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.app_premium;
begin
  if m.id is null then return null; end if;
  -- An order paid but not heard of yet (the app closed during payment): ask Razorpay, at most every 20 seconds.
  for r in select * from public.app_premium where member_id = m.id and status = 'pending' and rzp_order_id is not null
             and created_at > now() - interval '2 days' and (last_checked_at is null or last_checked_at < now() - interval '20 seconds') loop
    begin perform app.premium_poll(r.id, 'check');
    exception when others then update public.app_premium set last_error = left(sqlerrm, 300), last_checked_at = now() where id = r.id;
    end;
  end loop;
  return app.premium_settings(m.studio_id) || jsonb_build_object('until', app.premium_until(m.id), 'pay', app.pay_ready(m.studio_id),
    'history', coalesce((select jsonb_agg(jsonb_build_object('label', x.term_label, 'amount', x.amount, 'starts', x.starts_on, 'ends', x.ends_on, 'method', x.method) order by x.starts_on desc)
                         from public.app_premium x where x.member_id = m.id and x.status = 'paid'), '[]'::jsonb));
end $$;
revoke all on function public.my_premium() from public, anon;
grant execute on function public.my_premium() to authenticated;

-- The member pays: an order at Razorpay for the length they chose. Returns what Razorpay's checkout needs.
create or replace function public.premium_start(p_term text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; t jsonb; r public.app_premium; x jsonb; st public.studios;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  cfg := app.premium_settings(m.studio_id);
  if not (cfg->>'enabled')::boolean then raise exception 'App Premium isn''t on sale right now. Ask the front desk.'; end if;
  select e into t from jsonb_array_elements(cfg->'terms') e where e->>'code' = p_term;
  if t is null or coalesce(nullif(t->>'price', '')::numeric, 0) <= 0 then raise exception 'Choose a length of App Premium'; end if;
  if not app.pay_ready(m.studio_id) then raise exception 'Online payment isn''t set up yet. Ask the front desk to give you App Premium.'; end if;
  if (select count(*) from public.app_premium where member_id = m.id and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many tries. Try again in an hour or ask the front desk.';
  end if;
  insert into public.app_premium (studio_id, member_id, term_code, term_label, days, amount)
  values (m.studio_id, m.id, t->>'code', left(t->>'label', 40), (t->>'days')::int, (t->>'price')::numeric) returning * into r;
  x := app.razorpay(m.studio_id, 'POST', '/orders', jsonb_build_object('amount', round(r.amount * 100)::bigint, 'currency', 'INR',
         'receipt', 'PRM-' || left(replace(r.id::text, '-', ''), 12), 'notes', jsonb_build_object('premium', r.id, 'member', m.member_code)));
  if coalesce((x->>'status')::int, 0) not between 200 and 299 or x->'body'->>'id' is null then
    update public.app_premium set status = 'cancelled', last_error = left(coalesce(x->'body'->'error'->>'description', x->>'error', 'Razorpay ' || coalesce(x->>'status', 'no answer')), 300) where id = r.id;
    raise exception 'Payment did not start: %', coalesce(x->'body'->'error'->>'description', 'Razorpay could not be reached. Try again in a minute.');
  end if;
  update public.app_premium set rzp_order_id = x->'body'->>'id' where id = r.id returning * into r;
  select * into st from public.studios where id = m.studio_id;
  return jsonb_build_object('mode', 'pay', 'token', r.id, 'key', app.booking_settings(m.studio_id)->>'key_id', 'order_id', r.rzp_order_id,
    'amount', round(r.amount * 100)::bigint, 'currency', 'INR', 'name', st.name, 'description', 'App Premium · ' || r.term_label,
    'prefill', jsonb_build_object('name', m.full_name, 'email', coalesce(m.email, ''), 'contact', '+91' || coalesce(m.phone, '')));
end $$;
revoke all on function public.premium_start(text) from public, anon;
grant execute on function public.premium_start(text) to authenticated;

-- After Razorpay's checkout: the payment, checked with the studio's key before Premium starts.
create or replace function public.premium_confirm(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.app_premium; v_secret text;
begin
  select * into r from public.app_premium where id = nullif(p->>'token', '')::uuid and member_id = m.id;
  if r.id is null then raise exception 'We could not find that payment.'; end if;
  if r.status = 'paid' then return jsonb_build_object('status', 'paid', 'until', app.premium_until(m.id)); end if;
  if r.rzp_order_id is distinct from p->>'order_id' or nullif(p->>'payment_id', '') is null then
    raise exception 'This payment does not match. If money was taken, show the front desk the payment ID.';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = r.studio_id and key = 'razorpay_key_secret';
  if v_secret is null or app.hmac_hex(r.rzp_order_id || '|' || (p->>'payment_id'), v_secret) <> lower(coalesce(p->>'signature', '')) then
    raise exception 'We could not check this payment yet. If money was taken it is safe: Premium starts within minutes. Payment ID: %', p->>'payment_id';
  end if;
  perform app.premium_paid(r.id, p->>'payment_id', 'checkout');
  begin perform app.premium_capture(r.id); exception when others then null; end;
  return jsonb_build_object('status', 'paid', 'until', app.premium_until(m.id));
end $$;
revoke all on function public.premium_confirm(jsonb) from public, anon;
grant execute on function public.premium_confirm(jsonb) to authenticated;

-- The desk gives Premium (paid at the desk, or free).
create or replace function public.premium_grant(p_member uuid, p_term text, p_method text, p_amount numeric default null, p_note text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; cfg jsonb; t jsonb; r public.app_premium;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'You can''t give App Premium'; end if;
  if p_method not in ('cash', 'upi', 'card', 'free') then raise exception 'Choose how they paid'; end if;
  cfg := app.premium_settings(m.studio_id);
  select e into t from jsonb_array_elements(cfg->'terms') e where e->>'code' = p_term;
  if t is null then raise exception 'Choose a length of App Premium'; end if;
  if p_amount is not null and p_amount not between 0 and 100000 then raise exception 'Amount between 0 and 1,00,000'; end if;
  insert into public.app_premium (studio_id, member_id, term_code, term_label, days, amount, method, note, created_by)
  values (m.studio_id, m.id, t->>'code', left(t->>'label', 40), (t->>'days')::int,
          case when p_method = 'free' then 0 else coalesce(p_amount, nullif(t->>'price', '')::numeric, 0) end, p_method,
          left(nullif(trim(coalesce(p_note, '')), ''), 300), app.my_staff_id(m.studio_id))
  returning * into r;
  r := app.premium_paid(r.id, null, 'desk');
  return jsonb_build_object('starts', r.starts_on, 'ends', r.ends_on);
end $$;
revoke all on function public.premium_grant(uuid, text, text, numeric, text) from public, anon;
grant execute on function public.premium_grant(uuid, text, text, numeric, text) to authenticated;

-- The owner: turn Premium on or off and set its lengths and prices.
create or replace function public.premium_settings_save(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_terms jsonb := '[]'::jsonb; t jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can set App Premium'; end if;
  for t in select * from jsonb_array_elements(case when jsonb_typeof(p->'terms') = 'array' then p->'terms' else '[]'::jsonb end) limit 6 loop
    if coalesce(t->>'code', '') !~ '^[a-z0-9]{1,6}$' or length(trim(coalesce(t->>'label', ''))) not between 1 and 40
       or coalesce(t->>'days', '') !~ '^\d{1,3}$' or (t->>'days')::int not between 1 and 800
       or coalesce(t->>'price', '') !~ '^\d{1,6}(\.\d{1,2})?$' or (t->>'price')::numeric > 100000 then
      raise exception 'Each length needs a short code, a name, 1–800 days and a price';
    end if;
    v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', t->>'code', 'label', trim(t->>'label'), 'days', (t->>'days')::int, 'price', (t->>'price')::numeric));
  end loop;
  if jsonb_array_length(v_terms) = 0 then raise exception 'Add at least one length'; end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{premium}',
    jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, true), 'terms', v_terms)) where id = p_studio;
  return app.premium_settings(p_studio);
end $$;
revoke all on function public.premium_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.premium_settings_save(uuid, jsonb) to authenticated;

-- The dashboard: settings and the last Premiums sold or given.
create or replace function public.premium_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Staff only'; end if;
  return app.premium_settings(p_studio) || jsonb_build_object('pay', app.pay_ready(p_studio),
    'active', (select count(distinct x.member_id) from public.app_premium x where x.studio_id = p_studio and x.status = 'paid' and x.ends_on >= app.today(p_studio) and x.starts_on <= app.today(p_studio)),
    'rows', coalesce((select jsonb_agg(z) from (
      select jsonb_build_object('id', x.id, 'member_id', x.member_id, 'name', m.full_name, 'code', m.member_code, 'label', x.term_label, 'amount', x.amount, 'status', x.status,
        'method', x.method, 'starts', x.starts_on, 'ends', x.ends_on, 'created_at', x.created_at, 'payment', x.rzp_payment_id, 'error', x.last_error,
        'by', (select s.full_name from public.staff s where s.id = x.created_by)) as z
      from public.app_premium x join public.members m on m.id = x.member_id
      where x.studio_id = p_studio and (x.status = 'paid' or x.created_at > now() - interval '7 days') order by x.created_at desc limit 200) q), '[]'::jsonb));
end $$;
revoke all on function public.premium_admin(uuid) from public, anon;
grant execute on function public.premium_admin(uuid) to authenticated;

-- A member's Premium for the desk (client profile).
create or replace function public.member_premium(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or not app.is_staff(m.studio_id) then raise exception 'Staff only'; end if;
  return jsonb_build_object('until', app.premium_until(m.id), 'tier', app.member_tier(m.id), 'terms', app.premium_settings(m.studio_id)->'terms');
end $$;
revoke all on function public.member_premium(uuid) from public, anon;
grant execute on function public.member_premium(uuid) to authenticated;

-- Razorpay's webhook: bookings as before; App Premium orders too.
create or replace function public.razorpay_webhook(p_body text, p_signature text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare j jsonb; v_order text; v_pay jsonb; b public.online_bookings; v_secret text; r public.app_premium;
begin
  begin j := p_body::jsonb; exception when others then return 'ignored'; end;
  v_pay := j#>'{payload,payment,entity}';
  v_order := coalesce(v_pay->>'order_id', j#>>'{payload,order,entity,id}');
  if v_order is null then return 'ignored'; end if;
  select * into b from public.online_bookings where rzp_order_id = v_order;
  if b.id is null then
    select * into r from public.app_premium where rzp_order_id = v_order;
    if r.id is null then return 'ignored'; end if;
    select value into v_secret from public.studio_secrets where studio_id = r.studio_id and key = 'razorpay_webhook_secret';
    if v_secret is null or app.hmac_hex(p_body, v_secret) <> lower(coalesce(p_signature, '')) then return 'bad signature'; end if;
    if j->>'event' in ('payment.captured', 'payment.authorized', 'order.paid') and v_pay->>'id' is not null then
      if (v_pay->>'amount')::bigint <> round(r.amount * 100)::bigint then
        update public.app_premium set last_error = 'Razorpay sent a payment of a different amount: ' || (v_pay->>'id') where id = r.id;
        return 'amount differs';
      end if;
      perform app.premium_paid(r.id, v_pay->>'id', 'webhook', v_pay->>'method');
      if j->>'event' in ('payment.captured', 'order.paid') or v_pay->>'status' = 'captured' then
        update public.app_premium set captured_at = coalesce(captured_at, now()) where id = r.id;
      else
        begin perform app.premium_capture(r.id); exception when others then null; end;
      end if;
    end if;
    return 'ok';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = b.studio_id and key = 'razorpay_webhook_secret';
  if v_secret is null or app.hmac_hex(p_body, v_secret) <> lower(coalesce(p_signature, '')) then return 'bad signature'; end if;
  if j->>'event' in ('payment.captured', 'payment.authorized', 'order.paid') and v_pay->>'id' is not null then
    if (v_pay->>'amount')::bigint <> round(b.amount * 100)::bigint then
      update public.online_bookings set last_error = 'Razorpay sent a payment of a different amount: ' || (v_pay->>'id') where id = b.id;
      return 'amount differs';
    end if;
    b := app.booking_finalize(b.id, v_pay->>'id', null, 'webhook', v_pay->>'method');
    if j->>'event' in ('payment.captured', 'order.paid') or v_pay->>'status' = 'captured' then
      update public.online_bookings set captured_at = coalesce(captured_at, now()), rzp_method = coalesce(rzp_method, v_pay->>'method') where id = b.id;
    end if;
  elsif j->>'event' = 'payment.failed' and b.status = 'held' then
    update public.online_bookings set last_error = left('Payment failed: ' || coalesce(v_pay->>'error_description', 'no reason given'), 300) where id = b.id;
  end if;
  return 'ok';
end $$;

-- Every 10 minutes: online Premium orders not yet heard of are asked about; paid ones are captured.
create or replace function app.run_premium_sweep()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; v_n int := 0;
begin
  for r in select * from public.app_premium where status = 'pending' and rzp_order_id is not null and created_at between now() - interval '2 days' and now() - interval '3 minutes'
             and (last_checked_at is null or last_checked_at < now() - interval '5 minutes') limit 50 loop
    begin if app.premium_poll(r.id, 'sweep') = 'paid' then v_n := v_n + 1; end if;
    exception when others then update public.app_premium set last_error = left(sqlerrm, 300), last_checked_at = now() where id = r.id; end;
  end loop;
  for r in select * from public.app_premium where status = 'paid' and rzp_payment_id is not null and captured_at is null and paid_at > now() - interval '4 days' limit 50 loop
    begin perform app.premium_capture(r.id); exception when others then null; end;
  end loop;
  update public.app_premium set status = 'cancelled' where status = 'pending' and created_at < now() - interval '2 days';
  return v_n;
end $$;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-premium';
      perform cron.schedule('shaan-premium', '*/10 * * * *', 'select app.run_premium_sweep()');
    exception when others then raise notice 'App Premium checks not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. The app levels
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.coaching_plan(p public.plans, s_kind text)
returns boolean language sql immutable as $$
  select coalesce(s_kind = 'pt' or p.kind = 'pt' or p.includes_personal_coach or p.app_level = 'coaching' or p.tier in ('group', 'semi_private', 'elite')
    or p.plan_code ~* '^WEB-(ADVANCED|ELITE|VIP)-'
    or p.name ~* '(advanced training|elite (training|coaching)|vip coaching|group training|personal training|semi.?private|\mp\.?t\M|\ms\.p\M|coaching)', false)
$$;

create or replace function app.member_tier(p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and app.coaching_plan(p, s.kind))
      or exists (select 1 from public.subscriptions s where s.member_id = p_member and s.plan_id is null and s.kind = 'pt' and s.deleted_at is null
                   and s.cancelled_at is null and s.status = 'live' and app.subscription_state(s) in ('active', 'frozen'))
      or exists (select 1 from public.member_workouts w where w.member_id = p_member and w.active and w.assigned_by is not null and w.expires_on >= current_date)
      or exists (select 1 from public.member_diets d where d.member_id = p_member and d.active and d.assigned_by is not null and d.expires_on >= current_date)
      then 'coaching'
    when app.premium_until(p_member) is not null
      or exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and p.app_level = 'premium')
      then 'premium'
    else 'basic' end
$$;

-- The member's level, App Premium's lengths and prices, and the coaching plans on sale (as the website sells them).
create or replace function public.my_app_tier()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; prem jsonb;
begin
  if m.id is null then return null; end if;
  cfg := app.booking_settings(m.studio_id);
  prem := app.premium_settings(m.studio_id);
  return jsonb_build_object(
    'tier', app.member_tier(m.id),
    'premium_until', app.premium_until(m.id),
    'premium', jsonb_build_object('enabled', prem->'enabled', 'pay', app.pay_ready(m.studio_id), 'terms', prem->'terms'),
    'coaching', coalesce((select jsonb_agg(jsonb_build_object('code', pr->>'code', 'name', pr->>'name', 'format', pr->>'format', 'summary', pr->>'summary',
        'terms', (select coalesce(jsonb_agg(jsonb_build_object('code', t->>'code', 'label', t->>'label', 'days', (t->>'days')::int,
                    'price', coalesce(nullif(t->>'price', '')::numeric, nullif(t->>'general_price', '')::numeric))), '[]'::jsonb)
                  from jsonb_array_elements(pr->'terms') t where coalesce(t->>'sale', 'on') = 'on' and coalesce(t->>'auto', 'false') <> 'true'
                    and coalesce(t->>'flexible', 'false') <> 'true' and coalesce(nullif(t->>'price', ''), nullif(t->>'general_price', '')) is not null)))
      from jsonb_array_elements(coalesce(cfg->'programs', '[]'::jsonb)) pr
      where pr->>'family' = 'coaching' and coalesce(pr->>'active', 'true') <> 'false'), '[]'::jsonb));
end $$;
revoke all on function public.my_app_tier() from public, anon;
grant execute on function public.my_app_tier() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Coach plans carry more
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.workout_plans add column if not exists extras jsonb;
alter table public.diet_plans add column if not exists extras jsonb;

-- The coach's extras for a plan they made: workout {progression, goals}; diet {recipes, supplements, cycling, timing, prefs}.
create or replace function public.coach_plan_extras_save(p_plan uuid, p_kind text, p_extras jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_member uuid;
begin
  if p_kind = 'workout' then select for_member_id into v_member from public.workout_plans where id = p_plan;
  elsif p_kind = 'diet' then select for_member_id into v_member from public.diet_plans where id = p_plan;
  else raise exception 'Unknown plan kind'; end if;
  if v_member is null or not app.trains_member(v_member) then raise exception 'You can''t change this plan'; end if;
  if jsonb_typeof(p_extras) is distinct from 'object' or length(p_extras::text) > 80000 then raise exception 'Too much in this plan'; end if;
  if p_kind = 'workout' then update public.workout_plans set extras = p_extras where id = p_plan;
  else update public.diet_plans set extras = p_extras where id = p_plan; end if;
end $$;
revoke all on function public.coach_plan_extras_save(uuid, text, jsonb) from public, anon;
grant execute on function public.coach_plan_extras_save(uuid, text, jsonb) to authenticated;

create or replace function public.my_coach_plans()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_today date;
begin
  if m.id is null then return null; end if;
  v_today := app.today(m.studio_id);
  return jsonb_build_object(
    'workout', (select jsonb_build_object('plan_id', w.plan_id, 'name', p.name, 'start', w.start_date, 'ends', w.expires_on, 'note', w.coach_note, 'instructions', p.instructions,
                  'coach', st.full_name, 'coach_photo', st.photo_url, 'title', coalesce(nullif(st.designation, ''), 'Coach'), 'extras', p.extras)
                from public.member_workouts w join public.workout_plans p on p.id = w.plan_id left join public.staff st on st.id = w.assigned_by
                where w.member_id = m.id and w.active and w.assigned_by is not null limit 1),
    'diet', (select jsonb_build_object('plan_id', d.plan_id, 'name', p.name, 'start', d.start_date, 'ends', d.expires_on, 'note', d.coach_note, 'instructions', p.instructions,
               'macros', p.macros, 'calories', p.calories_target, 'coach', st.full_name, 'coach_photo', st.photo_url, 'title', coalesce(nullif(st.designation, ''), 'Coach'), 'extras', p.extras)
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
$u20261210000066$;
  insert into app.schema_migrations (version) values ('20261210000066_premium_and_plans');
end $bu20261210000066$;

-- ===== 20261210000067_payment_failed_help =====
do $bu20261210000067$ begin
  if exists (select 1 from app.schema_migrations where version = '20261210000067_payment_failed_help') then raise notice 'already has 20261210000067_payment_failed_help'; return; end if;
  execute $u20261210000067$
-- Part 53: when a client's bank stops an online payment.
-- Banks (SBI and others) sometimes stop a payment to a business as a safety check. Nothing reaches the studio, but the
-- client is left unsure. Now:
--   * the website tells the database at once (and Razorpay's webhook does too); the seat stays theirs a little longer
--     so they can pay another way;
--   * the front desk gets an alert and a call task straight away, not when the hold runs out;
--   * the client can choose "Pay at the studio": the seat is kept for 24 hours and the desk calls to confirm;
--   * if they pay after all, the alert and the call task close by themselves.

alter table public.online_bookings add column if not exists failed_at timestamptz;
alter table public.online_bookings add column if not exists fail_count int not null default 0;
alter table public.online_bookings add column if not exists pay_later_at timestamptz;

-- The front desk hears of a booking that needs a call (one alert and one call task per booking).
create or replace function app.booking_lead(p_id uuid, p_why text)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.online_bookings; m public.members; v_first text; v_last text; v_note text; v_reason text;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or b.lead_at is not null then return; end if;
  select x.* into m from public.members x
  where x.studio_id = b.studio_id and x.deleted_at is null and app.same_phone(x.phone, b.phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := left(split_part(b.name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(b.name, length(split_part(b.name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date)
    values (b.studio_id, 'enquiry', v_first, v_last, b.phone, b.email, 'Website', app.today(b.studio_id))
    returning * into m;
  end if;
  v_reason := nullif(trim(regexp_replace(coalesce(b.last_error, ''), '^Payment failed:\s*', '')), '');
  v_note := case p_why when 'request' then 'Asked to book on the website: '
                       when 'restricted' then 'Asked for a by-request time on the website: '
                       when 'presale' then 'Chose a time on the website before booking opened: '
                       when 'failed' then 'Tried to pay on the website, but their bank stopped the payment' || coalesce(' (' || left(v_reason, 160) || ')', '') || ': '
                       when 'paylater' then 'Their bank stopped the online payment, so they chose to pay at the studio: '
                       else 'Started booking on the website but didn''t finish paying: ' end
    || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || ', Rs. ' || app.money_text(b.amount) || '.'
    || coalesce(' ' || nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), ''), '')
    || coalesce(' Came from: ' || app.source_name(b.source) || '.', '')
    || case p_why when 'request' then ' Online payments are not set up yet: call to confirm the seat and take the payment.'
                  when 'restricted' then ' This time is by request: call to approve it (or offer another time) and take the payment.'
                  when 'presale' then ' Call or WhatsApp them when booking opens, or take the payment at the desk.'
                  when 'failed' then ' No money reached the studio; anything taken goes back to them by itself. Call now: reassure them, and help them pay by card, net banking, another UPI app or at the studio.'
                  when 'paylater' then ' Their seat is kept until ' || to_char(b.hold_until at time zone 'Asia/Kolkata', 'FMHH12:MI AM, FMDD Mon') || '. Call to confirm and take the payment at the studio.'
                  else ' Call to help them finish.' end;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, expected_amount, source)
  values (b.studio_id, m.id, 'Ready To Sign Up', now(), 'open', 'Phone', v_note, b.amount, 'system')
  on conflict do nothing;
  perform app.add_alert(b.studio_id, 'booking', m.id,
    case p_why when 'request' then b.name || ' wants to book ' || b.program_name
               when 'restricted' then b.name || ' asked for ' || b.program_name || ' at ' || coalesce(b.plan->>'start', '') || ' (by request)'
               when 'presale' then b.name || ' chose ' || b.program_name || ' before booking opened'
               when 'failed' then b.name || '''s bank stopped the payment for ' || b.program_name
               when 'paylater' then b.name || ' will pay at the studio for ' || b.program_name
               else b.name || ' didn''t finish booking ' || b.program_name end,
    v_note, '/online-bookings', b.id);
  update public.online_bookings set lead_at = now(), member_id = coalesce(member_id, m.id) where id = b.id;
end $$;

-- The website: Razorpay said the payment failed. Keeps the reason, keeps the seat a little longer (up to an hour from the
-- start of the booking) so they can pay another way, and tells the desk.
create or replace function public.booking_failed(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; v_why text;
begin
  select * into b from public.online_bookings where token = p->>'token' and length(coalesce(p->>'token', '')) >= 24;
  if b.id is null or b.status <> 'held' then return jsonb_build_object('ok', false); end if;
  if b.fail_count >= 10 then return jsonb_build_object('ok', true, 'hold_until', b.hold_until); end if;
  v_why := left(regexp_replace(coalesce(nullif(trim(p->>'description'), ''), 'no reason given'), '\s+', ' ', 'g'), 200)
        || coalesce(' [' || nullif(left(regexp_replace(coalesce(p->>'reason', ''), '[^a-z_]', '', 'g'), 60), '') || ']', '');
  update public.online_bookings set fail_count = fail_count + 1, failed_at = now(),
    last_error = left('Payment failed: ' || v_why, 300),
    hold_until = greatest(hold_until, least(now() + interval '15 minutes', created_at + interval '60 minutes'))
  where id = b.id returning * into b;
  return jsonb_build_object('ok', true, 'hold_until', b.hold_until);
end $$;
revoke all on function public.booking_failed(jsonb) from public;
grant execute on function public.booking_failed(jsonb) to anon, authenticated;

-- The website: after a failed payment, "Pay at the studio". The booking stays open for Razorpay (a payment that comes
-- through late still counts), the seat is kept for 24 hours, and the desk is asked to call.
create or replace function public.booking_pay_later(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings;
begin
  select * into b from public.online_bookings where token = p->>'token' and length(coalesce(p->>'token', '')) >= 24;
  if b.id is null then raise exception 'We could not find this booking. Please call or WhatsApp us.'; end if;
  if b.status = 'paid' then return jsonb_build_object('status', 'paid', 'token', b.token); end if;
  if b.status <> 'held' or b.fail_count < 1 then raise exception 'This booking can''t be changed here. Please call or WhatsApp us.'; end if;
  if b.pay_later_at is null then
    update public.online_bookings set pay_later_at = now(), hold_until = greatest(hold_until, now() + interval '24 hours') where id = b.id returning * into b;
    if b.lead_at is null then
      perform app.booking_lead(b.id, 'paylater');
    else
      perform app.add_alert(b.studio_id, 'booking', b.member_id, b.name || ' will pay at the studio for ' || b.program_name,
        b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', Rs. ' || app.money_text(b.amount) || '. Their seat is kept until '
        || to_char(b.hold_until at time zone 'Asia/Kolkata', 'FMHH12:MI AM, FMDD Mon') || '. Call to confirm and take the payment at the studio.',
        '/online-bookings', b.id);
    end if;
  end if;
  return jsonb_build_object('status', 'pay_later', 'token', b.token, 'hold_until', b.hold_until);
end $$;
revoke all on function public.booking_pay_later(jsonb) from public;
grant execute on function public.booking_pay_later(jsonb) to anon, authenticated;

-- A failure Razorpay reports by webhook (the client may have closed the page) reaches the desk the same way.
create or replace function app.booking_failed_lead()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'held' and new.last_error like 'Payment failed:%' and new.last_error is distinct from old.last_error then
    perform app.booking_lead(new.id, 'failed');
  end if;
  return null;
end $$;
drop trigger if exists online_bookings_failed_lead on public.online_bookings;
create trigger online_bookings_failed_lead after update of last_error on public.online_bookings
  for each row execute function app.booking_failed_lead();

-- Paid after all: the desk's alert and call task for this booking close by themselves.
create or replace function app.booking_paid_close()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.staff_alerts set done_at = now() where ref_id = new.id and kind = 'booking' and done_at is null;
  update public.follow_ups set status = 'successful'
  where studio_id = new.studio_id and member_id = new.member_id and source = 'system' and status = 'open'
    and type = 'Ready To Sign Up' and created_at >= new.lead_at - interval '1 minute' and notes like '%' || new.program_name || ' (' || new.term_label || ')%';
  return null;
end $$;
drop trigger if exists online_bookings_paid_close on public.online_bookings;
create trigger online_bookings_paid_close after update of status on public.online_bookings
  for each row when (new.status = 'paid' and old.status <> 'paid' and new.lead_at is not null) execute function app.booking_paid_close();

-- The dashboard's list shows failed tries and "will pay at the studio".
create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, b.fail_count, b.failed_at, b.pay_later_at, m.member_code, m.enquiry_code, app.source_name(b.source) as source, b.source as source_detail,
      (select s.restricted from public.online_slots s where s.id = b.slot_id) as restricted,
      (select coalesce(jsonb_agg(jsonb_build_object('channel', x.channel, 'status', x.status, 'error', x.error, 'at', coalesce(x.sent_at, x.created_at))
                                 order by x.created_at), '[]'::jsonb)
       from public.messages x where b.member_id is not null and x.member_id = b.member_id and x.source in ('bill', 'enquiry')
         and x.created_at >= b.created_at - interval '1 minute' and x.created_at <= coalesce(b.paid_at, b.lead_at, b.created_at) + interval '1 hour') as messages
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;
$u20261210000067$;
  insert into app.schema_migrations (version) values ('20261210000067_payment_failed_help');
end $bu20261210000067$;

-- ===== 20261211000068_door_check_out =====
do $bu20261211000068$ begin
  if exists (select 1 from app.schema_migrations where version = '20261211000068_door_check_out') then raise notice 'already has 20261211000068_door_check_out'; return; end if;
  execute $u20261211000068$
-- Part 54: the door QR at the exit too. The same QR, scanned on the way out, checks the client out.
-- * Inside today (checked in by the QR, a finger or the desk) and scanning again → checked out, and the door opens
--   (the exit button doesn't have to work). The device's screen says "See you, Ravi! 68 min today."
-- * A second scan within 10 minutes of coming in is the same entry; within 90 seconds of leaving, the same exit.
-- * When it can't be sure (inside longer than the auto check-out time, or already closed by it), the phone asks
--   "Coming in or leaving?".
-- * Back within 15 minutes of leaving (forgot something): the door opens and the visit carries on.
-- * Staff: the same; their working day ends when they scan out.

alter table public.attendance add column if not exists check_out_source text;   -- 'qr' | 'auto' (null: desk, finger, older)
alter table public.attendance add column if not exists door_in_at timestamptz;   -- back in after leaving (part 54)

-- The hourly auto check-out marks what it closed, so the door QR knows the client may still be inside.
create or replace function app.auto_checkout(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_min int := app.auto_checkout_minutes(p_studio); v_n int;
begin
  if v_min <= 0 then return 0; end if;
  update public.attendance a set check_out = a.check_in + make_interval(mins => v_min), check_out_source = 'auto'
  where a.studio_id = p_studio and a.status = 'present' and a.check_out is null
    and a.check_in < now() - make_interval(mins => v_min);
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function app.auto_checkout(uuid) from public, anon, authenticated;
grant execute on function app.auto_checkout(uuid) to service_role;

-- Opening the door, with the device's message ("Welcome", "See you", "Welcome back"). A new name, so the older
-- app.door_open(studio, name, kind, user) keeps its shape and simply calls it.
create or replace function app.door_open_say(p_studio uuid, p_name text, p_kind text, p_user uuid, p_text text, p_action text)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare cfg jsonb := app.door_settings(p_studio); v_device uuid; v_id uuid; v_secs int;
begin
  -- One opening at a time for each person.
  select o.id into v_id from public.device_operations o
  where o.studio_id = p_studio and o.operation = 'open_door' and o.payload->>'user' = p_user::text and o.created_at > now() - interval '15 seconds'
    and coalesce(o.payload->>'action', 'in') = coalesce(p_action, 'in')
  order by o.created_at desc limit 1;
  if v_id is not null then return v_id; end if;
  select d.id into v_device from public.biometric_devices d
  where d.studio_id = p_studio and d.active and (cfg->>'device_id' is null or d.id::text = cfg->>'device_id')
  order by d.last_seen_at desc nulls last limit 1;
  if v_device is null then return null; end if;
  v_secs := least(greatest(coalesce((cfg->>'open_seconds')::int, 5), 1), 30);
  insert into public.device_operations (studio_id, device_id, operation, status, payload)
  values (p_studio, v_device, 'open_door', 'queued', jsonb_build_object('user', p_user, 'name', p_name, 'kind', p_kind, 'action', coalesce(p_action, 'in'),
    'command', coalesce(nullif(cfg->>'command', ''), 'CONTROL DEVICE 010101' || lpad(v_secs::text, 2, '0'))))
  returning id into v_id;
  perform app.door_screen(p_studio, coalesce(p_text, 'Welcome, ' || split_part(trim(coalesce(p_name, '')), ' ', 1) || '!'), v_device);
  return v_id;
end $$;
revoke all on function app.door_open_say(uuid, text, text, uuid, text, text) from public, anon, authenticated;
create or replace function app.door_open(p_studio uuid, p_name text, p_kind text, p_user uuid)
returns uuid language sql volatile security definer set search_path = '' as $$
  select app.door_open_say(p_studio, p_name, p_kind, p_user, null, 'in');
$$;
revoke all on function app.door_open(uuid, text, text, uuid) from public, anon, authenticated;

-- Scanned at the door, signed in: check in and open, or (part 54) check out and open on the way out.
create or replace function public.door_check_in(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.door_studio(p->>'code'); cfg jsonb; v_staff uuid; st public.staff; m public.members; v_today date;
  v_att uuid; v_at timestamptz; v_op uuid; v_dist numeric; v_missing text[]; v_name text; v_kind text; v_time jsonb; v_req uuid; v_detail text;
  v_dir text := lower(coalesce(p->>'dir', '')); va public.attendance; v_auto int; v_since interval; v_mins int; v_first text;
begin
  if (select auth.uid()) is null then return jsonb_build_object('ok', false, 'reason', 'signin', 'message', 'Sign in to check in.'); end if;
  if v_studio is null then
    return jsonb_build_object('ok', false, 'reason', 'code', 'message', 'This isn''t the gym''s current door QR. Ask the front desk.');
  end if;
  cfg := app.door_settings(v_studio);
  v_today := app.today(v_studio);
  -- Near the gym, when the owner asked for that.
  if (cfg->>'near_meters') is not null then
    if p->>'lat' is null or p->>'lng' is null then
      return jsonb_build_object('ok', false, 'reason', 'location', 'message', 'Allow location so the app can see you are at the gym.');
    end if;
    v_dist := app.metres((cfg->>'lat')::numeric, (cfg->>'lng')::numeric, (p->>'lat')::numeric, (p->>'lng')::numeric);
    if v_dist > (cfg->>'near_meters')::numeric + least(greatest(coalesce((p->>'accuracy')::numeric, 0), 0), 150) then
      return jsonb_build_object('ok', false, 'reason', 'far', 'message', 'You need to be at the gym to open the door.');
    end if;
  end if;
  v_staff := app.my_staff_id(v_studio);
  if v_staff is not null then
    select * into st from public.staff where id = v_staff;
    v_name := st.full_name; v_kind := 'staff';
    select x.id, x.check_in into v_att, v_at from public.staff_attendance x
    where x.staff_id = st.id and x.date = v_today and x.check_out is null order by x.check_in desc limit 1;
    -- Leaving (part 54): the same QR at the exit checks them out and opens the door.
    if v_att is not null and v_at < now() - interval '10 minutes' and v_dir <> 'in' then
      update public.staff_attendance set check_out = now() where id = v_att;
      v_mins := greatest(1, round(extract(epoch from now() - v_at) / 60))::int;
      v_op := app.door_open_say(v_studio, st.full_name, 'staff', (select auth.uid()), 'See you, ' || split_part(trim(st.full_name), ' ', 1) || '!', 'out');
      return jsonb_build_object('ok', true, 'action', 'out', 'name', st.full_name, 'kind', 'staff', 'checked_in_at', v_at,
        'checked_out_at', now(), 'minutes', v_mins, 'op', v_op, 'door', v_op is not null);
    end if;
    if v_att is null then
      insert into public.staff_attendance (studio_id, staff_id, date, check_in, source, marked_by)
      values (v_studio, st.id, v_today, now(), 'app', st.id) returning id, check_in into v_att, v_at;
    end if;
  else
    select * into m from public.members where user_id = (select auth.uid()) and studio_id = v_studio and deleted_at is null order by created_at limit 1;
    if m.id is null then
      return jsonb_build_object('ok', false, 'reason', 'unknown', 'message', 'This account isn''t a member here. Ask the front desk.');
    end if;
    v_first := split_part(trim(m.full_name), ' ', 1);
    -- Leaving (part 54): the same QR is at the exit. Inside today (checked in by the QR, a finger or the desk) → check out
    -- and open the door. Leaving is never held up by the plan, the details or the start time: nobody is kept in.
    --   * a scan within 10 minutes of coming in is the same entry (the door was slow): it opens again below;
    --   * inside longer than the auto check-out time, or closed by it while still training: the phone asks
    --     "Coming in or leaving?" (dir = 'in' or 'out' is the answer).
    v_auto := app.auto_checkout_minutes(v_studio);
    select x.* into va from public.attendance x
    where x.member_id = m.id and x.date = v_today and x.status = 'present'
      and (x.check_out is null
           or (x.check_in > now() - interval '4 hours'
               and (x.check_out_source = 'auto'
                    or (x.check_out_source is null and v_auto > 0 and x.check_out = x.check_in + make_interval(mins => v_auto)))))
    order by x.check_in desc limit 1;
    if va.id is not null and v_dir <> 'in' then
      v_since := now() - coalesce(va.door_in_at, va.check_in);
      if v_since >= interval '10 minutes' or v_dir = 'out' then
        if v_dir <> 'out' and (va.check_out is not null or (v_auto > 0 and v_since >= make_interval(mins => v_auto)) or v_since >= interval '4 hours') then
          return jsonb_build_object('ok', false, 'reason', 'which', 'checked_in_at', va.check_in,
            'message', 'Coming in or leaving? You checked in at ' || to_char(va.check_in at time zone 'Asia/Kolkata', 'FMHH12:MI AM') || '.');
        end if;
        update public.attendance set check_out = now(), check_out_source = 'qr' where id = va.id;
        v_mins := greatest(1, round(extract(epoch from now() - va.check_in) / 60))::int;
        v_op := app.door_open_say(v_studio, m.full_name, 'member', (select auth.uid()), 'See you, ' || v_first || '! ' || v_mins || ' min today.', 'out');
        return jsonb_build_object('ok', true, 'action', 'out', 'name', m.full_name, 'kind', 'member', 'checked_in_at', va.check_in,
          'checked_out_at', now(), 'minutes', v_mins, 'op', v_op, 'door', v_op is not null);
      end if;
    end if;
    -- Just checked out by the QR: a second scan within 90 seconds is the same exit (the door was slow); back within
    -- 15 minutes (forgot something) the door opens and the visit carries on, whatever their start time.
    if v_dir <> 'in' then
      select x.* into va from public.attendance x
      where x.member_id = m.id and x.date = v_today and x.status = 'present' and x.check_out_source = 'qr' and x.check_out > now() - interval '15 minutes'
      order by x.check_out desc limit 1;
      if va.id is not null and (va.check_out > now() - interval '90 seconds' or v_dir = 'out') then
        v_op := app.door_open_say(v_studio, m.full_name, 'member', (select auth.uid()), 'See you, ' || v_first || '!', 'out');
        return jsonb_build_object('ok', true, 'action', 'out', 'name', m.full_name, 'kind', 'member', 'checked_in_at', va.check_in,
          'checked_out_at', va.check_out, 'minutes', greatest(1, round(extract(epoch from va.check_out - va.check_in) / 60))::int, 'op', v_op, 'door', v_op is not null);
      end if;
      if va.id is not null and app.member_has_access(m.id) then
        update public.attendance set check_out = null, check_out_source = null, door_in_at = now() where id = va.id;
        v_op := app.door_open_say(v_studio, m.full_name, 'member', (select auth.uid()), 'Welcome back, ' || v_first || '!', 'back');
        return jsonb_build_object('ok', true, 'action', 'back', 'name', m.full_name, 'kind', 'member', 'checked_in_at', va.check_in, 'op', v_op, 'door', v_op is not null);
      end if;
    end if;
    v_missing := app.details_missing(m);
    if coalesce(array_length(v_missing, 1), 0) > 0 then
      return jsonb_build_object('ok', false, 'reason', 'details', 'missing', to_jsonb(v_missing),
                                'message', 'Add your details in the app first: photo, date of birth, address and emergency contact.');
    end if;
    if not app.member_has_access(m.id) then
      perform app.door_screen(v_studio, split_part(trim(m.full_name), ' ', 1) || ': your membership isn''t active. Please see the front desk.');
      return jsonb_build_object('ok', false, 'reason', 'membership', 'message', 'Your membership isn''t active. Renew it to come in.');
    end if;
    -- Their start time.
    v_time := app.door_time(m.id, v_studio);
    if not (v_time->>'ok')::boolean then
      v_detail := case when (v_time->>'today')::boolean
        then 'Their start time is ' || (v_time->>'start') || ' (the door opens for them ' || (v_time->>'from') || ' to ' || (v_time->>'to') || ').'
        else 'They have no session today (their start time is ' || (v_time->>'start') || ').' end;
      select r.id into v_req from public.door_requests r
      where r.member_id = m.id and r.status = 'waiting' and r.created_at > now() - interval '10 minutes' order by r.created_at desc limit 1;
      if v_req is null then
        insert into public.door_requests (studio_id, member_id, detail) values (v_studio, m.id, v_detail) returning id into v_req;
        perform app.add_alert(v_studio, 'door', m.id, m.full_name || ' is at the door, outside their time', v_detail
          || ' Let them in from Biometric Manager › Door QR.', '/centers/biometric', v_req);
      end if;
      -- The device answers too, on its screen.
      perform app.door_screen(v_studio, split_part(trim(m.full_name), ' ', 1) || ': ' || case when (v_time->>'today')::boolean
        then 'not your time. Your start is ' || (v_time->>'start') || ', entry ' || (v_time->>'from') || ' to ' || (v_time->>'to') || '.'
        else 'no session today (your start is ' || (v_time->>'start') || ').' end || ' The front desk has been told.');
      return v_time || jsonb_build_object('reason', 'time', 'request', v_req,
        'message', case when (v_time->>'today')::boolean then 'It''s not your start time yet.' else 'You have no session today.' end,
        'can_change', exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null
                                and s.status = 'live' and app.subscription_state(s) in ('active', 'pending') and cardinality(coalesce(s.time_options, '{}')) > 1));
    end if;
    v_name := m.full_name; v_kind := 'member';
    v_att := app.door_attend(m, v_studio, nullif(v_time->>'sub', '')::uuid, 'qr');
    select a.check_in into v_at from public.attendance a where a.id = v_att;
  end if;
  v_op := app.door_open(v_studio, v_name, v_kind, (select auth.uid()));
  return jsonb_build_object('ok', true, 'action', 'in', 'name', v_name, 'kind', v_kind, 'checked_in_at', v_at, 'op', v_op, 'door', v_op is not null);
end $$;
revoke all on function public.door_check_in(jsonb) from public, anon;
grant execute on function public.door_check_in(jsonb) to authenticated;
$u20261211000068$;
  insert into app.schema_migrations (version) values ('20261211000068_door_check_out');
end $bu20261211000068$;

-- ===== 20261211000069_door_exit_qr =====
do $bu20261211000069$ begin
  if exists (select 1 from app.schema_migrations where version = '20261211000069_door_exit_qr') then raise notice 'already has 20261211000069_door_exit_qr'; return; end if;
  execute $u20261211000069$
-- Part 55: separate QR codes for the entrance and the exit. Nobody is asked "Coming in or leaving?".
-- * The entrance QR only checks people in. Scanned again while inside, the door simply opens again.
-- * The exit QR only checks people out, and always opens the door: whatever their plan, details or start time.
--   Their open visit is closed with the real time (also one the hourly auto check-out closed while they trained on).
-- * Back within 15 minutes of leaving (forgot something), the entrance QR lets them in again, whatever the time.
-- * Staff the same: in at the entrance, out at the exit.
-- The exit code is made here for every studio with the door QR on; "New QRs" makes both again.

update public.studios set settings = jsonb_set(settings, '{door,exit_code}',
  to_jsonb(substr(replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 1, 20)))
where coalesce(settings->'door'->>'code', '') <> '' and coalesce(settings->'door'->>'exit_code', '') = '';

create or replace function app.door_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select '{"code": null, "exit_code": null, "open_seconds": 5, "command": null, "near_meters": null, "lat": null, "lng": null, "device_id": null,
           "session_reminder": true, "reminder_minutes": 10, "session_minutes": 90,
           "window": true, "early_minutes": 15, "late_minutes": 15, "start_reminder": true, "start_minutes": 30,
           "miss_you": true, "miss_you_from": null}'::jsonb
         || coalesce(s.settings->'door', '{}'::jsonb)
  from public.studios s where s.id = p_studio;
$$;

-- The studio for an entrance or exit code, and which one it is.
create or replace function app.door_studio(p_code text)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.studios s
  where s.active and length(coalesce(p_code, '')) >= 12 and (s.settings->'door'->>'code' = p_code or s.settings->'door'->>'exit_code' = p_code) limit 1;
$$;
create or replace function app.door_is_exit(p_code text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.studios s where s.active and length(coalesce(p_code, '')) >= 12 and s.settings->'door'->>'exit_code' = p_code);
$$;
revoke all on function app.door_is_exit(text) from public, anon, authenticated;

create or replace function public.door_info(p_code text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('studio', s.name, 'near', (app.door_settings(s.id)->>'near_meters') is not null, 'exit', app.door_is_exit(p_code))
  from public.studios s where s.id = app.door_studio(p_code);
$$;
revoke all on function public.door_info(text) from public;
grant execute on function public.door_info(text) to anon, authenticated;

create or replace function public.save_door(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb := coalesce((select settings->'door' from public.studios where id = p_studio), '{}'::jsonb); k text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the door QR'; end if;
  for k in select jsonb_object_keys(p) loop
    if k not in ('new_code', 'new_exit_code', 'off', 'open_seconds', 'command', 'near_meters', 'lat', 'lng', 'device_id', 'session_reminder', 'reminder_minutes',
                 'session_minutes', 'window', 'early_minutes', 'late_minutes', 'start_reminder', 'start_minutes', 'miss_you') then
      raise exception 'Unknown setting: %', k;
    end if;
  end loop;
  -- New QRs: the entrance and the exit together (the printed ones stop working); or the exit QR alone.
  if coalesce((p->>'new_code')::boolean, false) then
    v := v || jsonb_build_object('code', substr(replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 1, 20),
                                 'exit_code', substr(replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 1, 20));
  end if;
  if coalesce((p->>'new_exit_code')::boolean, false) then
    if coalesce(v->>'code', '') = '' then raise exception 'Turn the door QR on first'; end if;
    v := v || jsonb_build_object('exit_code', substr(replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 1, 20));
  end if;
  if coalesce((p->>'off')::boolean, false) then v := v || '{"code": null, "exit_code": null}'::jsonb; end if;
  if p ? 'open_seconds' then
    if coalesce((p->>'open_seconds')::int, 0) not between 1 and 30 then raise exception 'The door opens for 1 to 30 seconds'; end if;
    v := v || jsonb_build_object('open_seconds', (p->>'open_seconds')::int);
  end if;
  if p ? 'command' then
    if nullif(trim(coalesce(p->>'command', '')), '') is not null and trim(p->>'command') !~ '^(CONTROL DEVICE [0-9A-Fa-f]{8,20}|AC_UNLOCK|[A-Z_ ]{3,40}[0-9A-Fa-f ]{0,24})$' then
      raise exception 'That doesn''t look like a device command';
    end if;
    v := v || jsonb_build_object('command', nullif(trim(coalesce(p->>'command', '')), ''));
  end if;
  if p ? 'near_meters' then
    if p->>'near_meters' is not null and (p->>'near_meters')::int not between 50 and 2000 then raise exception 'Near the gym: 50 to 2000 metres, or off'; end if;
    v := v || jsonb_build_object('near_meters', (p->>'near_meters')::int, 'lat', (p->>'lat')::numeric, 'lng', (p->>'lng')::numeric);
    if p->>'near_meters' is not null and (p->>'lat' is null or p->>'lng' is null) then raise exception 'Save the gym''s location first (open this page at the gym)'; end if;
  end if;
  if p ? 'device_id' then v := v || jsonb_build_object('device_id', nullif(p->>'device_id', '')); end if;
  if p ? 'session_reminder' then v := v || jsonb_build_object('session_reminder', coalesce((p->>'session_reminder')::boolean, true)); end if;
  if p ? 'reminder_minutes' then
    if coalesce((p->>'reminder_minutes')::int, 0) not between 2 and 30 then raise exception 'Remind 2 to 30 minutes before'; end if;
    v := v || jsonb_build_object('reminder_minutes', (p->>'reminder_minutes')::int);
  end if;
  if p ? 'session_minutes' then
    if coalesce((p->>'session_minutes')::int, 0) not between 30 and 240 then raise exception 'A session is 30 to 240 minutes'; end if;
    v := v || jsonb_build_object('session_minutes', (p->>'session_minutes')::int);
  end if;
  if p ? 'window' then v := v || jsonb_build_object('window', coalesce((p->>'window')::boolean, true)); end if;
  if p ? 'early_minutes' then
    if coalesce((p->>'early_minutes')::int, -1) not between 0 and 60 then raise exception 'The door opens 0 to 60 minutes before the start time'; end if;
    v := v || jsonb_build_object('early_minutes', (p->>'early_minutes')::int);
  end if;
  if p ? 'late_minutes' then
    if coalesce((p->>'late_minutes')::int, 0) not between 5 and 90 then raise exception 'The door stays open 5 to 90 minutes after the start time'; end if;
    v := v || jsonb_build_object('late_minutes', (p->>'late_minutes')::int);
  end if;
  if p ? 'start_reminder' then v := v || jsonb_build_object('start_reminder', coalesce((p->>'start_reminder')::boolean, true)); end if;
  if p ? 'start_minutes' then
    if coalesce((p->>'start_minutes')::int, 0) not between 10 and 180 then raise exception 'Remind 10 to 180 minutes before the start'; end if;
    v := v || jsonb_build_object('start_minutes', (p->>'start_minutes')::int);
  end if;
  if p ? 'miss_you' then
    v := v || jsonb_build_object('miss_you', coalesce((p->>'miss_you')::boolean, true));
    -- Counted from the day it is turned on, so old gaps don't send anything.
    if coalesce((p->>'miss_you')::boolean, true) and not coalesce((app.door_settings(p_studio)->>'miss_you')::boolean, true) then
      v := v || jsonb_build_object('miss_you_from', app.today(p_studio));
    end if;
  end if;
  update public.studios set settings = jsonb_set(settings, '{door}', v) where id = p_studio;
  return app.door_settings(p_studio);
end $$;
revoke all on function public.save_door(uuid, jsonb) from public, anon;
grant execute on function public.save_door(uuid, jsonb) to authenticated;

-- Scanned at the door, signed in: the entrance QR checks in, the exit QR checks out; the door opens either way.
create or replace function public.door_check_in(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.door_studio(p->>'code'); cfg jsonb; v_staff uuid; st public.staff; m public.members; v_today date;
  v_att uuid; v_at timestamptz; v_op uuid; v_dist numeric; v_missing text[]; v_name text; v_kind text; v_time jsonb; v_req uuid; v_detail text;
  v_exit boolean := app.door_is_exit(p->>'code'); va public.attendance; v_auto int; v_mins int; v_first text; v_out boolean;
begin
  if (select auth.uid()) is null then return jsonb_build_object('ok', false, 'reason', 'signin', 'message', 'Sign in to check in.'); end if;
  if v_studio is null then
    return jsonb_build_object('ok', false, 'reason', 'code', 'message', 'This isn''t the gym''s current door QR. Ask the front desk.');
  end if;
  cfg := app.door_settings(v_studio);
  v_today := app.today(v_studio);
  -- Near the gym, when the owner asked for that.
  if (cfg->>'near_meters') is not null then
    if p->>'lat' is null or p->>'lng' is null then
      return jsonb_build_object('ok', false, 'reason', 'location', 'message', 'Allow location so the app can see you are at the gym.');
    end if;
    v_dist := app.metres((cfg->>'lat')::numeric, (cfg->>'lng')::numeric, (p->>'lat')::numeric, (p->>'lng')::numeric);
    if v_dist > (cfg->>'near_meters')::numeric + least(greatest(coalesce((p->>'accuracy')::numeric, 0), 0), 150) then
      return jsonb_build_object('ok', false, 'reason', 'far', 'message', 'You need to be at the gym to open the door.');
    end if;
  end if;
  v_staff := app.my_staff_id(v_studio);
  if v_staff is not null then
    select * into st from public.staff where id = v_staff;
    v_name := st.full_name; v_kind := 'staff';
    select x.id, x.check_in into v_att, v_at from public.staff_attendance x
    where x.staff_id = st.id and x.date = v_today and x.check_out is null order by x.check_in desc limit 1;
    -- The exit QR (part 55): check out (when checked in) and open the door.
    if v_exit then
      if v_att is not null then update public.staff_attendance set check_out = now() where id = v_att; end if;
      v_op := app.door_open_say(v_studio, st.full_name, 'staff', (select auth.uid()), 'See you, ' || split_part(trim(st.full_name), ' ', 1) || '!', 'out');
      return jsonb_build_object('ok', true, 'action', 'out', 'name', st.full_name, 'kind', 'staff', 'checked_in_at', v_at,
        'checked_out_at', case when v_att is not null then now() end,
        'minutes', case when v_att is not null then greatest(1, round(extract(epoch from now() - v_at) / 60))::int end, 'op', v_op, 'door', v_op is not null);
    end if;
    if v_att is null then
      insert into public.staff_attendance (studio_id, staff_id, date, check_in, source, marked_by)
      values (v_studio, st.id, v_today, now(), 'app', st.id) returning id, check_in into v_att, v_at;
    end if;
  else
    select * into m from public.members where user_id = (select auth.uid()) and studio_id = v_studio and deleted_at is null order by created_at limit 1;
    if m.id is null then
      return jsonb_build_object('ok', false, 'reason', 'unknown', 'message', 'This account isn''t a member here. Ask the front desk.');
    end if;
    v_first := split_part(trim(m.full_name), ' ', 1);
    -- The exit QR (part 55): check out and open the door. Never held up by the plan, the details or the start time:
    -- nobody is kept in, and nobody is asked anything. The visit that is open today is closed now; one the hourly auto
    -- check-out closed while they were still training gets the real time instead. A second scan finds them already out.
    if v_exit then
      v_auto := app.auto_checkout_minutes(v_studio);
      select x.* into va from public.attendance x
      where x.member_id = m.id and x.date = v_today and x.status = 'present' order by x.check_in desc limit 1;
      if va.id is not null and (va.check_out is null
          or (va.check_in > now() - interval '8 hours'
              and (va.check_out_source = 'auto'
                   or (va.check_out_source is null and v_auto > 0 and va.check_out = va.check_in + make_interval(mins => v_auto))))) then
        update public.attendance set check_out = now(), check_out_source = 'qr' where id = va.id returning * into va;
      end if;
      v_out := va.id is not null and va.check_out_source = 'qr' and va.check_out > now() - interval '30 minutes';
      v_op := app.door_open_say(v_studio, m.full_name, 'member', (select auth.uid()), 'See you, ' || v_first || '!', 'out');
      return jsonb_build_object('ok', true, 'action', 'out', 'name', m.full_name, 'kind', 'member',
        'checked_in_at', case when v_out then va.check_in end, 'checked_out_at', case when v_out then va.check_out end,
        'minutes', case when v_out then greatest(1, round(extract(epoch from va.check_out - va.check_in) / 60))::int end,
        'op', v_op, 'door', v_op is not null);
    end if;
    -- The entrance QR, back within 15 minutes of leaving by the exit QR (forgot something): the door opens and the visit
    -- carries on, whatever their start time. Otherwise the entrance only ever checks in: scanned again while inside, the
    -- door simply opens again.
    select x.* into va from public.attendance x
    where x.member_id = m.id and x.date = v_today and x.status = 'present' and x.check_out_source = 'qr' and x.check_out > now() - interval '15 minutes'
    order by x.check_out desc limit 1;
    if va.id is not null and app.member_has_access(m.id) then
      update public.attendance set check_out = null, check_out_source = null, door_in_at = now() where id = va.id;
      v_op := app.door_open_say(v_studio, m.full_name, 'member', (select auth.uid()), 'Welcome back, ' || v_first || '!', 'back');
      return jsonb_build_object('ok', true, 'action', 'back', 'name', m.full_name, 'kind', 'member', 'checked_in_at', va.check_in, 'op', v_op, 'door', v_op is not null);
    end if;
    v_missing := app.details_missing(m);
    if coalesce(array_length(v_missing, 1), 0) > 0 then
      return jsonb_build_object('ok', false, 'reason', 'details', 'missing', to_jsonb(v_missing),
                                'message', 'Add your details in the app first: photo, date of birth, address and emergency contact.');
    end if;
    if not app.member_has_access(m.id) then
      perform app.door_screen(v_studio, split_part(trim(m.full_name), ' ', 1) || ': your membership isn''t active. Please see the front desk.');
      return jsonb_build_object('ok', false, 'reason', 'membership', 'message', 'Your membership isn''t active. Renew it to come in.');
    end if;
    -- Their start time.
    v_time := app.door_time(m.id, v_studio);
    if not (v_time->>'ok')::boolean then
      v_detail := case when (v_time->>'today')::boolean
        then 'Their start time is ' || (v_time->>'start') || ' (the door opens for them ' || (v_time->>'from') || ' to ' || (v_time->>'to') || ').'
        else 'They have no session today (their start time is ' || (v_time->>'start') || ').' end;
      select r.id into v_req from public.door_requests r
      where r.member_id = m.id and r.status = 'waiting' and r.created_at > now() - interval '10 minutes' order by r.created_at desc limit 1;
      if v_req is null then
        insert into public.door_requests (studio_id, member_id, detail) values (v_studio, m.id, v_detail) returning id into v_req;
        perform app.add_alert(v_studio, 'door', m.id, m.full_name || ' is at the door, outside their time', v_detail
          || ' Let them in from Biometric Manager › Door QR.', '/centers/biometric', v_req);
      end if;
      -- The device answers too, on its screen.
      perform app.door_screen(v_studio, split_part(trim(m.full_name), ' ', 1) || ': ' || case when (v_time->>'today')::boolean
        then 'not your time. Your start is ' || (v_time->>'start') || ', entry ' || (v_time->>'from') || ' to ' || (v_time->>'to') || '.'
        else 'no session today (your start is ' || (v_time->>'start') || ').' end || ' The front desk has been told.');
      return v_time || jsonb_build_object('reason', 'time', 'request', v_req,
        'message', case when (v_time->>'today')::boolean then 'It''s not your start time yet.' else 'You have no session today.' end,
        'can_change', exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null
                                and s.status = 'live' and app.subscription_state(s) in ('active', 'pending') and cardinality(coalesce(s.time_options, '{}')) > 1));
    end if;
    v_name := m.full_name; v_kind := 'member';
    v_att := app.door_attend(m, v_studio, nullif(v_time->>'sub', '')::uuid, 'qr');
    select a.check_in into v_at from public.attendance a where a.id = v_att;
  end if;
  v_op := app.door_open(v_studio, v_name, v_kind, (select auth.uid()));
  return jsonb_build_object('ok', true, 'action', 'in', 'name', v_name, 'kind', v_kind, 'checked_in_at', v_at, 'op', v_op, 'door', v_op is not null);
end $$;
revoke all on function public.door_check_in(jsonb) from public, anon;
grant execute on function public.door_check_in(jsonb) to authenticated;
$u20261211000069$;
  insert into app.schema_migrations (version) values ('20261211000069_door_exit_qr');
end $bu20261211000069$;

-- ===== 20261212000070_messages =====
do $bu20261212000070$ begin
  if exists (select 1 from app.schema_migrations where version = '20261212000070_messages') then raise notice 'already has 20261212000070_messages'; return; end if;
  execute $u20261212000070$
-- Part 56: direct messages (Chat in the client app, Messages for the team).
-- One-to-one conversations between people in the gym, kept by community profile key (no record ids reach members):
-- * members and the team message each other freely (care chat with coaches, the desk, the doctor);
-- * members message each other too (App Settings › Members can message each other, on unless turned off). A message
--   from a member the other doesn't follow arrives as a request: they accept by replying or tapping Accept, or delete
--   or block it. Until then the sender can send 3 messages;
-- * either side can block; a reported message goes to the front desk's notifications;
-- * members get an app notification for a new message (at most one per conversation every 30 minutes while unread).

create table if not exists public.dm_threads (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  a text not null,                       -- the two people's profile keys, a < b
  b text not null,
  started_by text not null,
  accepted boolean not null default false,
  last_at timestamptz not null default now(),
  last_text text,
  last_by text,
  a_read_at timestamptz,
  b_read_at timestamptz,
  a_hidden_at timestamptz,
  b_hidden_at timestamptz,
  a_blocked boolean not null default false,   -- a blocked b
  b_blocked boolean not null default false,   -- b blocked a
  a_notified_at timestamptz,
  b_notified_at timestamptz,
  created_at timestamptz not null default now(),
  unique (studio_id, a, b),
  check (a < b)
);
create index if not exists dm_threads_a_idx on public.dm_threads (studio_id, a, last_at desc);
create index if not exists dm_threads_b_idx on public.dm_threads (studio_id, b, last_at desc);
alter table public.dm_threads enable row level security;
revoke all on public.dm_threads from anon, authenticated;

create table if not exists public.dm_messages (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.dm_threads(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  sender text not null,
  body text not null check (length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index if not exists dm_messages_thread_idx on public.dm_messages (thread_id, created_at desc);
create index if not exists dm_messages_sender_idx on public.dm_messages (studio_id, sender, created_at desc);
alter table public.dm_messages enable row level security;
revoke all on public.dm_messages from anon, authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time', 'lead', 'food', 'health', 'message'));

-- A person by profile key, as the signed-in person may see them, and whether they can sign in to read messages.
create or replace function app.dm_person(p_studio uuid, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when left(p_key, 1) = 's' then
      (select app.person(p_studio, null, st.id) || jsonb_build_object('role', st.role::text, 'title', coalesce(nullif(st.designation, ''), nullif(st.title, '')),
         'reachable', st.user_id is not null and st.active)
       from public.staff st where st.studio_id = p_studio and app.person_key(null, st.id) = p_key limit 1)
    else
      (select app.person(p_studio, m.id, null) || jsonb_build_object('reachable', m.user_id is not null and m.deleted_at is null)
       from public.members m where m.studio_id = p_studio and m.deleted_at is null and app.person_key(m.id, null) = p_key limit 1) end;
$$;
revoke all on function app.dm_person(uuid, text) from public, anon, authenticated;

create or replace function app.dm_member_id(p_studio uuid, p_key text)
returns uuid language sql stable security definer set search_path = '' as $$
  select m.id from public.members m where left(p_key, 1) = 'm' and m.studio_id = p_studio and m.deleted_at is null and app.person_key(m.id, null) = p_key limit 1;
$$;
revoke all on function app.dm_member_id(uuid, text) from public, anon, authenticated;

-- A team login with more than one record (the owner who is also a coach) reads messages as its first record (owner,
-- then front desk, then coach), as everywhere else in the app; a message to any of its records goes there.
create or replace function app.dm_canon(p_studio uuid, p_key text)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce(case when left(p_key, 1) = 's' then (
    select app.person_key(null, p.id) from public.staff s
    join public.staff p on p.studio_id = s.studio_id and p.user_id = s.user_id and p.active
    where s.studio_id = p_studio and s.user_id is not null and app.person_key(null, s.id) = p_key
    order by case p.role when 'owner' then 0 when 'front_desk' then 1 when 'coach' then 2 else 3 end limit 1) end, p_key);
$$;
revoke all on function app.dm_canon(uuid, text) from public, anon, authenticated;

-- App Settings › Fitness Center Settings › Members can message each other (on unless the gym turns it off). Settings keep
-- only keys that have a default, so the default list gains it (the rest of the list stays as it is).
do $do$
declare v jsonb := app.default_center_settings();
begin
  if not v ? 'member_messages' then
    execute format('create or replace function app.default_center_settings() returns jsonb language sql immutable as %L',
      'select ' || quote_literal((v || '{"member_messages": true}'::jsonb)::text) || '::jsonb');
  end if;
end $do$;

-- Members may message each other unless the gym turned it off.
create or replace function app.dm_members_on(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.center_setting(p_studio, 'member_messages') #>> '{}')::boolean, true);
$$;

-- One conversation as seen by me: who it's with, my read time, request and block states.
create or replace function app.dm_view(t public.dm_threads, p_me text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', t.id, 'with', app.dm_person(t.studio_id, case when t.a = p_me then t.b else t.a end),
    'last_text', t.last_text, 'last_at', t.last_at, 'last_mine', t.last_by = p_me,
    'unread', t.last_by is not null and t.last_by <> p_me and t.last_at > coalesce(case when t.a = p_me then t.a_read_at else t.b_read_at end, '-infinity'),
    'request', not t.accepted and t.started_by <> p_me, 'pending', not t.accepted and t.started_by = p_me,
    'blocked_me', case when t.a = p_me then t.b_blocked else t.a_blocked end,
    'blocked_them', case when t.a = p_me then t.a_blocked else t.b_blocked end);
$$;
revoke all on function app.dm_view(public.dm_threads, text) from public, anon, authenticated;

-- My conversations, newest first (hidden ones come back when a new message arrives).
create or replace function public.dm_inbox(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio);
begin
  if v_me is null then raise exception 'Sign in to see your messages'; end if;
  return coalesce((
    select jsonb_agg(app.dm_view(t, v_me) order by t.last_at desc)
    from (select * from public.dm_threads t
          where t.studio_id = p_studio and (t.a = v_me or t.b = v_me) and t.last_by is not null
            and t.last_at > coalesce(case when t.a = v_me then t.a_hidden_at else t.b_hidden_at end, '-infinity')
          order by t.last_at desc limit 200) t
    where app.dm_person(t.studio_id, case when t.a = v_me then t.b else t.a end) is not null), '[]');
end $$;
revoke all on function public.dm_inbox(uuid) from public, anon;
grant execute on function public.dm_inbox(uuid) to authenticated;

-- How many conversations have something new (requests included), for the badge.
create or replace function public.dm_unread(p_studio uuid)
returns int language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.dm_threads t, (select app.my_person_key(p_studio) as me) x
  where x.me is not null and t.studio_id = p_studio and (t.a = x.me or t.b = x.me) and t.last_by is not null and t.last_by <> x.me
    and t.last_at > coalesce(case when t.a = x.me then t.a_read_at else t.b_read_at end, '-infinity')
    and t.last_at > coalesce(case when t.a = x.me then t.a_hidden_at else t.b_hidden_at end, '-infinity')
    and not (case when t.a = x.me then t.a_blocked else t.b_blocked end);
$$;
revoke all on function public.dm_unread(uuid) from public, anon;
grant execute on function public.dm_unread(uuid) to authenticated;

-- Whether I may send to someone, and why not.
create or replace function app.dm_can_send(p_studio uuid, p_me text, p_to text, t public.dm_threads)
returns text language plpgsql stable security definer set search_path = '' as $$
declare p jsonb := app.dm_person(p_studio, p_to);
begin
  if p is null then return 'This person isn''t at the gym any more.'; end if;
  if not coalesce((p->>'reachable')::boolean, false) then return 'This person hasn''t signed in to the app yet.'; end if;
  if t.id is not null and (t.a_blocked or t.b_blocked) then
    return case when (t.a = p_me and t.a_blocked) or (t.b = p_me and t.b_blocked) then 'You blocked this person. Unblock them to send a message.'
                else 'You can''t message this person.' end;
  end if;
  if left(p_me, 1) = 'm' and left(p_to, 1) = 'm' and not app.dm_members_on(p_studio) then return 'Messages between members are turned off at this gym.'; end if;
  if t.id is not null and not t.accepted and t.started_by = p_me
     and (select count(*) from public.dm_messages x where x.thread_id = t.id and x.sender = p_me) >= 3 then
    return 'Wait for them to accept your message request.';
  end if;
  return null;
end $$;
revoke all on function app.dm_can_send(uuid, text, text, public.dm_threads) from public, anon, authenticated;

-- A conversation: by its id, or with a person (it may not exist yet). The latest 50 messages, or 50 before p_before.
-- Opening it marks it read.
create or replace function public.dm_thread(p_studio uuid, p_thread uuid default null, p_with text default null, p_before timestamptz default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio); t public.dm_threads; v_with text; v_person jsonb;
begin
  if v_me is null then raise exception 'Sign in to see your messages'; end if;
  if p_thread is not null then
    select * into t from public.dm_threads x where x.id = p_thread and x.studio_id = p_studio and (x.a = v_me or x.b = v_me);
    if t.id is null then raise exception 'Conversation not found'; end if;
    v_with := case when t.a = v_me then t.b else t.a end;
  else
    v_with := app.dm_canon(p_studio, p_with);
    if v_with is null or v_with = v_me then raise exception 'Choose someone to message'; end if;
    select * into t from public.dm_threads x where x.studio_id = p_studio and x.a = least(v_me, v_with) and x.b = greatest(v_me, v_with);
  end if;
  v_person := app.dm_person(p_studio, v_with);
  if v_person is null then raise exception 'This person isn''t at the gym any more.'; end if;
  if t.id is not null and p_before is null then
    update public.dm_threads x set a_read_at = case when x.a = v_me then now() else x.a_read_at end,
                                   b_read_at = case when x.b = v_me then now() else x.b_read_at end
    where x.id = t.id returning * into t;
  end if;
  return jsonb_build_object('thread', case when t.id is not null then app.dm_view(t, v_me) end, 'with', v_person,
    'cant_send', app.dm_can_send(p_studio, v_me, v_with, t),
    -- "Seen" only once a request is accepted (someone can read a request without the sender knowing).
    'read_upto', case when t.id is null or not t.accepted then null when t.a = v_me then t.b_read_at else t.a_read_at end,
    'messages', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'mine', x.sender = v_me, 'body', case when x.deleted_at is null then x.body end,
                                                             'deleted', x.deleted_at is not null, 'at', x.created_at) order by x.created_at)
                          from (select * from public.dm_messages m where t.id is not null and m.thread_id = t.id and (p_before is null or m.created_at < p_before)
                                order by m.created_at desc limit 50) x), '[]'),
    'more', t.id is not null and (select count(*) from public.dm_messages m where m.thread_id = t.id and (p_before is null or m.created_at < p_before)) > 50);
end $$;
revoke all on function public.dm_thread(uuid, uuid, text, timestamptz) from public, anon;
grant execute on function public.dm_thread(uuid, uuid, text, timestamptz) to authenticated;

-- Send a message (the conversation starts with the first one).
create or replace function public.dm_send(p_studio uuid, p_with text, p_body text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio); t public.dm_threads; v_body text := trim(coalesce(p_body, '')); v_why text;
  v_follows boolean; v_msg public.dm_messages; v_mid uuid; v_me_name text; v_new boolean := false;
begin
  if v_me is null then raise exception 'Sign in to send messages'; end if;
  p_with := app.dm_canon(p_studio, p_with);
  if p_with is null or p_with = v_me then raise exception 'Choose someone to message'; end if;
  if v_body = '' then raise exception 'Write a message first'; end if;
  if length(v_body) > 2000 then raise exception 'Keep a message under 2,000 characters'; end if;
  if (select count(*) from public.dm_messages m where m.studio_id = p_studio and m.sender = v_me and m.created_at > now() - interval '10 minutes') >= 40 then
    raise exception 'You''re sending a lot of messages. Wait a few minutes and try again.';
  end if;
  select * into t from public.dm_threads x where x.studio_id = p_studio and x.a = least(v_me, p_with) and x.b = greatest(v_me, p_with) for update;
  v_why := app.dm_can_send(p_studio, v_me, p_with, t);
  if v_why is not null then raise exception '%', v_why; end if;
  if t.id is null then
    if left(v_me, 1) = 'm' and (select count(*) from public.dm_threads x where x.studio_id = p_studio and x.started_by = v_me and x.created_at > now() - interval '1 day') >= 20 then
      raise exception 'You''ve started a lot of conversations today. Try again tomorrow.';
    end if;
    -- A request only between members, when the other doesn't follow the sender.
    v_follows := exists (select 1 from public.social_follows f where f.studio_id = p_studio and f.follower = p_with and f.followee = v_me);
    insert into public.dm_threads (studio_id, a, b, started_by, accepted)
    values (p_studio, least(v_me, p_with), greatest(v_me, p_with), v_me, not (left(v_me, 1) = 'm' and left(p_with, 1) = 'm') or v_follows)
    returning * into t;
    v_new := true;
  elsif not t.accepted and t.started_by <> v_me then
    t.accepted := true;   -- replying accepts the request
  end if;
  insert into public.dm_messages (thread_id, studio_id, sender, body) values (t.id, p_studio, v_me, v_body) returning * into v_msg;
  update public.dm_threads x set accepted = t.accepted, last_at = v_msg.created_at, last_text = left(v_body, 160), last_by = v_me,
    a_read_at = case when x.a = v_me then v_msg.created_at else x.a_read_at end, b_read_at = case when x.b = v_me then v_msg.created_at else x.b_read_at end
  where x.id = t.id returning * into t;
  -- An app notification for a member, at most one per conversation every 30 minutes while they haven't read it.
  v_mid := app.dm_member_id(p_studio, p_with);
  if v_mid is not null and coalesce(case when t.a = p_with then t.a_notified_at else t.b_notified_at end, '-infinity')
                           < greatest(coalesce(case when t.a = p_with then t.a_read_at else t.b_read_at end, '-infinity'), now() - interval '30 minutes') then
    v_me_name := app.dm_person(p_studio, v_me)->>'name';
    insert into public.notifications (studio_id, member_id, title, body)
    values (p_studio, v_mid, case when t.accepted then 'New message from ' || v_me_name else v_me_name || ' wants to send you a message' end, left(v_body, 140));
    update public.dm_threads x set a_notified_at = case when x.a = p_with then now() else x.a_notified_at end,
                                   b_notified_at = case when x.b = p_with then now() else x.b_notified_at end where x.id = t.id;
  end if;
  return jsonb_build_object('thread', t.id, 'new', v_new, 'message', jsonb_build_object('id', v_msg.id, 'mine', true, 'body', v_msg.body, 'deleted', false, 'at', v_msg.created_at));
end $$;
revoke all on function public.dm_send(uuid, text, text) from public, anon;
grant execute on function public.dm_send(uuid, text, text) to authenticated;

-- Accept a request, block or unblock, or remove a conversation from my list.
create or replace function public.dm_set(p_thread uuid, p_action text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare t public.dm_threads; v_me text;
begin
  select * into t from public.dm_threads where id = p_thread;
  if t.id is null then raise exception 'Conversation not found'; end if;
  v_me := app.my_person_key(t.studio_id);
  if v_me is null or (t.a <> v_me and t.b <> v_me) then raise exception 'Conversation not found'; end if;
  if p_action = 'accept' then
    if t.started_by = v_me then raise exception 'Only the person you wrote to can accept'; end if;
    update public.dm_threads set accepted = true where id = t.id returning * into t;
  elsif p_action in ('block', 'unblock') then
    update public.dm_threads x set a_blocked = case when x.a = v_me then p_action = 'block' else x.a_blocked end,
                                   b_blocked = case when x.b = v_me then p_action = 'block' else x.b_blocked end
    where x.id = t.id returning * into t;
  elsif p_action = 'hide' then
    update public.dm_threads x set a_hidden_at = case when x.a = v_me then now() else x.a_hidden_at end,
                                   b_hidden_at = case when x.b = v_me then now() else x.b_hidden_at end,
                                   a_read_at = case when x.a = v_me then now() else x.a_read_at end,
                                   b_read_at = case when x.b = v_me then now() else x.b_read_at end
    where x.id = t.id returning * into t;
  else
    raise exception 'Unknown action';
  end if;
  return app.dm_view(t, v_me);
end $$;
revoke all on function public.dm_set(uuid, text) from public, anon;
grant execute on function public.dm_set(uuid, text) to authenticated;

-- Delete my own message (it shows as deleted), or report someone else's to the front desk.
create or replace function public.dm_message(p_message uuid, p_action text, p_reason text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.dm_messages; t public.dm_threads; v_me text; v_from jsonb; v_to jsonb;
begin
  select * into m from public.dm_messages where id = p_message;
  if m.id is null then raise exception 'Message not found'; end if;
  select * into t from public.dm_threads where id = m.thread_id;
  v_me := app.my_person_key(t.studio_id);
  if v_me is null or (t.a <> v_me and t.b <> v_me) then raise exception 'Message not found'; end if;
  if p_action = 'delete' then
    if m.sender <> v_me then raise exception 'You can delete only your own messages'; end if;
    update public.dm_messages set deleted_at = coalesce(deleted_at, now()) where id = m.id;
    if t.last_by = v_me and t.last_at = m.created_at then update public.dm_threads set last_text = 'Message deleted' where id = t.id; end if;
  elsif p_action = 'report' then
    if m.sender = v_me then raise exception 'You can''t report your own message'; end if;
    v_from := app.dm_person(t.studio_id, m.sender);
    v_to := app.dm_person(t.studio_id, v_me);
    perform app.add_alert(t.studio_id, 'message', app.dm_member_id(t.studio_id, m.sender),
      coalesce(v_to->>'name', 'Someone') || ' reported a message from ' || coalesce(v_from->>'name', 'someone'),
      '"' || left(m.body, 400) || '"' || coalesce(' Reason: ' || nullif(left(trim(p_reason), 200), '') || '.', ''), '/community', m.id);
  else
    raise exception 'Unknown action';
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.dm_message(uuid, text, text) from public, anon;
grant execute on function public.dm_message(uuid, text, text) to authenticated;

-- People I can message: the team first, then members (the people I follow and who follow me, or found by name).
create or replace function public.dm_people(p_studio uuid, p_q text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio); v_q text := nullif(lower(trim(coalesce(p_q, ''))), ''); v_members boolean;
begin
  if v_me is null then raise exception 'Sign in to send messages'; end if;
  v_members := left(v_me, 1) = 's' or app.dm_members_on(p_studio);
  return coalesce((select jsonb_agg(p order by (p->>'staff')::boolean desc, p->>'name') from (
    select app.person(p_studio, null, st.id) || jsonb_build_object('role', st.role::text, 'title', coalesce(nullif(st.designation, ''), nullif(st.title, ''))) as p
    from (select distinct on (x.user_id) x.* from public.staff x
          where x.studio_id = p_studio and x.active and x.user_id is not null
          order by x.user_id, case x.role when 'owner' then 0 when 'front_desk' then 1 when 'coach' then 2 else 3 end) st
    where st.user_id <> (select auth.uid()) and (v_q is null or lower(st.full_name) like '%' || v_q || '%')
    union all
    select app.person(p_studio, m.id, null) from public.members m
    where v_members and m.studio_id = p_studio and m.deleted_at is null and m.user_id is not null and app.person_key(m.id, null) <> v_me
      and (case when v_q is not null then lower(case when left(v_me, 1) = 's' then m.full_name else app.public_name(m) end) like '%' || v_q || '%'
                else exists (select 1 from public.social_follows f where f.studio_id = p_studio
                             and ((f.follower = v_me and f.followee = app.person_key(m.id, null)) or (f.followee = v_me and f.follower = app.person_key(m.id, null)))) end)
    limit 60) x), '[]');
end $$;
revoke all on function public.dm_people(uuid, text) from public, anon;
grant execute on function public.dm_people(uuid, text) to authenticated;

-- The team opens a chat from a client's page: the client's profile key (only for the team).
create or replace function public.dm_member_key(p_studio uuid, p_member uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Only the team can open a client''s chat'; end if;
  return (select app.person_key(m.id, null) from public.members m where m.id = p_member and m.studio_id = p_studio and m.deleted_at is null);
end $$;
revoke all on function public.dm_member_key(uuid, uuid) from public, anon;
grant execute on function public.dm_member_key(uuid, uuid) to authenticated;
$u20261212000070$;
  insert into app.schema_migrations (version) values ('20261212000070_messages');
end $bu20261212000070$;

-- ===== 20261212000071_reels =====
do $bu20261212000071$ begin
  if exists (select 1 from app.schema_migrations where version = '20261212000071_reels') then raise notice 'already has 20261212000071_reels'; return; end if;
  execute $u20261212000071$
-- Part 57: reels. A reel is a community post with one short video (made small on the phone before it's uploaded: up to
-- 60 seconds, 720p), with a still picture to show while it loads. Likes, comments, approval by the desk and reports work
-- as for any post. The feed shows reels among the photos; the Reels tab plays them one after another, full screen.

-- A reel: the video and its still, both already in the gym's community-media folder.
create or replace function public.social_reel(p_studio uuid, p_body text, p_video jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio); v jsonb; v_id uuid; v_status text; v_dur numeric;
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if p_video is null or jsonb_typeof(p_video) <> 'object' or coalesce(p_video->>'path', '') = '' then raise exception 'Choose a video'; end if;
  if split_part(p_video->>'path', '/', 1) <> p_studio::text or (p_video ? 'poster' and split_part(coalesce(p_video->>'poster', ''), '/', 1) <> p_studio::text) then
    raise exception 'That video is not this gym''s';
  end if;
  v_dur := coalesce((p_video->>'duration')::numeric, 0);
  if v_dur > 61 then raise exception 'A reel is at most 60 seconds'; end if;
  if coalesce((p_video->>'size')::bigint, 0) > 40 * 1024 * 1024 then raise exception 'That video is too big. Choose a shorter one.'; end if;
  if length(coalesce(p_body, '')) > 2200 then raise exception 'A caption is at most 2,200 characters'; end if;
  v := jsonb_strip_nulls(jsonb_build_object('kind', 'video', 'path', p_video->>'path', 'poster', nullif(p_video->>'poster', ''),
    'w', (p_video->>'w')::int, 'h', (p_video->>'h')::int, 'duration', round(v_dur, 1)));
  insert into public.community_posts (studio_id, author_member_id, author_staff_id, body, media_path, media_type, media)
  values (p_studio, (me->>'member')::uuid, (me->>'staff')::uuid, nullif(trim(p_body), ''), v->>'path', 'video', jsonb_build_array(v))
  returning id, status into v_id, v_status;
  return jsonb_build_object('id', v_id, 'status', v_status);
end $$;
revoke all on function public.social_reel(uuid, text, jsonb) from public, anon;
grant execute on function public.social_reel(uuid, text, jsonb) to authenticated;

-- The reels, newest first (approved ones, and your own while they wait), as the feed shows posts.
create or replace function public.social_reels(p_studio uuid, p_before timestamptz default null, p_limit int default 12)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.in_studio(p_studio) then raise exception 'Not a member of this gym'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'at') desc) from (
    select jsonb_build_object('id', p.id, 'author', app.person(p_studio, p.author_member_id, p.author_staff_id), 'body', p.body,
      'media', coalesce(p.media, jsonb_build_array(jsonb_build_object('kind', 'video', 'path', p.media_path))),
      'likes', (select count(*) from public.post_claps c where c.post_id = p.id),
      'liked', exists (select 1 from public.post_claps c where c.post_id = p.id and c.user_id = (select auth.uid())),
      'comments', (select count(*) from public.post_comments c where c.post_id = p.id and c.deleted_at is null),
      'status', p.status, 'at', p.created_at) x
    from public.community_posts p
    where p.studio_id = p_studio and p.deleted_at is null and p.challenge_id is null and p.media_type = 'video'
      and (p.status = 'active' or app.is_self(p.author_member_id) or (p.author_staff_id is not null and p.author_staff_id = app.my_staff_id(p_studio)))
      and (p_before is null or p.created_at < p_before)
    order by p.created_at desc
    limit least(greatest(coalesce(p_limit, 12), 1), 60)) y), '[]'::jsonb);
end $$;
revoke all on function public.social_reels(uuid, timestamptz, int) from public, anon;
grant execute on function public.social_reels(uuid, timestamptz, int) to authenticated;
$u20261212000071$;
  insert into app.schema_migrations (version) values ('20261212000071_reels');
end $bu20261212000071$;

-- ===== 20261213000072_five_am_club =====
do $bu20261213000072$ begin
  if exists (select 1 from app.schema_migrations where version = '20261213000072_five_am_club') then raise notice 'already has 20261213000072_five_am_club'; return; end if;
  execute $u20261213000072$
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
$u20261213000072$;
  insert into app.schema_migrations (version) values ('20261213000072_five_am_club');
end $bu20261213000072$;

-- ===== 20261213000073_worldwide_app =====
do $bu20261213000073$ begin
  if exists (select 1 from app.schema_migrations where version = '20261213000073_worldwide_app') then raise notice 'already has 20261213000073_worldwide_app'; return; end if;
  execute $u20261213000073$
-- Part 59: the Shaan Fitness app for anyone, anywhere (owner, 13 Dec 2026).
-- * Anyone can make a free account at www.shaanfitness.com/join with an email and a password: no gym membership. They
--   are "app members": the free level (Basic) of workouts, plans and the library, the community, and chat with the team.
-- * App Premium (part 52) is a monthly or yearly plan priced by where they live. Countries sit in price tiers the owner
--   edits (App Premium page); India keeps the App Premium lengths and rupee prices already set. Elsewhere it's charged in
--   the tier's currency (US dollars to start) through the gym's Razorpay, which needs international payments switched on.
-- * Where they live comes from their connection (Cloudflare tells the website the country) when they sign up, and stays
--   with the account: a later trip doesn't change their price. It's kept in members.app_country (a two-letter code);
--   members.country stays the address's country as the desk types it ("India").

alter table public.members drop constraint if exists members_country_check;
alter table public.members add column if not exists app_country text;
alter table public.members drop constraint if exists members_app_country_check;
alter table public.members add constraint members_app_country_check check (app_country is null or app_country ~ '^[A-Z]{2}$');
alter table public.members add column if not exists app_only boolean not null default false;
create index if not exists members_app_only_idx on public.members (studio_id, created_at desc) where app_only;

alter table public.app_premium add column if not exists currency text not null default 'INR';
alter table public.app_premium add column if not exists region text;
alter table public.app_premium add column if not exists country text;

alter table app.client_logins drop constraint if exists client_logins_made_by_check;
alter table app.client_logins add constraint client_logins_made_by_check check (made_by in ('booking', 'desk', 'signup'));

-- The price tiers to start with: high-income countries, middle-income countries, and the rest of the world, in US dollars.
create or replace function app.default_premium_regions()
returns jsonb language sql immutable as $$
  select '[
    {"code": "high", "name": "High-income countries", "currency": "USD", "month": 9.99, "year": 59.99,
     "countries": ["US", "CA", "GB", "IE", "AU", "NZ", "SG", "HK", "JP", "KR", "TW", "AE", "SA", "QA", "KW", "BH", "OM", "IL", "CH", "NO", "IS",
                   "SE", "DK", "FI", "DE", "AT", "NL", "BE", "LU", "FR", "IT", "ES", "PT", "MC", "LI", "AD", "SM", "BN"]},
    {"code": "mid", "name": "Middle-income countries", "currency": "USD", "month": 4.99, "year": 29.99,
     "countries": ["MY", "TH", "CN", "BR", "MX", "AR", "CL", "UY", "CO", "PE", "CR", "PA", "DO", "TR", "ZA", "RU", "KZ", "PL", "CZ", "SK", "HU",
                   "RO", "BG", "HR", "SI", "RS", "EE", "LV", "LT", "GR", "CY", "MT", "MU", "MV", "BW", "NA", "GA", "AZ", "GE", "AM", "SC"]},
    {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 2.99, "year": 17.99, "countries": ["*"]}
  ]'::jsonb;
$$;

-- Currencies a tier can use (all with paise / cents, as Razorpay charges them).
create or replace function app.premium_currency_ok(p text)
returns boolean language sql immutable as $$
  select p = any (array['INR', 'USD', 'EUR', 'GBP', 'AED', 'SAR', 'QAR', 'SGD', 'AUD', 'CAD', 'NZD', 'MYR', 'HKD', 'CHF']);
$$;

create or replace function app.premium_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'enabled', coalesce((s.settings->'premium'->>'enabled')::boolean, true),
    'worldwide', coalesce((s.settings->'premium'->>'worldwide')::boolean, true),
    'terms', coalesce(s.settings->'premium'->'terms', '[
      {"code": "1m", "label": "1 month", "days": 30, "price": 499},
      {"code": "3m", "label": "3 months", "days": 90, "price": 1299},
      {"code": "12m", "label": "12 months", "days": 365, "price": 3999}]'::jsonb),
    'regions', coalesce(s.settings->'premium'->'regions', app.default_premium_regions()),
    'saved', s.settings->'premium' is not null)
  from public.studios s where s.id = p_studio;
$$;

-- What App Premium costs where someone lives: India (or unknown: the gym's own clients) in rupees with the gym's lengths;
-- elsewhere their tier's monthly and yearly price, in its currency.
create or replace function app.premium_offer(p_studio uuid, p_country text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb := app.premium_settings(p_studio); c text := upper(coalesce(nullif(trim(p_country), ''), 'IN')); reg jsonb;
begin
  if c !~ '^[A-Z]{2}$' then c := 'IN'; end if;
  if c = 'IN' then
    return jsonb_build_object('region', 'in', 'name', 'India', 'currency', 'INR', 'country', c, 'terms', cfg->'terms');
  end if;
  select r into reg from jsonb_array_elements(cfg->'regions') r where coalesce(r->'countries', '[]'::jsonb) ? c limit 1;
  if reg is null then select r into reg from jsonb_array_elements(cfg->'regions') r where coalesce(r->'countries', '[]'::jsonb) ? '*' limit 1; end if;
  if reg is null then select r into reg from jsonb_array_elements(cfg->'regions') with ordinality x(r, o) order by o desc limit 1; end if;
  if reg is null then
    return jsonb_build_object('region', 'in', 'name', 'India', 'currency', 'INR', 'country', c, 'terms', cfg->'terms');
  end if;
  return jsonb_build_object('region', reg->>'code', 'name', reg->>'name', 'currency', reg->>'currency', 'country', c,
    'terms', (select coalesce(jsonb_agg(t order by (t->>'days')::int), '[]'::jsonb) from (
       select jsonb_build_object('code', '1m', 'label', '1 month', 'days', 30, 'price', (reg->>'month')::numeric) t where coalesce((reg->>'month')::numeric, 0) > 0
       union all
       select jsonb_build_object('code', '12m', 'label', '12 months', 'days', 365, 'price', (reg->>'year')::numeric) where coalesce((reg->>'year')::numeric, 0) > 0) x));
end $$;
revoke all on function app.premium_offer(uuid, text) from public, anon, authenticated;

-- The website's join page: whether sign-up is open and what Premium costs for this country.
create or replace function public.app_offer(p_slug text default null, p_country text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return null; end if;
  cfg := app.premium_settings(v_studio);
  return jsonb_build_object('open', (cfg->>'worldwide')::boolean, 'premium', (cfg->>'enabled')::boolean,
    'offer', app.premium_offer(v_studio, p_country), 'name', (select s.name from public.studios s where s.id = v_studio));
end $$;
revoke all on function public.app_offer(text, text) from public;
grant execute on function public.app_offer(text, text) to anon, authenticated;

-- A free account: an app member with an email login and their password. Nothing is sent; they sign in at once.
create or replace function public.app_signup(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'slug'); cfg jsonb; v_email text := lower(trim(coalesce(p->>'email', '')));
  v_first text := left(trim(coalesce(p->>'first_name', '')), 60); v_last text := nullif(left(trim(coalesce(p->>'last_name', '')), 60), '');
  v_country text := upper(nullif(trim(coalesce(p->>'country', '')), '')); v_member uuid; v_user uuid;
begin
  if v_studio is null then raise exception 'This page isn''t available.'; end if;
  cfg := app.premium_settings(v_studio);
  if not (cfg->>'worldwide')::boolean then raise exception 'Sign-up isn''t open right now.'; end if;
  if v_first = '' then raise exception 'Enter your first name.'; end if;
  if length(v_email) > 200 or v_email !~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' then raise exception 'Enter a valid email address.'; end if;
  perform app.check_password(p->>'password');
  if v_country is not null and v_country !~ '^[A-Z]{2}$' then v_country := null; end if;
  if (select count(*) from public.members m where m.studio_id = v_studio and m.app_only and m.created_at > now() - interval '1 hour') >= 300 then
    raise exception 'Many people are signing up right now. Try again in a few minutes.';
  end if;
  if exists (select 1 from auth.users u where lower(u.email) = v_email) then
    raise exception 'This email already has an account. Sign in, or use Forgot password.';
  end if;
  insert into public.members (studio_id, kind, first_name, last_name, email, phone_withheld, app_country, app_only)
  values (v_studio, 'member', v_first, v_last, v_email, true, coalesce(v_country, 'IN'), true) returning id into v_member;
  v_user := app.make_auth_user(v_email, trim(v_first || ' ' || coalesce(v_last, '')), null);
  update public.members set user_id = v_user where id = v_member;
  insert into app.client_logins (user_id, studio_id, member_id, login_email, made_by) values (v_user, v_studio, v_member, v_email, 'signup')
  on conflict (user_id) do update set member_id = excluded.member_id;
  perform app.set_login_password(v_user, p->>'password');
  return jsonb_build_object('ok', true, 'email', v_email);
end $$;
revoke all on function public.app_signup(jsonb) from public;
grant execute on function public.app_signup(jsonb) to anon, authenticated;

-- The member's level and App Premium at their price (their country's tier), with whether they're an app member.
create or replace function public.my_app_tier()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; prem jsonb; offer jsonb;
begin
  if m.id is null then return null; end if;
  cfg := app.booking_settings(m.studio_id);
  prem := app.premium_settings(m.studio_id);
  offer := app.premium_offer(m.studio_id, m.app_country);
  return jsonb_build_object(
    'tier', app.member_tier(m.id),
    'premium_until', app.premium_until(m.id),
    'app_only', m.app_only, 'country', coalesce(m.app_country, 'IN'),
    'premium', jsonb_build_object('enabled', prem->'enabled', 'pay', app.pay_ready(m.studio_id), 'terms', offer->'terms', 'currency', offer->>'currency', 'region', offer->>'region'),
    'coaching', case when m.app_only then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('code', pr->>'code', 'name', pr->>'name', 'format', pr->>'format', 'summary', pr->>'summary',
        'terms', (select coalesce(jsonb_agg(jsonb_build_object('code', t->>'code', 'label', t->>'label', 'days', (t->>'days')::int,
                    'price', coalesce(nullif(t->>'price', '')::numeric, nullif(t->>'general_price', '')::numeric))), '[]'::jsonb)
                  from jsonb_array_elements(pr->'terms') t where coalesce(t->>'sale', 'on') = 'on' and coalesce(t->>'auto', 'false') <> 'true'
                    and coalesce(t->>'flexible', 'false') <> 'true' and coalesce(nullif(t->>'price', ''), nullif(t->>'general_price', '')) is not null)))
      from jsonb_array_elements(coalesce(cfg->'programs', '[]'::jsonb)) pr
      where pr->>'family' = 'coaching' and coalesce(pr->>'active', 'true') <> 'false'), '[]'::jsonb) end);
end $$;

-- Paying: the price and currency of the member's tier.
create or replace function public.premium_start(p_term text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; offer jsonb; t jsonb; r public.app_premium; x jsonb; st public.studios;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  cfg := app.premium_settings(m.studio_id);
  if not (cfg->>'enabled')::boolean then raise exception 'App Premium isn''t on sale right now. Ask the front desk.'; end if;
  offer := app.premium_offer(m.studio_id, m.app_country);
  select e into t from jsonb_array_elements(offer->'terms') e where e->>'code' = p_term;
  if t is null or coalesce(nullif(t->>'price', '')::numeric, 0) <= 0 then raise exception 'Choose a length of App Premium'; end if;
  if not app.pay_ready(m.studio_id) then raise exception 'Online payment isn''t set up yet. Ask the front desk to give you App Premium.'; end if;
  if (select count(*) from public.app_premium where member_id = m.id and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many tries. Try again in an hour or ask the front desk.';
  end if;
  insert into public.app_premium (studio_id, member_id, term_code, term_label, days, amount, currency, region, country)
  values (m.studio_id, m.id, t->>'code', left(t->>'label', 40), (t->>'days')::int, (t->>'price')::numeric, offer->>'currency', offer->>'region', offer->>'country')
  returning * into r;
  x := app.razorpay(m.studio_id, 'POST', '/orders', jsonb_build_object('amount', round(r.amount * 100)::bigint, 'currency', r.currency,
         'receipt', 'PRM-' || left(replace(r.id::text, '-', ''), 12), 'notes', jsonb_build_object('premium', r.id, 'member', m.member_code, 'country', r.country)));
  if coalesce((x->>'status')::int, 0) not between 200 and 299 or x->'body'->>'id' is null then
    update public.app_premium set status = 'cancelled', last_error = left(coalesce(x->'body'->'error'->>'description', x->>'error', 'Razorpay ' || coalesce(x->>'status', 'no answer')), 300) where id = r.id;
    -- Razorpay without international payments: no error (that would undo this), a message, and the gym told once a day.
    if r.currency <> 'INR' and coalesce(x->'body'->'error'->>'description', '') ~* 'currency|international' then
      if not exists (select 1 from public.staff_alerts a where a.studio_id = m.studio_id and a.title like 'App Premium: international payment%' and a.created_at > now() - interval '1 day') then
        perform app.add_alert(m.studio_id, 'plan', m.id, 'App Premium: international payment not switched on',
          'A member in ' || coalesce(r.country, '?') || ' tried to pay ' || r.currency || ' ' || r.amount || '. Switch on international payments in Razorpay.', '/premium', r.id);
      end if;
      return jsonb_build_object('mode', 'unavailable', 'message', 'Payment from your country isn''t switched on yet. The gym has been told; try again in a day or two.');
    end if;
    raise exception 'Payment did not start: %', coalesce(x->'body'->'error'->>'description', 'Razorpay could not be reached. Try again in a minute.');
  end if;
  update public.app_premium set rzp_order_id = x->'body'->>'id' where id = r.id returning * into r;
  select * into st from public.studios where id = m.studio_id;
  return jsonb_build_object('mode', 'pay', 'token', r.id, 'key', app.booking_settings(m.studio_id)->>'key_id', 'order_id', r.rzp_order_id,
    'amount', round(r.amount * 100)::bigint, 'currency', r.currency, 'name', st.name, 'description', 'App Premium · ' || r.term_label,
    'prefill', jsonb_build_object('name', m.full_name, 'email', coalesce(m.email, ''), 'contact', case when coalesce(m.phone, '') <> '' then '+91' || m.phone else '' end));
end $$;
revoke all on function public.premium_start(text) from public, anon;
grant execute on function public.premium_start(text) to authenticated;

create or replace function app.premium_capture(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; x jsonb;
begin
  select * into r from public.app_premium where id = p_id;
  if r.id is null or r.status <> 'paid' or r.captured_at is not null or r.rzp_payment_id is null then return; end if;
  update public.app_premium set last_checked_at = now() where id = r.id;
  x := app.razorpay(r.studio_id, 'GET', '/payments/' || r.rzp_payment_id);
  if x->'body'->>'status' = 'authorized' then
    x := app.razorpay(r.studio_id, 'POST', '/payments/' || r.rzp_payment_id || '/capture', jsonb_build_object('amount', round(r.amount * 100)::bigint, 'currency', r.currency));
  end if;
  if x->'body'->>'status' = 'captured' then
    update public.app_premium set captured_at = now(), rzp_method = coalesce(rzp_method, x->'body'->>'method') where id = r.id;
  else
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->'body'->>'status', x->>'status', 'no answer'), 300) where id = r.id;
  end if;
end $$;

-- The owner's settings: India's lengths, the price tiers by country, and whether anyone can sign up.
create or replace function public.premium_settings_save(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_terms jsonb := '[]'::jsonb; t jsonb; cur jsonb; v_regions jsonb; g jsonb; v_codes text[] := '{}'; v_seen text[] := '{}'; c text; v_rest boolean := false;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can set App Premium'; end if;
  cur := app.premium_settings(p_studio);
  for t in select * from jsonb_array_elements(case when jsonb_typeof(p->'terms') = 'array' then p->'terms' else cur->'terms' end) limit 6 loop
    if coalesce(t->>'code', '') !~ '^[a-z0-9]{1,6}$' or length(trim(coalesce(t->>'label', ''))) not between 1 and 40
       or coalesce(t->>'days', '') !~ '^\d{1,3}$' or (t->>'days')::int not between 1 and 800
       or coalesce(t->>'price', '') !~ '^\d{1,6}(\.\d{1,2})?$' or (t->>'price')::numeric > 100000 then
      raise exception 'Each length needs a short code, a name, 1–800 days and a price';
    end if;
    v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', t->>'code', 'label', trim(t->>'label'), 'days', (t->>'days')::int, 'price', (t->>'price')::numeric));
  end loop;
  if jsonb_array_length(v_terms) = 0 then raise exception 'Add at least one length'; end if;
  if jsonb_typeof(p->'regions') = 'array' then
    v_regions := '[]'::jsonb;
    for g in select * from jsonb_array_elements(p->'regions') limit 12 loop
      if coalesce(g->>'code', '') !~ '^[a-z0-9]{1,12}$' or g->>'code' = any (v_codes) or length(trim(coalesce(g->>'name', ''))) not between 1 and 60 then
        raise exception 'Each price tier needs its own short code and a name';
      end if;
      if not app.premium_currency_ok(coalesce(g->>'currency', '')) then raise exception '% isn''t a currency the app can charge in', coalesce(g->>'currency', 'That'); end if;
      if coalesce(g->>'month', '') !~ '^\d{1,6}(\.\d{1,2})?$' or coalesce(g->>'year', '') !~ '^\d{1,6}(\.\d{1,2})?$' then
        raise exception 'Give % a monthly and a yearly price', trim(g->>'name');
      end if;
      for c in select upper(trim(x)) from jsonb_array_elements_text(case when jsonb_typeof(g->'countries') = 'array' then g->'countries' else '[]'::jsonb end) x loop
        if c = '*' then v_rest := true; continue; end if;
        if c !~ '^[A-Z]{2}$' then raise exception '% isn''t a two-letter country code', c; end if;
        if c = 'IN' then raise exception 'India uses the lengths above, not a tier'; end if;
        if c = any (v_seen) then raise exception '% is in two tiers', c; end if;
        v_seen := v_seen || c;
      end loop;
      v_codes := v_codes || (g->>'code');
      v_regions := v_regions || jsonb_build_array(jsonb_build_object('code', g->>'code', 'name', trim(g->>'name'), 'currency', g->>'currency',
        'month', (g->>'month')::numeric, 'year', (g->>'year')::numeric,
        'countries', (select coalesce(jsonb_agg(distinct upper(trim(x))), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(g->'countries') = 'array' then g->'countries' else '[]'::jsonb end) x where trim(x) <> '')));
    end loop;
    if jsonb_array_length(v_regions) = 0 then raise exception 'Keep at least one price tier'; end if;
    if not v_rest then raise exception 'Put * in one tier''s countries, for every country not listed'; end if;
  else
    v_regions := cur->'regions';
  end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{premium}',
    jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, (cur->>'enabled')::boolean), 'worldwide', coalesce((p->>'worldwide')::boolean, (cur->>'worldwide')::boolean),
      'terms', v_terms, 'regions', v_regions)) where id = p_studio;
  return public.premium_admin(p_studio);
end $$;
revoke all on function public.premium_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.premium_settings_save(uuid, jsonb) to authenticated;

-- The dashboard: settings, app members by country, and the last Premiums sold or given (with their currency).
create or replace function public.premium_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Staff only'; end if;
  return app.premium_settings(p_studio) || jsonb_build_object('pay', app.pay_ready(p_studio),
    'active', (select count(distinct x.member_id) from public.app_premium x where x.studio_id = p_studio and x.status = 'paid' and x.ends_on >= app.today(p_studio) and x.starts_on <= app.today(p_studio)),
    'app_members', (select count(*) from public.members m where m.studio_id = p_studio and m.app_only and m.deleted_at is null),
    'app_members_week', (select count(*) from public.members m where m.studio_id = p_studio and m.app_only and m.deleted_at is null and m.created_at > now() - interval '7 days'),
    'countries', coalesce((select jsonb_agg(jsonb_build_object('country', c, 'members', n) order by n desc, c) from (
       select coalesce(m.app_country, 'IN') c, count(*) n from public.members m where m.studio_id = p_studio and m.app_only and m.deleted_at is null group by 1 order by 2 desc limit 20) q), '[]'::jsonb),
    'rows', coalesce((select jsonb_agg(z) from (
      select jsonb_build_object('id', x.id, 'member_id', x.member_id, 'name', m.full_name, 'code', m.member_code, 'label', x.term_label, 'amount', x.amount, 'currency', x.currency,
        'country', x.country, 'status', x.status, 'method', x.method, 'starts', x.starts_on, 'ends', x.ends_on, 'created_at', x.created_at, 'payment', x.rzp_payment_id,
        'error', x.last_error, 'by', (select s.full_name from public.staff s where s.id = x.created_by)) as z
      from public.app_premium x join public.members m on m.id = x.member_id
      where x.studio_id = p_studio and (x.status = 'paid' or x.created_at > now() - interval '7 days') order by x.created_at desc limit 200) q), '[]'::jsonb));
end $$;
revoke all on function public.premium_admin(uuid) from public, anon;
grant execute on function public.premium_admin(uuid) to authenticated;
$u20261213000073$;
  insert into app.schema_migrations (version) values ('20261213000073_worldwide_app');
end $bu20261213000073$;

-- ===== 20261213000074_hybrid_challenge =====
do $bu20261213000074$ begin
  if exists (select 1 from app.schema_migrations where version = '20261213000074_hybrid_challenge') then raise notice 'already has 20261213000074_hybrid_challenge'; return; end if;
  execute $u20261213000074$
-- Part 60: the 66-Day Hybrid Challenge, free in the app, and App Premium priced country by country (owner, 13 Dec 2026).
-- * The challenge is the 66-day program Sabir supplied (the days themselves are in the app: src/data/challenge-66.json). Every client
--   can start it for free: the days they've done, the three daily habits and their maxes (for the kg of every %) are kept
--   here. The team sees who started, who's active and who finished.
-- * App Premium's starting prices become the owner's list, one price per country in its own currency: US $5.99 / $49.99,
--   UK £4.99 / £39.99, UAE, Saudi Arabia and Qatar 19.99 / 149, Kuwait KWD 1.49 / 11.99, Australia A$8.99 / A$69.99, Canada
--   and Singapore 7.99 / 59.99, Malaysia RM12.90 / RM99.90. Other high-income countries pay the US price; middle-income
--   countries $2.99 / $22.99; the rest $1.99 / $14.99. India keeps the App Premium lengths in rupees. Tiers the owner
--   already changed are kept; the earlier starting tiers, if saved unchanged, give way to these.
-- * Kuwaiti dinars (and Bahraini and Omani) have three decimals: Razorpay is asked for fils (×1000), not ×100.

-- Amounts as Razorpay counts them: paise or cents (×100), or fils for the three-decimal dinars (×1000, last digit 0).
create or replace function app.money_minor(p_amount numeric, p_currency text)
returns bigint language sql immutable as $$
  select case when upper(coalesce(p_currency, 'INR')) in ('KWD', 'BHD', 'OMR') then (round(p_amount, 2) * 1000)::bigint
              else round(p_amount * 100)::bigint end;
$$;

create or replace function app.premium_currency_ok(p text)
returns boolean language sql immutable as $$
  select p = any (array['INR', 'USD', 'EUR', 'GBP', 'AED', 'SAR', 'QAR', 'KWD', 'BHD', 'OMR', 'SGD', 'AUD', 'CAD', 'NZD', 'MYR', 'HKD', 'CHF']);
$$;

-- The starting prices, country by country.
create or replace function app.default_premium_regions()
returns jsonb language sql immutable as $$
  select '[
    {"code": "us", "name": "United States", "currency": "USD", "month": 5.99, "year": 49.99, "countries": ["US"]},
    {"code": "gb", "name": "United Kingdom", "currency": "GBP", "month": 4.99, "year": 39.99, "countries": ["GB"]},
    {"code": "ae", "name": "United Arab Emirates", "currency": "AED", "month": 19.99, "year": 149, "countries": ["AE"]},
    {"code": "sa", "name": "Saudi Arabia", "currency": "SAR", "month": 19.99, "year": 149, "countries": ["SA"]},
    {"code": "qa", "name": "Qatar", "currency": "QAR", "month": 19.99, "year": 149, "countries": ["QA"]},
    {"code": "kw", "name": "Kuwait", "currency": "KWD", "month": 1.49, "year": 11.99, "countries": ["KW"]},
    {"code": "au", "name": "Australia", "currency": "AUD", "month": 8.99, "year": 69.99, "countries": ["AU"]},
    {"code": "ca", "name": "Canada", "currency": "CAD", "month": 7.99, "year": 59.99, "countries": ["CA"]},
    {"code": "sg", "name": "Singapore", "currency": "SGD", "month": 7.99, "year": 59.99, "countries": ["SG"]},
    {"code": "my", "name": "Malaysia", "currency": "MYR", "month": 12.90, "year": 99.90, "countries": ["MY"]},
    {"code": "high", "name": "Other high-income countries", "currency": "USD", "month": 5.99, "year": 49.99,
     "countries": ["IE", "NZ", "HK", "JP", "KR", "TW", "BH", "OM", "IL", "CH", "NO", "IS", "SE", "DK", "FI", "DE", "AT", "NL", "BE", "LU",
                   "FR", "IT", "ES", "PT", "MC", "LI", "AD", "SM", "BN"]},
    {"code": "mid", "name": "Middle-income countries", "currency": "USD", "month": 2.99, "year": 22.99,
     "countries": ["TH", "CN", "BR", "MX", "AR", "CL", "UY", "CO", "PE", "CR", "PA", "DO", "TR", "ZA", "RU", "KZ", "PL", "CZ", "SK", "HU",
                   "RO", "BG", "HR", "SI", "RS", "EE", "LV", "LT", "GR", "CY", "MT", "MU", "MV", "BW", "NA", "GA", "AZ", "GE", "AM", "SC"]},
    {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 1.99, "year": 14.99, "countries": ["*"]}
  ]'::jsonb;
$$;

-- The tiers as a comparable shape (countries sorted), to tell the old starting tiers from the owner's own.
create or replace function app.premium_regions_norm(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_agg(jsonb_build_object('code', r->>'code', 'name', r->>'name', 'currency', r->>'currency',
    'month', (r->>'month')::numeric, 'year', (r->>'year')::numeric,
    'countries', (select coalesce(jsonb_agg(c order by c), '[]'::jsonb) from jsonb_array_elements_text(coalesce(r->'countries', '[]'::jsonb)) c)) order by o), '[]'::jsonb)
  from jsonb_array_elements(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) with ordinality x(r, o);
$$;

do $$
declare v_old jsonb := '[
    {"code": "high", "name": "High-income countries", "currency": "USD", "month": 9.99, "year": 59.99,
     "countries": ["US", "CA", "GB", "IE", "AU", "NZ", "SG", "HK", "JP", "KR", "TW", "AE", "SA", "QA", "KW", "BH", "OM", "IL", "CH", "NO", "IS",
                   "SE", "DK", "FI", "DE", "AT", "NL", "BE", "LU", "FR", "IT", "ES", "PT", "MC", "LI", "AD", "SM", "BN"]},
    {"code": "mid", "name": "Middle-income countries", "currency": "USD", "month": 4.99, "year": 29.99,
     "countries": ["MY", "TH", "CN", "BR", "MX", "AR", "CL", "UY", "CO", "PE", "CR", "PA", "DO", "TR", "ZA", "RU", "KZ", "PL", "CZ", "SK", "HU",
                   "RO", "BG", "HR", "SI", "RS", "EE", "LV", "LT", "GR", "CY", "MT", "MU", "MV", "BW", "NA", "GA", "AZ", "GE", "AM", "SC"]},
    {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 2.99, "year": 17.99, "countries": ["*"]}
  ]'::jsonb;
begin
  update public.studios set settings = settings #- '{premium,regions}'
  where settings->'premium'->'regions' is not null
    and app.premium_regions_norm(settings->'premium'->'regions') = app.premium_regions_norm(v_old);
end $$;

-- Checkout: the order in the right minor units.
create or replace function public.premium_start(p_term text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; offer jsonb; t jsonb; r public.app_premium; x jsonb; st public.studios;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  cfg := app.premium_settings(m.studio_id);
  if not (cfg->>'enabled')::boolean then raise exception 'App Premium isn''t on sale right now. Ask the front desk.'; end if;
  offer := app.premium_offer(m.studio_id, m.app_country);
  select e into t from jsonb_array_elements(offer->'terms') e where e->>'code' = p_term;
  if t is null or coalesce(nullif(t->>'price', '')::numeric, 0) <= 0 then raise exception 'Choose a length of App Premium'; end if;
  if not app.pay_ready(m.studio_id) then raise exception 'Online payment isn''t set up yet. Ask the front desk to give you App Premium.'; end if;
  if (select count(*) from public.app_premium where member_id = m.id and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many tries. Try again in an hour or ask the front desk.';
  end if;
  insert into public.app_premium (studio_id, member_id, term_code, term_label, days, amount, currency, region, country)
  values (m.studio_id, m.id, t->>'code', left(t->>'label', 40), (t->>'days')::int, (t->>'price')::numeric, offer->>'currency', offer->>'region', offer->>'country')
  returning * into r;
  x := app.razorpay(m.studio_id, 'POST', '/orders', jsonb_build_object('amount', app.money_minor(r.amount, r.currency), 'currency', r.currency,
         'receipt', 'PRM-' || left(replace(r.id::text, '-', ''), 12), 'notes', jsonb_build_object('premium', r.id, 'member', m.member_code, 'country', r.country)));
  if coalesce((x->>'status')::int, 0) not between 200 and 299 or x->'body'->>'id' is null then
    update public.app_premium set status = 'cancelled', last_error = left(coalesce(x->'body'->'error'->>'description', x->>'error', 'Razorpay ' || coalesce(x->>'status', 'no answer')), 300) where id = r.id;
    -- Razorpay without international payments: no error (that would undo this), a message, and the gym told once a day.
    if r.currency <> 'INR' and coalesce(x->'body'->'error'->>'description', '') ~* 'currency|international' then
      if not exists (select 1 from public.staff_alerts a where a.studio_id = m.studio_id and a.title like 'App Premium: international payment%' and a.created_at > now() - interval '1 day') then
        perform app.add_alert(m.studio_id, 'plan', m.id, 'App Premium: international payment not switched on',
          'A member in ' || coalesce(r.country, '?') || ' tried to pay ' || r.currency || ' ' || r.amount || '. Switch on international payments in Razorpay.', '/premium', r.id);
      end if;
      return jsonb_build_object('mode', 'unavailable', 'message', 'Payment from your country isn''t switched on yet. The gym has been told; try again in a day or two.');
    end if;
    raise exception 'Payment did not start: %', coalesce(x->'body'->'error'->>'description', 'Razorpay could not be reached. Try again in a minute.');
  end if;
  update public.app_premium set rzp_order_id = x->'body'->>'id' where id = r.id returning * into r;
  select * into st from public.studios where id = m.studio_id;
  return jsonb_build_object('mode', 'pay', 'token', r.id, 'key', app.booking_settings(m.studio_id)->>'key_id', 'order_id', r.rzp_order_id,
    'amount', app.money_minor(r.amount, r.currency), 'currency', r.currency, 'name', st.name, 'description', 'App Premium · ' || r.term_label,
    'prefill', jsonb_build_object('name', m.full_name, 'email', coalesce(m.email, ''), 'contact', case when coalesce(m.phone, '') <> '' then '+91' || m.phone else '' end));
end $$;
revoke all on function public.premium_start(text) from public, anon;
grant execute on function public.premium_start(text) to authenticated;

create or replace function app.premium_capture(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; x jsonb;
begin
  select * into r from public.app_premium where id = p_id;
  if r.id is null or r.status <> 'paid' or r.captured_at is not null or r.rzp_payment_id is null then return; end if;
  update public.app_premium set last_checked_at = now() where id = r.id;
  x := app.razorpay(r.studio_id, 'GET', '/payments/' || r.rzp_payment_id);
  if x->'body'->>'status' = 'authorized' then
    x := app.razorpay(r.studio_id, 'POST', '/payments/' || r.rzp_payment_id || '/capture', jsonb_build_object('amount', app.money_minor(r.amount, r.currency), 'currency', r.currency));
  end if;
  if x->'body'->>'status' = 'captured' then
    update public.app_premium set captured_at = now(), rzp_method = coalesce(rzp_method, x->'body'->>'method') where id = r.id;
  else
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->'body'->>'status', x->>'status', 'no answer'), 300) where id = r.id;
  end if;
end $$;

create or replace function app.premium_poll(p_id uuid, p_via text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; x jsonb; it jsonb;
begin
  select * into r from public.app_premium where id = p_id;
  if r.id is null or r.status <> 'pending' or r.rzp_order_id is null then return r.status; end if;
  update public.app_premium set last_checked_at = now() where id = r.id;
  x := app.razorpay(r.studio_id, 'GET', '/orders/' || r.rzp_order_id || '/payments');
  if coalesce((x->>'status')::int, 0) not between 200 and 299 then
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->>'status'), 300) where id = r.id;
    return r.status;
  end if;
  for it in select * from jsonb_array_elements(coalesce(x->'body'->'items', '[]'::jsonb)) loop
    if it->>'status' in ('captured', 'authorized') and (it->>'amount')::bigint = app.money_minor(r.amount, r.currency) then
      perform app.premium_paid(r.id, it->>'id', p_via, it->>'method');
      perform app.premium_capture(r.id);
      return 'paid';
    end if;
  end loop;
  return r.status;
end $$;

-- Razorpay's webhook: bookings as before; App Premium orders compared in their own minor units.
create or replace function public.razorpay_webhook(p_body text, p_signature text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare j jsonb; v_order text; v_pay jsonb; b public.online_bookings; v_secret text; r public.app_premium;
begin
  begin j := p_body::jsonb; exception when others then return 'ignored'; end;
  v_pay := j#>'{payload,payment,entity}';
  v_order := coalesce(v_pay->>'order_id', j#>>'{payload,order,entity,id}');
  if v_order is null then return 'ignored'; end if;
  select * into b from public.online_bookings where rzp_order_id = v_order;
  if b.id is null then
    select * into r from public.app_premium where rzp_order_id = v_order;
    if r.id is null then return 'ignored'; end if;
    select value into v_secret from public.studio_secrets where studio_id = r.studio_id and key = 'razorpay_webhook_secret';
    if v_secret is null or app.hmac_hex(p_body, v_secret) <> lower(coalesce(p_signature, '')) then return 'bad signature'; end if;
    if j->>'event' in ('payment.captured', 'payment.authorized', 'order.paid') and v_pay->>'id' is not null then
      if (v_pay->>'amount')::bigint <> app.money_minor(r.amount, r.currency) then
        update public.app_premium set last_error = 'Razorpay sent a payment of a different amount: ' || (v_pay->>'id') where id = r.id;
        return 'amount differs';
      end if;
      perform app.premium_paid(r.id, v_pay->>'id', 'webhook', v_pay->>'method');
      if j->>'event' in ('payment.captured', 'order.paid') or v_pay->>'status' = 'captured' then
        update public.app_premium set captured_at = coalesce(captured_at, now()) where id = r.id;
      else
        begin perform app.premium_capture(r.id); exception when others then null; end;
      end if;
    end if;
    return 'ok';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = b.studio_id and key = 'razorpay_webhook_secret';
  if v_secret is null or app.hmac_hex(p_body, v_secret) <> lower(coalesce(p_signature, '')) then return 'bad signature'; end if;
  if j->>'event' in ('payment.captured', 'payment.authorized', 'order.paid') and v_pay->>'id' is not null then
    if (v_pay->>'amount')::bigint <> round(b.amount * 100)::bigint then
      update public.online_bookings set last_error = 'Razorpay sent a payment of a different amount: ' || (v_pay->>'id') where id = b.id;
      return 'amount differs';
    end if;
    b := app.booking_finalize(b.id, v_pay->>'id', null, 'webhook', v_pay->>'method');
    if j->>'event' in ('payment.captured', 'order.paid') or v_pay->>'status' = 'captured' then
      update public.online_bookings set captured_at = coalesce(captured_at, now()), rzp_method = coalesce(rzp_method, v_pay->>'method') where id = b.id;
    end if;
  elsif j->>'event' = 'payment.failed' and b.status = 'held' then
    update public.online_bookings set last_error = left('Payment failed: ' || coalesce(v_pay->>'error_description', 'no reason given'), 300) where id = b.id;
  end if;
  return 'ok';
end $$;

-- The owner's settings: now up to 40 price tiers (one per country fits).
create or replace function public.premium_settings_save(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_terms jsonb := '[]'::jsonb; t jsonb; cur jsonb; v_regions jsonb; g jsonb; v_codes text[] := '{}'; v_seen text[] := '{}'; c text; v_rest boolean := false;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can set App Premium'; end if;
  cur := app.premium_settings(p_studio);
  for t in select * from jsonb_array_elements(case when jsonb_typeof(p->'terms') = 'array' then p->'terms' else cur->'terms' end) limit 6 loop
    if coalesce(t->>'code', '') !~ '^[a-z0-9]{1,6}$' or length(trim(coalesce(t->>'label', ''))) not between 1 and 40
       or coalesce(t->>'days', '') !~ '^\d{1,3}$' or (t->>'days')::int not between 1 and 800
       or coalesce(t->>'price', '') !~ '^\d{1,6}(\.\d{1,2})?$' or (t->>'price')::numeric > 100000 then
      raise exception 'Each length needs a short code, a name, 1–800 days and a price';
    end if;
    v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', t->>'code', 'label', trim(t->>'label'), 'days', (t->>'days')::int, 'price', (t->>'price')::numeric));
  end loop;
  if jsonb_array_length(v_terms) = 0 then raise exception 'Add at least one length'; end if;
  if jsonb_typeof(p->'regions') = 'array' then
    if jsonb_array_length(p->'regions') > 40 then raise exception 'Keep to 40 price tiers'; end if;
    v_regions := '[]'::jsonb;
    for g in select * from jsonb_array_elements(p->'regions') loop
      if coalesce(g->>'code', '') !~ '^[a-z0-9]{1,12}$' or g->>'code' = any (v_codes) or length(trim(coalesce(g->>'name', ''))) not between 1 and 60 then
        raise exception 'Each price tier needs its own short code and a name';
      end if;
      if not app.premium_currency_ok(coalesce(g->>'currency', '')) then raise exception '% isn''t a currency the app can charge in', coalesce(g->>'currency', 'That'); end if;
      if coalesce(g->>'month', '') !~ '^\d{1,6}(\.\d{1,2})?$' or coalesce(g->>'year', '') !~ '^\d{1,6}(\.\d{1,2})?$' then
        raise exception 'Give % a monthly and a yearly price', trim(g->>'name');
      end if;
      for c in select upper(trim(x)) from jsonb_array_elements_text(case when jsonb_typeof(g->'countries') = 'array' then g->'countries' else '[]'::jsonb end) x loop
        if c = '*' then v_rest := true; continue; end if;
        if c !~ '^[A-Z]{2}$' then raise exception '% isn''t a two-letter country code', c; end if;
        if c = 'IN' then raise exception 'India uses the lengths above, not a tier'; end if;
        if c = any (v_seen) then raise exception '% is in two tiers', c; end if;
        v_seen := v_seen || c;
      end loop;
      v_codes := v_codes || (g->>'code');
      v_regions := v_regions || jsonb_build_array(jsonb_build_object('code', g->>'code', 'name', trim(g->>'name'), 'currency', g->>'currency',
        'month', (g->>'month')::numeric, 'year', (g->>'year')::numeric,
        'countries', (select coalesce(jsonb_agg(distinct upper(trim(x))), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(g->'countries') = 'array' then g->'countries' else '[]'::jsonb end) x where trim(x) <> '')));
    end loop;
    if jsonb_array_length(v_regions) = 0 then raise exception 'Keep at least one price tier'; end if;
    if not v_rest then raise exception 'Put * in one tier''s countries, for every country not listed'; end if;
  else
    v_regions := cur->'regions';
  end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{premium}',
    jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, (cur->>'enabled')::boolean), 'worldwide', coalesce((p->>'worldwide')::boolean, (cur->>'worldwide')::boolean),
      'terms', v_terms, 'regions', v_regions)) where id = p_studio;
  return public.premium_admin(p_studio);
end $$;
revoke all on function public.premium_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.premium_settings_save(uuid, jsonb) to authenticated;

-- The 66-Day Hybrid Challenge -------------------------------------------------------------------------------------------------
create table if not exists public.challenge_runs (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  code text not null check (code ~ '^[a-z0-9_]{2,30}$'),
  started_on date not null,
  done jsonb not null default '{}'::jsonb,          -- {"1": "2026-12-13T07:10:00+05:30", ...}
  habits jsonb not null default '{}'::jsonb,        -- {"2026-12-13": ["walk", "cold_shower"], ...}
  maxes jsonb not null default '{}'::jsonb,         -- {"squat": 100, "snatch": 60, "clean": 80, "squat_retest": 110}
  days_done int not null default 0,
  last_done_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (member_id, code)
);
create index if not exists challenge_runs_studio_idx on public.challenge_runs (studio_id, code, last_done_at desc);
alter table public.challenge_runs enable row level security;
revoke all on public.challenge_runs from anon, authenticated;

-- What each challenge has: its days and daily habits.
create or replace function app.challenge_info(p_code text)
returns jsonb language sql immutable as $$
  select case p_code when 'hybrid66' then '{"total": 66, "habits": ["no_processed", "walk", "cold_shower"], "maxes": ["squat", "snatch", "clean", "squat_retest"]}'::jsonb end;
$$;

create or replace function app.challenge_view(r public.challenge_runs)
returns jsonb language sql stable as $$
  select case when r.id is null then null else jsonb_build_object('code', r.code, 'started_on', r.started_on, 'done', r.done, 'habits', r.habits, 'maxes', r.maxes,
    'days_done', r.days_done, 'last_done_at', r.last_done_at, 'finished_at', r.finished_at,
    'next', (select min(d) from generate_series(1, (app.challenge_info(r.code)->>'total')::int) d where not r.done ? d::text)) end;
$$;

-- Their run, or null when they haven't started.
create or replace function public.my_challenge(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs;
begin
  if m.id is null or app.challenge_info(p_code) is null then return null; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code;
  return app.challenge_view(r);
end $$;

-- Start (or start again from Day 1: the days and habits clear, the maxes stay).
create or replace function public.my_challenge_start(p_code text, p_today date default null, p_again boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_day date := coalesce(p_today, current_date);
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if app.challenge_info(p_code) is null then raise exception 'There''s no such challenge'; end if;
  if v_day not between current_date - 1 and current_date + 1 then v_day := current_date; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code;
  if r.id is null then
    insert into public.challenge_runs (studio_id, member_id, code, started_on) values (m.studio_id, m.id, p_code, v_day) returning * into r;
  elsif p_again then
    update public.challenge_runs set started_on = v_day, done = '{}'::jsonb, habits = '{}'::jsonb, days_done = 0, last_done_at = null, finished_at = null, updated_at = now()
    where id = r.id returning * into r;
  end if;
  return app.challenge_view(r);
end $$;

-- A day done (or not done after all). The last one finishes the challenge.
create or replace function public.my_challenge_day(p_code text, p_day int, p_done boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_total int := (app.challenge_info(p_code)->>'total')::int; v_done jsonb;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  if p_day is null or p_day not between 1 and v_total then raise exception 'Choose a day from 1 to %', v_total; end if;
  v_done := case when p_done then r.done || jsonb_build_object(p_day::text, coalesce(r.done->>p_day::text, now()::text)) else r.done - p_day::text end;
  update public.challenge_runs set done = v_done, days_done = (select count(*) from jsonb_object_keys(v_done)),
    last_done_at = case when p_done then now() else last_done_at end,
    finished_at = case when (select count(*) from jsonb_object_keys(v_done)) >= v_total then coalesce(finished_at, now()) else null end,
    updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

-- A daily habit ticked or unticked, for their today (or the day before: time zones).
create or replace function public.my_challenge_habit(p_code text, p_date date, p_habit text, p_on boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_key text; v_list jsonb;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if not coalesce(app.challenge_info(p_code)->'habits' ? p_habit, false) then raise exception 'There''s no such habit'; end if;
  if p_date is null or p_date not between current_date - 2 and current_date + 1 then raise exception 'Tick today''s habits'; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  v_key := p_date::text;
  v_list := coalesce(r.habits->v_key, '[]'::jsonb) - p_habit;
  if p_on then v_list := v_list || to_jsonb(p_habit); end if;
  update public.challenge_runs set habits = case when jsonb_array_length(v_list) = 0 then habits - v_key else habits || jsonb_build_object(v_key, v_list) end, updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

-- A 1-rep max (kg) for the loads: back squat, snatch, clean, and the back squat retest on Day 65. Null clears it.
create or replace function public.my_challenge_max(p_code text, p_lift text, p_kg numeric)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if not coalesce(app.challenge_info(p_code)->'maxes' ? p_lift, false) then raise exception 'There''s no such lift'; end if;
  if p_kg is not null and (p_kg < 1 or p_kg > 500) then raise exception 'Enter kilograms between 1 and 500'; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  update public.challenge_runs set maxes = case when p_kg is null then maxes - p_lift else maxes || jsonb_build_object(p_lift, trim_scale(round(p_kg, 1))) end, updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

revoke all on function public.my_challenge(text), public.my_challenge_start(text, date, boolean), public.my_challenge_day(text, int, boolean),
  public.my_challenge_habit(text, date, text, boolean), public.my_challenge_max(text, text, numeric) from public, anon;
grant execute on function public.my_challenge(text), public.my_challenge_start(text, date, boolean), public.my_challenge_day(text, int, boolean),
  public.my_challenge_habit(text, date, text, boolean), public.my_challenge_max(text, text, numeric) to authenticated;
revoke all on function app.challenge_view(public.challenge_runs) from public, anon, authenticated;

-- The team: who started, who's active this week, who finished, and the latest runs.
create or replace function public.challenge_stats(p_studio uuid, p_code text default 'hybrid66')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Staff only'; end if;
  return jsonb_build_object(
    'started', (select count(*) from public.challenge_runs c where c.studio_id = p_studio and c.code = p_code),
    'active_week', (select count(*) from public.challenge_runs c where c.studio_id = p_studio and c.code = p_code and c.last_done_at > now() - interval '7 days'),
    'finished', (select count(*) from public.challenge_runs c where c.studio_id = p_studio and c.code = p_code and c.finished_at is not null),
    'app_members', (select count(*) from public.challenge_runs c join public.members m on m.id = c.member_id where c.studio_id = p_studio and c.code = p_code and m.app_only),
    'rows', coalesce((select jsonb_agg(z) from (
      select jsonb_build_object('member_id', c.member_id, 'name', m.full_name, 'code', m.member_code, 'app_only', m.app_only, 'country', coalesce(m.app_country, 'IN'),
        'started_on', c.started_on, 'days_done', c.days_done, 'last_done_at', c.last_done_at, 'finished_at', c.finished_at) z
      from public.challenge_runs c join public.members m on m.id = c.member_id
      where c.studio_id = p_studio and c.code = p_code and m.deleted_at is null
      order by coalesce(c.last_done_at, c.created_at) desc limit 100) q), '[]'::jsonb));
end $$;
revoke all on function public.challenge_stats(uuid, text) from public, anon;
grant execute on function public.challenge_stats(uuid, text) to authenticated;
$u20261213000074$;
  insert into app.schema_migrations (version) values ('20261213000074_hybrid_challenge');
end $bu20261213000074$;

-- ===== 20261213000075_challenges_premium =====
do $bu20261213000075$ begin
  if exists (select 1 from app.schema_migrations where version = '20261213000075_challenges_premium') then raise notice 'already has 20261213000075_challenges_premium'; return; end if;
  execute $u20261213000075$
-- Part 61: Challenges › 66 Days Challenge, with App Premium (owner, 13 Dec 2026).
-- * The member app's Challenges page gets a "66 Days Challenge" folder. Inside: 66 days of habits (three daily habits,
--   one each for training, health and mindset, ticked off every day) and the 66-day workout plans (the hybrid plan).
-- * Both need App Premium (or a coaching plan): the day-by-day plan is kept here, not in the app's download, and is
--   sent only to members who have it. Everyone else sees the outline and is offered App Premium.
-- * A daily reminder at the time the member picks (a notice in the app) when today's habits aren't all ticked.

-- Who has the 66 Days Challenge: App Premium or a coaching plan.
create or replace function app.has_premium(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(app.member_tier(p_member) in ('premium', 'coaching'), false);
$$;
revoke all on function app.has_premium(uuid) from public, anon, authenticated;

-- The plans, day by day (written by scripts/make-challenge-66.py, part 61's data migration).
create table if not exists public.challenge_programs (
  code text primary key check (code ~ '^[a-z0-9_]{2,30}$'),
  name text not null,
  total int not null check (total between 1 and 400),
  data jsonb not null,
  sort int not null default 0,
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.challenge_programs enable row level security;
revoke all on public.challenge_programs from anon, authenticated;

-- A plan for the member: the outline for everyone, every day in full with App Premium.
create or replace function public.challenge_program(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); p public.challenge_programs; v_ok boolean;
begin
  if m.id is null then return null; end if;
  select * into p from public.challenge_programs where code = p_code and active;
  if p.code is null then return null; end if;
  v_ok := app.has_premium(m.id);
  return jsonb_build_object('code', p.code, 'name', p.name, 'total', p.total, 'locked', not v_ok,
    'habits', coalesce(p.data->'habits', '[]'::jsonb), 'outline', coalesce(p.data->'outline', '[]'::jsonb),
    'days', case when v_ok then coalesce(p.data->'days', '[]'::jsonb) else '[]'::jsonb end);
end $$;

-- The plans in the folder, with whether the member has started each.
create or replace function public.challenge_folder()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then return null; end if;
  return jsonb_build_object('locked', not app.has_premium(m.id),
    'plans', coalesce((select jsonb_agg(jsonb_build_object('code', p.code, 'name', p.name, 'total', p.total, 'lead', p.data->'lead',
        'days_done', r.days_done, 'started', r.id is not null, 'finished', r.finished_at is not null) order by p.sort, p.code)
      from public.challenge_programs p left join public.challenge_runs r on r.member_id = m.id and r.code = p.code where p.active), '[]'::jsonb));
end $$;
revoke all on function public.challenge_program(text), public.challenge_folder() from public, anon;
grant execute on function public.challenge_program(text), public.challenge_folder() to authenticated;

-- The plan's progress needs App Premium (reading what's been done doesn't).
create or replace function app.require_premium(p_member uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.has_premium(p_member) then raise exception 'The 66 Days Challenge is part of App Premium.' using errcode = 'P0001', hint = 'premium'; end if;
end $$;
revoke all on function app.require_premium(uuid) from public, anon, authenticated;

create or replace function public.my_challenge_start(p_code text, p_today date default null, p_again boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_day date := coalesce(p_today, current_date);
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if app.challenge_info(p_code) is null then raise exception 'There''s no such challenge'; end if;
  perform app.require_premium(m.id);
  if v_day not between current_date - 1 and current_date + 1 then v_day := current_date; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code;
  if r.id is null then
    insert into public.challenge_runs (studio_id, member_id, code, started_on) values (m.studio_id, m.id, p_code, v_day) returning * into r;
  elsif p_again then
    update public.challenge_runs set started_on = v_day, done = '{}'::jsonb, habits = '{}'::jsonb, days_done = 0, last_done_at = null, finished_at = null, updated_at = now()
    where id = r.id returning * into r;
  end if;
  return app.challenge_view(r);
end $$;

create or replace function public.my_challenge_day(p_code text, p_day int, p_done boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_total int := (app.challenge_info(p_code)->>'total')::int; v_done jsonb;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  perform app.require_premium(m.id);
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  if p_day is null or p_day not between 1 and v_total then raise exception 'Choose a day from 1 to %', v_total; end if;
  v_done := case when p_done then r.done || jsonb_build_object(p_day::text, coalesce(r.done->>p_day::text, now()::text)) else r.done - p_day::text end;
  update public.challenge_runs set done = v_done, days_done = (select count(*) from jsonb_object_keys(v_done)),
    last_done_at = case when p_done then now() else last_done_at end,
    finished_at = case when (select count(*) from jsonb_object_keys(v_done)) >= v_total then coalesce(finished_at, now()) else null end,
    updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

create or replace function public.my_challenge_habit(p_code text, p_date date, p_habit text, p_on boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_key text; v_list jsonb;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  perform app.require_premium(m.id);
  if not coalesce(app.challenge_info(p_code)->'habits' ? p_habit, false) then raise exception 'There''s no such habit'; end if;
  if p_date is null or p_date not between current_date - 2 and current_date + 1 then raise exception 'Tick today''s habits'; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  v_key := p_date::text;
  v_list := coalesce(r.habits->v_key, '[]'::jsonb) - p_habit;
  if p_on then v_list := v_list || to_jsonb(p_habit); end if;
  update public.challenge_runs set habits = case when jsonb_array_length(v_list) = 0 then habits - v_key else habits || jsonb_build_object(v_key, v_list) end, updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

create or replace function public.my_challenge_max(p_code text, p_lift text, p_kg numeric)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  perform app.require_premium(m.id);
  if not coalesce(app.challenge_info(p_code)->'maxes' ? p_lift, false) then raise exception 'There''s no such lift'; end if;
  if p_kg is not null and (p_kg < 1 or p_kg > 500) then raise exception 'Enter kilograms between 1 and 500'; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  update public.challenge_runs set maxes = case when p_kg is null then maxes - p_lift else maxes || jsonb_build_object(p_lift, trim_scale(round(p_kg, 1))) end, updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

-- 66 days of habits -----------------------------------------------------------------------------------------------------------
alter table public.challenge_runs add column if not exists picks jsonb;          -- ["walk_work", "protein_goal", "prayer"]
alter table public.challenge_runs add column if not exists remind_at time;
alter table public.challenge_runs add column if not exists tz text;
alter table public.challenge_runs add column if not exists reminded_on date;

create or replace function app.challenge_info(p_code text)
returns jsonb language sql immutable as $$
  select case p_code
    when 'hybrid66' then '{"total": 66, "habits": ["no_processed", "walk", "cold_shower"], "maxes": ["squat", "snatch", "clean", "squat_retest"]}'::jsonb
    when 'habits66' then '{"total": 66, "habits": [], "maxes": []}'::jsonb end;
$$;

-- Today where the member is (their phone's time zone), so a habit ticks on their own day.
create or replace function app.local_today(p_tz text)
returns date language plpgsql stable set search_path = '' as $$
begin
  return (now() at time zone coalesce(nullif(p_tz, ''), 'Asia/Kolkata'))::date;
exception when others then return (now() at time zone 'Asia/Kolkata')::date;
end $$;

create or replace function app.habits66_view(r public.challenge_runs)
returns jsonb language sql stable set search_path = '' as $$
  select case when r.id is null then null else jsonb_build_object('started_on', r.started_on, 'picks', coalesce(r.picks, '[]'::jsonb), 'ticks', r.habits,
    'days_done', r.days_done, 'remind_at', to_char(r.remind_at, 'HH24:MI'), 'tz', r.tz, 'finished_at', r.finished_at,
    'today', app.local_today(r.tz), 'day', least(66, greatest(1, app.local_today(r.tz) - r.started_on + 1)),
    'over', app.local_today(r.tz) - r.started_on + 1 > 66) end;
$$;
revoke all on function app.habits66_view(public.challenge_runs) from public, anon, authenticated;

create or replace function public.my_habits66()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs;
begin
  if m.id is null then return null; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = 'habits66';
  return app.habits66_view(r);
end $$;

-- Join with three habits, one in each area (the catalogue is app.habit_catalog(), from part 61's data migration).
create or replace function public.my_habits66_join(p_picks text[], p_tz text default null, p_again boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; cat jsonb := app.habit_catalog(); v_tz text := nullif(left(trim(coalesce(p_tz, '')), 60), '');
  v_areas text[];
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  perform app.require_premium(m.id);
  if p_picks is null or cardinality(p_picks) <> 3 or (select count(distinct x) from unnest(p_picks) x) <> 3 then raise exception 'Choose three habits, one in each area'; end if;
  if exists (select 1 from unnest(p_picks) x where not cat ? x) then raise exception 'Choose habits from the list'; end if;
  select array_agg(distinct cat->>x) into v_areas from unnest(p_picks) x;
  if cardinality(v_areas) <> 3 then raise exception 'Choose one habit for training, one for health and one for mindset'; end if;
  if v_tz is not null then begin perform now() at time zone v_tz; exception when others then v_tz := null; end; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = 'habits66' for update;
  if r.id is null then
    insert into public.challenge_runs (studio_id, member_id, code, started_on, picks, tz)
    values (m.studio_id, m.id, 'habits66', app.local_today(v_tz), to_jsonb(p_picks), v_tz) returning * into r;
  elsif p_again or app.local_today(r.tz) - r.started_on + 1 > 66 then
    update public.challenge_runs set started_on = app.local_today(coalesce(v_tz, r.tz)), picks = to_jsonb(p_picks), tz = coalesce(v_tz, r.tz), habits = '{}'::jsonb,
      days_done = 0, last_done_at = null, finished_at = null, reminded_on = null, updated_at = now()
    where id = r.id returning * into r;
  else
    raise exception 'You''re already on the 66 Days Challenge. Start again to choose new habits.';
  end if;
  return app.habits66_view(r);
end $$;

-- A habit ticked or unticked, for today or yesterday on their phone. A day with all three counts.
create or replace function public.my_habits66_tick(p_date date, p_habit text, p_on boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_today date; v_key text; v_list jsonb; v_ticks jsonb; v_full int;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  perform app.require_premium(m.id);
  select * into r from public.challenge_runs where member_id = m.id and code = 'habits66' for update;
  if r.id is null then raise exception 'Join the 66 Days Challenge first'; end if;
  if not coalesce(r.picks ? p_habit, false) then raise exception 'That isn''t one of your habits'; end if;
  v_today := app.local_today(r.tz);
  if p_date is null or p_date not between greatest(v_today - 1, r.started_on) and v_today or p_date > r.started_on + 65 then
    raise exception 'Tick today''s habits (or yesterday''s)';
  end if;
  v_key := p_date::text;
  v_list := coalesce(r.habits->v_key, '[]'::jsonb) - p_habit;
  if p_on then v_list := v_list || to_jsonb(p_habit); end if;
  v_ticks := case when jsonb_array_length(v_list) = 0 then r.habits - v_key else r.habits || jsonb_build_object(v_key, v_list) end;
  select count(*) into v_full from jsonb_each(v_ticks) e
  where (select count(*) from jsonb_array_elements_text(e.value) h where r.picks ? h) >= jsonb_array_length(r.picks);
  update public.challenge_runs set habits = v_ticks, days_done = v_full,
    last_done_at = case when p_on then now() else last_done_at end,
    finished_at = case when p_date = r.started_on + 65 and jsonb_array_length(v_list) >= jsonb_array_length(r.picks) then coalesce(finished_at, now()) else finished_at end,
    updated_at = now()
  where id = r.id returning * into r;
  return app.habits66_view(r);
end $$;

-- The daily reminder: a time on their phone, or null for none.
create or replace function public.my_habits66_remind(p_time text, p_tz text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_tz text := nullif(left(trim(coalesce(p_tz, '')), 60), '');
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if p_time is not null and p_time !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'Choose a time like 21:00'; end if;
  if v_tz is not null then begin perform now() at time zone v_tz; exception when others then v_tz := null; end; end if;
  update public.challenge_runs set remind_at = p_time::time, tz = coalesce(v_tz, tz), updated_at = now()
  where member_id = m.id and code = 'habits66' returning * into r;
  if r.id is null then raise exception 'Join the 66 Days Challenge first'; end if;
  return app.habits66_view(r);
end $$;

revoke all on function public.my_habits66(), public.my_habits66_join(text[], text, boolean), public.my_habits66_tick(date, text, boolean),
  public.my_habits66_remind(text, text) from public, anon;
grant execute on function public.my_habits66(), public.my_habits66_join(text[], text, boolean), public.my_habits66_tick(date, text, boolean),
  public.my_habits66_remind(text, text) to authenticated;

-- Every 15 minutes: members whose reminder time has come and who haven't ticked all of today's habits get one notice a day.
create or replace function app.run_habit_reminders()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r public.challenge_runs; v_n int := 0; v_today date; v_now time;
begin
  for r in select * from public.challenge_runs c where c.code = 'habits66' and c.remind_at is not null and c.finished_at is null limit 5000 loop
    v_today := app.local_today(r.tz);
    begin v_now := (now() at time zone coalesce(nullif(r.tz, ''), 'Asia/Kolkata'))::time; exception when others then v_now := (now() at time zone 'Asia/Kolkata')::time; end;
    continue when v_today - r.started_on + 1 > 66 or r.reminded_on is not distinct from v_today or v_now < r.remind_at;
    continue when (select count(*) from jsonb_array_elements_text(coalesce(r.habits->v_today::text, '[]'::jsonb)) h where r.picks ? h) >= jsonb_array_length(coalesce(r.picks, '[]'::jsonb));
    continue when not app.has_premium(r.member_id);
    insert into public.notifications (studio_id, member_id, title, body)
    values (r.studio_id, r.member_id, 'Day ' || (v_today - r.started_on + 1) || ' of 66', 'Tick off today''s three habits to keep your run going.');
    update public.challenge_runs set reminded_on = v_today where id = r.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function app.run_habit_reminders() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-habits66';
      perform cron.schedule('shaan-habits66', '*/15 * * * *', 'select app.run_habit_reminders()');
    exception when others then raise notice 'Habit reminders not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;
$u20261213000075$;
  insert into app.schema_migrations (version) values ('20261213000075_challenges_premium');
end $bu20261213000075$;

-- ===== 20261213000076_challenge_content =====
do $bu20261213000076$ begin
  if exists (select 1 from app.schema_migrations where version = '20261213000076_challenge_content') then raise notice 'already has 20261213000076_challenge_content'; return; end if;
  execute $u20261213000076$
-- Part 61's content (written by scripts/make-challenge-66.py; change it there and run it again).
-- * The 66-day hybrid plan, day by day: sent only to members with App Premium (public.challenge_program).
-- * The habits a member can choose for 66 days of habits, by area (training, health, mindset).

create or replace function app.habit_catalog()
returns jsonb language sql immutable as $cat$ select '{"strength":"training","cardio":"training","walk30":"training","walk_work":"training","steps10k":"training","run20":"training","mobility10":"training","stretch":"training","workout":"training","stairs":"training","sun_salute":"training","new_sport":"training","water2":"health","water3":"health","water_wake":"health","protein_goal":"health","protein_meal":"health","veg_meal":"health","five_a_day":"health","no_processed":"health","no_sugar":"health","no_fried":"health","home_food":"health","calories":"health","log_food":"health","tea_cut":"health","no_alcohol":"health","no_smoking":"health","sleep8":"health","bed_same":"health","cold_shower":"health","supplements":"health","gratitude":"mindset","journal":"mindset","meditate10":"mindset","breathwork":"mindset","read10":"mindset","no_phone_bed":"mindset","social_limit":"mindset","sunlight":"mindset","outdoors":"mindset","prayer":"mindset","learn":"mindset","kindness":"mindset","family":"mindset","wake_early":"mindset","make_bed":"mindset","quiet":"mindset"}'::jsonb $cat$;

insert into public.challenge_programs (code, name, total, sort, data)
values ('hybrid66', '66-Day Hybrid Challenge', 66, 1, $plan${"habits":[{"code":"no_processed","name":"No processed food"},{"code":"walk","name":"Walk before work"},{"code":"cold_shower","name":"Cold shower"}],"lead":"snatch","outline":[{"d":1,"k":"push","sub":"DB Military Press, Chest Press Machine","lead":"dumbbell-shoulder-press","t":"Upper push"},{"d":2,"k":"squat","sub":"Back Squat, Barbell Reverse Lunge","lead":"back-squat"},{"d":3,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":4,"k":"olympic","sub":"Snatch, Snatch Pull","lead":"snatch"},{"d":5,"k":"legs","sub":"Leg Extensions, Leg Press","lead":"leg-extension"},{"d":6,"k":"wod","sub":"Pull-Ups, Banded Pull-Ups","lead":"pull-up"},{"d":7,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":8,"k":"push","sub":"Seated Arnold Press, Lateral Raise","lead":"lateral-raise"},{"d":9,"k":"squat","sub":"Back Squat, Bulgarian Split Squat","lead":"back-squat"},{"d":10,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":11,"k":"olympic","sub":"Clean, Clean Pull","lead":"power-clean"},{"d":12,"k":"legs","sub":"Front Squat, Barbell RDL","lead":"front-squat"},{"d":13,"k":"wod","sub":"Lat Pulldown, Close-Grip Seated Row","lead":"lat-pulldown"},{"d":14,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":15,"k":"push","sub":"DB Shoulder Press, DB Incline Chest Press","lead":"dumbbell-shoulder-press"},{"d":16,"k":"squat","sub":"Back Squat, Lying Hamstring Curl","lead":"back-squat"},{"d":17,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":18,"k":"olympic","sub":"Snatch-Grip Deadlift + Snatch + Hang Snatch, Deficit Snatch Pull","lead":"rowing-machine"},{"d":19,"k":"legs","sub":"Pendulum Squats, Weighted Walking Lunges","lead":"walking-lunge"},{"d":20,"k":"wod","sub":"Pull-Ups, Straight-Arm Pulldown","lead":"pull-up"},{"d":21,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":22,"k":"push","sub":"DB Seated Shoulder Press, Lateral Raise","lead":"dumbbell-shoulder-press"},{"d":23,"k":"squat","sub":"Back Squat, Quad Extension","lead":"back-squat"},{"d":24,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":25,"k":"olympic","sub":"Deadlift + Clean + Hang Clean, Deficit Clean Pull","lead":"double-under"},{"d":26,"k":"legs","sub":"Barbell Front Squat, Alternating Lateral Lunge","lead":"front-squat"},{"d":27,"k":"wod","sub":"Barbell Bent-Over Row, Lat Pulldown","lead":"barbell-row"},{"d":28,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":29,"k":"push","sub":"Standing Arnold Press, DB Chest Press","lead":"dumbbell-bench-press"},{"d":30,"k":"squat","sub":"Paused Back Squat, Goblet Squat (heavy, wide stance)","lead":"back-squat"},{"d":31,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":32,"k":"olympic","sub":"Squat Snatch, Band-Assisted Squat Jumps","lead":"snatch"},{"d":33,"k":"legs","sub":"Leg Press (heavy), Hip Thrust","lead":"leg-press"},{"d":34,"k":"wod","sub":"Lat Pulldown, Close-Grip Seated Row","lead":"lat-pulldown"},{"d":35,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":36,"k":"push","sub":"Lateral Raises, Seated Shoulder Press","lead":"lateral-raise"},{"d":37,"k":"squat","sub":"Box Squat, Quad Extension","lead":"back-squat"},{"d":38,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":39,"k":"olympic","sub":"Hip Clean, Clean + Power Clean + Front Squat","lead":"toes-to-bar"},{"d":40,"k":"legs","sub":"Heel-Elevated Back Squat, Goblet Squat","lead":"back-squat"},{"d":41,"k":"wod","sub":"Weighted Pull-Ups, Pull-Ups","lead":"pull-up"},{"d":42,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":43,"k":"push","sub":"Plate-Loaded Fly, Plate-Loaded Seated Chest Press","lead":"chest-press-machine"},{"d":44,"k":"squat","sub":"Back Squat, Sled Push (heavy)","lead":"back-squat"},{"d":45,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":46,"k":"olympic","sub":"Power Snatch, Snatch Pull","lead":"snatch"},{"d":47,"k":"legs","sub":"Barbell Front Squat, Alternating Lateral Lunge","lead":"front-squat"},{"d":48,"k":"wod","sub":"Close-Grip Seated Row, Chest-Supported Row","lead":"seated-cable-row"},{"d":49,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":50,"k":"push","sub":"Pec Deck, Standing Single-Arm Lateral Raise","lead":"pec-deck"},{"d":51,"k":"squat","sub":"Speed Squats, Barbell Split Squat","lead":"back-squat"},{"d":52,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":53,"k":"olympic","sub":"Hang Clean + Front Squat, Clean Pull","lead":"hang-power-clean"},{"d":54,"k":"legs","sub":"Heel-Elevated Back Squat, Goblet Squat","lead":"back-squat"},{"d":55,"k":"wod","sub":"Deadlift, T-Bar Row","lead":"deadlift"},{"d":56,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":57,"k":"push","sub":"Incline Barbell Press, Dumbbell Bench Press","lead":"incline-barbell-press"},{"d":58,"k":"squat","sub":"Back Squat, Bulgarian Split Squat","lead":"back-squat"},{"d":59,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":60,"k":"olympic","sub":"Snatch, Power Snatch","lead":"snatch"},{"d":61,"k":"legs","sub":"Leg Extension, Front Squat","lead":"leg-extension"},{"d":62,"k":"wod","sub":"Chest-Supported Single-Arm Row, Pull-Ups","lead":"pull-up"},{"d":63,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":64,"k":"push","sub":"Incline Press, Pec Deck","lead":"incline-barbell-press"},{"d":65,"k":"squat","sub":"Back Squat, Cal Bike","lead":"back-squat"},{"d":66,"k":"olympic","sub":"Hang Clean (2-second pause above the knee), Push Press + Push Jerk","lead":"hang-power-clean"}],"days":[{"d":1,"k":"push","b":[{"c":"strength","x":[{"n":"DB Military Press","p":"3 × 8–10","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"Chest Press Machine","p":"3 × 12–15","rest":"Rest 90 s","id":"chest-press-machine","log":1}]},{"c":"superset","x":[{"n":"DB Bench Press","q":"8","id":"dumbbell-bench-press"},{"n":"Plate Deficit Push-Ups","q":"8","id":"push-up"}],"f":"3 sets","r":"Rest 2–3 min"},{"c":"accessories","x":[{"n":"Hammer Curls","p":"3 × 12","rest":"Rest 90 s","id":"hammer-curl","log":1},{"n":"Lateral Raises","p":"3 × 8","rest":"Rest 90 s","id":"lateral-raise","log":1}]}],"t":"Upper push"},{"d":2,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"test","x":[{"n":"Back Squat","p":"Work up to your 1-rep max","id":"back-squat","log":1,"test":"squat"}],"note":"Test your 1RM back squat"},{"c":"backoff","x":[{"n":"Back Squat","p":"1 × 4","id":"back-squat","pct":[50],"lift":"squat","log":1},{"n":"Back Squat","p":"1 × 4","id":"back-squat","pct":[65],"lift":"squat"},{"n":"Back Squat","p":"1 × 4","id":"back-squat","pct":[75],"lift":"squat"}],"r":"Rest 2 min between sets"},{"c":"strength","x":[{"n":"Barbell Reverse Lunge","p":"3 × 8","rest":"Rest 2 min","id":"reverse-lunge","log":1}]},{"c":"metcon","x":[{"n":"Dual DB Step-Overs","q":"5"},{"n":"Dual DB Devil Press","q":"5","id":"devil-press"},{"n":"Box Jump-Overs","q":"10","id":"box-jump","easy":"Easier: step over the box"}],"f":"2 × 7-min AMRAP","r":"Rest 3 min between rounds"}]},{"d":3,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":4,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Snatch","p":"EMOM 10 min: 3 reps","id":"snatch","pct":[75],"lift":"snatch","note":"RPE 7 or 75%","log":1},{"n":"Snatch Pull","p":"EMOM 10 min: 3 reps","pct":[95],"lift":"snatch","note":"RPE 9 or 95%","log":1}],"t":"Snatch work"},{"c":"wod","x":[{"n":"Thrusters @ 30 kg","q":"6","id":"thruster"},{"n":"Toes-to-Bar","q":"8","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Double Unders","q":"30","id":"double-under","easy":"Easier: twice as many single unders"}],"f":"AMRAP 20 min"}]},{"d":5,"k":"legs","b":[{"c":"strength","x":[{"n":"Leg Extensions","p":"3 × 12","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"Leg Press","p":"3 × 8","rest":"Rest 90 s","id":"leg-press","log":1},{"n":"Barbell Lunge","p":"3 × 10","rest":"Rest 90 s","id":"forward-lunge","log":1},{"n":"Smith Machine Front Squat","p":"3 × 10","rest":"Rest 90 s","id":"front-squat","log":1},{"n":"Sissy Squats","p":"3 × 12","rest":"Rest 90 s","log":1}]}]},{"d":6,"k":"wod","b":[{"c":"strength","x":[{"n":"Pull-Ups","p":"5 × 5","rest":"Rest 90 s","id":"pull-up","log":1},{"n":"Banded Pull-Ups","p":"3 sets, as many reps as you can","rest":"Rest 90 s","id":"assisted-pull-up","log":1}]},{"c":"metcon","x":[{"n":"Double Unders","q":"50–40–30–20–10","id":"double-under","easy":"Easier: twice as many single unders"},{"n":"Ring Muscle-Ups","q":"10–8–6–4–2","easy":"Easier: jumping muscle-ups from a box, or 1 pull-up + 1 ring dip for each rep"}],"f":"For time"}]},{"d":7,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":8,"k":"push","b":[{"c":"strength","x":[{"n":"Seated Arnold Press","p":"6 × 3","rest":"Rest 90 s","log":1},{"n":"Lateral Raise","p":"4 × 8","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"DB Incline Chest Press","p":"3 × 8","rest":"Rest 90 s","id":"incline-dumbbell-press","log":1},{"n":"Cable Front Raise","p":"2 × 10","rest":"Rest 90 s","id":"front-raise","log":1},{"n":"Overhead Tricep Extension","p":"2 × 10","rest":"Rest 90 s","id":"overhead-triceps-extension","log":1}]}]},{"d":9,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Back Squat","p":"4 × 8","id":"back-squat","pct":[65,70],"lift":"squat","log":1},{"n":"Bulgarian Split Squat","p":"3 × 8 each leg","id":"bulgarian-split-squat","log":1}]},{"c":"metcon","x":[{"n":"Ski or Bike","q":"500 m","id":"ski-erg"},{"n":"DB Box Step-Ups","q":"20","id":"step-up"}],"f":"4 rounds"},{"c":"accessories","x":[{"n":"Banded Good Mornings","q":"20","id":"good-morning"},{"n":"Deficit Calf Raises","q":"20","id":"calf-raise"}],"f":"2 rounds"}]},{"d":10,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":11,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Clean","p":"EMOM 10 min: 3 reps","id":"power-clean","pct":[70],"lift":"clean","note":"RPE 7 or 70%","log":1},{"n":"Clean Pull","p":"EMOM 10 min: 1 rep","pct":[95],"lift":"clean","note":"RPE 9 or 95%","log":1}],"t":"Clean work"},{"c":"wod","x":[{"n":"Deadlifts @ 45 kg","q":"3","id":"deadlift"},{"n":"Hang Cleans","q":"6","id":"hang-power-clean"},{"n":"Push Jerks","q":"3"}],"t":"WOD part A","f":"5 rounds for time","r":"Rest 2 min"},{"c":"wod","x":[{"n":"Cal Row","q":"12","id":"rowing-machine"},{"n":"Burpees Over the Rower","q":"8","id":"burpee"}],"t":"WOD part B","f":"AMRAP 5 min","r":"Rest 2 min"},{"c":"wod","x":[{"n":"Box Jumps","q":"8","id":"box-jump"},{"n":"DB Devil Press","q":"4","id":"devil-press"}],"t":"WOD part C","f":"AMRAP 5 min"}]},{"d":12,"k":"legs","b":[{"c":"strength","x":[{"n":"Front Squat","p":"4 × 12","rest":"Rest 2 min","id":"front-squat","log":1},{"n":"Barbell RDL","p":"4 × 12","rest":"Rest 2 min","id":"romanian-deadlift","log":1},{"n":"Single-Leg Calf Raise","p":"3 × 15 each side","rest":"Rest 2 min","id":"calf-raise","log":1},{"n":"Reverse Lunge","p":"3 × 12 each side","rest":"Rest 2 min","id":"reverse-lunge","log":1}]}]},{"d":13,"k":"wod","b":[{"c":"strength","x":[{"n":"Lat Pulldown","p":"4 × 8","rest":"Rest 90 s","id":"lat-pulldown","log":1},{"n":"Close-Grip Seated Row","p":"3 × 8","rest":"Rest 90 s","id":"seated-cable-row","log":1},{"n":"Kneeling Cable Face Pull","p":"3 × 10","rest":"Rest 90 s","id":"face-pull","log":1}]},{"c":"metcon","x":[{"n":"Handstand Walk","q":"25 ft","easy":"Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"},{"n":"Toes-to-Bar","q":"25","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Handstand Walk","q":"25 ft","easy":"Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"},{"n":"Alternating DB Snatches (15/22.5 kg)","q":"50","id":"dumbbell-snatch"},{"n":"Handstand Walk","q":"25 ft","easy":"Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"},{"n":"Toes-to-Bar","q":"25","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Handstand Walk","q":"25 ft","easy":"Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"}],"f":"For time"}]},{"d":14,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":15,"k":"push","b":[{"c":"strength","x":[{"n":"DB Shoulder Press","p":"4 × 8","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"DB Incline Chest Press","p":"3 × 8","rest":"Rest 90 s","id":"incline-dumbbell-press","log":1},{"n":"DB Lateral Raise","p":"3 × 10","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"Alternating Neutral-Grip Front Raise","p":"3 × 12","rest":"Rest 90 s","id":"front-raise","log":1}]}]},{"d":16,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Back Squat","p":"5 × 3","rest":"Rest 3 min","id":"back-squat","pct":[80],"lift":"squat","log":1},{"n":"Lying Hamstring Curl","p":"3 × 8","rest":"Rest 2 min","id":"lying-leg-curl","log":1}]},{"c":"metcon","x":[{"n":"Wall Balls","q":"150","id":"wall-ball"}],"t":"Karen","f":"For time"},{"c":"accessories","x":[{"n":"Couch Stretch","q":"30 s each side","id":"hip-flexor-stretch"},{"n":"Pigeon Stretch","q":"30 s each side"}],"f":"3 rounds"}]},{"d":17,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":18,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Snatch-Grip Deadlift + Snatch + Hang Snatch","p":"Build to a heavy complex"},{"n":"Snatch-Grip Deadlift + Snatch + Hang Snatch","p":"Then 3 × 3","rest":"Rest 2–3 min","pct":[85],"lift":"snatch","log":1},{"n":"Deficit Snatch Pull","p":"3 × 3","rest":"Rest 2 min","pct":[85],"lift":"snatch","log":1}],"t":"Snatch work"},{"c":"wod","x":[{"n":"Cal Row","q":"15","id":"rowing-machine"},{"n":"Dual DB Clean & Jerks","q":"15"},{"n":"Rope Climbs","q":"3","easy":"Easier: rope pulls from lying to standing"}],"f":"3 rounds for time"}]},{"d":19,"k":"legs","b":[{"c":"strength","x":[{"n":"Pendulum Squats","p":"4 × 10","rest":"Rest 90 s","log":1},{"n":"Weighted Walking Lunges","p":"4 × 24 steps","rest":"Rest 90 s","id":"walking-lunge","log":1},{"n":"45° Leg Press","p":"4 × 10","rest":"Rest 90 s","id":"leg-press","log":1},{"n":"Calf Raises on the Leg Press","p":"4 × 25","rest":"Rest 90 s","id":"calf-raise","log":1},{"n":"Single-Leg Hamstring Curl","p":"4 × 12 each side","rest":"Rest 90 s","id":"lying-leg-curl","log":1},{"n":"Single-Leg Leg Extensions","p":"4 × 12 each side","rest":"Rest 90 s","id":"leg-extension","log":1}]}]},{"d":20,"k":"wod","b":[{"c":"strength","x":[{"n":"Pull-Ups","p":"5 × 5","rest":"Rest 90 s","id":"pull-up","log":1},{"n":"Straight-Arm Pulldown","p":"4 × 12–15","rest":"Rest 60 s","id":"straight-arm-pulldown","log":1},{"n":"Single-Arm Dumbbell Row","p":"4 × 6–8","rest":"Rest 60 s","id":"one-arm-dumbbell-row","log":1},{"n":"T-Bar Row","p":"4 × 6–8","rest":"Rest 60 s","log":1}]},{"c":"metcon","x":[{"n":"Run","q":"1,000 m","id":"run"},{"n":"Burpee Box Jump-Overs","q":"50","id":"burpee","easy":"Easier: a burpee, then step over the box"},{"n":"Bar Muscle-Ups","q":"20","easy":"Easier: chest-to-bar pull-ups, or pull-ups"}],"f":"For time"}]},{"d":21,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":22,"k":"push","b":[{"c":"strength","x":[{"n":"DB Seated Shoulder Press","p":"4 × 8","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"Lateral Raise","p":"2 × 8","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"DB Incline Chest Press","p":"4 × 8","rest":"Rest 90 s","id":"incline-dumbbell-press","log":1},{"n":"Alternating Neutral-Grip Front Raise","p":"3 × 12","rest":"Rest 90 s","id":"front-raise","log":1}]},{"c":"superset","x":[{"n":"Cable Rope Overhead Extension","q":"8","id":"overhead-triceps-extension"},{"n":"Cable Rope Tricep Pushdown","q":"8","id":"triceps-pushdown"}],"f":"3 sets","r":"Rest 2–3 min"}]},{"d":23,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Back Squat","p":"1 × 10","id":"back-squat","pct":[50],"lift":"squat","log":1},{"n":"Back Squat","p":"1 × 8","id":"back-squat","pct":[60],"lift":"squat"},{"n":"Back Squat","p":"1 × 6","id":"back-squat","pct":[70],"lift":"squat"},{"n":"Back Squat","p":"1 × 4","id":"back-squat","pct":[80],"lift":"squat"},{"n":"Back Squat","p":"1 × 2","id":"back-squat","pct":[90],"lift":"squat"}],"t":"Squat pyramid","r":"Rest 2 min between sets"},{"c":"accessories","x":[{"n":"Quad Extension","p":"3 × 8","rest":"Rest 2 min","id":"leg-extension","log":1}]},{"c":"metcon","x":[{"n":"Cal Ski","q":"20","id":"ski-erg"},{"n":"Wall Balls (6/9 kg)","q":"15","id":"wall-ball"},{"n":"Strict Pull-Ups","q":"5","id":"pull-up","easy":"Easier: banded pull-ups or ring rows"}],"f":"4 rounds for time","r":"Rest 60 s between rounds"},{"c":"accessories","x":[{"n":"Single-Leg KB RDL","q":"8 each side","id":"single-leg-rdl"},{"n":"Cossack Squats","q":"8 each side","id":"side-lunge"}],"f":"2 rounds","r":"Rest 2 min"}]},{"d":24,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":25,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Deadlift + Clean + Hang Clean","p":"Build to a heavy complex"},{"n":"Deadlift + Clean + Hang Clean","p":"Then 3 × 3","rest":"Rest 2–3 min","pct":[85],"lift":"clean","log":1},{"n":"Deficit Clean Pull","p":"3 × 5","rest":"Rest 2 min","pct":[85],"lift":"clean","log":1}],"t":"Clean work"},{"c":"wod","x":[{"n":"Double Unders","q":"40","id":"double-under","g":"A","easy":"Easier: twice as many single unders"},{"n":"Chest-to-Bar Pull-Ups","q":"20","id":"pull-up","g":"A","easy":"Easier: pull-ups, or banded pull-ups"},{"n":"Cleans @ 42.5 kg","q":"Max reps","id":"power-clean","g":"A"},{"n":"Double Unders","q":"40","id":"double-under","g":"B","easy":"Easier: twice as many single unders"},{"n":"Toes-to-Bar","q":"20","id":"toes-to-bar","g":"B","easy":"Easier: hanging knee raises"},{"n":"Snatches @ 30 kg","q":"Max reps","id":"snatch","g":"B"}],"f":"2 min on, 1 min off × 8 rounds, A and B in turn"}]},{"d":26,"k":"legs","b":[{"c":"strength","x":[{"n":"Barbell Front Squat","p":"4 × 4","rest":"Rest 90 s","id":"front-squat","log":1},{"n":"Alternating Lateral Lunge","p":"3 × 8 each side","rest":"Rest 90 s","id":"side-lunge","log":1},{"n":"Front-Rack Step-Up","p":"3 × 8 each side","rest":"Rest 90 s","id":"step-up","log":1},{"n":"Dumbbell Walking Lunge","p":"3 × 12 each side","rest":"Rest 90 s","id":"walking-lunge","log":1},{"n":"Seated Calf Raise","p":"3 × 12","rest":"Rest 90 s","id":"seated-calf-raise","log":1}]}]},{"d":27,"k":"wod","b":[{"c":"strength","x":[{"n":"Barbell Bent-Over Row","p":"3 × 8","rest":"Rest 90 s","id":"barbell-row","log":1},{"n":"Lat Pulldown","p":"4 × 6","rest":"Rest 90 s","id":"lat-pulldown","log":1},{"n":"Lying Lat Pullover","p":"3 × 8","rest":"Rest 90 s","log":1},{"n":"Cable Bicep Curl","p":"2 × 10","rest":"Rest 90 s","id":"cable-curl","log":1}]},{"c":"metcon","x":[{"n":"Run","q":"10 × 400 m","id":"run","note":"RPE 8"}],"f":"For time","r":"Rest as long as each run took"},{"c":"core","x":[{"n":"Weighted Knee Raises","q":"8–12","id":"hanging-leg-raise","g":"Minute 1"},{"n":"Russian Dips","q":"8–12","g":"Minute 2"},{"n":"Wall-Facing Handstand Hold","q":"20–30 s","g":"Minute 3","easy":"Easier: a pike hold with your feet on a box"}],"t":"Core and skill EMOM","f":"EMOM 15 min (5 cycles)"}]},{"d":28,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":29,"k":"push","b":[{"c":"strength","x":[{"n":"Standing Arnold Press","p":"4 × 6","rest":"Rest 90 s","log":1},{"n":"DB Chest Press","p":"3 × 8","rest":"Rest 90 s","id":"dumbbell-bench-press","log":1},{"n":"T Raise","p":"3 × 6","rest":"Rest 90 s","log":1},{"n":"Overhead Tricep Extension","p":"3 × 8","rest":"Rest 90 s","id":"overhead-triceps-extension","log":1},{"n":"Cable Rope Tricep Pushdown","p":"4 sets: 6, 8, 10, 12 reps","rest":"Rest 90 s","id":"triceps-pushdown","note":"Lower the weight each set","log":1}]}]},{"d":30,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Paused Back Squat","p":"5 × 5","rest":"Rest 2–3 min","id":"back-squat","pct":[60,70],"lift":"squat","note":"2-second pause at the bottom","log":1},{"n":"Goblet Squat (heavy, wide stance)","p":"3 × 8","rest":"Rest 2 min","id":"goblet-squat","log":1}]},{"c":"metcon","x":[{"n":"Cal Ski","id":"ski-erg"},{"n":"DB Snatch","id":"dumbbell-snatch"},{"n":"Burpee Box Jump","id":"burpee"}],"f":"3 sets for time: 15, 12, 9 reps","r":"Rest 90 s"},{"c":"accessories","x":[{"n":"Turkish Get-Up","q":"5/5","id":"turkish-get-up"},{"n":"Patrick Step-Down","q":"8/8"}],"f":"2 rounds","r":"Rest 60 s"}]},{"d":31,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":32,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Squat Snatch","p":"5 × 3","rest":"Rest 30 s","id":"snatch","pct":[75],"lift":"snatch","log":1},{"n":"Band-Assisted Squat Jumps","p":"5 sets","rest":"Rest 2 min","id":"jump-squat"},{"n":"Front Squat","p":"5 × 3","rest":"Rest 2 min","id":"front-squat","note":"3-second lowering","log":1}],"t":"Snatch work"},{"c":"wod","x":[{"n":"Toes-to-Bar","q":"20","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Wall Balls","q":"30","id":"wall-ball"},{"n":"Run","q":"400 m","id":"run"}],"f":"5 rounds for time"}]},{"d":33,"k":"legs","b":[{"c":"strength","x":[{"n":"Leg Press (heavy)","p":"5 × 3","rest":"Rest 2–3 min","id":"leg-press","log":1},{"n":"Hip Thrust","p":"3 × 8","rest":"Rest 2 min","id":"hip-thrust","log":1},{"n":"Dumbbell Romanian Deadlift","p":"3 × 8","rest":"Rest 2 min","id":"dumbbell-rdl","log":1},{"n":"Bulgarian Split Squat","p":"3 × 8 each side","rest":"Rest 2 min","id":"bulgarian-split-squat","log":1}]}]},{"d":34,"k":"wod","b":[{"c":"strength","x":[{"n":"Lat Pulldown","p":"4 × 8","rest":"Rest 90 s","id":"lat-pulldown","log":1},{"n":"Close-Grip Seated Row","p":"3 × 8","rest":"Rest 90 s","id":"seated-cable-row","log":1},{"n":"Kneeling Cable Face Pull","p":"3 × 10","rest":"Rest 90 s","id":"face-pull","log":1},{"n":"Single-Arm Dumbbell Row","p":"3 × 8","rest":"Rest 90 s","id":"one-arm-dumbbell-row","log":1}]},{"c":"metcon","x":[{"n":"Cal Bike Erg","q":"24","id":"exercise-bike"},{"n":"Power Cleans (70/100 kg or 80% of your clean)","q":"5","id":"power-clean","pct":[80],"lift":"clean"},{"n":"Toes-to-Bar","q":"19","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Double Unders","q":"99","id":"double-under","easy":"Easier: twice as many single unders"}],"f":"AMRAP 24 min"}]},{"d":35,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":36,"k":"push","b":[{"c":"strength","x":[{"n":"Lateral Raises","p":"3 × 8","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"Seated Shoulder Press","p":"4 × 12","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"Overhead Cable Tricep Extension","p":"3 × 12","rest":"Rest 90 s","id":"overhead-triceps-extension","log":1},{"n":"Tricep Pushdown","p":"3 × 12","rest":"Rest 90 s","id":"triceps-pushdown","log":1},{"n":"Incline Dumbbell Chest Press","p":"4 × 8","rest":"Rest 90 s","id":"incline-dumbbell-press","log":1},{"n":"Neutral-Grip Front Raise","p":"3 × 8","rest":"Rest 90 s","id":"front-raise","log":1}]}]},{"d":37,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Box Squat","p":"4 × 8","rest":"Rest 2 min","id":"back-squat","pct":[80,90],"lift":"squat","log":1},{"n":"Quad Extension","p":"4 × 8","rest":"Rest 2 min","id":"leg-extension","log":1}]},{"c":"metcon","x":[{"n":"Cal Row","q":"16","id":"rowing-machine","g":"A"},{"n":"DB Devil Press (15/22.5 kg)","q":"8","id":"devil-press","g":"A"},{"n":"Cal Bike","q":"12","id":"exercise-bike","g":"B"},{"n":"Hand-Release Push-Ups","q":"15","id":"push-up","g":"B"}],"f":"2 min × 10 rounds, A and B in turn"},{"c":"accessories","x":[{"n":"Pec Doorway Stretch","q":"30 s each side","id":"chest-stretch"},{"n":"World’s Greatest Stretch","q":"8/8","id":"worlds-greatest-stretch"}],"f":"2 rounds"}]},{"d":38,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":39,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Hip Clean","p":"EMOM 5 min: 3 reps","pct":[60],"lift":"clean","log":1},{"n":"Clean + Power Clean + Front Squat","p":"5 sets","rest":"Rest 2 min","pct":[75],"lift":"clean","log":1}],"t":"Clean work"},{"c":"wod","x":[{"n":"Handstand Push-Ups","easy":"Easier: pike push-ups with your feet on a box"},{"n":"Toes-to-Bar","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Burpees","id":"burpee"}],"f":"21–15–9 for time"}]},{"d":40,"k":"legs","b":[{"c":"strength","x":[{"n":"Heel-Elevated Back Squat","p":"3 × 12","rest":"Rest 90 s","id":"back-squat","log":1},{"n":"Goblet Squat","p":"3 × 16","rest":"Rest 90 s","id":"goblet-squat","log":1},{"n":"Narrow-Stance Leg Press","p":"3 × 8","rest":"Rest 90 s","id":"leg-press","log":1},{"n":"Single-Leg Leg Extension","p":"3 × 10 each side","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"Leg Extension","p":"3 × 10","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"DB Spanish Squat","p":"3 × 12","rest":"Rest 90 s","log":1}]}]},{"d":41,"k":"wod","b":[{"c":"strength","x":[{"n":"Weighted Pull-Ups","p":"2 sets, as many reps as you can","rest":"Rest 90 s","id":"pull-up","log":1,"easy":"Easier: pull-ups"},{"n":"Pull-Ups","p":"2 × 5–8","rest":"Rest 90 s","id":"pull-up","log":1},{"n":"Banded Pull-Ups","p":"1 set, as many reps as you can","rest":"Rest 90 s","id":"assisted-pull-up","log":1},{"n":"DB Single-Arm Row","p":"3 × 10","rest":"Rest 90 s","id":"one-arm-dumbbell-row","log":1},{"n":"Heavy Lat Pulldown","p":"3 × 6–8","rest":"Rest 90 s","id":"lat-pulldown","log":1}]},{"c":"metcon","x":[{"n":"Ski Erg","q":"500 m","id":"ski-erg"},{"n":"Row","q":"500 m","id":"rowing-machine"},{"n":"Bike Erg","q":"1,000 m","id":"exercise-bike"}],"t":"Acid Bath","f":"For time","note":"Time cap: 6 min (men)"}]},{"d":42,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":43,"k":"push","b":[{"c":"strength","x":[{"n":"Plate-Loaded Fly","p":"4 × 12–15","rest":"Rest 90 s","log":1},{"n":"Plate-Loaded Seated Chest Press","p":"5 × 8–10","rest":"Rest 90 s","id":"chest-press-machine","log":1},{"n":"Incline Barbell Press","p":"4 × 15","rest":"Rest 90 s","id":"incline-barbell-press","log":1}]},{"c":"superset","x":[{"n":"Cable Press","q":"12"},{"n":"Pin-Loaded Seated Press","q":"10"}],"t":"Superset A","f":"4 sets","r":"No rest between the two; 90 s after each superset"},{"c":"superset","x":[{"n":"Tricep Dip","q":"10–12","id":"chest-dip"},{"n":"Rope Overhead Cable Extension","q":"12","id":"overhead-triceps-extension"}],"t":"Superset B","f":"4 sets","r":"No rest between the two; 90 s after each superset"},{"c":"accessories","x":[{"n":"Tricep Cable Kickback","p":"4 × 10","rest":"Rest 90 s","id":"triceps-kickback","log":1}]}]},{"d":44,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike Erg","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Back Squat","p":"4 × 2","id":"back-squat","pct":[85,90],"lift":"squat","log":1},{"n":"Back Squat","p":"2 × 4","rest":"Rest 2–3 min","id":"back-squat","pct":[75],"lift":"squat"},{"n":"Sled Push (heavy)","p":"6 lengths","rest":"Rest as needed","id":"sled-push"}],"t":"Heavy squat"},{"c":"metcon","x":[{"n":"Cal Bike Erg","q":"20","id":"exercise-bike"},{"n":"Toes-to-Bar","q":"20","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Dumbbell Snatches (15/22.5 kg)","q":"20","id":"dumbbell-snatch"}],"f":"4 rounds for time","r":"Rest 30 s between rounds"},{"c":"accessories","x":[{"n":"Cat-Cow Flow","q":"60 s","id":"cat-cow"},{"n":"Pigeon Pose","q":"30 s each side"}],"f":"2 rounds"}]},{"d":45,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":46,"k":"olympic","b":[{"c":"warm","x":[{"n":"On an erg","q":"5–10 min","id":"rowing-machine"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Power Snatch","p":"6 × 2","rest":"Rest 2 min","id":"snatch","pct":[70],"lift":"snatch","log":1},{"n":"Snatch Pull","p":"1 × 3","pct":[85],"lift":"snatch","log":1},{"n":"Snatch Pull","p":"1 × 3","pct":[90],"lift":"snatch"},{"n":"Snatch Pull","p":"1 × 3","pct":[95],"lift":"snatch"},{"n":"Snatch Pull","p":"1 × 3","rest":"Rest 2 min","pct":[85],"lift":"snatch"}],"t":"Snatch work"},{"c":"metcon","x":[{"n":"Dumbbell Thrusters","id":"dumbbell-thruster"},{"n":"Double Unders","id":"double-under","easy":"Easier: twice as many single unders"},{"n":"Pull-Ups","id":"pull-up","easy":"Easier: banded pull-ups or ring rows"}],"f":"20–16–12–8 for time"}]},{"d":47,"k":"legs","b":[{"c":"strength","x":[{"n":"Barbell Front Squat","p":"4 × 4","rest":"Rest 90 s","id":"front-squat","log":1},{"n":"Alternating Lateral Lunge","p":"3 × 8","rest":"Rest 90 s","id":"side-lunge","log":1},{"n":"Front-Rack Step-Up","p":"3 × 8","rest":"Rest 90 s","id":"step-up","log":1},{"n":"Dumbbell Walking Lunge","p":"3 × 12","rest":"Rest 90 s","id":"walking-lunge","log":1},{"n":"Seated Calf Raise","p":"3 × 12","rest":"Rest 90 s","id":"seated-calf-raise","log":1}]}]},{"d":48,"k":"wod","b":[{"c":"strength","x":[{"n":"Close-Grip Seated Row","p":"4 × 12","rest":"Rest 90 s","id":"seated-cable-row","log":1},{"n":"Chest-Supported Row","p":"4 × 15","rest":"Rest 90 s","log":1},{"n":"Upper-Back Rope Pull","p":"4 × 12","rest":"Rest 90 s","log":1},{"n":"Single-Arm Gorilla Row","p":"4 × 12 each side","rest":"Rest 90 s","log":1}]},{"c":"metcon","x":[{"n":"Cal Row","q":"40","id":"rowing-machine"}],"f":"Start with","note":"Then go straight into the rounds below"},{"c":"metcon","x":[{"n":"GHD Sit-Ups","q":"20","id":"sit-up","easy":"Easier: sit-ups on a mat"},{"n":"Sandbag Carry (50–70 kg)","q":"20 m","id":"sandbag-carry"}],"f":"4 rounds"}]},{"d":49,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":50,"k":"push","b":[{"c":"strength","x":[{"n":"Pec Deck","p":"4 × 12","rest":"Rest 90 s","id":"pec-deck","log":1},{"n":"Standing Single-Arm Lateral Raise","p":"3 × 8–10","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"Dumbbell Lateral Raise","p":"2 × 12","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"Dumbbell Shrugs","p":"4 × 12","rest":"Rest 90 s","id":"shrug","log":1},{"n":"Dumbbell Coffin Press","p":"4 × 10–12","rest":"Rest 90 s","log":1},{"n":"Tricep Dip","p":"4 × 10–12","rest":"Rest 60 s","id":"chest-dip","log":1},{"n":"Banded Tricep Pushdown","p":"4 × 20","rest":"Rest 90 s","id":"band-pushdown","log":1}]}]},{"d":51,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"power","x":[{"n":"Seated Box Jumps","q":"4","id":"box-jump"},{"n":"Max Broad Jumps","q":"3","id":"broad-jump"}],"t":"Power preparation","f":"2 rounds","r":"Rest 60 s"},{"c":"strength","x":[{"n":"Speed Squats","p":"5 × 5","rest":"Rest 2 min","id":"back-squat","pct":[50],"lift":"squat","log":1},{"n":"Barbell Split Squat","p":"3 × 8 each side","rest":"Rest 2–3 min","id":"split-squat","log":1}]},{"c":"metcon","x":[{"n":"Cal Ski","q":"40","id":"ski-erg"},{"n":"Walking Dumbbell Lunges (2 × 15/22.5 kg)","q":"30 steps","id":"walking-lunge"},{"n":"Wall Balls (6/9 kg)","q":"20","id":"wall-ball"},{"n":"Dual Dumbbell Push Press","q":"10","id":"push-press"}],"f":"3 sets","r":"Rest 60 s"},{"c":"accessories","x":[{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Pigeon Pose","q":"30 s each side"}],"f":"3 rounds"}]},{"d":52,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":53,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Hang Clean + Front Squat","p":"6 sets of 1 + 1","rest":"Rest 2 min","id":"hang-power-clean","pct":[70],"lift":"clean","log":1},{"n":"Clean Pull","p":"1 × 3","pct":[85],"lift":"clean","log":1},{"n":"Clean Pull","p":"1 × 3","pct":[90],"lift":"clean"},{"n":"Clean Pull","p":"1 × 3","pct":[95],"lift":"clean"},{"n":"Clean Pull","p":"1 × 3","rest":"Rest 2 min","pct":[85],"lift":"clean"}],"t":"Clean work"},{"c":"wod","x":[{"n":"Cal Row","q":"6–8","id":"rowing-machine","g":"Minute 1"},{"n":"Burpees Over the Rower","q":"8","id":"burpee","g":"Minute 1"},{"n":"Double Unders","q":"50","id":"double-under","g":"Minute 2","easy":"Easier: twice as many single unders"},{"n":"Cal Bike","q":"8","id":"exercise-bike","g":"Minute 3"},{"n":"Bar Muscle-Ups","q":"6","g":"Minute 3","easy":"Easier: chest-to-bar pull-ups, or pull-ups"},{"n":"Cal Ski","q":"6–8","id":"ski-erg","g":"Minute 4"},{"n":"Kipping Handstand Push-Ups","q":"8","g":"Minute 4","easy":"Easier: pike push-ups with your feet on a box"}],"f":"EMOM 24 min (6 rounds)"}]},{"d":54,"k":"legs","b":[{"c":"strength","x":[{"n":"Heel-Elevated Back Squat","p":"4 × 12","rest":"Rest 90 s","id":"back-squat","log":1},{"n":"Goblet Squat","p":"4 × 16","rest":"Rest 90 s","id":"goblet-squat","log":1},{"n":"Narrow-Stance Leg Press","p":"4 × 8","rest":"Rest 90 s","id":"leg-press","log":1},{"n":"Single-Leg Leg Extension","p":"4 × 10 each side","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"Leg Extension","p":"4 × 10","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"Dumbbell Spanish Squat","p":"4 × 12","rest":"Rest 90 s","log":1}]}]},{"d":55,"k":"wod","b":[{"c":"strength","x":[{"n":"Deadlift","p":"4 × 10–12","rest":"Rest 90 s","id":"deadlift","log":1},{"n":"T-Bar Row","p":"4 × 15","rest":"Rest 90 s","log":1},{"n":"Smith Machine Row","p":"4 × 12","rest":"Rest 90 s","log":1},{"n":"Close-Grip Lat Pulldown","p":"4 × 12","rest":"Rest 90 s","id":"lat-pulldown","log":1}]},{"c":"metcon","x":[{"n":"Rope Climbs (15 ft)","q":"2","easy":"Easier: rope pulls from lying to standing"},{"n":"Single-Arm Dumbbell Thrusters","q":"15","id":"dumbbell-thruster"},{"n":"Toes-to-Bar","q":"10","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Single-Arm Dumbbell Hang Clean & Jerks","q":"15"}],"f":"Every 3 min for 12 min"},{"c":"finisher","x":[{"n":"Bicep Curls","q":"10 each arm","id":"dumbbell-curl"},{"n":"Bent-Over Rows","q":"10","id":"barbell-row"},{"n":"One-and-a-Quarter Bench Press","q":"10","id":"barbell-bench-press"},{"n":"Dead Hang","q":"30 s"}],"t":"Pump finisher","f":"3 rounds","r":"Rest 2 min"}]},{"d":56,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":57,"k":"push","b":[{"c":"strength","x":[{"n":"Incline Barbell Press","p":"4 × 10–12","rest":"Rest 90 s","id":"incline-barbell-press","log":1},{"n":"Dumbbell Bench Press","p":"4 × 12","rest":"Rest 90 s","id":"dumbbell-bench-press","log":1},{"n":"Cable Fly","p":"4 × 10–12","rest":"Rest 90 s","id":"cable-crossover","log":1},{"n":"Skullcrusher","p":"4 × 8","rest":"Rest 90 s","id":"skull-crusher","log":1},{"n":"Dumbbell Pullover","p":"4 × 12","rest":"Rest 90 s","log":1}]}]},{"d":58,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"power","x":[{"n":"Seated Box Jumps","q":"4","id":"box-jump"},{"n":"Max Broad Jumps","q":"3","id":"broad-jump"}],"t":"Power preparation","f":"2 rounds","r":"Rest 60 s"},{"c":"strength","x":[{"n":"Back Squat","p":"4 × 6–8","rest":"Rest 2–3 min","id":"back-squat","pct":[75],"lift":"squat","log":1},{"n":"Bulgarian Split Squat","p":"3 × 8 each side","rest":"Rest 2–3 min","id":"bulgarian-split-squat","log":1}]},{"c":"metcon","x":[{"n":"Ski Erg","q":"500 m","id":"ski-erg"},{"n":"Burpees to a Target","q":"20","id":"burpee"},{"n":"Run","q":"500 m","id":"run"},{"n":"Sled Push","q":"25 m","id":"sled-push"},{"n":"Row","q":"500 m","id":"rowing-machine"},{"n":"Wall Balls","q":"30","id":"wall-ball"}],"f":"3 rounds for time"}]},{"d":59,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":60,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Snatch","p":"3 × 3","rest":"Rest 2 min","id":"snatch","pct":[85,90],"lift":"snatch","log":1},{"n":"Power Snatch","p":"3 × 2","rest":"Rest 2 min","id":"snatch","pct":[80],"lift":"snatch","log":1},{"n":"Panda Pulls","p":"Build to 4 × 3","pct":[105],"lift":"snatch","log":1},{"n":"Snatch-Grip Upright Row","p":"3 × 8","rest":"Rest 90 s","id":"upright-row","note":"Light and fast","log":1}],"t":"Snatch work"},{"c":"wod","x":[{"n":"V-Ups","q":"40","id":"v-up"},{"n":"Deadlifts (70 kg women / 102 kg men)","q":"8","id":"deadlift"},{"n":"Run","q":"800 m","id":"run"},{"n":"V-Ups","q":"30","id":"v-up"},{"n":"Deadlifts","q":"4","id":"deadlift"},{"n":"Run","q":"400 m","id":"run"},{"n":"V-Ups","q":"20","id":"v-up"},{"n":"Deadlifts","q":"2","id":"deadlift"},{"n":"Run","q":"200 m","id":"run"}],"f":"For time"}]},{"d":61,"k":"legs","b":[{"c":"strength","x":[{"n":"Leg Extension","p":"3 × 8 each side","rest":"Rest 60 s","id":"leg-extension","log":1},{"n":"Front Squat","p":"3 × 12","rest":"Rest 90 s","id":"front-squat","log":1},{"n":"Narrow Leg Press","p":"3 × 16","rest":"Rest 60 s","id":"leg-press","log":1},{"n":"Single-Leg Leg Extension","p":"3 × 8 each side","rest":"Rest 60 s","id":"leg-extension","log":1},{"n":"Stiff-Leg Deadlift","p":"3 × 16","rest":"Rest 90 s","id":"romanian-deadlift","log":1}]}]},{"d":62,"k":"wod","b":[{"c":"strength","x":[{"n":"Chest-Supported Single-Arm Row","p":"4 sets: 15, 10, 8, 8 reps","rest":"Rest 90 s","note":"Add weight each set","log":1},{"n":"Pull-Ups","p":"3 × 12","rest":"Rest 90 s","id":"pull-up","log":1},{"n":"T-Bar Row","p":"4 sets: 15, 12, 12, 15 reps","rest":"Rest 90 s","log":1},{"n":"Weighted Hyperextension","p":"4 × 12","rest":"Rest 90 s","id":"back-extension","log":1}]},{"c":"metcon","x":[{"n":"Cal Echo Bike","q":"20","id":"air-bike"},{"n":"Bar Muscle-Ups","q":"8","easy":"Easier: chest-to-bar pull-ups, or pull-ups"}],"f":"5 rounds of a 4-min AMRAP","r":"Rest 90 s between rounds"}]},{"d":63,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":64,"k":"push","b":[{"c":"strength","x":[{"n":"Incline Press","p":"4 × 12","rest":"Rest 90 s","id":"incline-barbell-press","log":1},{"n":"Pec Deck","p":"4 × 12","rest":"Rest 90 s","id":"pec-deck","log":1},{"n":"Dumbbell Seated Strict Press","p":"4 × 12","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"Cable Fly","p":"4 × 12","rest":"Rest 90 s","id":"cable-crossover","log":1},{"n":"Dumbbell Coffin Press","p":"4 × 10–12","rest":"Rest 90 s","log":1},{"n":"Tricep Dip","p":"4 × 10–12","rest":"Rest 60 s","id":"chest-dip","log":1},{"n":"Dumbbell Pullover","p":"3 × 16","rest":"Rest 90 s","log":1}]}]},{"d":65,"k":"squat","b":[{"c":"test","x":[{"n":"Back Squat","p":"A true 1-rep max","id":"back-squat","log":1,"test":"squat_retest"}],"note":"Retest your max back squat"},{"c":"metcon","x":[{"n":"Cal Bike","q":"12","id":"exercise-bike"},{"n":"Devil Press","q":"12","id":"devil-press"},{"n":"Wall Balls","q":"12","id":"wall-ball"}],"f":"6 sets","r":"Rest 3 min between sets"},{"c":"accessories","x":[{"n":"Cat-Cow Flow","q":"60 s","id":"cat-cow"},{"n":"Pigeon Pose","q":"30 s each side"}],"t":"Mobility","f":"2 rounds"}]},{"d":66,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"t":"Mobility circuit","f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Hang Clean (2-second pause above the knee)","p":"4 × 2","id":"hang-power-clean","pct":[80],"lift":"clean","log":1},{"n":"Push Press + Push Jerk","p":"3 sets: 2 push press + 1 push jerk","id":"push-press","note":"70% (RPE 7)","log":1},{"n":"Clean Pull (1-second pause below the knee)","p":"4 × 3","pct":[90],"lift":"clean","log":1}],"t":"Clean work"},{"c":"wod","x":[{"n":"Handstand Push-Ups","q":"10","easy":"Easier: pike push-ups with your feet on a box"},{"n":"Pull-Ups","q":"10","id":"pull-up","easy":"Easier: banded pull-ups or ring rows"}],"f":"10 rounds for time"}]}]}$plan$::jsonb)
on conflict (code) do update set name = excluded.name, total = excluded.total, sort = excluded.sort, data = excluded.data, updated_at = now();
$u20261213000076$;
  insert into app.schema_migrations (version) values ('20261213000076_challenge_content');
end $bu20261213000076$;

-- ===== 20261213000077_habits_and_plan =====
do $bu20261213000077$ begin
  if exists (select 1 from app.schema_migrations where version = '20261213000077_habits_and_plan') then raise notice 'already has 20261213000077_habits_and_plan'; return; end if;
  execute $u20261213000077$
-- Part 62: the 66 Days Challenge's content (written by scripts/make-challenge-66.py; change it there and run it again).
-- * The habits a member can choose, by area (training, health, mindset): no sun salutations, and breathing exercises
--   without pranayama (owner, 13 Dec 2026).
-- * The 66-day hybrid plan, day by day, as in part 61: sent only to members with App Premium (public.challenge_program).

create or replace function app.habit_catalog()
returns jsonb language sql immutable as $cat$ select '{"strength":"training","cardio":"training","walk30":"training","walk_work":"training","steps10k":"training","run20":"training","mobility10":"training","stretch":"training","workout":"training","stairs":"training","bodyweight15":"training","new_sport":"training","water2":"health","water3":"health","water_wake":"health","protein_goal":"health","protein_meal":"health","veg_meal":"health","five_a_day":"health","no_processed":"health","no_sugar":"health","no_fried":"health","home_food":"health","calories":"health","log_food":"health","tea_cut":"health","no_alcohol":"health","no_smoking":"health","sleep8":"health","bed_same":"health","cold_shower":"health","supplements":"health","gratitude":"mindset","journal":"mindset","meditate10":"mindset","breathwork":"mindset","read10":"mindset","no_phone_bed":"mindset","social_limit":"mindset","sunlight":"mindset","outdoors":"mindset","prayer":"mindset","learn":"mindset","kindness":"mindset","family":"mindset","wake_early":"mindset","make_bed":"mindset","quiet":"mindset"}'::jsonb $cat$;

insert into public.challenge_programs (code, name, total, sort, data)
values ('hybrid66', '66-Day Hybrid Challenge', 66, 1, $plan${"habits":[{"code":"no_processed","name":"No processed food"},{"code":"walk","name":"Walk before work"},{"code":"cold_shower","name":"Cold shower"}],"lead":"snatch","outline":[{"d":1,"k":"push","sub":"DB Military Press, Chest Press Machine","lead":"dumbbell-shoulder-press","t":"Upper push"},{"d":2,"k":"squat","sub":"Back Squat, Barbell Reverse Lunge","lead":"back-squat"},{"d":3,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":4,"k":"olympic","sub":"Snatch, Snatch Pull","lead":"snatch"},{"d":5,"k":"legs","sub":"Leg Extensions, Leg Press","lead":"leg-extension"},{"d":6,"k":"wod","sub":"Pull-Ups, Banded Pull-Ups","lead":"pull-up"},{"d":7,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":8,"k":"push","sub":"Seated Arnold Press, Lateral Raise","lead":"lateral-raise"},{"d":9,"k":"squat","sub":"Back Squat, Bulgarian Split Squat","lead":"back-squat"},{"d":10,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":11,"k":"olympic","sub":"Clean, Clean Pull","lead":"power-clean"},{"d":12,"k":"legs","sub":"Front Squat, Barbell RDL","lead":"front-squat"},{"d":13,"k":"wod","sub":"Lat Pulldown, Close-Grip Seated Row","lead":"lat-pulldown"},{"d":14,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":15,"k":"push","sub":"DB Shoulder Press, DB Incline Chest Press","lead":"dumbbell-shoulder-press"},{"d":16,"k":"squat","sub":"Back Squat, Lying Hamstring Curl","lead":"back-squat"},{"d":17,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":18,"k":"olympic","sub":"Snatch-Grip Deadlift + Snatch + Hang Snatch, Deficit Snatch Pull","lead":"rowing-machine"},{"d":19,"k":"legs","sub":"Pendulum Squats, Weighted Walking Lunges","lead":"walking-lunge"},{"d":20,"k":"wod","sub":"Pull-Ups, Straight-Arm Pulldown","lead":"pull-up"},{"d":21,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":22,"k":"push","sub":"DB Seated Shoulder Press, Lateral Raise","lead":"dumbbell-shoulder-press"},{"d":23,"k":"squat","sub":"Back Squat, Quad Extension","lead":"back-squat"},{"d":24,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":25,"k":"olympic","sub":"Deadlift + Clean + Hang Clean, Deficit Clean Pull","lead":"double-under"},{"d":26,"k":"legs","sub":"Barbell Front Squat, Alternating Lateral Lunge","lead":"front-squat"},{"d":27,"k":"wod","sub":"Barbell Bent-Over Row, Lat Pulldown","lead":"barbell-row"},{"d":28,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":29,"k":"push","sub":"Standing Arnold Press, DB Chest Press","lead":"dumbbell-bench-press"},{"d":30,"k":"squat","sub":"Paused Back Squat, Goblet Squat (heavy, wide stance)","lead":"back-squat"},{"d":31,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":32,"k":"olympic","sub":"Squat Snatch, Band-Assisted Squat Jumps","lead":"snatch"},{"d":33,"k":"legs","sub":"Leg Press (heavy), Hip Thrust","lead":"leg-press"},{"d":34,"k":"wod","sub":"Lat Pulldown, Close-Grip Seated Row","lead":"lat-pulldown"},{"d":35,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":36,"k":"push","sub":"Lateral Raises, Seated Shoulder Press","lead":"lateral-raise"},{"d":37,"k":"squat","sub":"Box Squat, Quad Extension","lead":"back-squat"},{"d":38,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":39,"k":"olympic","sub":"Hip Clean, Clean + Power Clean + Front Squat","lead":"toes-to-bar"},{"d":40,"k":"legs","sub":"Heel-Elevated Back Squat, Goblet Squat","lead":"back-squat"},{"d":41,"k":"wod","sub":"Weighted Pull-Ups, Pull-Ups","lead":"pull-up"},{"d":42,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":43,"k":"push","sub":"Plate-Loaded Fly, Plate-Loaded Seated Chest Press","lead":"chest-press-machine"},{"d":44,"k":"squat","sub":"Back Squat, Sled Push (heavy)","lead":"back-squat"},{"d":45,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":46,"k":"olympic","sub":"Power Snatch, Snatch Pull","lead":"snatch"},{"d":47,"k":"legs","sub":"Barbell Front Squat, Alternating Lateral Lunge","lead":"front-squat"},{"d":48,"k":"wod","sub":"Close-Grip Seated Row, Chest-Supported Row","lead":"seated-cable-row"},{"d":49,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":50,"k":"push","sub":"Pec Deck, Standing Single-Arm Lateral Raise","lead":"pec-deck"},{"d":51,"k":"squat","sub":"Speed Squats, Barbell Split Squat","lead":"back-squat"},{"d":52,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":53,"k":"olympic","sub":"Hang Clean + Front Squat, Clean Pull","lead":"hang-power-clean"},{"d":54,"k":"legs","sub":"Heel-Elevated Back Squat, Goblet Squat","lead":"back-squat"},{"d":55,"k":"wod","sub":"Deadlift, T-Bar Row","lead":"deadlift"},{"d":56,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":57,"k":"push","sub":"Incline Barbell Press, Dumbbell Bench Press","lead":"incline-barbell-press"},{"d":58,"k":"squat","sub":"Back Squat, Bulgarian Split Squat","lead":"back-squat"},{"d":59,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":60,"k":"olympic","sub":"Snatch, Power Snatch","lead":"snatch"},{"d":61,"k":"legs","sub":"Leg Extension, Front Squat","lead":"leg-extension"},{"d":62,"k":"wod","sub":"Chest-Supported Single-Arm Row, Pull-Ups","lead":"pull-up"},{"d":63,"k":"mobility","sub":"World’s Greatest Stretch, Couch Stretch","lead":"worlds-greatest-stretch"},{"d":64,"k":"push","sub":"Incline Press, Pec Deck","lead":"incline-barbell-press"},{"d":65,"k":"squat","sub":"Back Squat, Cal Bike","lead":"back-squat"},{"d":66,"k":"olympic","sub":"Hang Clean (2-second pause above the knee), Push Press + Push Jerk","lead":"hang-power-clean"}],"days":[{"d":1,"k":"push","b":[{"c":"strength","x":[{"n":"DB Military Press","p":"3 × 8–10","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"Chest Press Machine","p":"3 × 12–15","rest":"Rest 90 s","id":"chest-press-machine","log":1}]},{"c":"superset","x":[{"n":"DB Bench Press","q":"8","id":"dumbbell-bench-press"},{"n":"Plate Deficit Push-Ups","q":"8","id":"push-up"}],"f":"3 sets","r":"Rest 2–3 min"},{"c":"accessories","x":[{"n":"Hammer Curls","p":"3 × 12","rest":"Rest 90 s","id":"hammer-curl","log":1},{"n":"Lateral Raises","p":"3 × 8","rest":"Rest 90 s","id":"lateral-raise","log":1}]}],"t":"Upper push"},{"d":2,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"test","x":[{"n":"Back Squat","p":"Work up to your 1-rep max","id":"back-squat","log":1,"test":"squat"}],"note":"Test your 1RM back squat"},{"c":"backoff","x":[{"n":"Back Squat","p":"1 × 4","id":"back-squat","pct":[50],"lift":"squat","log":1},{"n":"Back Squat","p":"1 × 4","id":"back-squat","pct":[65],"lift":"squat"},{"n":"Back Squat","p":"1 × 4","id":"back-squat","pct":[75],"lift":"squat"}],"r":"Rest 2 min between sets"},{"c":"strength","x":[{"n":"Barbell Reverse Lunge","p":"3 × 8","rest":"Rest 2 min","id":"reverse-lunge","log":1}]},{"c":"metcon","x":[{"n":"Dual DB Step-Overs","q":"5"},{"n":"Dual DB Devil Press","q":"5","id":"devil-press"},{"n":"Box Jump-Overs","q":"10","id":"box-jump","easy":"Easier: step over the box"}],"f":"2 × 7-min AMRAP","r":"Rest 3 min between rounds"}]},{"d":3,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":4,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Snatch","p":"EMOM 10 min: 3 reps","id":"snatch","pct":[75],"lift":"snatch","note":"RPE 7 or 75%","log":1},{"n":"Snatch Pull","p":"EMOM 10 min: 3 reps","pct":[95],"lift":"snatch","note":"RPE 9 or 95%","log":1}],"t":"Snatch work"},{"c":"wod","x":[{"n":"Thrusters @ 30 kg","q":"6","id":"thruster"},{"n":"Toes-to-Bar","q":"8","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Double Unders","q":"30","id":"double-under","easy":"Easier: twice as many single unders"}],"f":"AMRAP 20 min"}]},{"d":5,"k":"legs","b":[{"c":"strength","x":[{"n":"Leg Extensions","p":"3 × 12","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"Leg Press","p":"3 × 8","rest":"Rest 90 s","id":"leg-press","log":1},{"n":"Barbell Lunge","p":"3 × 10","rest":"Rest 90 s","id":"forward-lunge","log":1},{"n":"Smith Machine Front Squat","p":"3 × 10","rest":"Rest 90 s","id":"front-squat","log":1},{"n":"Sissy Squats","p":"3 × 12","rest":"Rest 90 s","log":1}]}]},{"d":6,"k":"wod","b":[{"c":"strength","x":[{"n":"Pull-Ups","p":"5 × 5","rest":"Rest 90 s","id":"pull-up","log":1},{"n":"Banded Pull-Ups","p":"3 sets, as many reps as you can","rest":"Rest 90 s","id":"assisted-pull-up","log":1}]},{"c":"metcon","x":[{"n":"Double Unders","q":"50–40–30–20–10","id":"double-under","easy":"Easier: twice as many single unders"},{"n":"Ring Muscle-Ups","q":"10–8–6–4–2","easy":"Easier: jumping muscle-ups from a box, or 1 pull-up + 1 ring dip for each rep"}],"f":"For time"}]},{"d":7,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":8,"k":"push","b":[{"c":"strength","x":[{"n":"Seated Arnold Press","p":"6 × 3","rest":"Rest 90 s","log":1},{"n":"Lateral Raise","p":"4 × 8","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"DB Incline Chest Press","p":"3 × 8","rest":"Rest 90 s","id":"incline-dumbbell-press","log":1},{"n":"Cable Front Raise","p":"2 × 10","rest":"Rest 90 s","id":"front-raise","log":1},{"n":"Overhead Tricep Extension","p":"2 × 10","rest":"Rest 90 s","id":"overhead-triceps-extension","log":1}]}]},{"d":9,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Back Squat","p":"4 × 8","id":"back-squat","pct":[65,70],"lift":"squat","log":1},{"n":"Bulgarian Split Squat","p":"3 × 8 each leg","id":"bulgarian-split-squat","log":1}]},{"c":"metcon","x":[{"n":"Ski or Bike","q":"500 m","id":"ski-erg"},{"n":"DB Box Step-Ups","q":"20","id":"step-up"}],"f":"4 rounds"},{"c":"accessories","x":[{"n":"Banded Good Mornings","q":"20","id":"good-morning"},{"n":"Deficit Calf Raises","q":"20","id":"calf-raise"}],"f":"2 rounds"}]},{"d":10,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":11,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Clean","p":"EMOM 10 min: 3 reps","id":"power-clean","pct":[70],"lift":"clean","note":"RPE 7 or 70%","log":1},{"n":"Clean Pull","p":"EMOM 10 min: 1 rep","pct":[95],"lift":"clean","note":"RPE 9 or 95%","log":1}],"t":"Clean work"},{"c":"wod","x":[{"n":"Deadlifts @ 45 kg","q":"3","id":"deadlift"},{"n":"Hang Cleans","q":"6","id":"hang-power-clean"},{"n":"Push Jerks","q":"3"}],"t":"WOD part A","f":"5 rounds for time","r":"Rest 2 min"},{"c":"wod","x":[{"n":"Cal Row","q":"12","id":"rowing-machine"},{"n":"Burpees Over the Rower","q":"8","id":"burpee"}],"t":"WOD part B","f":"AMRAP 5 min","r":"Rest 2 min"},{"c":"wod","x":[{"n":"Box Jumps","q":"8","id":"box-jump"},{"n":"DB Devil Press","q":"4","id":"devil-press"}],"t":"WOD part C","f":"AMRAP 5 min"}]},{"d":12,"k":"legs","b":[{"c":"strength","x":[{"n":"Front Squat","p":"4 × 12","rest":"Rest 2 min","id":"front-squat","log":1},{"n":"Barbell RDL","p":"4 × 12","rest":"Rest 2 min","id":"romanian-deadlift","log":1},{"n":"Single-Leg Calf Raise","p":"3 × 15 each side","rest":"Rest 2 min","id":"calf-raise","log":1},{"n":"Reverse Lunge","p":"3 × 12 each side","rest":"Rest 2 min","id":"reverse-lunge","log":1}]}]},{"d":13,"k":"wod","b":[{"c":"strength","x":[{"n":"Lat Pulldown","p":"4 × 8","rest":"Rest 90 s","id":"lat-pulldown","log":1},{"n":"Close-Grip Seated Row","p":"3 × 8","rest":"Rest 90 s","id":"seated-cable-row","log":1},{"n":"Kneeling Cable Face Pull","p":"3 × 10","rest":"Rest 90 s","id":"face-pull","log":1}]},{"c":"metcon","x":[{"n":"Handstand Walk","q":"25 ft","easy":"Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"},{"n":"Toes-to-Bar","q":"25","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Handstand Walk","q":"25 ft","easy":"Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"},{"n":"Alternating DB Snatches (15/22.5 kg)","q":"50","id":"dumbbell-snatch"},{"n":"Handstand Walk","q":"25 ft","easy":"Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"},{"n":"Toes-to-Bar","q":"25","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Handstand Walk","q":"25 ft","easy":"Easier: a wall walk for every 25 ft, or a 20 s wall-facing hold"}],"f":"For time"}]},{"d":14,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":15,"k":"push","b":[{"c":"strength","x":[{"n":"DB Shoulder Press","p":"4 × 8","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"DB Incline Chest Press","p":"3 × 8","rest":"Rest 90 s","id":"incline-dumbbell-press","log":1},{"n":"DB Lateral Raise","p":"3 × 10","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"Alternating Neutral-Grip Front Raise","p":"3 × 12","rest":"Rest 90 s","id":"front-raise","log":1}]}]},{"d":16,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Back Squat","p":"5 × 3","rest":"Rest 3 min","id":"back-squat","pct":[80],"lift":"squat","log":1},{"n":"Lying Hamstring Curl","p":"3 × 8","rest":"Rest 2 min","id":"lying-leg-curl","log":1}]},{"c":"metcon","x":[{"n":"Wall Balls","q":"150","id":"wall-ball"}],"t":"Karen","f":"For time"},{"c":"accessories","x":[{"n":"Couch Stretch","q":"30 s each side","id":"hip-flexor-stretch"},{"n":"Pigeon Stretch","q":"30 s each side"}],"f":"3 rounds"}]},{"d":17,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":18,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Snatch-Grip Deadlift + Snatch + Hang Snatch","p":"Build to a heavy complex"},{"n":"Snatch-Grip Deadlift + Snatch + Hang Snatch","p":"Then 3 × 3","rest":"Rest 2–3 min","pct":[85],"lift":"snatch","log":1},{"n":"Deficit Snatch Pull","p":"3 × 3","rest":"Rest 2 min","pct":[85],"lift":"snatch","log":1}],"t":"Snatch work"},{"c":"wod","x":[{"n":"Cal Row","q":"15","id":"rowing-machine"},{"n":"Dual DB Clean & Jerks","q":"15"},{"n":"Rope Climbs","q":"3","easy":"Easier: rope pulls from lying to standing"}],"f":"3 rounds for time"}]},{"d":19,"k":"legs","b":[{"c":"strength","x":[{"n":"Pendulum Squats","p":"4 × 10","rest":"Rest 90 s","log":1},{"n":"Weighted Walking Lunges","p":"4 × 24 steps","rest":"Rest 90 s","id":"walking-lunge","log":1},{"n":"45° Leg Press","p":"4 × 10","rest":"Rest 90 s","id":"leg-press","log":1},{"n":"Calf Raises on the Leg Press","p":"4 × 25","rest":"Rest 90 s","id":"calf-raise","log":1},{"n":"Single-Leg Hamstring Curl","p":"4 × 12 each side","rest":"Rest 90 s","id":"lying-leg-curl","log":1},{"n":"Single-Leg Leg Extensions","p":"4 × 12 each side","rest":"Rest 90 s","id":"leg-extension","log":1}]}]},{"d":20,"k":"wod","b":[{"c":"strength","x":[{"n":"Pull-Ups","p":"5 × 5","rest":"Rest 90 s","id":"pull-up","log":1},{"n":"Straight-Arm Pulldown","p":"4 × 12–15","rest":"Rest 60 s","id":"straight-arm-pulldown","log":1},{"n":"Single-Arm Dumbbell Row","p":"4 × 6–8","rest":"Rest 60 s","id":"one-arm-dumbbell-row","log":1},{"n":"T-Bar Row","p":"4 × 6–8","rest":"Rest 60 s","log":1}]},{"c":"metcon","x":[{"n":"Run","q":"1,000 m","id":"run"},{"n":"Burpee Box Jump-Overs","q":"50","id":"burpee","easy":"Easier: a burpee, then step over the box"},{"n":"Bar Muscle-Ups","q":"20","easy":"Easier: chest-to-bar pull-ups, or pull-ups"}],"f":"For time"}]},{"d":21,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":22,"k":"push","b":[{"c":"strength","x":[{"n":"DB Seated Shoulder Press","p":"4 × 8","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"Lateral Raise","p":"2 × 8","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"DB Incline Chest Press","p":"4 × 8","rest":"Rest 90 s","id":"incline-dumbbell-press","log":1},{"n":"Alternating Neutral-Grip Front Raise","p":"3 × 12","rest":"Rest 90 s","id":"front-raise","log":1}]},{"c":"superset","x":[{"n":"Cable Rope Overhead Extension","q":"8","id":"overhead-triceps-extension"},{"n":"Cable Rope Tricep Pushdown","q":"8","id":"triceps-pushdown"}],"f":"3 sets","r":"Rest 2–3 min"}]},{"d":23,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Back Squat","p":"1 × 10","id":"back-squat","pct":[50],"lift":"squat","log":1},{"n":"Back Squat","p":"1 × 8","id":"back-squat","pct":[60],"lift":"squat"},{"n":"Back Squat","p":"1 × 6","id":"back-squat","pct":[70],"lift":"squat"},{"n":"Back Squat","p":"1 × 4","id":"back-squat","pct":[80],"lift":"squat"},{"n":"Back Squat","p":"1 × 2","id":"back-squat","pct":[90],"lift":"squat"}],"t":"Squat pyramid","r":"Rest 2 min between sets"},{"c":"accessories","x":[{"n":"Quad Extension","p":"3 × 8","rest":"Rest 2 min","id":"leg-extension","log":1}]},{"c":"metcon","x":[{"n":"Cal Ski","q":"20","id":"ski-erg"},{"n":"Wall Balls (6/9 kg)","q":"15","id":"wall-ball"},{"n":"Strict Pull-Ups","q":"5","id":"pull-up","easy":"Easier: banded pull-ups or ring rows"}],"f":"4 rounds for time","r":"Rest 60 s between rounds"},{"c":"accessories","x":[{"n":"Single-Leg KB RDL","q":"8 each side","id":"single-leg-rdl"},{"n":"Cossack Squats","q":"8 each side","id":"side-lunge"}],"f":"2 rounds","r":"Rest 2 min"}]},{"d":24,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":25,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Deadlift + Clean + Hang Clean","p":"Build to a heavy complex"},{"n":"Deadlift + Clean + Hang Clean","p":"Then 3 × 3","rest":"Rest 2–3 min","pct":[85],"lift":"clean","log":1},{"n":"Deficit Clean Pull","p":"3 × 5","rest":"Rest 2 min","pct":[85],"lift":"clean","log":1}],"t":"Clean work"},{"c":"wod","x":[{"n":"Double Unders","q":"40","id":"double-under","g":"A","easy":"Easier: twice as many single unders"},{"n":"Chest-to-Bar Pull-Ups","q":"20","id":"pull-up","g":"A","easy":"Easier: pull-ups, or banded pull-ups"},{"n":"Cleans @ 42.5 kg","q":"Max reps","id":"power-clean","g":"A"},{"n":"Double Unders","q":"40","id":"double-under","g":"B","easy":"Easier: twice as many single unders"},{"n":"Toes-to-Bar","q":"20","id":"toes-to-bar","g":"B","easy":"Easier: hanging knee raises"},{"n":"Snatches @ 30 kg","q":"Max reps","id":"snatch","g":"B"}],"f":"2 min on, 1 min off × 8 rounds, A and B in turn"}]},{"d":26,"k":"legs","b":[{"c":"strength","x":[{"n":"Barbell Front Squat","p":"4 × 4","rest":"Rest 90 s","id":"front-squat","log":1},{"n":"Alternating Lateral Lunge","p":"3 × 8 each side","rest":"Rest 90 s","id":"side-lunge","log":1},{"n":"Front-Rack Step-Up","p":"3 × 8 each side","rest":"Rest 90 s","id":"step-up","log":1},{"n":"Dumbbell Walking Lunge","p":"3 × 12 each side","rest":"Rest 90 s","id":"walking-lunge","log":1},{"n":"Seated Calf Raise","p":"3 × 12","rest":"Rest 90 s","id":"seated-calf-raise","log":1}]}]},{"d":27,"k":"wod","b":[{"c":"strength","x":[{"n":"Barbell Bent-Over Row","p":"3 × 8","rest":"Rest 90 s","id":"barbell-row","log":1},{"n":"Lat Pulldown","p":"4 × 6","rest":"Rest 90 s","id":"lat-pulldown","log":1},{"n":"Lying Lat Pullover","p":"3 × 8","rest":"Rest 90 s","log":1},{"n":"Cable Bicep Curl","p":"2 × 10","rest":"Rest 90 s","id":"cable-curl","log":1}]},{"c":"metcon","x":[{"n":"Run","q":"10 × 400 m","id":"run","note":"RPE 8"}],"f":"For time","r":"Rest as long as each run took"},{"c":"core","x":[{"n":"Weighted Knee Raises","q":"8–12","id":"hanging-leg-raise","g":"Minute 1"},{"n":"Russian Dips","q":"8–12","g":"Minute 2"},{"n":"Wall-Facing Handstand Hold","q":"20–30 s","g":"Minute 3","easy":"Easier: a pike hold with your feet on a box"}],"t":"Core and skill EMOM","f":"EMOM 15 min (5 cycles)"}]},{"d":28,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":29,"k":"push","b":[{"c":"strength","x":[{"n":"Standing Arnold Press","p":"4 × 6","rest":"Rest 90 s","log":1},{"n":"DB Chest Press","p":"3 × 8","rest":"Rest 90 s","id":"dumbbell-bench-press","log":1},{"n":"T Raise","p":"3 × 6","rest":"Rest 90 s","log":1},{"n":"Overhead Tricep Extension","p":"3 × 8","rest":"Rest 90 s","id":"overhead-triceps-extension","log":1},{"n":"Cable Rope Tricep Pushdown","p":"4 sets: 6, 8, 10, 12 reps","rest":"Rest 90 s","id":"triceps-pushdown","note":"Lower the weight each set","log":1}]}]},{"d":30,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Paused Back Squat","p":"5 × 5","rest":"Rest 2–3 min","id":"back-squat","pct":[60,70],"lift":"squat","note":"2-second pause at the bottom","log":1},{"n":"Goblet Squat (heavy, wide stance)","p":"3 × 8","rest":"Rest 2 min","id":"goblet-squat","log":1}]},{"c":"metcon","x":[{"n":"Cal Ski","id":"ski-erg"},{"n":"DB Snatch","id":"dumbbell-snatch"},{"n":"Burpee Box Jump","id":"burpee"}],"f":"3 sets for time: 15, 12, 9 reps","r":"Rest 90 s"},{"c":"accessories","x":[{"n":"Turkish Get-Up","q":"5/5","id":"turkish-get-up"},{"n":"Patrick Step-Down","q":"8/8"}],"f":"2 rounds","r":"Rest 60 s"}]},{"d":31,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":32,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Squat Snatch","p":"5 × 3","rest":"Rest 30 s","id":"snatch","pct":[75],"lift":"snatch","log":1},{"n":"Band-Assisted Squat Jumps","p":"5 sets","rest":"Rest 2 min","id":"jump-squat"},{"n":"Front Squat","p":"5 × 3","rest":"Rest 2 min","id":"front-squat","note":"3-second lowering","log":1}],"t":"Snatch work"},{"c":"wod","x":[{"n":"Toes-to-Bar","q":"20","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Wall Balls","q":"30","id":"wall-ball"},{"n":"Run","q":"400 m","id":"run"}],"f":"5 rounds for time"}]},{"d":33,"k":"legs","b":[{"c":"strength","x":[{"n":"Leg Press (heavy)","p":"5 × 3","rest":"Rest 2–3 min","id":"leg-press","log":1},{"n":"Hip Thrust","p":"3 × 8","rest":"Rest 2 min","id":"hip-thrust","log":1},{"n":"Dumbbell Romanian Deadlift","p":"3 × 8","rest":"Rest 2 min","id":"dumbbell-rdl","log":1},{"n":"Bulgarian Split Squat","p":"3 × 8 each side","rest":"Rest 2 min","id":"bulgarian-split-squat","log":1}]}]},{"d":34,"k":"wod","b":[{"c":"strength","x":[{"n":"Lat Pulldown","p":"4 × 8","rest":"Rest 90 s","id":"lat-pulldown","log":1},{"n":"Close-Grip Seated Row","p":"3 × 8","rest":"Rest 90 s","id":"seated-cable-row","log":1},{"n":"Kneeling Cable Face Pull","p":"3 × 10","rest":"Rest 90 s","id":"face-pull","log":1},{"n":"Single-Arm Dumbbell Row","p":"3 × 8","rest":"Rest 90 s","id":"one-arm-dumbbell-row","log":1}]},{"c":"metcon","x":[{"n":"Cal Bike Erg","q":"24","id":"exercise-bike"},{"n":"Power Cleans (70/100 kg or 80% of your clean)","q":"5","id":"power-clean","pct":[80],"lift":"clean"},{"n":"Toes-to-Bar","q":"19","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Double Unders","q":"99","id":"double-under","easy":"Easier: twice as many single unders"}],"f":"AMRAP 24 min"}]},{"d":35,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":36,"k":"push","b":[{"c":"strength","x":[{"n":"Lateral Raises","p":"3 × 8","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"Seated Shoulder Press","p":"4 × 12","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"Overhead Cable Tricep Extension","p":"3 × 12","rest":"Rest 90 s","id":"overhead-triceps-extension","log":1},{"n":"Tricep Pushdown","p":"3 × 12","rest":"Rest 90 s","id":"triceps-pushdown","log":1},{"n":"Incline Dumbbell Chest Press","p":"4 × 8","rest":"Rest 90 s","id":"incline-dumbbell-press","log":1},{"n":"Neutral-Grip Front Raise","p":"3 × 8","rest":"Rest 90 s","id":"front-raise","log":1}]}]},{"d":37,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Box Squat","p":"4 × 8","rest":"Rest 2 min","id":"back-squat","pct":[80,90],"lift":"squat","log":1},{"n":"Quad Extension","p":"4 × 8","rest":"Rest 2 min","id":"leg-extension","log":1}]},{"c":"metcon","x":[{"n":"Cal Row","q":"16","id":"rowing-machine","g":"A"},{"n":"DB Devil Press (15/22.5 kg)","q":"8","id":"devil-press","g":"A"},{"n":"Cal Bike","q":"12","id":"exercise-bike","g":"B"},{"n":"Hand-Release Push-Ups","q":"15","id":"push-up","g":"B"}],"f":"2 min × 10 rounds, A and B in turn"},{"c":"accessories","x":[{"n":"Pec Doorway Stretch","q":"30 s each side","id":"chest-stretch"},{"n":"World’s Greatest Stretch","q":"8/8","id":"worlds-greatest-stretch"}],"f":"2 rounds"}]},{"d":38,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":39,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Hip Clean","p":"EMOM 5 min: 3 reps","pct":[60],"lift":"clean","log":1},{"n":"Clean + Power Clean + Front Squat","p":"5 sets","rest":"Rest 2 min","pct":[75],"lift":"clean","log":1}],"t":"Clean work"},{"c":"wod","x":[{"n":"Handstand Push-Ups","easy":"Easier: pike push-ups with your feet on a box"},{"n":"Toes-to-Bar","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Burpees","id":"burpee"}],"f":"21–15–9 for time"}]},{"d":40,"k":"legs","b":[{"c":"strength","x":[{"n":"Heel-Elevated Back Squat","p":"3 × 12","rest":"Rest 90 s","id":"back-squat","log":1},{"n":"Goblet Squat","p":"3 × 16","rest":"Rest 90 s","id":"goblet-squat","log":1},{"n":"Narrow-Stance Leg Press","p":"3 × 8","rest":"Rest 90 s","id":"leg-press","log":1},{"n":"Single-Leg Leg Extension","p":"3 × 10 each side","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"Leg Extension","p":"3 × 10","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"DB Spanish Squat","p":"3 × 12","rest":"Rest 90 s","log":1}]}]},{"d":41,"k":"wod","b":[{"c":"strength","x":[{"n":"Weighted Pull-Ups","p":"2 sets, as many reps as you can","rest":"Rest 90 s","id":"pull-up","log":1,"easy":"Easier: pull-ups"},{"n":"Pull-Ups","p":"2 × 5–8","rest":"Rest 90 s","id":"pull-up","log":1},{"n":"Banded Pull-Ups","p":"1 set, as many reps as you can","rest":"Rest 90 s","id":"assisted-pull-up","log":1},{"n":"DB Single-Arm Row","p":"3 × 10","rest":"Rest 90 s","id":"one-arm-dumbbell-row","log":1},{"n":"Heavy Lat Pulldown","p":"3 × 6–8","rest":"Rest 90 s","id":"lat-pulldown","log":1}]},{"c":"metcon","x":[{"n":"Ski Erg","q":"500 m","id":"ski-erg"},{"n":"Row","q":"500 m","id":"rowing-machine"},{"n":"Bike Erg","q":"1,000 m","id":"exercise-bike"}],"t":"Acid Bath","f":"For time","note":"Time cap: 6 min (men)"}]},{"d":42,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":43,"k":"push","b":[{"c":"strength","x":[{"n":"Plate-Loaded Fly","p":"4 × 12–15","rest":"Rest 90 s","log":1},{"n":"Plate-Loaded Seated Chest Press","p":"5 × 8–10","rest":"Rest 90 s","id":"chest-press-machine","log":1},{"n":"Incline Barbell Press","p":"4 × 15","rest":"Rest 90 s","id":"incline-barbell-press","log":1}]},{"c":"superset","x":[{"n":"Cable Press","q":"12"},{"n":"Pin-Loaded Seated Press","q":"10"}],"t":"Superset A","f":"4 sets","r":"No rest between the two; 90 s after each superset"},{"c":"superset","x":[{"n":"Tricep Dip","q":"10–12","id":"chest-dip"},{"n":"Rope Overhead Cable Extension","q":"12","id":"overhead-triceps-extension"}],"t":"Superset B","f":"4 sets","r":"No rest between the two; 90 s after each superset"},{"c":"accessories","x":[{"n":"Tricep Cable Kickback","p":"4 × 10","rest":"Rest 90 s","id":"triceps-kickback","log":1}]}]},{"d":44,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike Erg","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"strength","x":[{"n":"Back Squat","p":"4 × 2","id":"back-squat","pct":[85,90],"lift":"squat","log":1},{"n":"Back Squat","p":"2 × 4","rest":"Rest 2–3 min","id":"back-squat","pct":[75],"lift":"squat"},{"n":"Sled Push (heavy)","p":"6 lengths","rest":"Rest as needed","id":"sled-push"}],"t":"Heavy squat"},{"c":"metcon","x":[{"n":"Cal Bike Erg","q":"20","id":"exercise-bike"},{"n":"Toes-to-Bar","q":"20","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Dumbbell Snatches (15/22.5 kg)","q":"20","id":"dumbbell-snatch"}],"f":"4 rounds for time","r":"Rest 30 s between rounds"},{"c":"accessories","x":[{"n":"Cat-Cow Flow","q":"60 s","id":"cat-cow"},{"n":"Pigeon Pose","q":"30 s each side"}],"f":"2 rounds"}]},{"d":45,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":46,"k":"olympic","b":[{"c":"warm","x":[{"n":"On an erg","q":"5–10 min","id":"rowing-machine"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Power Snatch","p":"6 × 2","rest":"Rest 2 min","id":"snatch","pct":[70],"lift":"snatch","log":1},{"n":"Snatch Pull","p":"1 × 3","pct":[85],"lift":"snatch","log":1},{"n":"Snatch Pull","p":"1 × 3","pct":[90],"lift":"snatch"},{"n":"Snatch Pull","p":"1 × 3","pct":[95],"lift":"snatch"},{"n":"Snatch Pull","p":"1 × 3","rest":"Rest 2 min","pct":[85],"lift":"snatch"}],"t":"Snatch work"},{"c":"metcon","x":[{"n":"Dumbbell Thrusters","id":"dumbbell-thruster"},{"n":"Double Unders","id":"double-under","easy":"Easier: twice as many single unders"},{"n":"Pull-Ups","id":"pull-up","easy":"Easier: banded pull-ups or ring rows"}],"f":"20–16–12–8 for time"}]},{"d":47,"k":"legs","b":[{"c":"strength","x":[{"n":"Barbell Front Squat","p":"4 × 4","rest":"Rest 90 s","id":"front-squat","log":1},{"n":"Alternating Lateral Lunge","p":"3 × 8","rest":"Rest 90 s","id":"side-lunge","log":1},{"n":"Front-Rack Step-Up","p":"3 × 8","rest":"Rest 90 s","id":"step-up","log":1},{"n":"Dumbbell Walking Lunge","p":"3 × 12","rest":"Rest 90 s","id":"walking-lunge","log":1},{"n":"Seated Calf Raise","p":"3 × 12","rest":"Rest 90 s","id":"seated-calf-raise","log":1}]}]},{"d":48,"k":"wod","b":[{"c":"strength","x":[{"n":"Close-Grip Seated Row","p":"4 × 12","rest":"Rest 90 s","id":"seated-cable-row","log":1},{"n":"Chest-Supported Row","p":"4 × 15","rest":"Rest 90 s","log":1},{"n":"Upper-Back Rope Pull","p":"4 × 12","rest":"Rest 90 s","log":1},{"n":"Single-Arm Gorilla Row","p":"4 × 12 each side","rest":"Rest 90 s","log":1}]},{"c":"metcon","x":[{"n":"Cal Row","q":"40","id":"rowing-machine"}],"f":"Start with","note":"Then go straight into the rounds below"},{"c":"metcon","x":[{"n":"GHD Sit-Ups","q":"20","id":"sit-up","easy":"Easier: sit-ups on a mat"},{"n":"Sandbag Carry (50–70 kg)","q":"20 m","id":"sandbag-carry"}],"f":"4 rounds"}]},{"d":49,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":50,"k":"push","b":[{"c":"strength","x":[{"n":"Pec Deck","p":"4 × 12","rest":"Rest 90 s","id":"pec-deck","log":1},{"n":"Standing Single-Arm Lateral Raise","p":"3 × 8–10","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"Dumbbell Lateral Raise","p":"2 × 12","rest":"Rest 90 s","id":"lateral-raise","log":1},{"n":"Dumbbell Shrugs","p":"4 × 12","rest":"Rest 90 s","id":"shrug","log":1},{"n":"Dumbbell Coffin Press","p":"4 × 10–12","rest":"Rest 90 s","log":1},{"n":"Tricep Dip","p":"4 × 10–12","rest":"Rest 60 s","id":"chest-dip","log":1},{"n":"Banded Tricep Pushdown","p":"4 × 20","rest":"Rest 90 s","id":"band-pushdown","log":1}]}]},{"d":51,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"power","x":[{"n":"Seated Box Jumps","q":"4","id":"box-jump"},{"n":"Max Broad Jumps","q":"3","id":"broad-jump"}],"t":"Power preparation","f":"2 rounds","r":"Rest 60 s"},{"c":"strength","x":[{"n":"Speed Squats","p":"5 × 5","rest":"Rest 2 min","id":"back-squat","pct":[50],"lift":"squat","log":1},{"n":"Barbell Split Squat","p":"3 × 8 each side","rest":"Rest 2–3 min","id":"split-squat","log":1}]},{"c":"metcon","x":[{"n":"Cal Ski","q":"40","id":"ski-erg"},{"n":"Walking Dumbbell Lunges (2 × 15/22.5 kg)","q":"30 steps","id":"walking-lunge"},{"n":"Wall Balls (6/9 kg)","q":"20","id":"wall-ball"},{"n":"Dual Dumbbell Push Press","q":"10","id":"push-press"}],"f":"3 sets","r":"Rest 60 s"},{"c":"accessories","x":[{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Pigeon Pose","q":"30 s each side"}],"f":"3 rounds"}]},{"d":52,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":53,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Hang Clean + Front Squat","p":"6 sets of 1 + 1","rest":"Rest 2 min","id":"hang-power-clean","pct":[70],"lift":"clean","log":1},{"n":"Clean Pull","p":"1 × 3","pct":[85],"lift":"clean","log":1},{"n":"Clean Pull","p":"1 × 3","pct":[90],"lift":"clean"},{"n":"Clean Pull","p":"1 × 3","pct":[95],"lift":"clean"},{"n":"Clean Pull","p":"1 × 3","rest":"Rest 2 min","pct":[85],"lift":"clean"}],"t":"Clean work"},{"c":"wod","x":[{"n":"Cal Row","q":"6–8","id":"rowing-machine","g":"Minute 1"},{"n":"Burpees Over the Rower","q":"8","id":"burpee","g":"Minute 1"},{"n":"Double Unders","q":"50","id":"double-under","g":"Minute 2","easy":"Easier: twice as many single unders"},{"n":"Cal Bike","q":"8","id":"exercise-bike","g":"Minute 3"},{"n":"Bar Muscle-Ups","q":"6","g":"Minute 3","easy":"Easier: chest-to-bar pull-ups, or pull-ups"},{"n":"Cal Ski","q":"6–8","id":"ski-erg","g":"Minute 4"},{"n":"Kipping Handstand Push-Ups","q":"8","g":"Minute 4","easy":"Easier: pike push-ups with your feet on a box"}],"f":"EMOM 24 min (6 rounds)"}]},{"d":54,"k":"legs","b":[{"c":"strength","x":[{"n":"Heel-Elevated Back Squat","p":"4 × 12","rest":"Rest 90 s","id":"back-squat","log":1},{"n":"Goblet Squat","p":"4 × 16","rest":"Rest 90 s","id":"goblet-squat","log":1},{"n":"Narrow-Stance Leg Press","p":"4 × 8","rest":"Rest 90 s","id":"leg-press","log":1},{"n":"Single-Leg Leg Extension","p":"4 × 10 each side","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"Leg Extension","p":"4 × 10","rest":"Rest 90 s","id":"leg-extension","log":1},{"n":"Dumbbell Spanish Squat","p":"4 × 12","rest":"Rest 90 s","log":1}]}]},{"d":55,"k":"wod","b":[{"c":"strength","x":[{"n":"Deadlift","p":"4 × 10–12","rest":"Rest 90 s","id":"deadlift","log":1},{"n":"T-Bar Row","p":"4 × 15","rest":"Rest 90 s","log":1},{"n":"Smith Machine Row","p":"4 × 12","rest":"Rest 90 s","log":1},{"n":"Close-Grip Lat Pulldown","p":"4 × 12","rest":"Rest 90 s","id":"lat-pulldown","log":1}]},{"c":"metcon","x":[{"n":"Rope Climbs (15 ft)","q":"2","easy":"Easier: rope pulls from lying to standing"},{"n":"Single-Arm Dumbbell Thrusters","q":"15","id":"dumbbell-thruster"},{"n":"Toes-to-Bar","q":"10","id":"toes-to-bar","easy":"Easier: hanging knee raises"},{"n":"Single-Arm Dumbbell Hang Clean & Jerks","q":"15"}],"f":"Every 3 min for 12 min"},{"c":"finisher","x":[{"n":"Bicep Curls","q":"10 each arm","id":"dumbbell-curl"},{"n":"Bent-Over Rows","q":"10","id":"barbell-row"},{"n":"One-and-a-Quarter Bench Press","q":"10","id":"barbell-bench-press"},{"n":"Dead Hang","q":"30 s"}],"t":"Pump finisher","f":"3 rounds","r":"Rest 2 min"}]},{"d":56,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":57,"k":"push","b":[{"c":"strength","x":[{"n":"Incline Barbell Press","p":"4 × 10–12","rest":"Rest 90 s","id":"incline-barbell-press","log":1},{"n":"Dumbbell Bench Press","p":"4 × 12","rest":"Rest 90 s","id":"dumbbell-bench-press","log":1},{"n":"Cable Fly","p":"4 × 10–12","rest":"Rest 90 s","id":"cable-crossover","log":1},{"n":"Skullcrusher","p":"4 × 8","rest":"Rest 90 s","id":"skull-crusher","log":1},{"n":"Dumbbell Pullover","p":"4 × 12","rest":"Rest 90 s","log":1}]}]},{"d":58,"k":"squat","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5 min","id":"exercise-bike"}]},{"c":"mobility","x":[{"n":"90/90 Hip Rotations","q":"10"},{"n":"Adductor Rock Backs","q":"10/10"}],"f":"2 rounds"},{"c":"power","x":[{"n":"Seated Box Jumps","q":"4","id":"box-jump"},{"n":"Max Broad Jumps","q":"3","id":"broad-jump"}],"t":"Power preparation","f":"2 rounds","r":"Rest 60 s"},{"c":"strength","x":[{"n":"Back Squat","p":"4 × 6–8","rest":"Rest 2–3 min","id":"back-squat","pct":[75],"lift":"squat","log":1},{"n":"Bulgarian Split Squat","p":"3 × 8 each side","rest":"Rest 2–3 min","id":"bulgarian-split-squat","log":1}]},{"c":"metcon","x":[{"n":"Ski Erg","q":"500 m","id":"ski-erg"},{"n":"Burpees to a Target","q":"20","id":"burpee"},{"n":"Run","q":"500 m","id":"run"},{"n":"Sled Push","q":"25 m","id":"sled-push"},{"n":"Row","q":"500 m","id":"rowing-machine"},{"n":"Wall Balls","q":"30","id":"wall-ball"}],"f":"3 rounds for time"}]},{"d":59,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":60,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"Plate Shoulder Internal/External Rotations","q":"10–15"},{"n":"Banded Pull-Aparts","q":"10–15","id":"band-pull-apart"},{"n":"Scapular Push-Ups","q":"10–15"},{"n":"Pec Stretch","q":"20 s each side","id":"chest-stretch"}],"f":"3 rounds"},{"c":"primer","x":[{"n":"KB Upside-Down Hold","q":"20 s each side"},{"n":"Barbell Overhead Squats","q":"10","id":"overhead-squat"},{"n":"Barbell High Snatch Pulls","q":"8–10"},{"n":"Muscle Snatches","q":"6"},{"n":"Barbell Snatch Balances","q":"6"}],"t":"Snatch primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Snatch","p":"3 × 3","rest":"Rest 2 min","id":"snatch","pct":[85,90],"lift":"snatch","log":1},{"n":"Power Snatch","p":"3 × 2","rest":"Rest 2 min","id":"snatch","pct":[80],"lift":"snatch","log":1},{"n":"Panda Pulls","p":"Build to 4 × 3","pct":[105],"lift":"snatch","log":1},{"n":"Snatch-Grip Upright Row","p":"3 × 8","rest":"Rest 90 s","id":"upright-row","note":"Light and fast","log":1}],"t":"Snatch work"},{"c":"wod","x":[{"n":"V-Ups","q":"40","id":"v-up"},{"n":"Deadlifts (70 kg women / 102 kg men)","q":"8","id":"deadlift"},{"n":"Run","q":"800 m","id":"run"},{"n":"V-Ups","q":"30","id":"v-up"},{"n":"Deadlifts","q":"4","id":"deadlift"},{"n":"Run","q":"400 m","id":"run"},{"n":"V-Ups","q":"20","id":"v-up"},{"n":"Deadlifts","q":"2","id":"deadlift"},{"n":"Run","q":"200 m","id":"run"}],"f":"For time"}]},{"d":61,"k":"legs","b":[{"c":"strength","x":[{"n":"Leg Extension","p":"3 × 8 each side","rest":"Rest 60 s","id":"leg-extension","log":1},{"n":"Front Squat","p":"3 × 12","rest":"Rest 90 s","id":"front-squat","log":1},{"n":"Narrow Leg Press","p":"3 × 16","rest":"Rest 60 s","id":"leg-press","log":1},{"n":"Single-Leg Leg Extension","p":"3 × 8 each side","rest":"Rest 60 s","id":"leg-extension","log":1},{"n":"Stiff-Leg Deadlift","p":"3 × 16","rest":"Rest 90 s","id":"romanian-deadlift","log":1}]}]},{"d":62,"k":"wod","b":[{"c":"strength","x":[{"n":"Chest-Supported Single-Arm Row","p":"4 sets: 15, 10, 8, 8 reps","rest":"Rest 90 s","note":"Add weight each set","log":1},{"n":"Pull-Ups","p":"3 × 12","rest":"Rest 90 s","id":"pull-up","log":1},{"n":"T-Bar Row","p":"4 sets: 15, 12, 12, 15 reps","rest":"Rest 90 s","log":1},{"n":"Weighted Hyperextension","p":"4 × 12","rest":"Rest 90 s","id":"back-extension","log":1}]},{"c":"metcon","x":[{"n":"Cal Echo Bike","q":"20","id":"air-bike"},{"n":"Bar Muscle-Ups","q":"8","easy":"Easier: chest-to-bar pull-ups, or pull-ups"}],"f":"5 rounds of a 4-min AMRAP","r":"Rest 90 s between rounds"}]},{"d":63,"k":"mobility","b":[{"c":"mobility","x":[{"n":"World’s Greatest Stretch","q":"8 each side","id":"worlds-greatest-stretch"},{"n":"Couch Stretch","q":"20 s each side","id":"hip-flexor-stretch"},{"n":"Cat-Cow","q":"20 s","id":"cat-cow"},{"n":"Hip 90/90 Stretch","q":"20 s"},{"n":"Isometric Horse Stance Squat Hold","q":"30 s"}],"f":"3 rounds"}]},{"d":64,"k":"push","b":[{"c":"strength","x":[{"n":"Incline Press","p":"4 × 12","rest":"Rest 90 s","id":"incline-barbell-press","log":1},{"n":"Pec Deck","p":"4 × 12","rest":"Rest 90 s","id":"pec-deck","log":1},{"n":"Dumbbell Seated Strict Press","p":"4 × 12","rest":"Rest 90 s","id":"dumbbell-shoulder-press","log":1},{"n":"Cable Fly","p":"4 × 12","rest":"Rest 90 s","id":"cable-crossover","log":1},{"n":"Dumbbell Coffin Press","p":"4 × 10–12","rest":"Rest 90 s","log":1},{"n":"Tricep Dip","p":"4 × 10–12","rest":"Rest 60 s","id":"chest-dip","log":1},{"n":"Dumbbell Pullover","p":"3 × 16","rest":"Rest 90 s","log":1}]}]},{"d":65,"k":"squat","b":[{"c":"test","x":[{"n":"Back Squat","p":"A true 1-rep max","id":"back-squat","log":1,"test":"squat_retest"}],"note":"Retest your max back squat"},{"c":"metcon","x":[{"n":"Cal Bike","q":"12","id":"exercise-bike"},{"n":"Devil Press","q":"12","id":"devil-press"},{"n":"Wall Balls","q":"12","id":"wall-ball"}],"f":"6 sets","r":"Rest 3 min between sets"},{"c":"accessories","x":[{"n":"Cat-Cow Flow","q":"60 s","id":"cat-cow"},{"n":"Pigeon Pose","q":"30 s each side"}],"t":"Mobility","f":"2 rounds"}]},{"d":66,"k":"olympic","b":[{"c":"warm","x":[{"n":"Bike or cardio","q":"5–10 min","id":"exercise-bike"}]},{"c":"activation","x":[{"n":"90/90 Hip Rotations","q":"10–15"},{"n":"Single-Leg RDL","q":"10–15","id":"single-leg-rdl"},{"n":"Air Squats","q":"10–15","id":"bodyweight-squat"},{"n":"Front Rack Stretch","q":"20 s each side"}],"t":"Mobility circuit","f":"3 rounds"},{"c":"primer","x":[{"n":"Clean High Pulls","q":"5"},{"n":"Front Squats","q":"10","id":"front-squat"},{"n":"Tall Cleans","q":"5"}],"t":"Clean primer","f":"2 rounds"},{"c":"lift","x":[{"n":"Hang Clean (2-second pause above the knee)","p":"4 × 2","id":"hang-power-clean","pct":[80],"lift":"clean","log":1},{"n":"Push Press + Push Jerk","p":"3 sets: 2 push press + 1 push jerk","id":"push-press","note":"70% (RPE 7)","log":1},{"n":"Clean Pull (1-second pause below the knee)","p":"4 × 3","pct":[90],"lift":"clean","log":1}],"t":"Clean work"},{"c":"wod","x":[{"n":"Handstand Push-Ups","q":"10","easy":"Easier: pike push-ups with your feet on a box"},{"n":"Pull-Ups","q":"10","id":"pull-up","easy":"Easier: banded pull-ups or ring rows"}],"f":"10 rounds for time"}]}]}$plan$::jsonb)
on conflict (code) do update set name = excluded.name, total = excluded.total, sort = excluded.sort, data = excluded.data, updated_at = now();
$u20261213000077$;
  insert into app.schema_migrations (version) values ('20261213000077_habits_and_plan');
end $bu20261213000077$;

-- ===== 20261213000078_no_sun_salutation =====
do $bu20261213000078$ begin
  if exists (select 1 from app.schema_migrations where version = '20261213000078_no_sun_salutation') then raise notice 'already has 20261213000078_no_sun_salutation'; return; end if;
  execute $u20261213000078$
-- Part 62: no sun salutations (owner, 13 Dec 2026). Part 77's catalogue swaps the "12 sun salutations" habit for
-- "15 min bodyweight workout" and renames "Breathwork or pranayama" to "Breathing exercises".
-- * Anyone who had picked sun salutations keeps their run: the pick and the days they ticked move to the bodyweight workout.
-- * The staff exercise list's Surya Namaskar (from the first setup) is switched off. Nothing is deleted.

update public.challenge_runs r
set picks = (select jsonb_agg(case when x = 'sun_salute' then 'bodyweight15' else x end order by o) from jsonb_array_elements_text(r.picks) with ordinality p(x, o)),
    habits = (select coalesce(jsonb_object_agg(k, (select coalesce(jsonb_agg(distinct case when y = 'sun_salute' then 'bodyweight15' else y end), '[]'::jsonb)
                                                   from jsonb_array_elements_text(v) y)), '{}'::jsonb)
              from jsonb_each(r.habits) e(k, v) where jsonb_typeof(v) = 'array'),
    updated_at = now()
where coalesce(r.picks, '[]'::jsonb) ? 'sun_salute'
   or exists (select 1 from jsonb_each(r.habits) e(k, v) where jsonb_typeof(v) = 'array' and v ? 'sun_salute');

update public.exercises set active = false where active and lower(trim(name)) in ('surya namaskar', 'surya namaskara', 'sun salutation', 'sun salutations');
$u20261213000078$;
  insert into app.schema_migrations (version) values ('20261213000078_no_sun_salutation');
end $bu20261213000078$;

-- ===== 20261218000079_codes_never_clash =====
do $bu20261218000079$ begin
  if exists (select 1 from app.schema_migrations where version = '20261218000079_codes_never_clash') then raise notice 'already has 20261218000079_codes_never_clash'; return; end if;
  execute $u20261218000079$
-- Part 63: a new number never clashes with one already used, and clients brought over from YDL aren't told "we miss you" for days before they came.
-- Bill and receipt numbers carry on YDL's series (SFG/00553/25-26 …). With the numbering set to restart each year and
-- a fixed "/25-26" ending, the first bill of 2027 would be SFG/00001/25-26 again: once YDL's full history is here
-- that number is taken, and the bill couldn't be saved. Now a number already in use is skipped, for every series
-- (bills, receipts, member and enquiry codes, plan, batch and team codes).

create or replace function app.code_taken(p_studio uuid, p_kind text, p_code text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case p_kind
    when 'invoice' then exists (select 1 from public.subscriptions x where x.studio_id = p_studio and x.invoice_no = p_code)
    when 'receipt' then exists (select 1 from public.payments x where x.studio_id = p_studio and x.receipt_no = p_code)
    when 'member_code' then exists (select 1 from public.members x where x.studio_id = p_studio and x.member_code = p_code)
    when 'enquiry_code' then exists (select 1 from public.members x where x.studio_id = p_studio and x.enquiry_code = p_code)
    when 'plan_code' then exists (select 1 from public.plans x where x.studio_id = p_studio and x.plan_code = p_code)
    when 'batch_code' then exists (select 1 from public.batches x where x.studio_id = p_studio and x.batch_code = p_code)
    when 'staff_code' then exists (select 1 from public.staff x where x.studio_id = p_studio and x.staff_code = p_code)
    when 'trainer_code' then exists (select 1 from public.staff x where x.studio_id = p_studio and x.staff_code = p_code)
    else false end;
$$;

create or replace function app.next_code(p_studio uuid, p_kind text, p_date date default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v_cfg jsonb; v_key text; v_d date; v_code text; v_tries int := 0;
begin
  select coalesce(s.settings->p_kind, '{}'::jsonb) into v_cfg from public.studios s where s.id = p_studio;
  v_d = coalesce(p_date, app.today(p_studio));
  v_key = p_kind || case v_cfg->>'restart'
    when 'year' then ':' || to_char(v_d, 'YYYY')
    when 'financial_year' then ':FY' || to_char(v_d - interval '3 months', 'YYYY')
    when 'month' then ':' || to_char(v_d, 'YYYY-MM')
    else '' end;
  loop
    v_code := app.format_number(v_cfg, app.next_counter(p_studio, v_key, coalesce((v_cfg->>'start')::bigint, 1)));
    exit when not app.code_taken(p_studio, p_kind, v_code);
    v_tries := v_tries + 1;
    if v_tries >= 100000 then raise exception 'No free % number left in this series: change its numbering in Settings', p_kind; end if;
  end loop;
  return v_code;
end $$;

-- Clients brought over from YDL: "We miss you" counts their training days from the day they came into the app, not
-- from before (their check-ins before that were in YDL, and fingerprints of clients the app didn't know yet weren't kept).
alter table public.members add column if not exists absence_from date;
comment on column public.members.absence_from is 'Absence messages count training days from this date (set when the client is brought over from YDL).';

-- Every morning: a client with a running plan who has missed 3 training days in a row gets "we miss you" (once for that
-- absence), and after 7 a second message, with a call for the front desk.
create or replace function app.run_absence_messages()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r record; m public.members; cfg jsonb; v_n int := 0; v_today date; v_after date; v_missed int; v_text text; v_second boolean;
begin
  for r in select distinct on (s.member_id) s.member_id, s.studio_id, s.id as sub_id, s.start_date, b.days, b.start_time, mm.absence_from
           from public.subscriptions s
           join public.studios st on st.id = s.studio_id and st.active
           join public.members mm on mm.id = s.member_id and mm.deleted_at is null and mm.active
           left join public.batches b on b.id = s.batch_id
           where s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
             and app.subscription_state(s) = 'active'
           order by s.member_id, s.end_date desc loop
    v_today := app.today(r.studio_id);
    cfg := app.door_settings(r.studio_id);
    continue when not coalesce((cfg->>'miss_you')::boolean, true);
    continue when extract(isodow from v_today) = 7 or app.is_holiday(r.studio_id, v_today);   -- the gym is closed
    -- Since they last came, or since the plan started (or since they came over from YDL).
    v_after := greatest(r.start_date - 1, coalesce((select max(a.date) from public.attendance a where a.member_id = r.member_id and a.status = 'present'), r.start_date - 1),
                        coalesce(nullif(cfg->>'miss_you_from', '')::date, v_today) - 1,
                        coalesce(r.absence_from, r.start_date) - 1);     -- a client brought over from YDL: from the day they came
    v_missed := app.missed_days(r.studio_id, r.days, v_after, v_today);
    continue when v_missed < 3;
    v_second := v_missed >= 7;
    continue when exists (select 1 from public.member_nudges n where n.member_id = r.member_id
                            and n.kind = case when v_second then 'absent7' else 'absent3' end and n.key = v_after::text);
    -- A client who already got the first message for this absence gets only the second one at 7 days, and the
    -- other way round: someone found at 7 days for the first time gets the second (it says "a while").
    insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'absent3', v_after::text) on conflict do nothing;
    if v_second then
      insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'absent7', v_after::text) on conflict do nothing;
    end if;
    select * into m from public.members where id = r.member_id;
    v_text := app.miss_you_text(m, v_missed, case when r.start_time is not null then app.clock_text(r.start_time) end, v_second);
    insert into public.notifications (studio_id, member_id, title, body) values (r.studio_id, m.id, 'We miss you', v_text);
    perform app.queue_site_message(m, 'whatsapp', 'irregular', v_text, null, 'absent:' || m.id || ':' || v_after || ':' || case when v_second then '7' else '3' end);
    if v_second then
      insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, subscription_id, source)
      values (r.studio_id, m.id, 'Irregular Member', now(), 'open', 'Phone',
        'Hasn''t come in for ' || v_missed || ' training days (last came ' || coalesce(to_char(nullif(v_after, r.start_date - 1), 'FMDD Mon'), 'never, plan started ' || to_char(r.start_date, 'FMDD Mon'))
        || '). Two encouraging messages have gone. Call to check how they are and help them back.', r.sub_id, 'system');
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function app.run_absence_messages() from public, anon, authenticated;
$u20261218000079$;
  insert into app.schema_migrations (version) values ('20261218000079_codes_never_clash');
end $bu20261218000079$;

-- ===== 20261218000080_member_phone_index =====
do $bu20261218000080$ begin
  if exists (select 1 from app.schema_migrations where version = '20261218000080_member_phone_index') then raise notice 'already has 20261218000080_member_phone_index'; return; end if;
  execute $u20261218000080$
-- Part 64: finding a client by mobile number uses an index, and a bill's plan is picked the same way every time.
-- Bringing YDL's 2,000+ clients over looks each one up by mobile; without this every lookup read the whole client
-- list, and a few hundred clients took a minute. The desk's lookups by mobile get the same speed-up.
create index if not exists members_import_phone_idx on public.members (studio_id, app.import_phone(phone)) where deleted_at is null;

-- Two plans with the same name (YDL has two "One Week" plans) were picked in no fixed order, so a second import could
-- add the same bill again under the other one. The choice is now fixed: active first, then the oldest, then by id.
do $$
declare d text;
begin
  d := pg_get_functiondef('app.import_subscription_row(uuid, jsonb)'::regprocedure);
  if strpos(d, 'order by pl.active desc, pl.created_at limit 1') > 0 then
    execute replace(d, 'order by pl.active desc, pl.created_at limit 1', 'order by pl.active desc, pl.created_at, pl.id limit 1');
  end if;
end $$;
$u20261218000080$;
  insert into app.schema_migrations (version) values ('20261218000080_member_phone_index');
end $bu20261218000080$;

-- ===== 20261220000081_justdial_fields =====
do $bu20261220000081$ begin
  if exists (select 1 from app.schema_migrations where version = '20261220000081_justdial_fields') then raise notice 'already has 20261220000081_justdial_fields'; return; end if;
  execute $u20261220000081$
-- Shaan Fitness · part 65: Justdial leads, whatever Justdial calls its fields.
--
-- Justdial publishes no field list, and set-ups differ. The lead link now takes the usual other names too
-- (full_name / customer_name, mobile_no / contact_no, service, email_id …), with spaces, dashes and underscores ignored,
-- and keeps what the person wrote (requirement / message / comments / remarks) on the enquiry and the follow-up.
-- The same mobile sent again within a day under a new lead id is listed as "Sent again": no second follow-up or
-- notification, so a repeat or test push doesn't send the desk to call the same person twice.
-- A lead for someone who already has an open enquiry call today goes on that call (it used to stop with an error).

alter table public.justdial_leads add column if not exists requirement text;
alter table public.justdial_leads drop constraint if exists justdial_leads_result_check;
alter table public.justdial_leads add constraint justdial_leads_result_check check (result in ('new', 'known', 'repeat', 'test', 'no_mobile'));

-- The first field that has a value, by its names in order (names compared without case, spaces, dashes or underscores).
create or replace function app.jd_pick(p jsonb, variadic k text[])
returns text language sql immutable set search_path = '' as $$
  select v from (
    select nullif(trim(e.value #>> '{}'), '') as v, u.n
    from unnest(k) with ordinality as u(name, n)
    join jsonb_each(p) e on regexp_replace(lower(e.key), '[^a-z0-9]', '', 'g') = u.name
  ) x where v is not null order by n limit 1;
$$;

create or replace function public.justdial_lead(p_key text, p jsonb)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid; v_lead text; v_name text; v_phone text; v_email text; v_cat text; v_area text; v_city text; v_when text; v_req text;
  v_member uuid; v_known text; v_first text; v_last text; v_id uuid; v_today date; v_raw_phone text; v_note text;
begin
  if coalesce(length(p_key), 0) < 32 then return 'INVALID KEY'; end if;
  select id into v_studio from public.studios
  where settings->'justdial'->>'key' = p_key and coalesce((settings->'justdial'->>'active')::boolean, true) limit 1;
  if v_studio is null then return 'INVALID KEY'; end if;
  perform pg_advisory_xact_lock(hashtext('justdial:' || v_studio::text));
  if (select count(*) from public.justdial_leads where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 120 then
    return 'TOO MANY';
  end if;
  p := coalesce(p, '{}'::jsonb);

  v_name := trim(coalesce(app.jd_pick(p, 'prefix', 'salutation'), '') || ' '
                 || coalesce(app.jd_pick(p, 'name', 'fullname', 'customername', 'leadname', 'contactname', 'personname', 'username', 'company', 'companyname'), ''));
  v_name := left(regexp_replace(v_name, '\s+', ' ', 'g'), 80);
  v_name := nullif(regexp_replace(v_name, '^(Mr|Mrs|Ms|Miss|Dr)\.?\s+', '', 'i'), '');
  v_name := nullif(regexp_replace(v_name, '^(Mr|Mrs|Ms|Miss|Dr)\.?$', '', 'i'), '');
  v_phone := coalesce(app.india_mobile(app.jd_pick(p, 'mobile', 'mobileno', 'mobilenumber', 'customermobile', 'cellno', 'contactmobile')),
                      app.india_mobile(app.jd_pick(p, 'phone', 'phoneno', 'phonenumber', 'contact', 'contactno', 'contactnumber', 'landline'), true));
  v_raw_phone := app.jd_pick(p, 'mobile', 'mobileno', 'mobilenumber', 'customermobile', 'cellno', 'contactmobile', 'phone', 'phoneno', 'phonenumber', 'contact', 'contactno', 'contactnumber', 'landline');
  v_email := lower(app.jd_pick(p, 'email', 'emailid', 'emailaddress', 'customeremail', 'mail'));
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := null; end if;
  v_cat := left(app.jd_pick(p, 'category', 'categoryname', 'service', 'servicename', 'searchedfor', 'keyword'), 120);
  v_req := left(regexp_replace(app.jd_pick(p, 'requirement', 'requirements', 'message', 'comments', 'comment', 'remarks', 'remark', 'query', 'enquiry', 'description', 'notes'), '\s+', ' ', 'g'), 300);
  v_area := left(app.jd_pick(p, 'area', 'brancharea', 'locality', 'location'), 120);
  v_city := left(app.jd_pick(p, 'city', 'branchcity'), 80);
  v_when := coalesce(nullif(trim(coalesce(app.jd_pick(p, 'date', 'leaddate'), '') || ' ' || coalesce(app.jd_pick(p, 'time', 'leadtime'), '')), ''),
                     app.jd_pick(p, 'datetime', 'createdat', 'leaddatetime'));
  v_lead := left(app.jd_pick(p, 'leadid', 'enquiryid', 'id'), 64);
  if v_lead is null then v_lead := 'JD-' || coalesce(v_phone, 'x') || '-' || coalesce(v_when, to_char(now(), 'YYYYMMDDHH24MI')); end if;

  -- A test from the dashboard: kept in the list, nothing else.
  if coalesce(p->>'test', '') = '1' then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, 'test', p) on conflict (studio_id, lead_id) do nothing;
    return 'RECEIVED';
  end if;
  -- The same lead again: taken once.
  if exists (select 1 from public.justdial_leads where studio_id = v_studio and lead_id = v_lead) then return 'RECEIVED'; end if;
  if v_phone is null then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_name, nullif(app.digits(v_raw_phone), ''), v_email, v_cat, v_req, v_area, v_city, 'no_mobile', p);
    return 'RECEIVED';
  end if;
  -- The same mobile within a day under another lead id: listed, but the desk already has a call for them.
  select l.member_id into v_member from public.justdial_leads l
  where l.studio_id = v_studio and l.phone = v_phone and l.result in ('new', 'known', 'repeat') and l.created_at > now() - interval '24 hours'
  order by l.created_at desc limit 1;
  if found then
    insert into public.justdial_leads (studio_id, lead_id, member_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_member, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, 'repeat', p);
    return 'RECEIVED';
  end if;

  v_today := app.today(v_studio);
  select m.id, coalesce(m.member_code, m.enquiry_code, '') || ' ' || m.full_name into v_member, v_known
  from public.members m
  where m.studio_id = v_studio and m.deleted_at is null and app.same_phone(m.phone, v_phone)
  order by (m.kind = 'member') desc, m.created_at desc limit 1;
  if v_member is null then
    v_first := left(coalesce(split_part(v_name, ' ', 1), 'Justdial'), 60);
    v_last := left(coalesce(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), case when v_name is null then 'lead' end), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, v_email, 'Just Dial', v_today,
            'From Justdial' || coalesce(': ' || v_cat, '') || coalesce(', ' || v_area, '') || coalesce(', ' || v_city, '')
            || coalesce('. They wrote: "' || v_req || '"', ''))
    returning id into v_member;
    v_known := null;
  end if;

  v_note := 'New Justdial lead' || coalesce(': searched "' || v_cat || '"', '')
          || coalesce(' in ' || nullif(concat_ws(', ', v_area, v_city), ''), '')
          || coalesce(' on ' || v_when, '')
          || coalesce('. They wrote: "' || v_req || '"', '')
          || case when v_known is not null then '. Already with you as ' || trim(v_known) || coalesce(' (gave the name ' || v_name || ')', '') else '' end
          || '. Call them now: Justdial sends the same enquiry to other gyms nearby.';
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, v_member, 'Enquiry', now(), 'open', 'Phone', v_note, 'system')
  on conflict do nothing
  returning id into v_id;
  -- They already have an open enquiry call for today (one per client a day): the lead goes on it and the desk is told.
  -- (In part 40 this stopped the lead with an error, and Justdial would have sent it again.)
  if v_id is null then
    update public.follow_ups f set notes = left(coalesce(f.notes || E'\n', '') || v_note, 4000)
    where f.id = (select x.id from public.follow_ups x where x.member_id = v_member and x.type = 'Enquiry' and x.status = 'open'
                    and (x.due_at at time zone 'Asia/Kolkata')::date = (now() at time zone 'Asia/Kolkata')::date order by x.created_at desc limit 1)
    returning f.id into v_id;
    perform app.add_alert(v_studio, 'lead', v_member, 'New Justdial lead: ' || (select m.full_name from public.members m where m.id = v_member),
                          v_note, '/clients/' || v_member || '/follow-ups', v_id);
  end if;

  insert into public.justdial_leads (studio_id, lead_id, member_id, name, phone, email, category, requirement, area, city, result, raw)
  values (v_studio, v_lead, v_member, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, case when v_known is null then 'new' else 'known' end, p);
  return 'RECEIVED';
end $$;
revoke all on function public.justdial_lead(text, jsonb) from public;
grant execute on function public.justdial_lead(text, jsonb) to anon, authenticated;

-- The owner's card: as in part 40, with what each lead wrote.
create or replace function public.justdial_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  return jsonb_build_object(
    'active', coalesce((v->>'active')::boolean, true) and v->>'key' is not null, 'key', v->>'key', 'since', v->>'since',
    'today', (select count(*) from public.justdial_leads where studio_id = p_studio and result not in ('test', 'repeat') and created_at >= (app.today(p_studio)::timestamp at time zone 'Asia/Kolkata')),
    'total', (select count(*) from public.justdial_leads where studio_id = p_studio and result not in ('test', 'repeat')),
    'leads', coalesce((select jsonb_agg(jsonb_build_object('at', l.created_at, 'name', l.name, 'phone', l.phone, 'category', l.category, 'requirement', l.requirement,
               'area', nullif(concat_ws(', ', l.area, l.city), ''), 'result', l.result, 'member_id', l.member_id) order by l.created_at desc)
             from (select * from public.justdial_leads where studio_id = p_studio order by created_at desc limit 20) l), '[]'::jsonb));
end $$;
revoke all on function public.justdial_admin(uuid) from public, anon;
grant execute on function public.justdial_admin(uuid) to authenticated;
$u20261220000081$;
  insert into app.schema_migrations (version) values ('20261220000081_justdial_fields');
end $bu20261220000081$;

-- ===== 20261220000082_signup_codes =====
do $bu20261220000082$ begin
  if exists (select 1 from app.schema_migrations where version = '20261220000082_signup_codes') then raise notice 'already has 20261220000082_signup_codes'; return; end if;
  execute $u20261220000082$
-- Shaan Fitness · part 66: joining on the website is confirmed with a code from the gym's own mailbox.
--
-- Joining used Supabase's confirm-email link: it came from "Supabase Auth", Supabase's own mail service reaches only the
-- project's team (so clients mostly never got it), and the link opened the old Netlify address. Now the website sends a
-- 6-digit code from the gym's mailbox (Email Manager, with the gym's name on it); the person types it on the page, and
-- the account is made with the email confirmed and signed in at once. A login left unconfirmed from before is confirmed
-- the same way from the sign-in page. With no mailbox connected yet, the website still uses Supabase's email.

alter table app.otp_codes drop constraint if exists otp_codes_purpose_check;
alter table app.otp_codes add constraint otp_codes_purpose_check check (purpose in ('booking', 'reset', 'signup', 'confirm'));

-- A Supabase login with a confirmed email, no password yet, and these details on it (part 23's helper, with details).
create or replace function app.make_auth_user_meta(p_email text, p_meta jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid(); cols text[] := '{}'; vals text[] := '{}'; c text;
  v_meta jsonb := coalesce(p_meta, '{}'::jsonb) || jsonb_build_object('email_verified', true);
  v_ident jsonb;
begin
  for c in select unnest(array['id', 'instance_id', 'aud', 'role', 'email', 'encrypted_password', 'email_confirmed_at',
                               'raw_app_meta_data', 'raw_user_meta_data', 'created_at', 'updated_at', 'confirmation_token',
                               'recovery_token', 'email_change_token_new', 'email_change', 'email_change_token_current',
                               'phone_change', 'phone_change_token', 'reauthentication_token', 'phone_confirmed_at']) loop
    if app.auth_column('users', c) then
      cols := cols || c;
      vals := vals || case c
        when 'id' then '$1' when 'email' then '$2' when 'raw_user_meta_data' then '$3'
        when 'instance_id' then '''00000000-0000-0000-0000-000000000000''::uuid'
        when 'aud' then '''authenticated''' when 'role' then '''authenticated'''
        when 'email_confirmed_at' then 'now()' when 'created_at' then 'now()' when 'updated_at' then 'now()'
        when 'phone_confirmed_at' then 'null'
        when 'raw_app_meta_data' then '''{"provider": "email", "providers": ["email"]}''::jsonb'
        else '''''' end;
    end if;
  end loop;
  execute format('insert into auth.users (%s) values (%s)', array_to_string(array(select quote_ident(x) from unnest(cols) x), ', '),
                 array_to_string(vals, ', ')) using v_id, p_email, v_meta;

  if to_regclass('auth.identities') is not null then
    v_ident := jsonb_build_object('sub', v_id::text, 'email', p_email, 'email_verified', true, 'phone_verified', false);
    cols := '{}'; vals := '{}';
    for c in select unnest(array['id', 'provider_id', 'user_id', 'identity_data', 'provider', 'last_sign_in_at', 'created_at', 'updated_at']) loop
      if app.auth_column('identities', c) then
        cols := cols || c;
        vals := vals || case c
          when 'id' then case when (select a.atttypid from pg_catalog.pg_attribute a where a.attrelid = 'auth.identities'::regclass and a.attname = 'id')
                                = 'uuid'::regtype then 'gen_random_uuid()' else '$1::text' end
          when 'provider_id' then '$1::text' when 'user_id' then '$1' when 'identity_data' then '$2'
          when 'provider' then '''email''' else 'now()' end;
      end if;
    end loop;
    execute format('insert into auth.identities (%s) values (%s)', array_to_string(array(select quote_ident(x) from unnest(cols) x), ', '),
                   array_to_string(vals, ', ')) using v_id, v_ident;
  end if;
  return v_id;
end $$;
revoke all on function app.make_auth_user_meta(text, jsonb) from public, anon, authenticated;

create or replace function app.make_auth_user(p_email text, p_name text, p_phone text)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
begin
  return app.make_auth_user_meta(p_email, jsonb_build_object('full_name', p_name, 'phone', p_phone, 'signup', 'booking'));
end $$;
revoke all on function app.make_auth_user(text, text, text) from public, anon, authenticated;

-- Whether joining on the website is open, and its studio.
create or replace function app.signup_studio(p_slug text)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v uuid := app.booking_studio(p_slug);
begin
  if v is null or not coalesce((select (s.settings->'app'->>'can_sign_up')::boolean from public.studios s where s.id = v), true) then
    raise exception 'Joining online is closed right now. Please call or WhatsApp us.';
  end if;
  return v;
end $$;
revoke all on function app.signup_studio(text) from public, anon, authenticated;

create or replace function app.signup_email(p text)
returns text language plpgsql immutable set search_path = '' as $$
declare v text := lower(trim(coalesce(p, '')));
begin
  if length(v) > 200 or v !~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' or v like '%@mobile.shaanfitness.com' then
    raise exception 'Enter a valid email address.';
  end if;
  return v;
end $$;

-- Join, step 1: the code goes to their email from the gym's mailbox. {sent: false} when no mailbox is connected
-- (the website then uses Supabase's email, as before).
create or replace function public.site_signup_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.signup_studio(p->>'studio'); v_email text := app.signup_email(p->>'email'); v_user uuid; v_conf timestamptz;
begin
  select u.id, u.email_confirmed_at into v_user, v_conf from auth.users u where lower(u.email) = v_email limit 1;
  if v_user is not null and v_conf is not null then
    raise exception 'This email already has an account. Sign in, or use Forgot password.';
  end if;
  if not app.channel_ready(v_studio, 'email') or not app.http_ready() then return jsonb_build_object('sent', false); end if;
  return app.otp_issue(v_studio, 'signup', 'email', v_email, v_user);
end $$;
revoke all on function public.site_signup_start(jsonb) from public;
grant execute on function public.site_signup_start(jsonb) to anon, authenticated;

-- Join, step 2: the right code makes the login (email confirmed, their password) with the details they gave; the
-- sign-up trigger then links it to their client record, or makes the website enquiry and the desk's follow-up.
create or replace function public.site_signup_finish(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  o app.otp_codes; v_email text := app.signup_email(p->>'email'); v_first text := left(trim(coalesce(p->>'first_name', '')), 60);
  v_last text := nullif(left(trim(coalesce(p->>'last_name', '')), 60), ''); v_phone text := app.mobile10(p->>'phone');
  v_meta jsonb; v_user uuid; v_conf timestamptz;
begin
  if v_first = '' then raise exception 'Enter your first name.'; end if;
  if v_phone is null then raise exception 'Enter a 10-digit mobile number.'; end if;
  perform app.check_password(p->>'password');
  o := app.otp_check(p->>'token', p->>'code');
  if o.purpose <> 'signup' or o.channel <> 'email' or o.address <> v_email then raise exception 'Ask for a new code.'; end if;
  v_meta := jsonb_build_object(
    'signup', 'website', 'studio', (select s.slug from public.studios s where s.id = o.studio_id),
    'first_name', v_first, 'last_name', v_last, 'full_name', trim(v_first || ' ' || coalesce(v_last, '')), 'phone', v_phone,
    'gender', case when p->>'gender' in ('male', 'female', 'other') then p->>'gender' end,
    'interest', nullif(left(trim(coalesce(p->>'interest', '')), 120), ''),
    'plan', case when coalesce(p->>'plan', '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p->>'plan' end,
    'privacy_version', nullif(left(coalesce(p->>'privacy_version', ''), 40), ''));
  select u.id, u.email_confirmed_at into v_user, v_conf from auth.users u where lower(u.email) = v_email limit 1 for update;
  if v_user is not null and v_conf is not null then
    raise exception 'This email already has an account. Sign in, or use Forgot password.';
  end if;
  if v_user is null then
    v_user := app.make_auth_user_meta(v_email, v_meta);
  else
    -- A login left unconfirmed by Supabase's old link: it is theirs now that the code proved the email.
    update auth.users set raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) || v_meta || '{"email_verified": true}'::jsonb,
                          email_confirmed_at = now()
    where id = v_user;
  end if;
  perform app.set_any_password(v_user, p->>'password');
  update app.otp_codes set used_at = now() where id = o.id;
  return jsonb_build_object('email', v_email);
end $$;
revoke all on function public.site_signup_finish(jsonb) from public;
grant execute on function public.site_signup_finish(jsonb) to anon, authenticated;

-- Sign-in for a login Supabase left unconfirmed: a code to that email confirms it.
create or replace function public.email_confirm_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); v_email text := app.signup_email(p->>'email'); v_user uuid;
begin
  select u.id into v_user from auth.users u where lower(u.email) = v_email and u.email_confirmed_at is null limit 1;
  if v_user is null then raise exception 'This email is already confirmed. Sign in, or use Forgot password.'; end if;
  if v_studio is null or not app.channel_ready(v_studio, 'email') or not app.http_ready() then return jsonb_build_object('sent', false); end if;
  return app.otp_issue(v_studio, 'confirm', 'email', v_email, v_user);
end $$;
revoke all on function public.email_confirm_start(jsonb) from public;
grant execute on function public.email_confirm_start(jsonb) to anon, authenticated;

create or replace function public.email_confirm_finish(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare o app.otp_codes; v_email text;
begin
  o := app.otp_check(p->>'token', p->>'code');
  if o.purpose <> 'confirm' or o.user_id is null then raise exception 'Ask for a new code.'; end if;
  update auth.users set email_confirmed_at = now() where id = o.user_id and email_confirmed_at is null returning email into v_email;
  update app.otp_codes set used_at = now() where id = o.id;
  return jsonb_build_object('email', coalesce(v_email, o.address));
end $$;
revoke all on function public.email_confirm_finish(jsonb) from public;
grant execute on function public.email_confirm_finish(jsonb) to anon, authenticated;
$u20261220000082$;
  insert into app.schema_migrations (version) values ('20261220000082_signup_codes');
end $bu20261220000082$;

-- ===== 20261220000083_website_assistant =====
do $bu20261220000083$ begin
  if exists (select 1 from app.schema_migrations where version = '20261220000083_website_assistant') then raise notice 'already has 20261220000083_website_assistant'; return; end if;
  execute $u20261220000083$
-- Shaan Fitness · part 67: the website assistant ("Ask Shaan Fitness").
--
-- Visitors ask questions in a chat on the website and get an answer in seconds, in their language. The website's worker
-- writes the answer (with an AI when one is connected in Cloudflare, otherwise from the gym's own facts); the database
-- keeps the rules that cost money or touch people:
--   * the owner's switch, a daily limit for the gym and one for each person, and the owner's own notes for the assistant
--     (Dashboard › Fitness Center › Online booking › Website assistant);
--   * every question and answer for 30 days, so the owner can read what people ask and how it was answered;
--   * nothing personal is asked for or kept beyond the chat itself (no names or numbers are needed to ask).

create table if not exists app.assistant_chats (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  session text not null,
  who text not null,                 -- a daily hash of the visitor's network address (from the worker), never the address
  question text not null,
  answer text,
  engine text,                       -- which wrote the answer: claude, workers-ai or facts
  lang text,
  page text,
  created_at timestamptz not null default now(),
  answered_at timestamptz
);
create index if not exists assistant_chats_studio on app.assistant_chats (studio_id, created_at desc);
create index if not exists assistant_chats_who on app.assistant_chats (studio_id, who, created_at desc);
create index if not exists assistant_chats_session on app.assistant_chats (session, created_at desc);
revoke all on app.assistant_chats from public, anon, authenticated;

-- The owner's settings, with their defaults.
create or replace function app.assistant_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('enabled', true, 'daily', 400, 'per_person', 25, 'notes', '')
         || coalesce((select s.settings->'assistant' from public.studios s where s.id = p_studio), '{}'::jsonb);
$$;
revoke all on function app.assistant_settings(uuid) from public, anon, authenticated;

-- For the website: whether the assistant is on, and the owner's notes for it (shown to the AI, not to visitors).
create or replace function public.assistant_config(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return jsonb_build_object('enabled', false); end if;
  cfg := app.assistant_settings(v_studio);
  return jsonb_build_object('enabled', coalesce((cfg->>'enabled')::boolean, true), 'notes', left(coalesce(cfg->>'notes', ''), 2000));
end $$;
revoke all on function public.assistant_config(text) from public;
grant execute on function public.assistant_config(text) to anon, authenticated;

-- The worker, before answering: is the assistant on and within its limits? Keeps the question; returns its id.
-- {ok: false, reason: off | busy | limit | empty}.
create or replace function public.assistant_begin(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'slug'); cfg jsonb; v_id uuid;
  v_session text := left(regexp_replace(coalesce(p->>'session', ''), '[^A-Za-z0-9_-]', '', 'g'), 64);
  v_who text := left(regexp_replace(coalesce(p->>'who', ''), '[^a-f0-9]', '', 'g'), 64);
  v_q text := left(regexp_replace(trim(coalesce(p->>'question', '')), '\s+', ' ', 'g'), 600);
begin
  if v_studio is null then return jsonb_build_object('ok', false, 'reason', 'off'); end if;
  cfg := app.assistant_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then return jsonb_build_object('ok', false, 'reason', 'off'); end if;
  if v_q = '' or length(v_session) < 8 then return jsonb_build_object('ok', false, 'reason', 'empty'); end if;
  if v_who = '' then v_who := 'none'; end if;
  perform pg_advisory_xact_lock(hashtext('assistant:' || v_studio::text));
  if (select count(*) from app.assistant_chats c where c.studio_id = v_studio and c.created_at > now() - interval '1 day')
       >= greatest(coalesce((cfg->>'daily')::int, 400), 0) then
    return jsonb_build_object('ok', false, 'reason', 'busy');
  end if;
  if (select count(*) from app.assistant_chats c where c.studio_id = v_studio and (c.who = v_who or c.session = v_session)
        and c.created_at > now() - interval '1 day') >= greatest(coalesce((cfg->>'per_person')::int, 25), 1) then
    return jsonb_build_object('ok', false, 'reason', 'limit');
  end if;
  insert into app.assistant_chats (studio_id, session, who, question, lang, page)
  values (v_studio, v_session, v_who, v_q, case when p->>'lang' in ('en', 'te') then p->>'lang' end, left(coalesce(p->>'page', ''), 120))
  returning id into v_id;
  -- Kept for 30 days.
  delete from app.assistant_chats c where c.studio_id = v_studio and c.created_at < now() - interval '30 days';
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
revoke all on function public.assistant_begin(jsonb) from public;
grant execute on function public.assistant_begin(jsonb) to anon, authenticated;

-- The worker, after answering: the answer goes with its question (once, within two minutes, same session).
create or replace function public.assistant_end(p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  update app.assistant_chats c set answer = left(coalesce(p->>'answer', ''), 3000), engine = left(coalesce(p->>'engine', ''), 40), answered_at = now()
  where c.id = case when coalesce(p->>'id', '') ~ '^[0-9a-f-]{36}$' then (p->>'id')::uuid end
    and c.session = coalesce(p->>'session', '') and c.answered_at is null and c.created_at > now() - interval '2 minutes';
end $$;
revoke all on function public.assistant_end(jsonb) from public;
grant execute on function public.assistant_end(jsonb) to anon, authenticated;

-- The owner's card: the settings, today's count, and the latest questions with their answers.
create or replace function public.assistant_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the website assistant'; end if;
  return jsonb_build_object(
    'settings', app.assistant_settings(p_studio),
    'today', (select count(*) from app.assistant_chats c where c.studio_id = p_studio and c.created_at >= (app.today(p_studio)::timestamp at time zone 'Asia/Kolkata')),
    'week', (select count(*) from app.assistant_chats c where c.studio_id = p_studio and c.created_at > now() - interval '7 days'),
    'people_week', (select count(distinct c.session) from app.assistant_chats c where c.studio_id = p_studio and c.created_at > now() - interval '7 days'),
    'chats', coalesce((select jsonb_agg(jsonb_build_object('at', c.created_at, 'q', c.question, 'a', c.answer, 'engine', c.engine, 'lang', c.lang,
                                                           'page', c.page, 'session', left(c.session, 6)) order by c.created_at desc)
                       from (select * from app.assistant_chats x where x.studio_id = p_studio order by x.created_at desc limit 60) c), '[]'::jsonb));
end $$;
revoke all on function public.assistant_admin(uuid) from public, anon;
grant execute on function public.assistant_admin(uuid) to authenticated;

create or replace function public.assistant_save(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the website assistant'; end if;
  v := jsonb_build_object(
    'enabled', coalesce((p->>'enabled')::boolean, true),
    'daily', least(greatest(coalesce((p->>'daily')::int, 400), 0), 5000),
    'per_person', least(greatest(coalesce((p->>'per_person')::int, 25), 1), 200),
    'notes', left(coalesce(p->>'notes', ''), 2000));
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{assistant}', v) where id = p_studio;
  return v;
end $$;
revoke all on function public.assistant_save(uuid, jsonb) from public, anon;
grant execute on function public.assistant_save(uuid, jsonb) to authenticated;
$u20261220000083$;
  insert into app.schema_migrations (version) values ('20261220000083_website_assistant');
end $bu20261220000083$;

-- ===== 20261221000084_booking_deposits =====
do $bu20261221000084$ begin
  if exists (select 1 from app.schema_migrations where version = '20261221000084_booking_deposits') then raise notice 'already has 20261221000084_booking_deposits'; return; end if;
  execute $u20261221000084$
-- Shaan Fitness · part 68: pay part now to hold a seat, the rest by a date (Advanced Training in January).
--
-- * The owner sets deposits in Online booking › Deposits: a program and plan length, the part paid now, when the rest
--   is due, and which start dates it is for. To start with: Advanced Training, 4 weeks (₹4,999): ₹2,000 now holds the
--   seat, the ₹2,999 balance is due by Mon 4 Jan 2027 (before 5 January), for start dates in January 2027.
-- * On the website's payment step the client chooses: pay the deposit now, or pay in full. Razorpay is asked for the
--   deposit only; the seat counts as taken once the deposit is paid (as any paid booking).
-- * The bill is for the whole plan; the payment is the deposit. The rest shows like any balance: in the Balance Due
--   Register (CSV), as the "Balance due" follow-up for the front desk (two days before it is due), and in the balance
--   WhatsApp reminder when that is switched on. The balance is due the day before the start at the latest.
-- * The receipt, its WhatsApp message and email say what was paid, the balance and when it is due.
-- * The seats per start time are unchanged: Advanced Training has 8 at each time, set in Online booking › Start times.

alter table public.online_bookings add column if not exists full_price numeric(12,2);
alter table public.online_bookings add column if not exists balance_due date;
comment on column public.online_bookings.full_price is 'With a deposit: the plan''s price (amount is the deposit paid now). Null: paid in full.';
comment on column public.online_bookings.balance_due is 'With a deposit: the date the rest is due by.';

-- The deposits as saved: [{program, term, amount, due, from, to, active}].
create or replace function app.clean_deposits(p jsonb)
returns jsonb language plpgsql stable set search_path = '' as $$
declare d jsonb; v jsonb := '[]'::jsonb; v_amt numeric; v_due date; v_from date; v_to date;
begin
  if p is null or jsonb_typeof(p) <> 'array' then return '[]'::jsonb; end if;
  if jsonb_array_length(p) > 12 then raise exception 'At most 12 deposits'; end if;
  for d in select * from jsonb_array_elements(p) loop
    if coalesce(d->>'program', '') !~ '^[a-z0-9_]{2,20}$' or coalesce(d->>'term', '') !~ '^[a-z0-9_]{1,20}$' then
      raise exception 'Choose the program and plan length for each deposit';
    end if;
    begin
      v_amt := round((d->>'amount')::numeric);
      v_due := nullif(d->>'due', '')::date;
      v_from := nullif(d->>'from', '')::date;
      v_to := nullif(d->>'to', '')::date;
    exception when others then raise exception 'Check the deposit amounts and dates';
    end;
    if v_amt is null or v_amt < 1 or v_amt > 500000 then raise exception 'A deposit must be more than 0'; end if;
    if v_due is null then raise exception 'Choose the date the balance is due by'; end if;
    if v_from is not null and v_to is not null and v_to < v_from then raise exception 'A deposit''s start dates end before they begin'; end if;
    v := v || jsonb_build_array(jsonb_build_object('program', d->>'program', 'term', d->>'term', 'amount', v_amt, 'due', v_due,
      'from', v_from, 'to', v_to, 'active', coalesce((d->>'active')::boolean, true)));
  end loop;
  return v;
end $$;

-- The deposit for a booking, if one is offered: {amount, balance, due}. The balance is due by the rule's date, and the
-- day before the start at the latest; it must still be at least a day away, and the deposit less than the price.
create or replace function app.booking_deposit(p_studio uuid, cfg jsonb, p_program text, p_term text, p_start date, p_price numeric)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d jsonb; v_due date; v_amt numeric; v_today date := app.today(p_studio);
begin
  if p_start is null or coalesce(p_price, 0) <= 0 then return null; end if;
  for d in select x from jsonb_array_elements(case when jsonb_typeof(cfg->'deposits') = 'array' then cfg->'deposits' else '[]'::jsonb end) x loop
    continue when not coalesce((d->>'active')::boolean, true) or d->>'program' is distinct from p_program or d->>'term' is distinct from p_term;
    continue when p_start < coalesce(nullif(d->>'from', '')::date, p_start) or p_start > coalesce(nullif(d->>'to', '')::date, p_start);
    v_due := least(nullif(d->>'due', '')::date, p_start - 1);
    v_amt := round((d->>'amount')::numeric);
    continue when v_due is null or v_due <= v_today or v_amt is null or v_amt < 1 or v_amt >= p_price;
    return jsonb_build_object('amount', v_amt, 'balance', p_price - v_amt, 'due', v_due);
  end loop;
  return null;
end $$;
revoke all on function app.clean_deposits(jsonb), app.booking_deposit(uuid, jsonb, text, text, date, numeric) from public, anon, authenticated;

create or replace function public.booking_catalog(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return null; end if;
  cfg := app.booking_settings(v_studio);
  return jsonb_build_object(
    'enabled', coalesce((cfg->>'enabled')::boolean, true),
    'pay', app.pay_ready(v_studio),
    'mode', case when cfg->>'key_id' like 'rzp_live_%' then 'live' when cfg->>'key_id' like 'rzp_test_%' then 'test' end,
    'today', app.today(v_studio),
    'hold_minutes', coalesce((cfg->>'hold_minutes')::int, 15),
    'founding', app.booking_founding(v_studio, cfg),
    -- Paying part now to hold a seat (Advanced Training in January, say): the rules still open today.
    'deposits', (select coalesce(jsonb_agg(jsonb_build_object('program', d->>'program', 'term', d->>'term', 'amount', (d->>'amount')::numeric,
                   'due', d->>'due', 'from', d->>'from', 'to', d->>'to')), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'deposits') = 'array' then cfg->'deposits' else '[]'::jsonb end) d
                 where coalesce((d->>'active')::boolean, true) and (d->>'due')::date > app.today(v_studio)),
    'booked_week', (select count(*) from public.online_bookings b where b.studio_id = v_studio and b.status = 'paid' and b.paid_at > now() - interval '7 days'),
    'programs', (select coalesce(jsonb_agg(p || jsonb_build_object('window', app.booking_window(v_studio, p, cfg),
                   'terms', (select coalesce(jsonb_agg(t order by o), '[]'::jsonb) from jsonb_array_elements(p->'terms') with ordinality x(t, o)
                             where coalesce(t->>'sale', 'on') <> 'off'),
                   'flexible', case when coalesce((p->>'flexible')::boolean, false) and app.term_pricing(p)->>'max_days' is not null
                     then jsonb_build_object('min_days', 2, 'max_days', (app.term_pricing(p)->>'max_days')::int) end) order by ord), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) with ordinality t(p, ord)
                 where coalesce((p->>'active')::boolean, true)),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
                       'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'),
                       'note', s.note, 'capacity', s.capacity, 'prices', app.slot_prices_all(s.prices, app.booking_program(cfg, s.program), false),
                       'list_prices', app.slot_prices_all(s.list_prices, app.booking_program(cfg, s.program), true), 'restricted', s.restricted)
                       order by s.program, s.start_time), '[]'::jsonb)
              from public.online_slots s where s.studio_id = v_studio and s.active));
end $$;

create or replace function public.save_booking_settings(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; v_key text; f jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change online booking'; end if;
  cfg := app.booking_settings(p_studio);
  if p ? 'enabled' then cfg := cfg || jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, true)); end if;
  if p ? 'key_id' then
    v_key := nullif(trim(coalesce(p->>'key_id', '')), '');
    if v_key is not null and v_key !~ '^rzp_(test|live)_[A-Za-z0-9]{6,40}$' then
      raise exception 'The Key Id starts with rzp_test_ or rzp_live_ (Razorpay › Account & Settings › API Keys)';
    end if;
    cfg := cfg || jsonb_build_object('key_id', v_key);
  end if;
  if p ? 'hold_minutes' then cfg := cfg || jsonb_build_object('hold_minutes', least(greatest(coalesce((p->>'hold_minutes')::int, 15), 5), 60)); end if;
  if p ? 'days_ahead' then cfg := cfg || jsonb_build_object('days_ahead', least(greatest(coalesce((p->>'days_ahead')::int, 60), 7), 180)); end if;
  if p ? 'founding' then
    f := p->'founding';
    if f is null or jsonb_typeof(f) <> 'object' or nullif(f->>'program', '') is null then
      cfg := cfg || jsonb_build_object('founding', null);
    else
      begin perform (f->>'from')::date, (f->>'to')::date; exception when others then raise exception 'Check the founding offer dates'; end;
      cfg := cfg || jsonb_build_object('founding', jsonb_build_object('program', f->>'program', 'from', f->>'from', 'to', f->>'to',
        'limit', least(greatest(coalesce((f->>'limit')::int, 0), 0), 1000)));
    end if;
  end if;
  if p ? 'programs' then cfg := cfg || jsonb_build_object('programs', app.clean_booking_programs(p->'programs')); end if;
  if p ? 'deposits' then cfg := cfg || jsonb_build_object('deposits', app.clean_deposits(p->'deposits')); end if;
  update public.studios set settings = settings || jsonb_build_object('booking', cfg) where id = p_studio;
end $$;

create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text; v_err text; v_dep jsonb; v_full numeric; v_due date; v_list numeric;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time); end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if coalesce(v_term->>'sale', 'on') <> 'on' then raise exception 'That plan length isn''t sold right now. Choose another.'; end if;
  if not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then
    raise exception '% opens for booking on %.', v_prog->>'name', to_char((v_prog->>'sale_from')::date, 'FMDD Month YYYY');
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  if v_start = app.today(v_studio) and sl.start_time <= app.now_time(v_studio) then
    raise exception 'Sorry, % has already started today. Pick a later time, or start tomorrow.', app.clock_text(sl.start_time);
  end if;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;
  v_list := app.slot_list_price(sl.list_prices, v_term);
  -- Part now, the rest by a date before the start (part 68): the seat is held once the part is paid; the bill is for the
  -- whole plan and the balance shows like any other balance due.
  if coalesce((p->>'deposit')::boolean, false) then
    v_dep := app.booking_deposit(v_studio, cfg, v_prog->>'code', v_term->>'code', v_start, v_price);
    if v_dep is null then raise exception 'Paying part now isn''t offered for this start date. Pay in full, or call or WhatsApp us.'; end if;
    v_full := v_price; v_price := (v_dep->>'amount')::numeric; v_due := (v_dep->>'due')::date;
  end if;

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if not coalesce((p->>'agree')::boolean, false) then raise exception 'Please read and accept the membership rules.'; end if;
  -- The mobile number is confirmed with a code on WhatsApp (once WhatsApp is connected); the email only if they chose to.
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
  v_consult := case when jsonb_typeof(p->'consult') = 'object' then p->'consult' else '{}'::jsonb end;
  if length(v_consult::text) > 4000 then v_consult := jsonb_build_object('summary', left(v_consult->>'summary', 600)); end if;
  v_hold := least(greatest(coalesce((cfg->>'hold_minutes')::int, 15), 5), 60);
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  -- One at a time per start time, so two people can't take the last seat together.
  perform pg_advisory_xact_lock(hashtext('booking:' || sl.id::text));
  if (select count(*) from public.online_bookings where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many bookings right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'You have started several bookings in the last hour. Please call or WhatsApp us and we will help.';
  end if;

  -- Pressing Pay again for the same thing gets the same order, also after closing the payment window (which gave the
  -- seat back): the seat is held again if it is still free.
  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and term = v_term->>'code' and start_date = v_start
    and status = 'held' and rzp_order_id is not null and created_at > now() - interval '30 minutes' and full_price is not distinct from v_full
  order by created_at desc limit 1;
  if b.id is not null then
    if b.hold_until <= now() + interval '2 minutes' and app.slot_taken(sl.id, v_start, v_end, b.id) >= sl.capacity then
      raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
    end if;
    update public.online_bookings set name = v_name, email = coalesce(v_email, email),
      consult = case when v_consult = '{}'::jsonb then consult else v_consult end,
      hold_until = greatest(hold_until, now() + make_interval(mins => v_hold)) where id = b.id returning * into b;
    return app.booking_pay_payload(b);
  end if;
  -- Their other unpaid holds give their seats back.
  update public.online_bookings set status = 'replaced', hold_until = now()
  where studio_id = v_studio and phone = v_phone and status = 'held';

  if app.slot_taken(sl.id, v_start, v_end) >= sl.capacity then
    raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  end if;
  v_found := app.booking_founding(v_studio, cfg);

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, full_price, balance_due, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, v_full, v_due, case when v_list > coalesce(v_full, v_price) then v_list end,
    (v_found->>'active')::boolean and v_found->>'program' = v_prog->>'code',
    v_name, v_phone, v_email, v_consult, left(nullif(trim(coalesce(p->>'recommended', '')), ''), 20), left(nullif(trim(coalesce(p->>'page', '')), ''), 80),
    case when app.pay_ready(v_studio) then 'held' else 'requested' end, now() + make_interval(mins => v_hold),
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;

  perform app.track_event(v_studio, b.session, 'pay', b.program, b.amount, b.source);
  if b.status = 'requested' then
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;

  v_order := app.razorpay(v_studio, 'POST', '/orders', jsonb_build_object(
    'amount', round(v_price * 100)::bigint, 'currency', 'INR', 'receipt', 'SF-' || upper(left(replace(b.id::text, '-', ''), 12)),
    'notes', jsonb_strip_nulls(jsonb_build_object('booking', b.id, 'plan', b.program_name || ' ' || b.term_label, 'slot', v_slot_text, 'start', v_start::text,
      'deposit', case when v_full is not null then 'Balance ' || app.money_text(v_full - v_price) || ' due by ' || to_char(v_due, 'FMDD Mon YYYY') end))));
  if coalesce((v_order->>'status')::int, 0) not between 200 and 299 or nullif(v_order->'body'->>'id', '') is null then
    -- Payment couldn't start: the booking still comes in, as a request the team calls about.
    v_err := left('Payment did not start: ' || coalesce(v_order->'body'->'error'->>'description', v_order->>'error', 'Razorpay ' || coalesce(v_order->>'status', 'no answer')), 300);
    update public.online_bookings set status = 'requested', hold_until = null, last_error = v_err where id = b.id returning * into b;
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  update public.online_bookings set rzp_order_id = v_order->'body'->>'id' where id = b.id returning * into b;
  return app.booking_pay_payload(b);
end $$;

create or replace function app.booking_finalize(p_id uuid, p_payment text, p_signature text, p_via text, p_method text default null)
returns public.online_bookings language plpgsql security definer set search_path = '' as $$
declare
  b public.online_bookings; sl public.online_slots; st public.studios; m public.members; cfg jsonb; v_prog jsonb; v_term jsonb;
  v_plan uuid; v_sub public.subscriptions; v_pay public.payments; v_rate numeric := 0; v_net numeric; v_total numeric; v_taken int;
  v_url text; v_text text; v_first text; v_last text; v_summary text; v_msg uuid; v_full numeric; v_bal numeric; v_due_text text;
begin
  select * into b from public.online_bookings where id = p_id for update;
  if b.id is null then raise exception 'Booking not found'; end if;
  if b.status = 'paid' then return b; end if;
  if b.status not in ('held', 'expired', 'replaced', 'failed') then raise exception 'This booking can''t take a payment'; end if;
  select * into st from public.studios where id = b.studio_id;
  select * into sl from public.online_slots where id = b.slot_id;
  cfg := app.booking_settings(b.studio_id);
  v_prog := coalesce(app.booking_program(cfg, b.program), jsonb_build_object('code', b.program, 'name', b.program_name, 'kind', b.plan->>'kind'));
  v_term := coalesce(app.booking_term(v_prog, b.term), jsonb_build_object('code', b.term, 'label', b.term_label, 'days', b.plan->'days',
            'sessions', b.plan->'sessions', 'extension_days', b.plan->'extension_days', 'general_price', b.general_price));
  v_taken := case when sl.id is null then 0 else app.slot_taken(sl.id, b.start_date, b.end_date, b.id) end;
  v_summary := nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), '');
  -- A deposit (part 68): the bill is for the whole plan, the payment is the deposit, the rest is a balance due.
  v_full := coalesce(b.full_price, b.amount);
  v_bal := greatest(v_full - b.amount, 0);
  v_due_text := to_char(coalesce(b.balance_due, b.start_date), 'FMDy FMDD Mon YYYY');

  -- The client: same mobile number = same person.
  select x.* into m from public.members x
  where x.studio_id = b.studio_id and x.deleted_at is null and app.same_phone(x.phone, b.phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := left(split_part(b.name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(b.name, length(split_part(b.name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date, notes)
    values (b.studio_id, 'member', v_first, v_last, b.phone, b.email, 'Website', app.today(b.studio_id),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  else
    update public.members set email = coalesce(email, b.email),
      notes = coalesce(notes, case when v_summary is not null then 'Website consultation: ' || v_summary end)
    where id = m.id returning * into m;
  end if;

  -- Prices online include tax: with GST on, the bill is split so its total is what was paid.
  if coalesce((st.settings->'gst'->>'enabled')::boolean, false) then v_rate := coalesce((st.settings->'gst'->>'rate')::numeric, 0); end if;
  v_net := v_full;
  if v_rate > 0 then
    v_net := floor(v_full / (1 + v_rate / 100) * 100) / 100;
    if v_net + round(v_net * v_rate / 100, 2) > v_full then v_net := v_net - 0.01; end if;
  end if;

  v_plan := app.online_plan(b.studio_id, v_prog, v_term);
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, sessions_total,
    base_price, selling_price, gst_rate, note, batch_id, balance_due_date)
  values (b.studio_id, m.id, v_plan, case when v_prog->>'kind' = 'pt' then 'pt' else 'gym' end, app.today(b.studio_id), b.start_date, b.end_date,
    nullif(b.plan->>'sessions', '')::int, coalesce(b.general_price, v_full), v_net, v_rate,
    left('Booked online: ' || b.slot_text || '. Razorpay ' || coalesce(p_payment, '') || case when b.founding then '. Founding member.' else '' end
      || case when v_bal > 0 then '. Deposit Rs. ' || app.money_text(b.amount) || ' paid online; balance Rs. ' || app.money_text(v_bal) || ' due by ' || v_due_text || '.' else '' end, 500),
    sl.batch_id, coalesce(b.balance_due, b.start_date))
  returning * into v_sub;
  select total_amount into v_total from public.subscriptions where id = v_sub.id;
  insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status, reference, note)
  values (b.studio_id, m.id, v_sub.id, 'payment', 'subscription', app.today(b.studio_id), least(b.amount, v_total), 'RazorPay', 'paid',
    p_payment, case when v_bal > 0 then 'Deposit paid online' else 'Paid online' end || coalesce(' (' || p_method || ')', ''))
  returning * into v_pay;
  if sl.batch_id is not null then
    insert into public.batch_members (batch_id, member_id, studio_id) values (sl.batch_id, m.id, b.studio_id) on conflict do nothing;
  end if;

  update public.online_bookings set status = 'paid', paid_at = now(), paid_via = p_via, rzp_payment_id = p_payment,
    rzp_signature = coalesce(p_signature, rzp_signature), rzp_method = coalesce(p_method, rzp_method),
    member_id = m.id, subscription_id = v_sub.id, payment_id = v_pay.id, batch_id = sl.batch_id,
    invoice_no = (select invoice_no from public.subscriptions where id = v_sub.id), receipt_no = v_pay.receipt_no,
    over_capacity = sl.id is not null and v_taken >= sl.capacity, last_error = null
  where id = b.id returning * into b;
  -- The balance: the usual "Balance due" follow-up for the front desk, two days before it is due.
  if v_bal > 0 then
    perform app.balance_follow_up(v_sub.id);
    update public.follow_ups set due_at = greatest(now(), due_at - interval '2 days')
    where subscription_id = v_sub.id and type = 'Balance due' and status = 'open' and source = 'system';
  end if;

  -- The receipt on WhatsApp (in place of the usual new-bill message) and by email.
  select * into m from public.members where id = m.id;
  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/booking/receipt/' || b.token;
  v_text := 'Hi ' || m.first_name || ', welcome to ' || st.name || '.' || E'\n\n'
    || case when v_bal > 0 then
         'Deposit received: Rs. ' || app.money_text(b.amount) || ' for ' || b.program_name || ' (' || b.term_label || '). Your seat is held.' || E'\n'
         || 'Balance: Rs. ' || app.money_text(v_bal) || ', due by ' || v_due_text || '. Please pay it at the front desk by then.' || E'\n'
       else 'Payment received: Rs. ' || app.money_text(b.amount) || ' for ' || b.program_name || ' (' || b.term_label || ').' || E'\n' end
    || 'Starts ' || to_char(b.start_date, 'FMDy FMDD Mon YYYY') || ', ' || b.slot_text || '.' || E'\n'
    || 'Receipt ' || coalesce(b.receipt_no, '') || ': ' || v_url || E'\n\n'
    || app.app_links_text(b.studio_id)
    || 'We will call you to confirm your first session. Please arrive 10 minutes early.';
  v_msg := app.queue_message(m, 'whatsapp', 'bill', v_text, null, 'bill:' || v_sub.id);
  update public.messages set scope = 'website' where id = v_msg;
  if b.email is not null then
    insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, html, source, dedupe_key, scope)
    values (b.studio_id, 'email', m.id, m.full_name, b.email, 'Your ' || st.name || ' receipt ' || coalesce(b.receipt_no, ''), v_text,
            app.receipt_email_html(b.id), 'bill', 'online:' || b.id, 'website')
    on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing;
  end if;

  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, subscription_id, source)
  values (b.studio_id, m.id, 'Confirmation Calls', now(), 'open', 'Phone',
    'Booked and paid online: ' || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || case when v_bal > 0 then '. Deposit Rs. ' || app.money_text(b.amount) || ' paid by Razorpay; balance Rs. ' || app.money_text(v_bal) || ' due by ' || v_due_text || '.'
            else '. Rs. ' || app.money_text(b.amount) || ' paid by Razorpay.' end
    || case when b.founding then ' Founding member: keeps this price on on-time renewals, free body-composition assessment.' else '' end
    || case when b.over_capacity then ' This start time was already full when the payment came in: offer another time.' else '' end
    || coalesce(' ' || v_summary, '') || coalesce(' Came from: ' || app.source_name(b.source) || '.', '') || ' Call to welcome them and fix their first session.',
    v_sub.id, 'system')
  on conflict do nothing;
  perform app.track_event(b.studio_id, b.session, 'paid', b.program, b.amount, b.source);
  perform app.add_alert(b.studio_id, 'booking', m.id, b.name || ' booked ' || b.program_name || ' online',
    b.term_label || ' from ' || to_char(b.start_date, 'FMDD Mon') || ' · ' || b.slot_text || ' · Rs. ' || app.money_text(b.amount)
      || case when v_bal > 0 then ' deposit paid, Rs. ' || app.money_text(v_bal) || ' due by ' || to_char(b.balance_due, 'FMDD Mon') else ' paid' end,
    '/online-bookings', b.id);
  return b;
end $$;

create or replace function public.booking_receipt(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'status', b.status, 'token', b.token, 'name', b.name,
    'phone', left(b.phone, 2) || repeat('•', 6) || right(b.phone, 2), 'email', b.email,
    'program', b.program, 'program_name', b.program_name, 'term', b.term, 'term_label', b.term_label, 'slot_text', b.slot_text, 'plan', b.plan,
    'start_date', b.start_date, 'end_date', b.end_date, 'amount', b.amount, 'general_price', b.general_price, 'founding', b.founding,
    -- A deposit (part 68): the plan's price, when the rest is due, and what is still to pay now.
    'full_price', b.full_price, 'balance_due', b.balance_due,
    'balance_left', case when b.full_price is not null then (select o.balance_amount from public.subscription_overview o where o.id = b.subscription_id) end,
    'hold_until', b.hold_until, 'paid_at', b.paid_at, 'receipt_no', b.receipt_no, 'invoice_no', b.invoice_no,
    'member_code', (select m.member_code from public.members m where m.id = b.member_id),
    'payment_ref', b.rzp_payment_id, 'method', b.rzp_method, 'created_at', b.created_at,
    -- Who signs the receipt: the team member whose link or QR the client came through, else "Website Enrolled".
    'signed_by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website Enrolled'),
    -- Whether the receipt has gone out on WhatsApp and by email, and whether those are connected at all.
    'sent', jsonb_build_object(
      'whatsapp', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'whatsapp'
                     and m.dedupe_key = 'bill:' || b.subscription_id order by m.created_at desc limit 1),
      'email', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'email'
                  and m.dedupe_key = 'online:' || b.id order by m.created_at desc limit 1)),
    'channels', app.channel_state(b.studio_id),
    -- The client's app login: made when they paid; the receipt asks them to choose a password (for 30 days).
    'login', case when b.status = 'paid' and b.member_id is not null
      then app.login_state(b.member_id) || jsonb_build_object('can_set', b.paid_at > now() - interval '30 days') end,
    'studio', jsonb_build_object('name', st.name, 'branch', st.branch_name,
      'address', concat_ws(', ', nullif(st.street1, ''), nullif(st.street2, ''), nullif(st.locality, ''), nullif(st.city, ''), nullif(st.state, ''), nullif(st.pincode, '')),
      'phone', coalesce(nullif(st.settings->'website'->>'phone', ''), st.mobile), 'email', st.email, 'gstin', st.settings->'gst'->>'number'))
  from public.online_bookings b join public.studios st on st.id = b.studio_id
  where b.token = p_token and length(p_token) >= 24;
$$;

create or replace function app.receipt_email_html(p_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare b public.online_bookings; v_url text; v_rows text := ''; r text[];
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null then return null; end if;
  v_url := (app.app_links(b.studio_id)->>'site') || '/booking/receipt/' || b.token;
  foreach r slice 1 in array array[
      array['Receipt', coalesce(b.receipt_no, '-')],
      array[case when b.full_price is not null then 'Deposit' else 'Paid' end, 'Rs. ' || to_char(round(b.amount), 'FM99,99,99,999') || coalesce(' by ' || nullif(upper(b.rzp_method), ''), ' online')],
      array['Balance', case when b.full_price is not null then 'Rs. ' || to_char(round(b.full_price - b.amount), 'FM99,99,99,999') || ' due by ' || to_char(b.balance_due, 'FMDy, FMDD Mon YYYY') end],
      array['Plan', b.program_name || ' · ' || b.term_label],
      array['Time', b.slot_text],
      array['Starts', to_char(b.start_date, 'FMDy, FMDD Mon YYYY')],
      array['Ends', to_char(b.end_date, 'FMDD Mon YYYY')],
      array['Signed by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website Enrolled')]] loop
    continue when r[2] is null;
    v_rows := v_rows || '<tr><td style="padding:9px 12px 9px 0;color:#5A607A;font-size:14px;width:84px;vertical-align:top;border-bottom:1px solid #E3E6EF">'
      || app.html_escape(r[1]) || '</td><td style="padding:9px 0;font-size:15px;font-weight:bold;border-bottom:1px solid #E3E6EF">' || app.html_escape(r[2]) || '</td></tr>';
  end loop;
  return app.email_html(b.studio_id, case when b.full_price is not null then 'Deposit received. Your seat is held, ' else 'Payment received. Welcome, ' end || split_part(b.name, ' ', 1) || '!',
    '<p style="margin:0 0 18px;font-size:15px;line-height:1.6">Thank you for joining. Here is your receipt. We will call you to confirm your first session; please arrive 10 minutes early on your start date.</p>'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' || v_rows || '</table>'
    || case when app.mobile_login(b.member_id) then
         '<p style="margin:18px 0 0;font-size:15px;line-height:1.6">Your Shaan Fitness app account is ready. Open your receipt and '
         || 'create your password, then sign in with your mobile number to see your plan, receipts and purchase history.</p>' else '' end
    || app.app_links_html(b.studio_id),
    'View and download your receipt', v_url);
end $$;

create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.full_price, b.balance_due,
      case when b.full_price is not null then (select o.balance_amount from public.subscription_overview o where o.id = b.subscription_id) end as balance_left,
      b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, b.fail_count, b.failed_at, b.pay_later_at, m.member_code, m.enquiry_code, app.source_name(b.source) as source, b.source as source_detail,
      (select s.restricted from public.online_slots s where s.id = b.slot_id) as restricted,
      (select coalesce(jsonb_agg(jsonb_build_object('channel', x.channel, 'status', x.status, 'error', x.error, 'at', coalesce(x.sent_at, x.created_at))
                                 order by x.created_at), '[]'::jsonb)
       from public.messages x where b.member_id is not null and x.member_id = b.member_id and x.source in ('bill', 'enquiry')
         and x.created_at >= b.created_at - interval '1 minute' and x.created_at <= coalesce(b.paid_at, b.lead_at, b.created_at) + interval '1 hour') as messages
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;

-- To start with: Advanced Training, 4 weeks, ₹2,000 now and the rest by Mon 4 Jan 2027, for January starts.
do $$ begin
  update public.studios st set settings = jsonb_set(coalesce(st.settings, '{}'::jsonb), '{booking}',
    coalesce(st.settings->'booking', '{}'::jsonb) || jsonb_build_object('deposits', jsonb_build_array(jsonb_build_object(
      'program', 'advanced', 'term', '4w', 'amount', 2000, 'due', '2027-01-04', 'from', '2027-01-01', 'to', '2027-01-31', 'active', true))))
  where not coalesce(st.settings->'booking' ? 'deposits', false);
end $$;
$u20261221000084$;
  insert into app.schema_migrations (version) values ('20261221000084_booking_deposits');
end $bu20261221000084$;

-- ===== 20261221000085_business_report =====
do $bu20261221000085$ begin
  if exists (select 1 from app.schema_migrations where version = '20261221000085_business_report') then raise notice 'already has 20261221000085_business_report'; return; end if;
  execute $u20261221000085$
-- Shaan Fitness · part 69: the business report (Reports › Business report), and a weekly email of it every Monday.
--
-- Counts and totals only: no names, phone numbers or other client details, in the dashboard or the email.
-- * As of today: active clients by programme and start time; running plans against active clients (what is left out
--   and why); plans ending in the next 14 and 30 days; balances still to collect, by age, with those on ended plans
--   (mostly from YDL's history) shown apart; active clients who haven't come in for 7+ and 14+ days.
-- * For the chosen dates: money collected by month, programme and method, with refunds apart; new sales and renewals
--   by month, programme and source; new people who enquired, by source; Justdial leads; visits by start time.
-- * The dashboard's headline counts leave out deleted and deactivated clients and online-app-only members, like the
--   report, so a test or left client drops out once deactivated.
-- * The owner downloads each table as CSV, or all of them in one file. Every Monday at 7 AM the last week's report
--   (Monday to Sunday) is emailed to the gym's email address, once the gym's email is connected (Email Manager).

-- The programme a plan belongs to: the website's plans by their program; the older (YDL) plans by their names.
create or replace function app.report_program(p_name text, p_code text, p_kind text)
returns text language sql immutable set search_path = '' as $$
  select case
    when coalesce(p_code, '') like 'WEB-%' then split_part(p_name, ' · ', 1)
    when p_kind = 'trial' or p_name ~* '(free tri|demo)' then 'Trial'
    when p_name ~* 'vip' then 'VIP Coaching'
    when p_name ~* 'elite' then 'Elite Coaching'
    when p_name ~* 'advanced' then 'Advanced Training'
    when p_name ~* 'day club' then 'Day Club'
    when p_name ~* 'access plus' then 'Access Plus'
    when p_name ~* '5 ?am' then '5AM Club'
    when p_name ~* '(p\.t|personal training)' then 'Personal training'
    when p_name ~* '(s\.p|semi)' then 'Semi-private'
    when p_name ~* '(group|g\.n\.t)' then 'Group training'
    when p_name ~* 'steam' then 'Steam'
    when p_name ~* '(fee|maintenance)' then 'Fees'
    else 'General gym'
  end
$$;

-- How a payment was made, in a few kinds.
create or replace function app.report_method(p_mode text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p_mode is null or trim(p_mode) = '' then 'Other'
    when p_mode ~* 'razor' then 'Razorpay'
    when p_mode ~* '(upi|gpay|google ?pay|phone ?pe|paytm|bhim)' then 'UPI'
    when p_mode ~* 'cash' then 'Cash'
    when p_mode ~* '(card|debit|credit|pos)' then 'Card'
    when p_mode ~* '(neft|imps|rtgs|bank|transfer|cheque)' then 'Bank transfer'
    else 'Other'
  end
$$;

-- Where a client came from, in a few names.
create or replace function app.report_source(p text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p is null or trim(p) = '' or p ~* '^\s*(unknown|n\/?a|none|nil|-+)\s*$' then 'Not recorded'
    when p ~* 'just ?dial' then 'Justdial'
    when p ~* '(website|online)' then 'Website'
    when p ~* 'insta' then 'Instagram'
    when p ~* '(facebook|\mfb\M|meta)' then 'Facebook'
    when p ~* 'google' then 'Google'
    when p ~* 'whats ?app' then 'WhatsApp'
    when p ~* '(walk|direct)' then 'Walk-in'
    when p ~* '(refer|friend|member)' then 'Referral'
    else initcap(left(trim(p), 40))
  end
$$;

-- The plans running on a day, with why a plan isn't counted as an active client (deleted or deactivated client,
-- the online app only, a trial), its programme and its start time.
create or replace function app.report_running(p_studio uuid, p_day date)
returns table (subscription_id uuid, member_id uuid, kind text, program text, slot text, frozen boolean, excluded text,
               start_date date, end_date date)
language sql stable security definer set search_path = '' as $$
  select s.id, s.member_id, s.kind, app.report_program(p.name, p.plan_code, s.kind),
    coalesce((select b.name from public.batches b where b.id = coalesce(s.batch_id,
               (select bm.batch_id from public.batch_members bm where bm.member_id = s.member_id limit 1))), 'No start time'),
    exists (select 1 from public.freezes f where f.subscription_id = s.id and f.status = 'approved' and p_day between f.start_date and f.end_date),
    case when m.deleted_at is not null then 'deleted' when not m.active then 'deactivated' when m.app_only then 'app'
         when s.kind = 'trial' then 'trial' end,
    s.start_date, s.end_date
  from public.subscriptions s join public.plans p on p.id = s.plan_id join public.members m on m.id = s.member_id
  where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and not s.mark_used
    and not (s.sessions_total is not null and s.sessions_total > 0 and s.sessions_used >= s.sessions_total)
    and p_day between s.start_date and s.end_date;
$$;

-- A table of the report: {key, title, note, columns, rows}.
create or replace function app.report_table(p_key text, p_title text, p_note text, p_columns text[], p_rows jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_object('key', p_key, 'title', p_title, 'note', p_note, 'columns', to_jsonb(p_columns), 'rows', coalesce(p_rows, '[]'::jsonb));
$$;

create or replace function app.business_report_data(p_studio uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := app.today(p_studio); v_tz text; t jsonb := '[]'::jsonb; r jsonb; run jsonb;
begin
  select coalesce(st.timezone, 'Asia/Kolkata') into v_tz from public.studios st where st.id = p_studio;

  -- 1. Active clients today, by programme and start time.
  select jsonb_agg(jsonb_build_array(program, slot, clients, plans, frozen) order by program, slot) into r from (
    select program, slot, count(distinct member_id) clients, count(*) plans, count(*) filter (where frozen) frozen
    from app.report_running(p_studio, v_today) where excluded is null group by program, slot) y;
  select jsonb_build_array('All programmes', '', count(distinct member_id), count(*), count(*) filter (where frozen)) into run
  from app.report_running(p_studio, v_today) where excluded is null;
  t := t || app.report_table('active', 'Active clients today, by programme and start time',
    'A client with two plans (gym and personal training, say) is counted in each programme, and once in the total. Frozen: on a freeze today, still a client.',
    array['Programme', 'Start time', 'Active clients', 'Running plans', 'Frozen today'], coalesce(r, '[]'::jsonb) || jsonb_build_array(run));

  -- 2. Running plans against active clients.
  select jsonb_build_array(
      jsonb_build_array('Plans running today', count(*)),
      jsonb_build_array('Less: plans of deleted clients', -(count(*) filter (where excluded = 'deleted'))),
      jsonb_build_array('Less: plans of deactivated clients', -(count(*) filter (where excluded = 'deactivated'))),
      jsonb_build_array('Less: the online app only (shown apart)', -(count(*) filter (where excluded = 'app'))),
      jsonb_build_array('Less: free trials', -(count(*) filter (where excluded = 'trial'))),
      jsonb_build_array('Less: a second plan of the same client', -(count(*) filter (where excluded is null) - count(distinct member_id) filter (where excluded is null))),
      jsonb_build_array('Active clients', count(distinct member_id) filter (where excluded is null)),
      jsonb_build_array('Online app only: clients (not in the gym count)', count(distinct member_id) filter (where excluded = 'app')))
  into r from app.report_running(p_studio, v_today);
  t := t || app.report_table('reconcile', 'Running plans and active clients today',
    'How the plans running today become the active-client count. Deactivated clients are hidden from the client lists; their plans may still show as running.',
    array['Line', 'Count'], r);

  -- 3. Plans ending in the next 14 and 30 days.
  select jsonb_agg(jsonb_build_array(program, e14, r14, e30, r30) order by program) into r from (
    select program, count(*) filter (where end_date <= v_today + 14) e14, count(*) filter (where end_date <= v_today + 14 and renewed) r14,
      count(*) e30, count(*) filter (where renewed) r30
    from (select u.*, exists (select 1 from public.subscriptions n where n.member_id = u.member_id and n.kind = u.kind and n.id <> u.subscription_id
                              and n.start_date > u.start_date and n.deleted_at is null and n.cancelled_at is null) as renewed
          from app.report_running(p_studio, v_today) u where u.excluded is null and u.end_date <= v_today + 30) z
    group by program) y;
  t := t || app.report_table('expiries', 'Plans ending in the next 14 and 30 days, by programme',
    'Renewed: the client already has their next plan.', array['Programme', 'Ending in 14 days', 'Renewed (14 days)', 'Ending in 30 days', 'Renewed (30 days)'], r);

  -- 4. Balances still to collect today, by age from the bill date.
  select jsonb_agg(jsonb_build_array(program, plan, clients, bills, total, a30, a60, a90, a91) order by plan desc, program) into r from (
    select app.report_program(o.plan_name, o.plan_code, o.kind) program,
      case when o.end_date < v_today then 'Plan ended' else 'Plan running or to start' end plan,
      count(distinct o.member_id) clients, count(*) bills, round(sum(o.balance_amount)) total,
      round(coalesce(sum(o.balance_amount) filter (where v_today - o.invoice_date <= 30), 0)) a30,
      round(coalesce(sum(o.balance_amount) filter (where v_today - o.invoice_date between 31 and 60), 0)) a60,
      round(coalesce(sum(o.balance_amount) filter (where v_today - o.invoice_date between 61 and 90), 0)) a90,
      round(coalesce(sum(o.balance_amount) filter (where v_today - o.invoice_date > 90), 0)) a91
    from public.subscription_overview o
    where o.studio_id = p_studio and o.deleted_at is null and o.cancelled_at is null and not o.member_deleted and o.kind <> 'trial' and o.balance_amount > 0.009
    group by 1, 2) y;
  t := t || app.report_table('outstanding', 'Balances still to collect today, by programme and age',
    'Age is counted from the bill date. Balances on plans that have ended are shown apart: most come from YDL''s history and are not this month''s money to collect.',
    array['Programme', 'Plan', 'Clients', 'Bills', 'Balance (₹)', '0–30 days (₹)', '31–60 days (₹)', '61–90 days (₹)', '90+ days (₹)'], r);

  -- 5. Inactive: active clients who haven't come in (frozen ones are excused).
  select jsonb_agg(jsonb_build_array(program, clients, d7, d14) order by program) into r from (
    select program, count(distinct member_id) clients,
      count(distinct member_id) filter (where not frozen and v_today - seen >= 7) d7, count(distinct member_id) filter (where not frozen and v_today - seen >= 14) d14
    from (select u.program, u.member_id, u.frozen,
            greatest(u.start_date, (select m.absence_from from public.members m where m.id = u.member_id),
                     (select max(a.date) from public.attendance a where a.member_id = u.member_id and a.status = 'present')) as seen
          from app.report_running(p_studio, v_today) u where u.excluded is null) z
    group by program) y;
  t := t || app.report_table('inactive', 'Active clients who haven''t come in, by programme',
    'Counted from their last visit, or from their start date (for clients brought over from YDL, from the day they were brought over). Clients on a freeze are left out.',
    array['Programme', 'Active clients', 'No visit for 7+ days', 'No visit for 14+ days'], r);

  -- 6. Money collected in the dates, by month, programme and method; refunds apart.
  select jsonb_agg(jsonb_build_array(mon, program, method, n, amount) order by mon, program, method) into r from (
    select to_char(x.receipt_date, 'YYYY-MM') mon,
      case when x.purpose = 'subscription' then app.report_program(p.name, p.plan_code, s.kind) else initcap(replace(x.purpose, '_', ' ')) end program,
      app.report_method(x.mode) method, count(*) n, round(sum(x.amount)) amount
    from public.payments x left join public.subscriptions s on s.id = x.subscription_id left join public.plans p on p.id = s.plan_id
    where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid' and x.receipt_date between p_from and p_to
    group by 1, 2, 3) y;
  select jsonb_build_array('All', '', '', count(*), round(coalesce(sum(x.amount), 0))) into run
  from public.payments x where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid' and x.receipt_date between p_from and p_to;
  t := t || app.report_table('collected', 'Money collected, by month, programme and method',
    'By receipt date. Refunds are in the next table, not taken off here. Cancelled receipts are left out.',
    array['Month', 'Programme', 'Method', 'Receipts', 'Collected (₹)'], coalesce(r, '[]'::jsonb) || jsonb_build_array(run));
  select jsonb_agg(jsonb_build_array(mon, program, method, n, amount) order by mon, program, method) into r from (
    select to_char(x.receipt_date, 'YYYY-MM') mon,
      case when x.purpose = 'subscription' then app.report_program(p.name, p.plan_code, s.kind) else initcap(replace(x.purpose, '_', ' ')) end program,
      app.report_method(x.mode) method, count(*) n, round(sum(x.amount)) amount
    from public.payments x left join public.subscriptions s on s.id = x.subscription_id left join public.plans p on p.id = s.plan_id
    where x.studio_id = p_studio and x.kind = 'refund' and x.status = 'paid' and x.receipt_date between p_from and p_to
    group by 1, 2, 3) y;
  t := t || app.report_table('refunds', 'Refunds, by month, programme and method', null, array['Month', 'Programme', 'Method', 'Refunds', 'Refunded (₹)'], r);

  -- 7. New sales and renewals, by bill month, programme and source.
  select jsonb_agg(jsonb_build_array(mon, program, kind, source, bills, billed, collected) order by mon, program, kind, source) into r from (
    select to_char(o.invoice_date, 'YYYY-MM') mon, app.report_program(o.plan_name, o.plan_code, o.kind) program,
      case when o.is_renewal or exists (select 1 from public.subscriptions e where e.member_id = o.member_id and e.id <> o.id and e.kind <> 'trial'
                                          and e.deleted_at is null and e.cancelled_at is null and e.start_date < o.start_date) then 'Renewal' else 'New' end kind,
      app.report_source(m.source_promotion) source, count(*) bills, round(sum(o.total_amount)) billed, round(sum(o.paid_amount)) collected
    from public.subscription_overview o join public.members m on m.id = o.member_id
    where o.studio_id = p_studio and o.deleted_at is null and o.cancelled_at is null and o.kind <> 'trial' and o.invoice_date between p_from and p_to
    group by 1, 2, 3, 4) y;
  t := t || app.report_table('sales', 'New sales and renewals, by month, programme and source',
    'By bill date. Renewal: the client had a plan before this one. Collected: paid on these bills so far.',
    array['Month', 'Programme', 'New or renewal', 'Source', 'Bills', 'Billed (₹)', 'Collected (₹)'], r);

  -- 8. New people who enquired, by source; Justdial's leads.
  select jsonb_agg(jsonb_build_array(source, n, joined, still) order by n desc, source) into r from (
    select app.report_source(m.source_promotion) source, count(*) n, count(*) filter (where m.kind = 'member') joined, count(*) filter (where m.kind = 'enquiry') still
    from public.members m where m.studio_id = p_studio and m.deleted_at is null and not m.app_only and m.enquiry_date between p_from and p_to
    group by 1) y;
  t := t || app.report_table('leads', 'New people who enquired, by source',
    'By enquiry date. Joined: now a client with a plan. Someone already known who enquires again is not counted here.',
    array['Source', 'New people', 'Joined', 'Still enquiries'], r);
  select jsonb_build_array(jsonb_build_array(count(*) filter (where j.result in ('new', 'known', 'no_mobile')), count(*) filter (where j.result = 'new'),
           count(*) filter (where j.result = 'known'), count(*) filter (where j.result = 'no_mobile'))) into r
  from public.justdial_leads j where j.studio_id = p_studio and (j.created_at at time zone v_tz)::date between p_from and p_to;
  t := t || app.report_table('justdial', 'Justdial leads received', 'Through the Justdial link, in the dates. Tests are left out.',
    array['Leads', 'New to us', 'Already known', 'No mobile number'], r);

  -- 9. Visits by start time.
  select jsonb_agg(jsonb_build_array(slot, visits, clients, days) order by slot) into r from (
    select coalesce(b.name, 'No start time · ' || to_char(date_trunc('hour', a.check_in at time zone v_tz), 'FMHH12 AM') || ' check-ins') slot,
      count(*) visits, count(distinct a.member_id) clients, count(distinct a.date) days
    from public.attendance a left join public.batches b on b.id = a.batch_id
    where a.studio_id = p_studio and a.status = 'present' and a.date between p_from and p_to
    group by 1) y;
  t := t || app.report_table('attendance', 'Visits, by start time', 'Check-ins without a start time are grouped by the hour they came in.',
    array['Start time', 'Visits', 'Different clients', 'Days'], r);

  return jsonb_build_object('studio', (select st.name from public.studios st where st.id = p_studio), 'from', p_from, 'to', p_to,
    'today', v_today, 'made_at', now(), 'tables', t,
    'email', jsonb_build_object('weekly', coalesce((select (st.settings->'report'->>'weekly_email')::boolean from public.studios st where st.id = p_studio), true),
      'to', (select st.email from public.studios st where st.id = p_studio), 'connected', app.channel_ready(p_studio, 'email')));
end $$;

create or replace function public.business_report(p_studio uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the business report'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose the dates of the report'; end if;
  if p_to - p_from > 400 then raise exception 'At most 400 days at a time'; end if;
  return app.business_report_data(p_studio, p_from, p_to);
end $$;

-- The dashboard's headline numbers (active members, gym and PT, about to expire …) count the same clients as the
-- business report: clients who were deleted or deactivated, and online-app-only members, are left out. To keep a test
-- or left client out of the counts, deactivate them in their profile.
create or replace function public.dashboard_summary(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with d as (select app.today(p_studio) as today,
                    coalesce((select (s.settings->>'about_to_expire_days')::int from public.studios s where s.id = p_studio), 7) as soon,
                    (select s.capacity from public.studios s where s.id = p_studio) as capacity),
  pay as (
    select x.receipt_date, x.amount from public.payments x
    where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid'
  ),
  subs as (
    select s.*, app.subscription_state(s) as st from public.subscriptions s
    join public.members m on m.id = s.member_id
    where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
      and m.deleted_at is null and m.active and not m.app_only
  ),
  bal as (
    select o.member_id, o.balance_amount, o.state from public.subscription_overview o
    where o.studio_id = p_studio and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')
  ),
  latest as (   -- each member's latest gym / PT subscription
    select distinct on (s.member_id, s.kind) s.member_id, s.kind, s.st, s.end_date
    from subs s where s.kind in ('gym', 'pt')
    order by s.member_id, s.kind, s.end_date desc
  ),
  live as (     -- members with a running gym / PT plan
    select distinct member_id from subs where kind in ('gym', 'pt') and st in ('active', 'frozen')
  ),
  soon as (     -- … ending within the "about to expire" days
    select distinct s.member_id from subs s, d where s.kind in ('gym', 'pt') and s.st in ('active', 'frozen') and s.end_date between d.today and d.today + d.soon
  ),
  owing as (select distinct member_id from bal where balance_amount > 0),
  had as (select distinct member_id from latest),
  -- YDL "current traffic": clients who checked in today; and yesterday's, for the quick links
  t_today as (select distinct a.member_id from public.attendance a, d where a.studio_id = p_studio and a.date = d.today and a.status = 'present'),
  t_yday as (select distinct a.member_id from public.attendance a, d where a.studio_id = p_studio and a.date = d.today - 1 and a.status = 'present'),
  inside as (select count(*) as n from public.attendance a where a.studio_id = p_studio and app.is_inside(a))
  select jsonb_build_object(
    'today', (select today from d),
    'today_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date = d.today),
    'month_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('month', d.today)::date and receipt_date <= d.today),
    'year_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('year', d.today)::date and receipt_date <= d.today),
    'balance_amount', (select coalesce(sum(balance_amount), 0) from bal),
    'balance_clients', (select count(*) from owing),
    'active_gym', (select count(*) from subs where kind = 'gym' and st in ('active', 'frozen')),
    -- YDL counts every subscription in status "Expired": ended and not renewed (a renewed one is "Used")
    'expired_gym', (select count(*) from subs s where s.kind = 'gym' and s.st = 'expired' and not exists (
                      select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                        and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)),
    'active_pt', (select count(*) from subs where kind = 'pt' and st in ('active', 'frozen')),
    'expired_pt', (select count(*) from subs s where s.kind = 'pt' and s.st = 'expired' and not exists (
                      select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                        and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)),
    'open_enquiries', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry'
                         and m.lead_status = 'open' and m.active and m.deleted_at is null),
    'active_members', (select count(*) from live),
    'members_total', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null),
    'present_checkins', (select n from inside),
    'checkins_today', (select count(*) from t_today),
    'capacity', (select capacity from d),
    'checkins_men', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'male'),
    'checkins_women', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'female'),
    'checkins_other', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'other'),
    'checkins_unknown', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender is null),
    'app_installs', (select count(*) from public.members m where m.studio_id = p_studio and m.deleted_at is null
                       and (m.user_id is not null or m.app_installed_at is not null)),
    -- the three alerts at the top: clients in today's traffic
    'present_expired', (select count(*) from t_today t where t.member_id in (select member_id from had) and t.member_id not in (select member_id from live)),
    'present_about', (select count(*) from t_today t where t.member_id in (select member_id from soon)),
    'present_balance', (select count(*) from t_today t where t.member_id in (select member_id from owing)),
    -- quick links: yesterday's traffic
    'yesterday_expired', (select count(*) from t_yday t where t.member_id in (select member_id from had) and t.member_id not in (select member_id from live)),
    'yesterday_balance', (select count(*) from t_yday t where t.member_id in (select member_id from owing)),
    -- kept for the registers' links
    'expired_recent', (select count(distinct l.member_id) from latest l, d where l.st = 'expired' and l.end_date >= d.today - 30
                         and l.member_id not in (select member_id from live)),
    'about_to_expire', (select count(*) from soon)
  );
$$;


-- The Monday email on or off.
create or replace function public.business_report_email_set(p_studio uuid, p_on boolean)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change this'; end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{report}',
    coalesce(settings->'report', '{}'::jsonb) || jsonb_build_object('weekly_email', coalesce(p_on, true))) where id = p_studio;
end $$;

-- The report as an email: each table as a small HTML table.
create or replace function app.business_report_html(p jsonb)
returns text language plpgsql stable set search_path = '' as $$
declare tb jsonb; row jsonb; v text := ''; c text; i int;
begin
  for tb in select * from jsonb_array_elements(p->'tables') loop
    v := v || '<h3 style="margin:26px 0 6px;font-size:16px">' || app.html_escape(tb->>'title') || '</h3>';
    if nullif(tb->>'note', '') is not null then v := v || '<p style="margin:0 0 8px;font-size:12px;color:#5A607A">' || app.html_escape(tb->>'note') || '</p>'; end if;
    if jsonb_array_length(tb->'rows') = 0 then v := v || '<p style="margin:0;font-size:13px;color:#5A607A">Nothing in these dates.</p>'; continue; end if;
    v := v || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="border-collapse:collapse;font-size:13px;width:100%"><tr>';
    for c in select * from jsonb_array_elements_text(tb->'columns') loop
      v := v || '<th style="text-align:left;padding:6px 8px;border-bottom:2px solid #1B2140;font-size:12px">' || app.html_escape(c) || '</th>';
    end loop;
    v := v || '</tr>';
    for row in select * from jsonb_array_elements(tb->'rows') loop
      v := v || '<tr>';
      for i in 0 .. jsonb_array_length(row) - 1 loop
        v := v || '<td style="padding:5px 8px;border-bottom:1px solid #E3E6EF;' || case when jsonb_typeof(row->i) = 'number' then 'text-align:right;font-variant-numeric:tabular-nums' else '' end || '">'
          || app.html_escape(case when jsonb_typeof(row->i) = 'number' then to_char((row->>i)::numeric, 'FM99,99,99,99,990') else coalesce(row->>i, '') end) || '</td>';
      end loop;
      v := v || '</tr>';
    end loop;
    v := v || '</table>';
  end loop;
  return v;
end $$;

-- Every Monday: last week's report (Monday to Sunday) to the gym's email, once email is connected and the owner hasn't
-- switched it off. One email a week (the same week again is not sent twice).
create or replace function app.business_report_email(p_studio uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare st public.studios; v_today date := app.today(p_studio); v_to date; v_from date; rep jsonb; v_id uuid; v_sub text;
begin
  select * into st from public.studios where id = p_studio;
  if st.id is null then return 'no studio'; end if;
  if not coalesce((st.settings->'report'->>'weekly_email')::boolean, true) then return 'off'; end if;
  if nullif(trim(coalesce(st.email, '')), '') is null then return 'no email address'; end if;
  if not app.channel_ready(p_studio, 'email') then return 'email not connected'; end if;
  v_to := v_today - extract(isodow from v_today)::int;
  v_from := v_to - 6;
  rep := app.business_report_data(p_studio, v_from, v_to);
  v_sub := st.name || ' weekly report, ' || to_char(v_from, 'FMDD Mon') || ' – ' || to_char(v_to, 'FMDD Mon YYYY');
  insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, html, source, dedupe_key)
  values (p_studio, 'email', null, st.name, lower(trim(st.email)), v_sub,
    v_sub || '. Counts and totals for last week, and where things stand today. Open Analysis › Business report in the dashboard for the same tables as CSV files.',
    app.email_html(p_studio, v_sub,
      '<p style="margin:0 0 6px;font-size:14px;line-height:1.6">Counts and totals for ' || to_char(v_from, 'FMDy FMDD Mon') || ' to ' || to_char(v_to, 'FMDy FMDD Mon')
      || ', and where things stand on ' || to_char(v_today, 'FMDy FMDD Mon') || '. No client names or numbers.</p>' || app.business_report_html(rep),
      'Open the business report', rtrim(coalesce(nullif(app.booking_settings(p_studio)->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/analysis/business-report'),
    'report', 'report:' || v_from)
  on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing
  returning id into v_id;
  return case when v_id is null then 'already sent' else 'queued' end;
end $$;

create or replace function app.run_business_report_emails()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare s record; v_n int := 0;
begin
  for s in select id from public.studios loop
    begin
      if app.business_report_email(s.id) = 'queued' then v_n := v_n + 1; end if;
    exception when others then raise notice 'Weekly report not made for %: %', s.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

alter table public.messages drop constraint if exists messages_source_check;
alter table public.messages add constraint messages_source_check check (source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry',
  'after_expiry', 'irregular', 'enquiry', 'bill', 'paid_balance', 'bulk', 'test', 'single', 'account', 'session', 'door', 'report'));

revoke all on function app.report_program(text, text, text), app.report_method(text), app.report_source(text), app.report_running(uuid, date),
  app.report_table(text, text, text, text[], jsonb), app.business_report_data(uuid, date, date), app.business_report_html(jsonb),
  app.business_report_email(uuid), app.run_business_report_emails() from public, anon, authenticated;
revoke all on function public.business_report(uuid, date, date), public.business_report_email_set(uuid, boolean) from public, anon;
grant execute on function public.business_report(uuid, date, date), public.business_report_email_set(uuid, boolean) to authenticated;

-- Mondays at 7:00 AM in Kakinada (01:30 UTC).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-weekly-report';
      perform cron.schedule('shaan-weekly-report', '30 1 * * 1', 'select app.run_business_report_emails()');
    exception when others then raise notice 'Weekly report email not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;
$u20261221000085$;
  insert into app.schema_migrations (version) values ('20261221000085_business_report');
end $bu20261221000085$;

-- ===== 20261221000086_ydl_followup_history =====
do $bu20261221000086$ begin
  if exists (select 1 from app.schema_migrations where version = '20261221000086_ydl_followup_history') then raise notice 'already has 20261221000086_ydl_followup_history'; return; end if;
  execute $u20261221000086$
-- Shaan Fitness · part 70: YDL's whole follow-up history comes over, not only the open ones.
--
-- * Move from YDL › Follow-ups takes closed follow-ups too. They come in as done ("Closed in YDL", with who closed it
--   and when), so a client's follow-up history here is the same as in YDL. Open ones stay open.
-- * Each follow-up keeps the date it was added in YDL, the date it was for, the comment, who it was assigned to, and
--   the expected date and amount. YDL's type names are matched to the app's ("Renewal Membership" is Membership Renewal).
-- * Running the file again adds nothing. An open YDL reminder the app has already made for the same client and type
--   within 4 days (renewals and balances the app makes by itself) isn't added a second time.

-- YDL's follow-up type names → the app's.
create or replace function app.import_follow_up_type(p text)
returns text language sql immutable set search_path = '' as $$
  select case lower(trim(coalesce(p, '')))
    when '' then 'Enquiry'
    when 'renewal membership' then 'Membership Renewal'
    when 'membership renewal' then 'Membership Renewal'
    when 're-enquiry' then 'RE-Enquiry'
    when 'reenquiry' then 'RE-Enquiry'
    when 'irregular' then 'Irregular Member'
    when 'irregular member' then 'Irregular Member'
    when 'balance due' then 'Balance due'
    when 'assign trial' then 'Assign Trial'
    when 'other' then 'Other'
    when 'enquiry' then 'Enquiry'
    else trim(p) end
$$;

-- follow_ups: type, due_at, assigned_to, notes, convertibility, expected_date, expected_amount, contact_type,
--   status (open, or closed/done/not interested/converted), created_at (when it was added), closed_by
create or replace function app.import_follow_up_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_member uuid := app.import_need_member(p_studio, r); v_due timestamptz; v_created timestamptz;
  v_type text := app.import_follow_up_type(app.import_text(r, 'type')); v_state text := lower(coalesce(app.import_text(r, 'status'), 'open'));
  v_status text; v_id uuid;
begin
  begin
    v_due := case when app.import_text(r, 'due_at') ~ '^\d{4}-\d{2}-\d{2}[ T]\d' then (left(replace(r->>'due_at', 'T', ' '), 16))::timestamp at time zone 'Asia/Kolkata'
                  else (app.import_date(r, 'due_at') + time '10:00') at time zone 'Asia/Kolkata' end;
    v_created := case when app.import_text(r, 'created_at') ~ '^\d{4}-\d{2}-\d{2}[ T]\d' then (left(replace(r->>'created_at', 'T', ' '), 16))::timestamp at time zone 'Asia/Kolkata'
                      when app.import_date(r, 'created_at') is not null then (app.import_date(r, 'created_at') + time '10:00') at time zone 'Asia/Kolkata' end;
  exception when others then raise exception 'due_at should be a date: %', r->>'due_at';
  end;
  if v_due is null then raise exception 'The follow-up date is missing'; end if;
  v_status := case when v_state ~ 'not ?interest' then 'not_interested'
                   when v_state ~ '(success|convert|joined|won)' then 'successful'
                   when v_state ~ '(done|close|complete|cancel)' then 'done'
                   else 'open' end;
  if exists (select 1 from public.follow_ups f where f.member_id = v_member and f.type = v_type and f.due_at = v_due) then return 'same'; end if;
  -- The app's own open reminder for the same client and type (renewals, balances): one is enough.
  if v_status = 'open' and exists (select 1 from public.follow_ups f where f.member_id = v_member and f.type = v_type and f.status = 'open'
                                   and abs(extract(epoch from (f.due_at - v_due))) < 4 * 86400) then return 'same'; end if;
  insert into public.follow_ups (studio_id, member_id, type, due_at, assigned_to, status, convertibility, expected_date, expected_amount,
                                 contact_type, notes, response, response_kind, responded_at, source, created_by, created_at)
  values (p_studio, v_member, v_type, v_due, app.import_staff(p_studio, r->>'assigned_to'), v_status, app.import_text(r, 'convertibility'),
    app.import_date(r, 'expected_date'), nullif(app.import_num(r, 'expected_amount'), 0), app.import_text(r, 'contact_type'),
    left(app.import_text(r, 'notes'), 2000),
    case when v_status <> 'open' then 'Closed in YDL' || coalesce(' by ' || app.import_text(r, 'closed_by'), '') end,
    case v_status when 'open' then null when 'successful' then 'successful' when 'not_interested' then 'not_interested' else 'open' end,
    case when v_status <> 'open' then v_due end, 'manual', app.my_staff_id(p_studio), coalesce(v_created, now()))
  on conflict do nothing
  returning id into v_id;
  return case when v_id is null then 'same' else 'added' end;
end $$;
revoke all on function app.import_follow_up_type(text), app.import_follow_up_row(uuid, jsonb) from public, anon, authenticated;
$u20261221000086$;
  insert into app.schema_migrations (version) values ('20261221000086_ydl_followup_history');
end $bu20261221000086$;

-- ===== 20261221000087_ydl_followups_all =====
do $bu20261221000087$ begin
  if exists (select 1 from app.schema_migrations where version = '20261221000087_ydl_followups_all') then raise notice 'already has 20261221000087_ydl_followups_all'; return; end if;
  execute $u20261221000087$
-- Shaan Fitness · part 71: every YDL follow-up comes over, as YDL has it (owner, 21 Dec 2026).
--
-- * Part 70 treated two of YDL's own open reminders for the same client a few days apart as one. Now only the app's
--   own automatic reminders (renewals and balances it makes by itself) stand in for a YDL one; YDL's own all come over.
-- * Two follow-ups at the same date and time with different remarks both come over. Running the file again still adds
--   nothing. The app keeps one open follow-up per client, type and day (as before).

create or replace function app.import_follow_up_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_member uuid := app.import_need_member(p_studio, r); v_due timestamptz; v_created timestamptz;
  v_type text := app.import_follow_up_type(app.import_text(r, 'type')); v_state text := lower(coalesce(app.import_text(r, 'status'), 'open'));
  v_status text; v_id uuid;
begin
  begin
    v_due := case when app.import_text(r, 'due_at') ~ '^\d{4}-\d{2}-\d{2}[ T]\d' then (left(replace(r->>'due_at', 'T', ' '), 16))::timestamp at time zone 'Asia/Kolkata'
                  else (app.import_date(r, 'due_at') + time '10:00') at time zone 'Asia/Kolkata' end;
    v_created := case when app.import_text(r, 'created_at') ~ '^\d{4}-\d{2}-\d{2}[ T]\d' then (left(replace(r->>'created_at', 'T', ' '), 16))::timestamp at time zone 'Asia/Kolkata'
                      when app.import_date(r, 'created_at') is not null then (app.import_date(r, 'created_at') + time '10:00') at time zone 'Asia/Kolkata' end;
  exception when others then raise exception 'due_at should be a date: %', r->>'due_at';
  end;
  if v_due is null then raise exception 'The follow-up date is missing'; end if;
  v_status := case when v_state ~ 'not ?interest' then 'not_interested'
                   when v_state ~ '(success|convert|joined|won)' then 'successful'
                   when v_state ~ '(done|close|complete|cancel)' then 'done'
                   else 'open' end;
  -- The same follow-up brought over before (same client, type, date and time, and remark): running the file again adds nothing.
  if exists (select 1 from public.follow_ups f where f.member_id = v_member and f.type = v_type and f.due_at = v_due
             and coalesce(f.notes, '') = coalesce(left(app.import_text(r, 'notes'), 2000), '')) then return 'same'; end if;
    -- Only the app's own automatic reminders (renewals, balances) stand in for a YDL one; YDL's own reminders all come over.
  if v_status = 'open' and exists (select 1 from public.follow_ups f where f.member_id = v_member and f.type = v_type and f.status = 'open'
                                   and f.source = 'system' and abs(extract(epoch from (f.due_at - v_due))) < 4 * 86400) then return 'same'; end if;
  insert into public.follow_ups (studio_id, member_id, type, due_at, assigned_to, status, convertibility, expected_date, expected_amount,
                                 contact_type, notes, response, response_kind, responded_at, source, created_by, created_at)
  values (p_studio, v_member, v_type, v_due, app.import_staff(p_studio, r->>'assigned_to'), v_status, app.import_text(r, 'convertibility'),
    app.import_date(r, 'expected_date'), nullif(app.import_num(r, 'expected_amount'), 0), app.import_text(r, 'contact_type'),
    left(app.import_text(r, 'notes'), 2000),
    case when v_status <> 'open' then 'Closed in YDL' || coalesce(' by ' || app.import_text(r, 'closed_by'), '') end,
    case v_status when 'open' then null when 'successful' then 'successful' when 'not_interested' then 'not_interested' else 'open' end,
    case when v_status <> 'open' then v_due end, 'manual', app.my_staff_id(p_studio), coalesce(v_created, now()))
  on conflict do nothing
  returning id into v_id;
  return case when v_id is null then 'same' else 'added' end;
end $$;
revoke all on function app.import_follow_up_row(uuid, jsonb) from public, anon, authenticated;
$u20261221000087$;
  insert into app.schema_migrations (version) values ('20261221000087_ydl_followups_all');
end $bu20261221000087$;

-- ===== 20261221000088_ydl_full_profiles =====
do $bu20261221000088$ begin
  if exists (select 1 from app.schema_migrations where version = '20261221000088_ydl_full_profiles') then raise notice 'already has 20261221000088_ydl_full_profiles'; return; end if;
  execute $u20261221000088$
-- Shaan Fitness · part 72: each client's whole YDL profile comes over (owner, 21 Dec 2026).
--
-- * Move from YDL › Members also takes the second address line, country, the emergency contact's last name, email and
--   relationship, employment status, who referred them from outside, YDL's reference number and the two tags. As
--   before, a client already here only has blanks filled; nothing typed in the app is changed.
-- * Not taken from YDL at all: Aadhaar, PAN and GST numbers.

create or replace function app.import_member_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_id uuid := app.import_find_member(p_studio, r); m public.members; v_name text := app.import_text(r, 'name');
  v_first text := app.import_text(r, 'first_name'); v_last text := app.import_text(r, 'last_name');
  v_code text := app.import_text(r, 'member_code'); v_enq text := app.import_text(r, 'enquiry_code');
  v_kind text; v_gender text := lower(coalesce(app.import_text(r, 'gender'), '')); v_phone text := app.import_phone(r->>'phone');
  v_bio text := regexp_replace(coalesce(r->>'biometric_code', ''), '\D', '', 'g'); v_active boolean;
  v_since date := coalesce(app.import_date(r, 'enquiry_date'), app.import_date(r, 'joined_on'));
begin
  if v_first is null and v_name is not null then
    v_name := regexp_replace(v_name, '\s+', ' ', 'g');
    v_first := split_part(v_name, ' ', 1);
    v_last := nullif(trim(substr(v_name, length(v_first) + 1)), '');
  end if;
  if v_first is null then raise exception 'The name is missing'; end if;
  v_kind := case when v_code is not null or lower(coalesce(r->>'kind', '')) in ('member', 'client') then 'member' else 'enquiry' end;
  v_gender := case when v_gender in ('male', 'm', 'man') then 'male' when v_gender in ('female', 'f', 'woman') then 'female' when v_gender in ('other', 'others') then 'other' end;
  v_active := case when lower(coalesce(r->>'active', '')) in ('false', 'no', 'inactive', 'deactivated', '0') then false else true end;
  if length(v_bio) > 9 then v_bio := ''; end if;      -- a phone number in the biometric column isn't a device code
  if v_id is null then
    if v_phone is null and app.import_phone(r->>'alt_phone') is null then raise exception 'The mobile number is missing'; end if;
    insert into public.members (studio_id, kind, member_code, enquiry_code, first_name, last_name, phone, alt_phone, email, gender, date_of_birth,
      enquiry_date, joined_on, source_promotion, source_enquiry, added_by, trainer_id, biometric_code, rfid, occupation, street1, city, state, pincode,
      emergency_first_name, emergency_phone, notes, active, lead_status, created_at,
      street2, country, emergency_last_name, emergency_email, emergency_relationship, employment_status, third_party_referral,
      ref_no, primary_tag, secondary_tag)
    values (p_studio, v_kind, v_code, v_enq, v_first, v_last, coalesce(v_phone, app.import_phone(r->>'alt_phone')), app.import_phone(r->>'alt_phone'),
      lower(app.import_text(r, 'email')), v_gender, app.import_date(r, 'date_of_birth'), coalesce(v_since, app.today(p_studio)),
      case when v_kind = 'member' then coalesce(app.import_date(r, 'joined_on'), app.import_date(r, 'enquiry_date')) end,
      app.import_text(r, 'source_promotion'), app.import_text(r, 'source_enquiry'), app.import_staff(p_studio, r->>'client_rep'),
      app.import_staff(p_studio, r->>'trainer'), nullif(v_bio, ''), app.import_text(r, 'rfid'), app.import_text(r, 'occupation'),
      app.import_text(r, 'street1'), app.import_text(r, 'city'), app.import_text(r, 'state'), app.import_text(r, 'pincode'),
      app.import_text(r, 'emergency_name'), app.import_phone(r->>'emergency_phone'), app.import_text(r, 'notes'), v_active,
      case when lower(coalesce(r->>'not_interested', '')) in ('true', 'yes', '1') then 'not_interested' else 'open' end,
      coalesce((v_since + time '12:00') at time zone 'Asia/Kolkata', now()),
      app.import_text(r, 'street2'), app.import_text(r, 'country'), app.import_text(r, 'emergency_last_name'),
      lower(app.import_text(r, 'emergency_email')), app.import_text(r, 'emergency_relationship'), app.import_text(r, 'employment_status'),
      app.import_text(r, 'referral'), app.import_text(r, 'ref_no'), app.import_text(r, 'primary_tag'), app.import_text(r, 'secondary_tag'));
    perform app.bump_counter(p_studio, 'member_code', v_code, null);
    perform app.bump_counter(p_studio, 'enquiry_code', v_enq, null);
    return 'added';
  end if;
  select * into m from public.members where id = v_id;
  update public.members set
    kind = case when v_kind = 'member' then 'member' else kind end,
    member_code = coalesce(member_code, v_code), enquiry_code = coalesce(enquiry_code, v_enq),
    last_name = coalesce(last_name, v_last), email = coalesce(email, lower(app.import_text(r, 'email'))), gender = coalesce(gender, v_gender),
    alt_phone = coalesce(alt_phone, app.import_phone(r->>'alt_phone')), date_of_birth = coalesce(date_of_birth, app.import_date(r, 'date_of_birth')),
    enquiry_date = coalesce(enquiry_date, app.import_date(r, 'enquiry_date')),
    joined_on = case when v_kind = 'member' and app.import_date(r, 'joined_on') is not null then least(coalesce(joined_on, app.import_date(r, 'joined_on')), app.import_date(r, 'joined_on')) else joined_on end,
    source_promotion = coalesce(source_promotion, app.import_text(r, 'source_promotion')), source_enquiry = coalesce(source_enquiry, app.import_text(r, 'source_enquiry')),
    trainer_id = coalesce(trainer_id, app.import_staff(p_studio, r->>'trainer')), biometric_code = coalesce(biometric_code, nullif(v_bio, '')),
    rfid = coalesce(rfid, app.import_text(r, 'rfid')), occupation = coalesce(occupation, app.import_text(r, 'occupation')),
    street1 = coalesce(street1, app.import_text(r, 'street1')), city = coalesce(city, app.import_text(r, 'city')), state = coalesce(state, app.import_text(r, 'state')),
    pincode = coalesce(pincode, app.import_text(r, 'pincode')), emergency_first_name = coalesce(emergency_first_name, app.import_text(r, 'emergency_name')),
    emergency_phone = coalesce(emergency_phone, app.import_phone(r->>'emergency_phone')), notes = coalesce(notes, app.import_text(r, 'notes')),
    active = case when r ? 'active' then v_active else active end,
    street2 = coalesce(street2, app.import_text(r, 'street2')), country = coalesce(country, app.import_text(r, 'country')),
    emergency_last_name = coalesce(emergency_last_name, app.import_text(r, 'emergency_last_name')),
    emergency_email = coalesce(emergency_email, lower(app.import_text(r, 'emergency_email'))),
    emergency_relationship = coalesce(emergency_relationship, app.import_text(r, 'emergency_relationship')),
    employment_status = coalesce(employment_status, app.import_text(r, 'employment_status')),
    third_party_referral = coalesce(third_party_referral, app.import_text(r, 'referral')), ref_no = coalesce(ref_no, app.import_text(r, 'ref_no')),
    primary_tag = coalesce(primary_tag, app.import_text(r, 'primary_tag')), secondary_tag = coalesce(secondary_tag, app.import_text(r, 'secondary_tag')),
    added_by = coalesce(added_by, app.import_staff(p_studio, r->>'client_rep'))
  where id = v_id;
  perform app.bump_counter(p_studio, 'member_code', v_code, null);
  perform app.bump_counter(p_studio, 'enquiry_code', v_enq, null);
  return 'updated';
end $$;
revoke all on function app.import_member_row(uuid, jsonb) from public, anon, authenticated;
$u20261221000088$;
  insert into app.schema_migrations (version) values ('20261221000088_ydl_full_profiles');
end $bu20261221000088$;

-- ===== 20261222000089_dashboard_designs =====
do $bu20261222000089$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000089_dashboard_designs') then raise notice 'already has 20261222000089_dashboard_designs'; return; end if;
  execute $u20261222000089$
-- Shaan Fitness · part 73: the dashboard designs (owner, 22 Dec 2026).
--
-- Fitness Center Settings › Dashboard Homepage Design now changes the dashboard. The designs that show trends, the
-- enquiry-to-paid funnel or today's lists read them here, in one call. Like dashboard_summary it runs as the person
-- asking (security invoker), so each role sees only what it may read. JIT is off for it: compiling this one query took
-- Postgres about 4 seconds, against 0.07 seconds to simply run it.

create or replace function public.dashboard_designs(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' set jit = off as $$
  with d as materialized (
    select app.today(p_studio) as today,
           date_trunc('month', app.today(p_studio))::date as m0
  ),
  pay as materialized (
    select p.receipt_date, p.amount from public.payments p, d
    where p.studio_id = p_studio and p.kind = 'payment' and p.status = 'paid' and p.receipt_date >= (d.m0 - interval '6 months')::date
  ),
  att as materialized (
    select a.date, a.member_id from public.attendance a, d
    where a.studio_id = p_studio and a.status = 'present' and a.date >= (d.m0 - interval '1 month')::date
  ),
  enq as materialized (
    select m.id, coalesce(m.enquiry_date, (m.created_at at time zone 'Asia/Kolkata')::date) as on_day from public.members m, d
    where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_date is not null
      and coalesce(m.enquiry_date, (m.created_at at time zone 'Asia/Kolkata')::date) >= (d.m0 - interval '1 month')::date
  ),
  sales as materialized (   -- bills, not counting deleted or cancelled ones; a client's first gym or PT bill makes them a new client
    select s.id, s.member_id, s.kind, s.invoice_date, s.is_renewal, s.total_amount,
           not exists (select 1 from public.subscriptions e where e.member_id = s.member_id and e.kind in ('gym', 'pt') and e.id <> s.id
                         and e.deleted_at is null and e.cancelled_at is null
                         and (e.invoice_date < s.invoice_date or (e.invoice_date = s.invoice_date and e.created_at < s.created_at))) as first_bill
    from public.subscriptions s, d
    where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.invoice_date >= (d.m0 - interval '6 months')::date
  ),
  -- Month to date against the same days of last month (the 31st compares with last month's end).
  cmp as materialized (select d.today, d.m0, (d.m0 - interval '1 month')::date as p0,
                 least((d.m0 - interval '1 month')::date + (d.today - d.m0), d.m0 - 1) as p1 from d)
  select jsonb_build_object(
    'today', (select today from d),
    'days', (select coalesce(jsonb_agg(jsonb_build_object(
               'date', g.day,
               'checkins', (select count(*) from att where att.date = g.day),
               'enquiries', (select count(*) from enq where enq.on_day = g.day),
               'collected', (select coalesce(sum(amount), 0) from pay where pay.receipt_date = g.day)) order by g.day), '[]'::jsonb)
             from d, generate_series(d.today - 13, d.today, interval '1 day') as gs(t), lateral (select gs.t::date as day) g),
    'months', (select coalesce(jsonb_agg(jsonb_build_object(
               'month', to_char(g.m, 'YYYY-MM'),
               'collected', (select coalesce(sum(amount), 0) from pay where pay.receipt_date >= g.m and pay.receipt_date < (g.m + interval '1 month')::date),
               'new_clients', (select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date >= g.m and s.invoice_date < (g.m + interval '1 month')::date),
               'renewals', (select count(*) from sales s where s.kind in ('gym', 'pt') and not s.first_bill and s.invoice_date >= g.m and s.invoice_date < (g.m + interval '1 month')::date)
             ) order by g.m), '[]'::jsonb)
             from d, generate_series(d.m0 - interval '5 months', d.m0, interval '1 month') as gs(t), lateral (select gs.t::date as m) g),
    'compare', (select jsonb_build_object(
               'collected', jsonb_build_array((select coalesce(sum(amount), 0) from pay where receipt_date between c.m0 and c.today),
                                              (select coalesce(sum(amount), 0) from pay where receipt_date between c.p0 and c.p1)),
               'checkins', jsonb_build_array((select count(*) from att where date between c.m0 and c.today),
                                             (select count(*) from att where date between c.p0 and c.p1)),
               'enquiries', jsonb_build_array((select count(*) from enq where on_day between c.m0 and c.today),
                                              (select count(*) from enq where on_day between c.p0 and c.p1)),
               'new_clients', jsonb_build_array((select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date between c.m0 and c.today),
                                                (select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date between c.p0 and c.p1)),
               'renewals', jsonb_build_array((select count(*) from sales s where s.kind in ('gym', 'pt') and not s.first_bill and s.invoice_date between c.m0 and c.today),
                                             (select count(*) from sales s where s.kind in ('gym', 'pt') and not s.first_bill and s.invoice_date between c.p0 and c.p1)),
               'days', c.today - c.m0 + 1) from cmp c),
    'today_counts', (select jsonb_build_object(
               'enquiries', (select count(*) from enq where on_day = d.today),
               'receipts', (select count(*) from pay where receipt_date = d.today),
               'collected', (select coalesce(sum(amount), 0) from pay where receipt_date = d.today),
               'due', (select count(*) from public.follow_ups f where f.studio_id = p_studio and f.status = 'open'
                         and (f.due_at at time zone 'Asia/Kolkata')::date = d.today),
               'overdue', (select count(*) from public.follow_ups f where f.studio_id = p_studio and f.status = 'open'
                         and (f.due_at at time zone 'Asia/Kolkata')::date < d.today),
               'done', (select count(*) from public.follow_ups f where f.studio_id = p_studio and f.status <> 'open'
                         and (f.responded_at at time zone 'Asia/Kolkata')::date = d.today),
               'new_clients', (select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date = d.today),
               'appointments', (select count(*) from public.appointments a where a.studio_id = p_studio and a.appointment_date = d.today
                                  and a.status not in ('cancelled', 'rescheduled'))) from d),
    'funnel', (select jsonb_build_object(
               'prospects', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry' and m.lead_status = 'open'
                               and m.active and m.deleted_at is null),
               'enquiries_month', (select count(*) from enq where on_day >= d.m0),
               'trials', (select count(distinct s.member_id) from public.subscriptions s where s.studio_id = p_studio and s.kind = 'trial'
                            and s.deleted_at is null and s.cancelled_at is null and s.start_date <= d.today and s.end_date >= d.today),
               'trials_month', (select count(distinct s.member_id) from public.subscriptions s where s.studio_id = p_studio and s.kind = 'trial'
                                  and s.deleted_at is null and s.cancelled_at is null and s.start_date >= d.m0),
               'paid_month', (select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date >= d.m0),
               'renewed_month', (select count(*) from sales s where s.kind in ('gym', 'pt') and not s.first_bill and s.invoice_date >= d.m0)) from d),
    'lists', (select jsonb_build_object(
               'enquiries', (select coalesce(jsonb_agg(x order by x.on_day desc, x.created_at desc), '[]'::jsonb) from (
                   select o.id, o.full_name, o.client_code, o.country_code, o.phone, o.source_enquiry, o.convertibility, o.lead_status,
                          coalesce(o.enquiry_date, (o.created_at at time zone 'Asia/Kolkata')::date) as on_day, o.created_at
                   from public.member_overview o where o.studio_id = p_studio and o.kind = 'enquiry' and o.active
                   order by coalesce(o.enquiry_date, (o.created_at at time zone 'Asia/Kolkata')::date) desc, o.created_at desc limit 8) x),
               'receipts', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
                   select p.id, p.member_id, p.member_name, p.client_code, p.member_country_code, p.member_phone, p.amount, p.mode, p.plan_name,
                          p.receipt_no, p.receipt_date, p.created_at
                   from public.payment_overview p where p.studio_id = p_studio and p.kind = 'payment' and p.status = 'paid'
                   order by p.receipt_date desc, p.created_at desc limit 8) x),
               'prospects', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
                   select o.id, o.full_name, o.client_code, o.country_code, o.phone, o.convertibility, o.source_enquiry, o.next_follow_up_at,
                          coalesce(o.enquiry_date, (o.created_at at time zone 'Asia/Kolkata')::date) as on_day
                   from public.member_overview o where o.studio_id = p_studio and o.kind = 'enquiry' and o.lead_status = 'open' and o.active
                   order by case lower(coalesce(o.convertibility, '')) when 'hot' then 0 when 'warm' then 1 when 'cold' then 3 else 2 end,
                            o.next_follow_up_at nulls last, o.enquiry_date desc nulls last limit 8) x),
               'trials', (select coalesce(jsonb_agg(x order by x.start_date desc), '[]'::jsonb) from (
                   select distinct on (s.member_id) s.member_id as id, m.full_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.country_code, m.phone,
                          pl.name as plan_name, s.start_date, s.end_date
                   from public.subscriptions s join public.members m on m.id = s.member_id left join public.plans pl on pl.id = s.plan_id, d
                   where s.studio_id = p_studio and s.kind = 'trial' and s.deleted_at is null and s.cancelled_at is null and m.deleted_at is null
                     and s.end_date >= d.today - 30
                   order by s.member_id, s.start_date desc limit 8) x),
               'paid', (select coalesce(jsonb_agg(x order by x.invoice_date desc), '[]'::jsonb) from (
                   select s.member_id as id, m.full_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.country_code, m.phone,
                          pl.name as plan_name, s.invoice_date, s.total_amount
                   from sales s join public.subscriptions t on t.id = s.id join public.members m on m.id = s.member_id
                   left join public.plans pl on pl.id = t.plan_id, d
                   where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date >= d.m0 - 30 and m.deleted_at is null
                   order by s.invoice_date desc limit 8) x),
               'appointments', (select coalesce(jsonb_agg(x order by x.start_time), '[]'::jsonb) from (
                   select a.id, a.title, a.start_time, a.end_time, a.status, a.member_id, m.full_name
                   from public.appointments a left join public.members m on m.id = a.member_id, d
                   where a.studio_id = p_studio and a.appointment_date = d.today and a.status not in ('cancelled', 'rescheduled')
                   order by a.start_time limit 12) x)
             ) from d)
  );
$$;

revoke all on function public.dashboard_designs(uuid) from public, anon;
grant execute on function public.dashboard_designs(uuid) to authenticated;
$u20261222000089$;
  insert into app.schema_migrations (version) values ('20261222000089_dashboard_designs');
end $bu20261222000089$;

-- ===== 20261222000090_coach_programs =====
do $bu20261222000090$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000090_coach_programs') then raise notice 'already has 20261222000090_coach_programs'; return; end if;
  execute $u20261222000090$
-- Part 74 (22 Dec 2026): coach programs.
--
-- * A coach sends one of the head coach's multi-week programs to one client: the 8-Week Female Fat Loss programme
--   (code ffl8, 8 weeks) or Phase 1 Aesthetic Physique Development (aes6, 6 weeks). The program's days, exercises and
--   rules live in the app (src/data/coachPrograms.ts); the app's rules engine works out every set, rep, kg, rest and
--   interval level from what the client logs. Kept here: the run (start date, the coach's settings and notes), each
--   session the client logs (check-in, every set with its reps in reserve, minutes), the coach's and client's decisions
--   (hold a load, a pain-free stand-in, recovery mode, the optional extra set …), the coach's notes and reviews, and
--   which moments the client and the coach have already seen (the app's pop-ups).
-- * One running program per client: sending a new one ends the old. The coach's own notes on a run (health notes,
--   clearance) are for the team only. Everything goes through the functions below; the tables can't be read directly.
-- * Every set logged in a program also goes into the workout log (set_logs), so last time, personal bests, history
--   and My analysis include it.
-- * Safety: symptoms before a session, a stopped session, pain in a move, a low oxygen reading and the start of
--   recovery mode reach the team's notifications (kind 'program').

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Programs, runs, sessions, notes
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.program_weeks(p_code text)
returns int language sql immutable as $$ select case p_code when 'ffl8' then 8 when 'aes6' then 6 end $$;
create or replace function app.program_name(p_code text)
returns text language sql immutable as $$ select case p_code when 'ffl8' then '8-Week Female Fat Loss' when 'aes6' then 'Aesthetic Physique · Phase 1' end $$;

create table if not exists public.program_runs (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  code text not null check (app.program_weeks(code) is not null),
  coach_id uuid references public.staff(id) on delete set null,
  start_date date not null,
  status text not null default 'active' check (status in ('active', 'paused', 'ended')),
  flags jsonb not null default '{}'::jsonb,        -- {beginner, hiitReady, cardioCleared, spo2}
  choices jsonb not null default '{}'::jsonb,      -- {"f2-squat": "hack-squat"}: the variation the coach chose
  decisions jsonb not null default '[]'::jsonb,    -- [{id, at, kind, key, value, by}] in order
  note text,                                       -- the coach's note to the client, on the program's cover
  coach_notes text,                                -- the team only
  seen jsonb not null default '[]'::jsonb,         -- moment keys the client has seen
  coach_seen jsonb not null default '[]'::jsonb,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  ended_at timestamptz,
  check (jsonb_typeof(flags) = 'object' and jsonb_typeof(choices) = 'object' and jsonb_typeof(decisions) = 'array'
         and jsonb_typeof(seen) = 'array' and jsonb_typeof(coach_seen) = 'array')
);
create unique index if not exists program_runs_one_running on public.program_runs (member_id) where status <> 'ended';
create index if not exists program_runs_studio_idx on public.program_runs (studio_id, status);
alter table public.program_runs enable row level security;
revoke all on public.program_runs from anon, authenticated;

create table if not exists public.program_sessions (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references public.program_runs(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  week int not null check (week between 1 and 12),
  day int not null check (day between 1 and 7),
  date date not null,
  status text not null check (status in ('done', 'stopped', 'skipped')),
  minutes int check (minutes is null or minutes between 0 and 600),
  check_in jsonb not null default '{}'::jsonb,
  items jsonb not null default '{}'::jsonb,
  hiit jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (run_id, week, day),
  check (jsonb_typeof(check_in) = 'object' and jsonb_typeof(items) = 'object')
);
create index if not exists program_sessions_run_idx on public.program_sessions (run_id, date);
alter table public.program_sessions enable row level security;
revoke all on public.program_sessions from anon, authenticated;

create table if not exists public.program_notes (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references public.program_runs(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  kind text not null check (kind in ('note', 'review')),
  week int check (week is null or week between 1 and 12),
  body text not null check (length(trim(body)) between 1 and 2000),
  decision text check (decision is null or decision in ('progress', 'adjust', 'repeat')),
  moment text check (moment is null or length(moment) <= 120),
  by_staff uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists program_notes_run_idx on public.program_notes (run_id, created_at);
alter table public.program_notes enable row level security;
revoke all on public.program_notes from anon, authenticated;

alter table public.set_logs add column if not exists program_session_id uuid references public.program_sessions(id) on delete cascade;
create index if not exists set_logs_program_idx on public.set_logs (program_session_id) where program_session_id is not null;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time',
                  'lead', 'food', 'health', 'message', 'program'));

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. A run as the app reads it
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.program_run_json(r public.program_runs, p_coach boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when r.id is null then null else jsonb_build_object(
    'id', r.id, 'code', r.code, 'name', app.program_name(r.code), 'weeks', app.program_weeks(r.code), 'member_id', r.member_id,
    'start', r.start_date, 'status', r.status, 'flags', r.flags, 'choices', r.choices, 'decisions', r.decisions, 'note', r.note,
    'seen', r.seen, 'created_at', r.created_at, 'ended_at', r.ended_at, 'today', app.today(r.studio_id),
    'coach', (select jsonb_build_object('id', s.id, 'name', s.full_name, 'photo', s.photo_url) from public.staff s where s.id = r.coach_id),
    'sessions', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'week', x.week, 'day', x.day, 'date', x.date, 'status', x.status, 'minutes', x.minutes,
        'check', x.check_in, 'items', x.items, 'hiit', x.hiit, 'at', x.updated_at) order by x.date, x.updated_at) from public.program_sessions x where x.run_id = r.id), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'week', n.week, 'body', n.body, 'decision', n.decision, 'moment', n.moment,
        'by', (select s.full_name from public.staff s where s.id = n.by_staff), 'at', n.created_at) order by n.created_at) from public.program_notes n where n.run_id = r.id), '[]'::jsonb))
    || case when p_coach then jsonb_build_object('coach_notes', r.coach_notes, 'coach_seen', r.coach_seen,
         'member', (select jsonb_build_object('id', m.id, 'name', m.full_name, 'first', m.first_name, 'photo', m.photo_url, 'phone', m.phone, 'gender', m.gender,
            'risk', (select b.risk from public.client_briefs b where b.member_id = m.id)) from public.members m where m.id = r.member_id))
       else '{}'::jsonb end
  end;
$$;
revoke all on function app.program_run_json(public.program_runs, boolean) from public, anon, authenticated;

-- A decision as kept: {id, at, kind, key, value, by}.
create or replace function app.program_decision(p jsonb, p_by text)
returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_kind text := p->>'kind';
begin
  if v_kind is null or v_kind not in ('deload', 'end_deload', 'hold', 'release', 'load', 'join', 'split', 'hiit', 'sub', 'unsub', 'extra', 'partials', 'restore') then
    raise exception 'Unknown decision';
  end if;
  if p_by = 'client' and v_kind not in ('extra', 'partials', 'split') then raise exception 'Your coach makes that change'; end if;
  if v_kind = 'load' and (nullif(p->>'value', '') is null or (p->>'value')::numeric not between 0 and 500) then raise exception 'Enter kilograms between 0 and 500'; end if;
  if v_kind = 'hiit' and coalesce(nullif(p->>'value', '')::int, -1) not between 0 and 3 then raise exception 'Choose an interval level'; end if;
  if v_kind = 'deload' and coalesce(nullif(p->>'value', '')::int, 3) not between 1 and 6 then raise exception 'Recovery mode is 1 to 6 sessions'; end if;
  return jsonb_build_object('id', gen_random_uuid(), 'at', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS'), 'kind', v_kind,
    'key', left(nullif(p->>'key', ''), 40), 'value', case when jsonb_typeof(p->'value') in ('string', 'number', 'boolean') then p->'value' else 'null'::jsonb end, 'by', p_by);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. The client
-- ---------------------------------------------------------------------------------------------------------------------
-- Their running program (or the last one, for 30 days after it ended), or null.
create or replace function public.my_program()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.program_runs;
begin
  if m.id is null then return null; end if;
  select * into r from public.program_runs where member_id = m.id and (status <> 'ended' or ended_at > now() - interval '30 days')
  order by (status <> 'ended') desc, created_at desc limit 1;
  return app.program_run_json(r, false);
end $$;

-- A session logged (or logged again): p {week, day, date, status, minutes, check, items, hiit, logs: [{name, part, sets: [{kg, reps, secs}]}]}.
create or replace function public.my_program_session(p_run uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.program_runs; v_week int := (p->>'week')::int; v_day int := (p->>'day')::int; v_date date;
  v_status text := coalesce(p->>'status', 'done'); v_id uuid; l jsonb; v_check jsonb := coalesce(p->'check', '{}'::jsonb); v_items jsonb := coalesce(p->'items', '{}'::jsonb);
  v_pain text; v_day_name text; v_link text;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  select * into r from public.program_runs where id = p_run and member_id = m.id for update;
  if r.id is null then raise exception 'This program isn''t yours'; end if;
  if r.status <> 'active' then raise exception 'Your coach has paused this program'; end if;
  if v_week is null or v_week not between 1 and app.program_weeks(r.code) then raise exception 'Choose a week of the program'; end if;
  if v_day is null or v_day not between 1 and 7 then raise exception 'Choose a day from 1 to 7'; end if;
  if v_status not in ('done', 'stopped', 'skipped') then raise exception 'Unknown session status'; end if;
  v_date := coalesce(nullif(p->>'date', '')::date, app.today(m.studio_id));
  if v_date < r.start_date or v_date > app.today(m.studio_id) + 1 then raise exception 'Log sessions from the program''s start until today'; end if;
  if jsonb_typeof(v_check) <> 'object' or jsonb_typeof(v_items) <> 'object' then raise exception 'Send the check-in and exercises'; end if;
  if (select count(*) from jsonb_object_keys(v_items)) > 40 then raise exception 'At most 40 exercises in a session'; end if;
  if exists (select 1 from jsonb_each(v_items) e where jsonb_typeof(e.value) <> 'object' or jsonb_array_length(coalesce(e.value->'sets', '[]'::jsonb)) > 12) then
    raise exception 'At most 12 sets an exercise';
  end if;
  if length(v_items::text) > 60000 or length(v_check::text) > 2000 then raise exception 'That session is too long to save'; end if;
  insert into public.program_sessions (run_id, studio_id, member_id, week, day, date, status, minutes, check_in, items, hiit)
  values (r.id, r.studio_id, m.id, v_week, v_day, v_date, v_status, app.clamp_num(nullif(p->>'minutes', '')::numeric, 0, 600)::int, v_check, v_items,
          case when jsonb_typeof(p->'hiit') = 'object' then p->'hiit' end)
  on conflict (run_id, week, day) do update set date = excluded.date, status = excluded.status, minutes = excluded.minutes, check_in = excluded.check_in,
    items = excluded.items, hiit = excluded.hiit, updated_at = now()
  returning id into v_id;
  -- The workout log: every set, under the exercise's name.
  delete from public.set_logs where program_session_id = v_id;
  for l in select * from jsonb_array_elements(case when jsonb_typeof(p->'logs') = 'array' then p->'logs' else '[]'::jsonb end) limit 40 loop
    if nullif(trim(l->>'name'), '') is null then continue; end if;
    insert into public.set_logs (studio_id, member_id, date, ex_key, ex_name, part, set_no, kg, reps, secs, program_session_id)
    select m.studio_id, m.id, v_date, app.ex_key(l->>'name'), left(trim(l->>'name'), 120), left(nullif(l->>'part', ''), 40), c.set_no, c.kg, c.reps, c.secs, v_id
    from app.clean_sets(l->'sets') c;
  end loop;
  -- The team hears about anything that needs them.
  v_day_name := 'Week ' || v_week || ' · Day ' || v_day;
  v_link := '/coach/clients/' || m.id || '?tab=program';
  if coalesce((v_check->>'symptoms')::boolean, false) then
    perform app.add_alert(m.studio_id, 'program', m.id, m.full_name || ': symptoms before a session',
      'Reported pain, dizziness, chest discomfort or unusual breathlessness before ' || v_day_name || ' of ' || app.program_name(r.code) || '. The session did not start.', v_link, v_id);
  end if;
  if v_status = 'stopped' then
    perform app.add_alert(m.studio_id, 'program', m.id, m.full_name || ': stopped a session', 'Stopped ' || v_day_name || ' of ' || app.program_name(r.code) || ' early.', v_link, v_id);
  end if;
  if nullif(v_check->>'spo2', '') is not null and (v_check->>'spo2')::numeric <= 94 then
    perform app.add_alert(m.studio_id, 'program', m.id, m.full_name || ': oxygen ' || (v_check->>'spo2') || '%',
      case when (v_check->>'spo2')::numeric <= 92 then 'A resting SpO₂ of 92% or lower: urgent medical assessment.' else 'A resting SpO₂ of 93–94%: a clinician should review it soon.' end
      || ' Intervals are paused in the app.', v_link, v_id);
  end if;
  select string_agg(e.key, ', ') into v_pain from jsonb_each(v_items) e where coalesce((e.value->>'pain')::boolean, false);
  if v_pain is not null then
    perform app.add_alert(m.studio_id, 'program', m.id, m.full_name || ': pain in an exercise',
      'Stopped for pain in ' || v_day_name || ': ' || coalesce((select string_agg(coalesce(nullif(l2->>'label', ''), l2->>'key'), ', ') from jsonb_array_elements(coalesce(p->'pain', '[]'::jsonb)) l2), v_pain)
      || '. Choose a pain-free alternative in the coach app.', v_link, v_id);
  end if;
  if coalesce((p->>'deload')::boolean, false) then
    perform app.add_alert(m.studio_id, 'program', m.id, m.full_name || ': recovery mode started',
      'Two sessions in a row showed ' || coalesce(nullif(p->>'deload_why', ''), 'poor recovery') || '. The app eased the next 3 sessions (fewer sets, no intervals).', v_link, v_id);
  end if;
  update public.program_runs set updated_at = now() where id = r.id returning * into r;
  return app.program_run_json(r, false);
end $$;

-- A choice the client makes in the app: the optional extra set, the partial finisher, a superset split into straight sets.
create or replace function public.my_program_decide(p_run uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.program_runs;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  select * into r from public.program_runs where id = p_run and member_id = m.id for update;
  if r.id is null then raise exception 'This program isn''t yours'; end if;
  if jsonb_array_length(r.decisions) >= 500 then raise exception 'Too many changes on this program'; end if;
  update public.program_runs set decisions = decisions || jsonb_build_array(app.program_decision(p, 'client')), updated_at = now() where id = r.id returning * into r;
  return app.program_run_json(r, false);
end $$;

-- Moments the client has seen (the pop-ups don't come back).
create or replace function public.my_program_seen(p_run uuid, p_keys text[])
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  update public.program_runs r set seen = (select coalesce(jsonb_agg(k), '[]'::jsonb) from (
      select k from (select jsonb_array_elements_text(r.seen) k union select left(x, 120) from unnest(coalesce(p_keys, '{}')) x where coalesce(x, '') <> '') a limit 600) b)
  where r.id = p_run and r.member_id = m.id;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. The coach
-- ---------------------------------------------------------------------------------------------------------------------
-- Send a program: p {code, start, flags, choices, note, coach_notes}. Ends a running one.
create or replace function public.coach_program_send(p_member uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; r public.program_runs; v_code text := p->>'code'; v_start date; v_staff uuid; v_coach text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.trains_member(p_member) or not app.may_plan(m.studio_id, 'allow_workout') then raise exception 'You can''t give this client a program'; end if;
  if app.program_weeks(v_code) is null then raise exception 'Choose a program'; end if;
  v_staff := app.my_staff_id(m.studio_id);
  v_start := coalesce(nullif(p->>'start', '')::date, app.today(m.studio_id));
  if v_start < app.today(m.studio_id) - 28 or v_start > app.today(m.studio_id) + 60 then raise exception 'Choose a start date within four weeks back and two months ahead'; end if;
  if v_code = 'aes6' then v_start := v_start - ((extract(isodow from v_start)::int) - 1); end if;   -- Phase 1 runs Monday to Sunday
  if jsonb_typeof(coalesce(p->'flags', '{}')) <> 'object' or jsonb_typeof(coalesce(p->'choices', '{}')) <> 'object' then raise exception 'Settings must be an object'; end if;
  update public.program_runs set status = 'ended', ended_at = now(), updated_at = now() where member_id = m.id and status <> 'ended';
  insert into public.program_runs (studio_id, member_id, code, coach_id, start_date, flags, choices, note, coach_notes, created_by)
  values (m.studio_id, m.id, v_code, v_staff, v_start,
    (select coalesce(jsonb_object_agg(k, (p->'flags'->>k)::boolean), '{}'::jsonb) from jsonb_object_keys(coalesce(p->'flags', '{}')) k where k in ('beginner', 'hiitReady', 'cardioCleared', 'spo2')),
    (select coalesce(jsonb_object_agg(left(k, 40), left(p->'choices'->>k, 60)), '{}'::jsonb) from jsonb_object_keys(coalesce(p->'choices', '{}')) k),
    left(nullif(trim(coalesce(p->>'note', '')), ''), 1000), left(nullif(trim(coalesce(p->>'coach_notes', '')), ''), 3000), v_staff)
  returning * into r;
  v_coach := coalesce((select full_name from public.staff where id = v_staff), 'Your coach');
  insert into public.notifications (studio_id, member_id, title, body)
  values (m.studio_id, m.id, 'A coach program from ' || split_part(v_coach, ' ', 1),
          v_coach || ' sent you ' || app.program_name(r.code) || ', from ' || to_char(r.start_date, 'FMDD Mon') || '. Open Plan › Program to start.');
  return app.program_run_json(r, true);
end $$;

-- Change a run: p {start, flags, choices, note, coach_notes, status}.
create or replace function public.coach_program_update(p_run uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.program_runs; v_start date;
begin
  select * into r from public.program_runs where id = p_run for update;
  if r.id is null or not app.trains_member(r.member_id) then raise exception 'You can''t change this program'; end if;
  if p ? 'start' then
    v_start := nullif(p->>'start', '')::date;
    if v_start is null then raise exception 'Choose a start date'; end if;
    if r.code = 'aes6' then v_start := v_start - ((extract(isodow from v_start)::int) - 1); end if;
    if exists (select 1 from public.program_sessions s where s.run_id = r.id and s.date < v_start) then raise exception 'Sessions were logged before that date'; end if;
  end if;
  if p ? 'status' and p->>'status' not in ('active', 'paused', 'ended') then raise exception 'Unknown status'; end if;
  update public.program_runs set
    start_date = coalesce(v_start, start_date),
    flags = case when jsonb_typeof(p->'flags') = 'object' then flags || (select coalesce(jsonb_object_agg(k, (p->'flags'->>k)::boolean), '{}'::jsonb) from jsonb_object_keys(p->'flags') k
                                                                         where k in ('beginner', 'hiitReady', 'cardioCleared', 'spo2')) else flags end,
    choices = case when jsonb_typeof(p->'choices') = 'object' then (select coalesce(jsonb_object_agg(left(k, 40), left(p->'choices'->>k, 60)), '{}'::jsonb) from jsonb_object_keys(p->'choices') k
                                                                     where coalesce(p->'choices'->>k, '') <> '') else choices end,
    note = case when p ? 'note' then left(nullif(trim(coalesce(p->>'note', '')), ''), 1000) else note end,
    coach_notes = case when p ? 'coach_notes' then left(nullif(trim(coalesce(p->>'coach_notes', '')), ''), 3000) else coach_notes end,
    status = coalesce(p->>'status', status),
    ended_at = case when p->>'status' = 'ended' then coalesce(ended_at, now()) when p ? 'status' then null else ended_at end,
    updated_at = now()
  where id = r.id returning * into r;
  return app.program_run_json(r, true);
end $$;

-- A coach decision: hold or set a load, recovery mode, a stand-in, a superset joined or split, the interval level …
create or replace function public.coach_program_decide(p_run uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.program_runs;
begin
  select * into r from public.program_runs where id = p_run for update;
  if r.id is null or not app.trains_member(r.member_id) then raise exception 'You can''t change this program'; end if;
  if jsonb_array_length(r.decisions) >= 500 then raise exception 'Too many changes on this program'; end if;
  update public.program_runs set decisions = decisions || jsonb_build_array(app.program_decision(p, 'coach')), updated_at = now() where id = r.id returning * into r;
  return app.program_run_json(r, true);
end $$;

-- A note or a review for the client: p {kind, body, week, decision, moment}. The client gets an app notice.
create or replace function public.coach_program_note(p_run uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.program_runs; v_kind text := coalesce(p->>'kind', 'note'); v_staff uuid; v_coach text;
begin
  select * into r from public.program_runs where id = p_run;
  if r.id is null or not app.trains_member(r.member_id) then raise exception 'You can''t write on this program'; end if;
  if v_kind not in ('note', 'review') then raise exception 'A note or a review'; end if;
  if length(trim(coalesce(p->>'body', ''))) = 0 then raise exception 'Write the note'; end if;
  if length(p->>'body') > 2000 then raise exception 'At most 2,000 characters'; end if;
  if v_kind = 'review' and coalesce(nullif(p->>'week', '')::int, 0) not between 1 and app.program_weeks(r.code) then raise exception 'Choose the week reviewed'; end if;
  if (select count(*) from public.program_notes where run_id = r.id and created_at > now() - interval '1 day') >= 30 then raise exception 'That''s a lot of notes today'; end if;
  v_staff := app.my_staff_id(r.studio_id);
  insert into public.program_notes (run_id, studio_id, kind, week, body, decision, moment, by_staff)
  values (r.id, r.studio_id, v_kind, nullif(p->>'week', '')::int, trim(p->>'body'),
          case when v_kind = 'review' and p->>'decision' in ('progress', 'adjust', 'repeat') then p->>'decision' end, left(nullif(p->>'moment', ''), 120), v_staff);
  v_coach := split_part(coalesce((select full_name from public.staff where id = v_staff), 'Your coach'), ' ', 1);
  insert into public.notifications (studio_id, member_id, title, body)
  values (r.studio_id, r.member_id, case when v_kind = 'review' then v_coach || ' reviewed your Week ' || (p->>'week') else 'A note from ' || v_coach end, left(trim(p->>'body'), 300));
  update public.program_runs set updated_at = now() where id = r.id returning * into r;
  return app.program_run_json(r, true);
end $$;

-- Every client the coach trains with a program (running, or ended in the last 30 days).
create or replace function public.coach_programs()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid;
begin
  select s.studio_id into v_studio from public.staff s where s.user_id = (select auth.uid()) and s.active
  order by case s.role when 'owner' then 0 when 'coach' then 1 else 2 end limit 1;
  if v_studio is null then raise exception 'Only the team can see this'; end if;
  return coalesce((select jsonb_agg(app.program_run_json(r, true) order by r.status, r.updated_at desc)
    from public.program_runs r
    where r.studio_id = v_studio and (r.status <> 'ended' or r.ended_at > now() - interval '30 days') and app.trains_member(r.member_id)), '[]'::jsonb);
end $$;

-- One client's program (the running one, else the latest), or null.
create or replace function public.coach_program(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r public.program_runs;
begin
  if not app.trains_member(p_member) then raise exception 'You can''t see this client'; end if;
  select * into r from public.program_runs where member_id = p_member order by (status <> 'ended') desc, created_at desc limit 1;
  return app.program_run_json(r, true);
end $$;

create or replace function public.coach_program_seen(p_run uuid, p_keys text[])
returns void language plpgsql volatile security definer set search_path = '' as $$
declare r public.program_runs;
begin
  select * into r from public.program_runs where id = p_run;
  if r.id is null or not app.trains_member(r.member_id) then raise exception 'You can''t see this program'; end if;
  update public.program_runs x set coach_seen = (select coalesce(jsonb_agg(k), '[]'::jsonb) from (
      select k from (select jsonb_array_elements_text(x.coach_seen) k union select left(y, 120) from unnest(coalesce(p_keys, '{}')) y where coalesce(y, '') <> '') a limit 600) b)
  where x.id = r.id;
end $$;

revoke all on function public.my_program(), public.my_program_session(uuid, jsonb), public.my_program_decide(uuid, jsonb), public.my_program_seen(uuid, text[]),
  public.coach_program_send(uuid, jsonb), public.coach_program_update(uuid, jsonb), public.coach_program_decide(uuid, jsonb), public.coach_program_note(uuid, jsonb),
  public.coach_programs(), public.coach_program(uuid), public.coach_program_seen(uuid, text[]) from public, anon;
grant execute on function public.my_program(), public.my_program_session(uuid, jsonb), public.my_program_decide(uuid, jsonb), public.my_program_seen(uuid, text[]),
  public.coach_program_send(uuid, jsonb), public.coach_program_update(uuid, jsonb), public.coach_program_decide(uuid, jsonb), public.coach_program_note(uuid, jsonb),
  public.coach_programs(), public.coach_program(uuid), public.coach_program_seen(uuid, text[]) to authenticated;
revoke all on function app.program_decision(jsonb, text) from public, anon, authenticated;
$u20261222000090$;
  insert into app.schema_migrations (version) values ('20261222000090_coach_programs');
end $bu20261222000090$;

-- ===== 20261222000091_personal_programs =====
do $bu20261222000091$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000091_personal_programs') then raise notice 'already has 20261222000091_personal_programs'; return; end if;
  execute $u20261222000091$
-- Part 75 (22 Dec 2026): coach programs are personal.
--
-- * Each run is the client's own program: its title carries their name ("Roshini's 8-Week Fat Loss") and the coach can
--   change it for that client alone: swap a move, sets, reps, rest, cues, take a move out or add one. The client's copy
--   is kept on the run (program); until the coach changes anything it follows the guide it was made from.
-- * Notices to the client use the program's own title.

alter table public.program_runs add column if not exists title text;
alter table public.program_runs add column if not exists program jsonb;
alter table public.program_runs drop constraint if exists program_runs_title_check;
alter table public.program_runs add constraint program_runs_title_check check (title is null or length(trim(title)) between 1 and 80);
alter table public.program_runs drop constraint if exists program_runs_program_check;
alter table public.program_runs add constraint program_runs_program_check check (program is null or (jsonb_typeof(program) = 'object' and jsonb_typeof(program->'days') = 'array'));

-- A personal copy as sent by the coach: an object with its 7 days, each with at most 30 moves; under 200 KB.
create or replace function app.program_copy_ok(p jsonb)
returns boolean language sql immutable as $$
  select p is null or (jsonb_typeof(p) = 'object' and jsonb_typeof(p->'days') = 'array' and jsonb_array_length(p->'days') = 7
    and length(p::text) < 200000
    and not exists (select 1 from jsonb_array_elements(p->'days') d where jsonb_typeof(d->'items') <> 'array' or jsonb_array_length(d->'items') > 30));
$$;

create or replace function app.program_title(r public.program_runs)
returns text language sql stable as $$ select coalesce(nullif(trim(r.title), ''), app.program_name(r.code)) $$;

create or replace function app.program_run_json(r public.program_runs, p_coach boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when r.id is null then null else jsonb_build_object(
    'id', r.id, 'code', r.code, 'name', app.program_name(r.code), 'title', app.program_title(r), 'program', r.program, 'weeks', app.program_weeks(r.code), 'member_id', r.member_id,
    'start', r.start_date, 'status', r.status, 'flags', r.flags, 'choices', r.choices, 'decisions', r.decisions, 'note', r.note,
    'seen', r.seen, 'created_at', r.created_at, 'ended_at', r.ended_at, 'today', app.today(r.studio_id),
    'coach', (select jsonb_build_object('id', s.id, 'name', s.full_name, 'photo', s.photo_url) from public.staff s where s.id = r.coach_id),
    'sessions', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'week', x.week, 'day', x.day, 'date', x.date, 'status', x.status, 'minutes', x.minutes,
        'check', x.check_in, 'items', x.items, 'hiit', x.hiit, 'at', x.updated_at) order by x.date, x.updated_at) from public.program_sessions x where x.run_id = r.id), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'week', n.week, 'body', n.body, 'decision', n.decision, 'moment', n.moment,
        'by', (select s.full_name from public.staff s where s.id = n.by_staff), 'at', n.created_at) order by n.created_at) from public.program_notes n where n.run_id = r.id), '[]'::jsonb))
    || case when p_coach then jsonb_build_object('coach_notes', r.coach_notes, 'coach_seen', r.coach_seen,
         'member', (select jsonb_build_object('id', m.id, 'name', m.full_name, 'first', m.first_name, 'photo', m.photo_url, 'phone', m.phone, 'gender', m.gender,
            'risk', (select b.risk from public.client_briefs b where b.member_id = m.id)) from public.members m where m.id = r.member_id))
       else '{}'::jsonb end
  end;
$$;
revoke all on function app.program_run_json(public.program_runs, boolean) from public, anon, authenticated;

-- Send: p {code, title, program, start, flags, choices, note, coach_notes}. The title defaults to the client's name and the guide.
create or replace function public.coach_program_send(p_member uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; r public.program_runs; v_code text := p->>'code'; v_start date; v_staff uuid; v_coach text; v_copy jsonb := case when jsonb_typeof(p->'program') = 'object' then p->'program' end;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.trains_member(p_member) or not app.may_plan(m.studio_id, 'allow_workout') then raise exception 'You can''t give this client a program'; end if;
  if app.program_weeks(v_code) is null then raise exception 'Choose a program'; end if;
  if not app.program_copy_ok(v_copy) then raise exception 'That program is too big or not complete'; end if;
  v_staff := app.my_staff_id(m.studio_id);
  v_start := coalesce(nullif(p->>'start', '')::date, app.today(m.studio_id));
  if v_start < app.today(m.studio_id) - 28 or v_start > app.today(m.studio_id) + 60 then raise exception 'Choose a start date within four weeks back and two months ahead'; end if;
  if v_code = 'aes6' then v_start := v_start - ((extract(isodow from v_start)::int) - 1); end if;   -- Phase 1 runs Monday to Sunday
  if jsonb_typeof(coalesce(p->'flags', '{}')) <> 'object' or jsonb_typeof(coalesce(p->'choices', '{}')) <> 'object' then raise exception 'Settings must be an object'; end if;
  update public.program_runs set status = 'ended', ended_at = now(), updated_at = now() where member_id = m.id and status <> 'ended';
  insert into public.program_runs (studio_id, member_id, code, coach_id, start_date, flags, choices, note, coach_notes, created_by, title, program)
  values (m.studio_id, m.id, v_code, v_staff, v_start,
    (select coalesce(jsonb_object_agg(k, (p->'flags'->>k)::boolean), '{}'::jsonb) from jsonb_object_keys(coalesce(p->'flags', '{}')) k where k in ('beginner', 'hiitReady', 'cardioCleared', 'spo2')),
    (select coalesce(jsonb_object_agg(left(k, 40), left(p->'choices'->>k, 60)), '{}'::jsonb) from jsonb_object_keys(coalesce(p->'choices', '{}')) k),
    left(nullif(trim(coalesce(p->>'note', '')), ''), 1000), left(nullif(trim(coalesce(p->>'coach_notes', '')), ''), 3000), v_staff,
    left(coalesce(nullif(trim(p->>'title'), ''), m.first_name || '''s ' || app.program_name(v_code)), 80), v_copy)
  returning * into r;
  v_coach := coalesce((select full_name from public.staff where id = v_staff), 'Your coach');
  insert into public.notifications (studio_id, member_id, title, body)
  values (m.studio_id, m.id, 'Your personal program from ' || split_part(v_coach, ' ', 1),
          v_coach || ' made ' || app.program_title(r) || ' for you, from ' || to_char(r.start_date, 'FMDD Mon') || '. Open Plan › Program to start.');
  return app.program_run_json(r, true);
end $$;

-- Change a run: p {start, flags, choices, note, coach_notes, status, title, program (null: back to the guide)}.
create or replace function public.coach_program_update(p_run uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.program_runs; v_start date;
begin
  select * into r from public.program_runs where id = p_run for update;
  if r.id is null or not app.trains_member(r.member_id) then raise exception 'You can''t change this program'; end if;
  if p ? 'start' then
    v_start := nullif(p->>'start', '')::date;
    if v_start is null then raise exception 'Choose a start date'; end if;
    if r.code = 'aes6' then v_start := v_start - ((extract(isodow from v_start)::int) - 1); end if;
    if exists (select 1 from public.program_sessions s where s.run_id = r.id and s.date < v_start) then raise exception 'Sessions were logged before that date'; end if;
  end if;
  if p ? 'status' and p->>'status' not in ('active', 'paused', 'ended') then raise exception 'Unknown status'; end if;
  if p ? 'title' and length(trim(coalesce(p->>'title', ''))) not between 1 and 80 then raise exception 'A name of up to 80 characters'; end if;
  if p ? 'program' and not app.program_copy_ok(case when jsonb_typeof(p->'program') = 'object' then p->'program' end) then raise exception 'That program is too big or not complete'; end if;
  update public.program_runs set
    start_date = coalesce(v_start, start_date),
    flags = case when jsonb_typeof(p->'flags') = 'object' then flags || (select coalesce(jsonb_object_agg(k, (p->'flags'->>k)::boolean), '{}'::jsonb) from jsonb_object_keys(p->'flags') k
                                                                         where k in ('beginner', 'hiitReady', 'cardioCleared', 'spo2')) else flags end,
    choices = case when jsonb_typeof(p->'choices') = 'object' then (select coalesce(jsonb_object_agg(left(k, 40), left(p->'choices'->>k, 60)), '{}'::jsonb) from jsonb_object_keys(p->'choices') k
                                                                     where coalesce(p->'choices'->>k, '') <> '') else choices end,
    note = case when p ? 'note' then left(nullif(trim(coalesce(p->>'note', '')), ''), 1000) else note end,
    coach_notes = case when p ? 'coach_notes' then left(nullif(trim(coalesce(p->>'coach_notes', '')), ''), 3000) else coach_notes end,
    title = case when p ? 'title' then trim(p->>'title') else title end,
    program = case when p ? 'program' then case when jsonb_typeof(p->'program') = 'object' then p->'program' end else program end,
    status = coalesce(p->>'status', status),
    ended_at = case when p->>'status' = 'ended' then coalesce(ended_at, now()) when p ? 'status' then null else ended_at end,
    updated_at = now()
  where id = r.id returning * into r;
  return app.program_run_json(r, true);
end $$;

-- Notices name the program by its own title.
create or replace function public.coach_program_note(p_run uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.program_runs; v_kind text := coalesce(p->>'kind', 'note'); v_staff uuid; v_coach text;
begin
  select * into r from public.program_runs where id = p_run;
  if r.id is null or not app.trains_member(r.member_id) then raise exception 'You can''t write on this program'; end if;
  if v_kind not in ('note', 'review') then raise exception 'A note or a review'; end if;
  if length(trim(coalesce(p->>'body', ''))) = 0 then raise exception 'Write the note'; end if;
  if length(p->>'body') > 2000 then raise exception 'At most 2,000 characters'; end if;
  if v_kind = 'review' and coalesce(nullif(p->>'week', '')::int, 0) not between 1 and app.program_weeks(r.code) then raise exception 'Choose the week reviewed'; end if;
  if (select count(*) from public.program_notes where run_id = r.id and created_at > now() - interval '1 day') >= 30 then raise exception 'That''s a lot of notes today'; end if;
  v_staff := app.my_staff_id(r.studio_id);
  insert into public.program_notes (run_id, studio_id, kind, week, body, decision, moment, by_staff)
  values (r.id, r.studio_id, v_kind, nullif(p->>'week', '')::int, trim(p->>'body'),
          case when v_kind = 'review' and p->>'decision' in ('progress', 'adjust', 'repeat') then p->>'decision' end, left(nullif(p->>'moment', ''), 120), v_staff);
  v_coach := split_part(coalesce((select full_name from public.staff where id = v_staff), 'Your coach'), ' ', 1);
  insert into public.notifications (studio_id, member_id, title, body)
  values (r.studio_id, r.member_id, case when v_kind = 'review' then v_coach || ' reviewed Week ' || (p->>'week') || ' of ' || app.program_title(r) else 'A note from ' || v_coach end, left(trim(p->>'body'), 300));
  update public.program_runs set updated_at = now() where id = r.id returning * into r;
  return app.program_run_json(r, true);
end $$;

revoke all on function public.coach_program_send(uuid, jsonb), public.coach_program_update(uuid, jsonb), public.coach_program_note(uuid, jsonb) from public, anon;
grant execute on function public.coach_program_send(uuid, jsonb), public.coach_program_update(uuid, jsonb), public.coach_program_note(uuid, jsonb) to authenticated;
$u20261222000091$;
  insert into app.schema_migrations (version) values ('20261222000091_personal_programs');
end $bu20261222000091$;

-- ===== 20261222000092_trainer_is_a_trainer =====
do $bu20261222000092$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000092_trainer_is_a_trainer') then raise notice 'already has 20261222000092_trainer_is_a_trainer'; return; end if;
  execute $u20261222000092$
-- Part 76 (22 Dec 2026): a client's trainer is always a trainer record.
--
-- Someone who is both on the team and a trainer (Sabir: owner and Head Trainer; Pavithra: staff and trainer) has two
-- records. Imports find people by name, so a client could get the owner or staff record as their trainer; the 19 Dec
-- move did that for Sabir's 228 clients, so they were missing from his coach app. Now a client's trainer that isn't a
-- trainer record becomes that person's trainer record (same name), whoever sets it, and the existing ones are fixed.

create or replace function app.trainer_record(p_staff uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce((select c.id from public.staff s join public.staff c on c.studio_id = s.studio_id and c.role = 'coach' and c.deleted_at is null
                     and lower(c.full_name) = lower(s.full_name)
                   where s.id = p_staff and s.role <> 'coach'
                   order by c.active desc, c.created_at limit 1), p_staff);
$$;
revoke all on function app.trainer_record(uuid) from public, anon, authenticated;

create or replace function app.members_trainer_record()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.trainer_id is not null then new.trainer_id := app.trainer_record(new.trainer_id); end if;
  return new;
end $$;
drop trigger if exists members_trainer_record on public.members;
create trigger members_trainer_record before insert or update of trainer_id on public.members
  for each row execute function app.members_trainer_record();

update public.members m set trainer_id = app.trainer_record(m.trainer_id), updated_at = now()
where m.trainer_id is not null and app.trainer_record(m.trainer_id) <> m.trainer_id;
$u20261222000092$;
  insert into app.schema_migrations (version) values ('20261222000092_trainer_is_a_trainer');
end $bu20261222000092$;

-- ===== 20261222000093_at_risk_clients =====
do $bu20261222000093$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000093_at_risk_clients') then raise notice 'already has 20261222000093_at_risk_clients'; return; end if;
  execute $u20261222000093$
-- Part 77 (22 Dec 2026): at-risk client alerts, from the first brief ("at-risk client alerts to coach, front desk and
-- dashboard").
--
-- Every morning (9:15 AM in India, after "we miss you") each client with a running plan is checked:
--   * away     – missed 3+ training days in a row (urgent at 7+), counted as "we miss you" counts them;
--   * never    – hasn't come in since the plan started, 3+ training days ago (urgent);
--   * slowing  – 2 weeks well below their usual weekly visits (they came 6+ times in the 8 weeks before);
--   * ending   – the plan ends within 7 days and nothing after it is bought yet (at risk within 3 days).
-- A client newly at risk, or more at risk than before, puts an alert on the desk's bell. The dashboard lists them all;
-- a coach sees the clients they train. "Talked to them" and "Snooze" are kept; when the client comes back or renews,
-- the flag clears by itself and counts as a win. Nothing is sent to clients from here ("we miss you" stays as it is).

create table if not exists public.client_risk (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  level smallint not null default 1 check (level between 1 and 3),       -- 1 watch, 2 at risk, 3 urgent
  reasons jsonb not null default '[]'::jsonb,                            -- [{code, level, text}]
  first_at timestamptz not null default now(),
  checked_on date not null,
  last_visit date,
  plan_end date,
  alerted_level smallint not null default 0,
  handled_at timestamptz,
  handled_by uuid references public.staff(id) on delete set null,
  handled_note text check (handled_note is null or length(handled_note) <= 500),
  snooze_until date,
  resolved_at timestamptz,
  resolved_how text check (resolved_how is null or resolved_how in ('came back', 'renewed', 'plan ended', 'cleared'))
);
create unique index if not exists client_risk_open_uq on public.client_risk (member_id) where resolved_at is null;
create index if not exists client_risk_studio_idx on public.client_risk (studio_id, resolved_at);
alter table public.client_risk enable row level security;   -- read through the functions below only

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time',
                  'lead', 'food', 'health', 'message', 'program', 'risk'));

-- What puts one client at risk today, newest plan first. Empty when nothing does.
create or replace function app.risk_reasons(p_member uuid, p_today date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s record; cfg jsonb; v_after date; v_last date; v_missed int; v_recent int; v_before int; v_days int; v_out jsonb := '[]'::jsonb;
  v_from date; v_weeks numeric;
begin
  select sub.*, b.days as batch_days, m.absence_from, m.studio_id as m_studio into s
  from public.subscriptions sub join public.members m on m.id = sub.member_id
  left join public.batches b on b.id = sub.batch_id
  where sub.member_id = p_member and sub.deleted_at is null and sub.cancelled_at is null and sub.status = 'live' and sub.kind in ('gym', 'pt')
    and app.subscription_state(sub) = 'active'
  order by sub.end_date desc limit 1;
  if s.id is null then return v_out; end if;
  cfg := app.door_settings(s.studio_id);
  v_last := (select max(a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date <= p_today);
  -- Away / never came: training days missed in a row, from the same start as "we miss you".
  v_after := greatest(s.start_date - 1, coalesce(v_last, s.start_date - 1),
                      coalesce(nullif(cfg->>'miss_you_from', '')::date, p_today) - 1, coalesce(s.absence_from, s.start_date) - 1);
  v_missed := app.missed_days(s.studio_id, s.batch_days, v_after, p_today);
  if v_missed >= 3 and (v_last is null or v_last < s.start_date) and s.start_date >= coalesce(s.absence_from, s.start_date) then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'never', 'level', 3,
      'text', 'Hasn''t come in since the plan started on ' || to_char(s.start_date, 'FMDD Mon') || ' (' || v_missed || ' training days)'));
  elsif v_missed >= 3 then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'away', 'level', case when v_missed >= 7 then 3 else 2 end,
      'text', 'Away ' || v_missed || ' training days' || coalesce(' (last came ' || to_char(v_last, 'FMDD Mon') || ')', '')));
  else
    -- Slowing down: the last 14 days against their usual weeks (the 8 weeks before), only with enough history.
    v_recent := (select count(distinct a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date between p_today - 13 and p_today);
    v_from := greatest(p_today - 69, s.start_date);
    v_before := (select count(distinct a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date between v_from and p_today - 14);
    v_weeks := greatest((p_today - 14 - v_from + 1) / 7.0, 0);
    -- Two weeks with no more visits than one usual week.
    if v_weeks >= 4 and v_before >= 6 and v_before / v_weeks >= 2 and v_recent <= v_before / v_weeks then
      v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'slowing', 'level', 1,
        'text', 'Coming less: ' || v_recent || ' visit' || case when v_recent = 1 then '' else 's' end || ' in 2 weeks (usually about '
          || round(v_before / v_weeks)::int || ' a week)'));
    end if;
  end if;
  -- Ending with nothing after it.
  v_days := s.end_date - p_today;
  if v_days between 0 and 7 and not exists (
       select 1 from public.subscriptions n where n.member_id = p_member and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
         and n.status = 'live' and n.end_date > s.end_date) then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'ending', 'level', case when v_days <= 3 then 2 else 1 end,
      'text', 'Plan ends ' || case v_days when 0 then 'today' when 1 then 'tomorrow' else 'on ' || to_char(s.end_date, 'Dy FMDD Mon') end || ', not renewed yet'));
  end if;
  return v_out;
end $$;
revoke all on function app.risk_reasons(uuid, date) from public, anon, authenticated;

-- The morning check for one studio (or all). Returns how many clients are at risk now.
create or replace function app.run_risk_check(p_studio uuid default null)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare st record; m record; r public.client_risk; v_today date; v_reasons jsonb; v_level int; v_sub uuid; v_end date; v_last date; v_n int := 0; v_how text;
  v_seen uuid[];
begin
  for st in select s.id from public.studios s where s.active and (p_studio is null or s.id = p_studio) loop
    v_today := app.today(st.id);
    v_seen := '{}';
    -- Clients with a running plan.
    for m in select distinct mm.id, mm.full_name from public.members mm
             join public.subscriptions sub on sub.member_id = mm.id and sub.deleted_at is null and sub.cancelled_at is null and sub.status = 'live'
               and sub.kind in ('gym', 'pt') and app.subscription_state(sub) = 'active'
             where mm.studio_id = st.id and mm.deleted_at is null and mm.active and mm.kind = 'member' and not mm.app_only loop
      v_seen := v_seen || m.id;
      v_reasons := app.risk_reasons(m.id, v_today);
      select * into r from public.client_risk where member_id = m.id and resolved_at is null;
      if jsonb_array_length(v_reasons) = 0 then
        if r.id is not null then
          v_last := (select max(a.date) from public.attendance a where a.member_id = m.id and a.status = 'present');
          v_how := case when exists (select 1 from jsonb_array_elements(r.reasons) x where x->>'code' in ('away', 'never', 'slowing')) and v_last >= r.first_at::date then 'came back'
                        when exists (select 1 from jsonb_array_elements(r.reasons) x where x->>'code' = 'ending') then 'renewed' else 'cleared' end;
          update public.client_risk set resolved_at = now(), resolved_how = v_how, checked_on = v_today where id = r.id;
        end if;
        continue;
      end if;
      v_level := (select max((x->>'level')::int) from jsonb_array_elements(v_reasons) x);
      select sub.id, sub.end_date into v_sub, v_end from public.subscriptions sub
      where sub.member_id = m.id and sub.deleted_at is null and sub.cancelled_at is null and sub.status = 'live' and app.subscription_state(sub) = 'active'
      order by sub.end_date desc limit 1;
      v_last := (select max(a.date) from public.attendance a where a.member_id = m.id and a.status = 'present');
      if r.id is null then
        insert into public.client_risk (studio_id, member_id, subscription_id, level, reasons, checked_on, last_visit, plan_end)
        values (st.id, m.id, v_sub, v_level, v_reasons, v_today, v_last, v_end) returning * into r;
      else
        update public.client_risk set level = v_level, reasons = v_reasons, checked_on = v_today, last_visit = v_last, plan_end = v_end, subscription_id = v_sub
        where id = r.id returning * into r;
      end if;
      -- Tell the desk when someone is newly at risk, or more at risk than before (not while snoozed).
      if v_level >= 2 and v_level > r.alerted_level and coalesce(r.snooze_until, v_today - 1) < v_today then
        perform app.add_alert(st.id, 'risk', m.id, case when v_level = 3 then 'Urgent: ' else 'At risk: ' end || m.full_name,
          (select string_agg(x->>'text', '; ') from jsonb_array_elements(v_reasons) x), '/clients/' || m.id, r.id);
        update public.client_risk set alerted_level = v_level where id = r.id;
      end if;
      v_n := v_n + 1;
    end loop;
    -- Plans that ended (or were frozen or cancelled) take the client off the list.
    update public.client_risk cr set resolved_at = now(), checked_on = v_today,
      resolved_how = case when exists (select 1 from public.subscriptions sub where sub.member_id = cr.member_id and sub.deleted_at is null
                         and sub.cancelled_at is null and sub.status = 'live' and sub.end_date >= v_today) then 'cleared' else 'plan ended' end
    where cr.studio_id = st.id and cr.resolved_at is null and not (cr.member_id = any (v_seen));
  end loop;
  return v_n;
end $$;
revoke all on function app.run_risk_check(uuid) from public, anon, authenticated;

-- The list: the desk and the owner see everyone; a coach sees the clients they train. Recent wins come with it.
create or replace function public.at_risk_clients(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_desk boolean := app.is_desk(p_studio); v_today date := app.today(p_studio);
begin
  if not (v_desk or app.is_staff(p_studio)) then raise exception 'Only the team can see this'; end if;
  return jsonb_build_object('today', v_today, 'desk', v_desk,
    'checked', (select max(checked_on) from public.client_risk where studio_id = p_studio),
    'open', coalesce((select jsonb_agg(x order by (x->>'snoozed')::boolean, (x->>'level')::int desc, x->>'first_at') from (
      select jsonb_build_object('id', r.id, 'level', r.level, 'reasons', r.reasons, 'first_at', r.first_at, 'last_visit', r.last_visit, 'plan_end', r.plan_end,
        'handled_at', r.handled_at, 'handled_note', r.handled_note, 'handled_by', (select s.full_name from public.staff s where s.id = r.handled_by),
        'snooze_until', r.snooze_until, 'snoozed', coalesce(r.snooze_until >= v_today, false),
        'member', jsonb_build_object('id', m.id, 'name', m.full_name, 'first', m.first_name, 'phone', m.phone, 'country_code', m.country_code,
          'code', coalesce(m.member_code, m.enquiry_code), 'photo', m.photo_url),
        'trainer', (select t.full_name from public.staff t where t.id = m.trainer_id),
        'plan', (select p.name from public.subscriptions sub join public.plans p on p.id = sub.plan_id where sub.id = r.subscription_id),
        'time', (select to_char(b.start_time, 'FMHH12:MI AM') from public.subscriptions sub join public.batches b on b.id = sub.batch_id where sub.id = r.subscription_id)) x
      from public.client_risk r join public.members m on m.id = r.member_id
      where r.studio_id = p_studio and r.resolved_at is null and m.deleted_at is null
        and (v_desk or m.trainer_id in (select app.my_staff_ids()) or app.in_care_team(m.id, array['coach']::public.care_role[]))) t), '[]'::jsonb),
    'wins', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'how', r.resolved_how, 'at', r.resolved_at, 'name', m.full_name, 'member_id', m.id) order by r.resolved_at desc)
      from public.client_risk r join public.members m on m.id = r.member_id
      where r.studio_id = p_studio and r.resolved_how in ('came back', 'renewed') and r.resolved_at >= now() - interval '14 days'
        and (v_desk or m.trainer_id in (select app.my_staff_ids()) or app.in_care_team(m.id, array['coach']::public.care_role[]))), '[]'::jsonb),
    'lost', (select count(*) from public.client_risk r join public.members m on m.id = r.member_id
      where r.studio_id = p_studio and r.resolved_how = 'plan ended' and r.resolved_at >= now() - interval '30 days'
        and (v_desk or m.trainer_id in (select app.my_staff_ids()))));
end $$;
grant execute on function public.at_risk_clients(uuid) to authenticated;

-- Talked to them (with a note) or snooze for some days; "unsnooze" brings it back.
create or replace function public.at_risk_handle(p_id uuid, p_action text, p_note text default null, p_days int default 7)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare r public.client_risk; v_today date;
begin
  select * into r from public.client_risk where id = p_id and resolved_at is null;
  if r.id is null then raise exception 'This client is no longer on the list'; end if;
  if not (app.is_desk(r.studio_id) or app.trains_member(r.member_id)) then raise exception 'Only the team can do this'; end if;
  if p_action not in ('talked', 'snooze', 'unsnooze') then raise exception 'Unknown action'; end if;
  if length(coalesce(p_note, '')) > 500 then raise exception 'Keep the note under 500 characters'; end if;
  v_today := app.today(r.studio_id);
  update public.client_risk set
    handled_at = case when p_action = 'talked' then now() else handled_at end,
    handled_by = case when p_action = 'talked' then app.my_staff_id(r.studio_id) else handled_by end,
    handled_note = case when p_action = 'talked' then nullif(trim(p_note), '') else handled_note end,
    snooze_until = case p_action when 'snooze' then v_today + greatest(1, least(coalesce(p_days, 7), 30)) when 'unsnooze' then null else snooze_until end
  where id = r.id;
  -- Its alert on the bell is done.
  update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(r.studio_id) where ref_id = r.id and done_at is null;
end $$;
grant execute on function public.at_risk_handle(uuid, text, text, int) to authenticated;

-- "Check now" for the desk (after a paste or an upload).
create or replace function public.at_risk_check_now(p_studio uuid)
returns int language plpgsql volatile security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the front desk or the owner can run this'; end if;
  return app.run_risk_check(p_studio);
end $$;
grant execute on function public.at_risk_check_now(uuid) to authenticated;

-- Every morning at 9:15 AM in Kakinada (03:45 UTC), after "we miss you".
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-at-risk';
      perform cron.schedule('shaan-at-risk', '45 3 * * *', 'select app.run_risk_check()');
    exception when others then raise notice 'At-risk check not scheduled (%). Dashboard › Clients at risk › Check now runs it.', sqlerrm;
    end;
  end if;
end $$;
$u20261222000093$;
  insert into app.schema_migrations (version) values ('20261222000093_at_risk_clients');
end $bu20261222000093$;

-- ===== 20261222000094_growth_design =====
do $bu20261222000094$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000094_growth_design') then raise notice 'already has 20261222000094_growth_design'; return; end if;
  execute $u20261222000094$
-- Part 78 (22 Dec 2026): the Growth design for the dashboard ("the CRM should guide me to grow the company").
--
-- One call for the owner: this month's collection against the target (₹3,40,000) and the break-even (₹3,00,000), with
-- what is needed per training day left; the money that can still come in this month (renewals due, balances, follow-ups
-- with an expected amount); today's moves ranked by money; coaching clients and the coaching renewals at stake; empty
-- coaching seats and what they are worth; and which lead sources turn into paying clients (last 90 days).
-- The target and break-even are kept in studio settings (growth.target, growth.breakeven) and can be changed there.

create or replace function app.growth_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'target', coalesce((s.settings->'growth'->>'target')::numeric, 340000),
    'breakeven', coalesce((s.settings->'growth'->>'breakeven')::numeric, 300000))
  from public.studios s where s.id = p_studio;
$$;
revoke all on function app.growth_settings(uuid) from public, anon, authenticated;

create or replace function app.is_coaching(p_name text, p_code text, p_kind text)
returns boolean language sql immutable set search_path = '' as $$
  select app.report_program(p_name, p_code, p_kind) in ('VIP Coaching', 'Elite Coaching', 'Advanced Training', 'Personal training', 'Semi-private', 'Group training')
$$;

create or replace function public.dashboard_growth(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_m0 date; v_m1 date; v_lm0 date; cfg jsonb; v_collected numeric; v_last numeric; v_left int;
  v_book jsonb := app.booking_settings(p_studio);
begin
  if not (app.is_owner(p_studio) or app.can(p_studio, 'dashboard_cards', 'month')) then raise exception 'Only the owner can see the growth numbers'; end if;
  v_m0 := date_trunc('month', v_today)::date; v_m1 := (v_m0 + interval '1 month - 1 day')::date; v_lm0 := (v_m0 - interval '1 month')::date;
  cfg := app.growth_settings(p_studio);
  v_collected := (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from public.payments p
                  where p.studio_id = p_studio and p.status = 'paid' and p.kind in ('payment', 'refund') and p.receipt_date between v_m0 and v_today);
  v_last := (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from public.payments p
             where p.studio_id = p_studio and p.status = 'paid' and p.kind in ('payment', 'refund')
               and p.receipt_date between v_lm0 and least((v_lm0 + (v_today - v_m0))::date, (v_m0 - 1)::date));
  v_left := (select count(*) from generate_series(v_today, v_m1, interval '1 day') g(d)
             where extract(isodow from g.d) <> 7 and not app.is_holiday(p_studio, g.d::date))::int;
  return jsonb_build_object(
    'today', v_today, 'month', to_char(v_m0, 'FMMonth'), 'target', cfg->'target', 'breakeven', cfg->'breakeven',
    'collected', v_collected, 'last_month_same_day', v_last, 'days_left', v_left,
    'last_month_total', (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from public.payments p
             where p.studio_id = p_studio and p.status = 'paid' and p.kind in ('payment', 'refund') and p.receipt_date between v_lm0 and v_m0 - 1),
    -- Money that can still come in this month.
    'can_come', jsonb_build_object(
      'renewals', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(x.total_amount), 0)) from (
          select distinct on (s.member_id) s.member_id, s.total_amount from public.subscriptions s join public.members m on m.id = s.member_id
          where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
            and s.end_date between v_today and v_m1 and m.deleted_at is null and m.active and not m.app_only
            and not exists (select 1 from public.subscriptions n where n.member_id = s.member_id and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
                              and n.status = 'live' and n.end_date > s.end_date)
          order by s.member_id, s.end_date desc) x),
      'balances', (select jsonb_build_object('count', count(distinct o.member_id), 'amount', coalesce(sum(o.balance_amount), 0)) from public.subscription_overview o
          where o.studio_id = p_studio and o.balance_amount > 0 and o.state in ('active', 'frozen', 'used')),
      'followups', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(f.expected_amount), 0)) from public.follow_ups f
          where f.studio_id = p_studio and f.status = 'open' and coalesce(f.expected_amount, 0) > 0
            and coalesce(f.expected_date, f.due_at::date) between v_m0 and v_m1)),
    -- Today's moves, by money: renewals due within 7 days, balances on running plans, follow-ups due with an amount.
    'moves', coalesce((select jsonb_agg(x order by (x->>'amount')::numeric desc) from (
      select x from (
        select jsonb_build_object('kind', 'renew', 'member_id', m.id, 'name', m.full_name, 'phone', m.phone, 'country_code', m.country_code,
          'amount', s.total_amount, 'text', 'Renew ' || app.report_program(p.name, p.plan_code, s.kind) || ': ends '
            || case s.end_date - v_today when 0 then 'today' when 1 then 'tomorrow' else to_char(s.end_date, 'Dy FMDD Mon') end) x
        from public.subscriptions s join public.members m on m.id = s.member_id left join public.plans p on p.id = s.plan_id
        where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
          and s.end_date between v_today and v_today + 7 and m.deleted_at is null and m.active and not m.app_only
          and not exists (select 1 from public.subscriptions n where n.member_id = s.member_id and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
                            and n.status = 'live' and n.end_date > s.end_date)
        union all
        select jsonb_build_object('kind', 'balance', 'member_id', m.id, 'name', m.full_name, 'phone', m.phone, 'country_code', m.country_code,
          'amount', o.balance_amount, 'text', 'Collect the balance on ' || app.report_program(o.plan_name, o.plan_code, o.kind))
        from public.subscription_overview o join public.members m on m.id = o.member_id
        where o.studio_id = p_studio and o.balance_amount > 0 and o.state in ('active', 'frozen', 'used') and m.deleted_at is null
        union all
        select jsonb_build_object('kind', 'followup', 'member_id', m.id, 'name', m.full_name, 'phone', m.phone, 'country_code', m.country_code,
          'amount', f.expected_amount, 'text', f.type || coalesce(': ' || left(f.notes, 80), ''))
        from public.follow_ups f join public.members m on m.id = f.member_id
        where f.studio_id = p_studio and f.status = 'open' and coalesce(f.expected_amount, 0) > 0 and f.due_at::date <= v_today and m.deleted_at is null
      ) t order by (x->>'amount')::numeric desc limit 8) y(x)), '[]'::jsonb),
    -- Coaching: clients now, and renewals at stake in the next 14 days.
    'coaching', jsonb_build_object(
      'clients', coalesce((select jsonb_agg(jsonb_build_object('program', prog, 'clients', n) order by n desc) from (
          select app.report_program(p.name, p.plan_code, s.kind) prog, count(distinct s.member_id) n
          from public.subscriptions s join public.members m on m.id = s.member_id left join public.plans p on p.id = s.plan_id
          where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and app.subscription_state(s) = 'active'
            and app.is_coaching(p.name, p.plan_code, s.kind) and m.deleted_at is null and m.active and not m.app_only
          group by 1) c), '[]'::jsonb),
      'at_stake', coalesce((select jsonb_agg(jsonb_build_object('member_id', m.id, 'name', m.full_name, 'program', app.report_program(p.name, p.plan_code, s.kind),
            'ends', s.end_date, 'amount', s.total_amount) order by s.end_date)
          from public.subscriptions s join public.members m on m.id = s.member_id left join public.plans p on p.id = s.plan_id
          where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.end_date between v_today and v_today + 14
            and app.is_coaching(p.name, p.plan_code, s.kind) and m.deleted_at is null and m.active
            and not exists (select 1 from public.subscriptions n where n.member_id = s.member_id and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
                              and n.status = 'live' and n.end_date > s.end_date)), '[]'::jsonb)),
    -- Empty coaching seats today, and what a month of each is worth.
    'seats', coalesce((select jsonb_agg(jsonb_build_object('program', sl.program, 'name', coalesce(pr->>'name', initcap(sl.program)), 'time', to_char(sl.start_time, 'FMHH12:MI AM'),
            'label', sl.label, 'capacity', sl.capacity, 'taken', app.slot_taken(sl.id, v_today, v_today),
            'price', (select (t->>'price')::numeric from jsonb_array_elements(coalesce(pr->'terms', '[]'::jsonb)) t where t->>'code' = '4w'))
          order by sl.program, sl.start_time)
        from public.online_slots sl
        left join lateral (select p from jsonb_array_elements(case when jsonb_typeof(v_book->'programs') = 'array' then v_book->'programs' else '[]'::jsonb end) p
                           where p->>'code' = sl.program limit 1) q(pr) on true
        where sl.studio_id = p_studio and sl.active and sl.program in ('advanced', 'elite', 'vip')), '[]'::jsonb),
    -- Where paying clients come from: people added in the last 90 days, by source.
    'sources', coalesce((select jsonb_agg(jsonb_build_object('source', src, 'leads', leads, 'joined', joined, 'revenue', revenue) order by revenue desc, leads desc) from (
        select app.report_source(m.source_promotion) src, count(*) leads,
          count(*) filter (where exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null
                                           and s.kind <> 'trial' and s.total_amount > 0 and s.created_at >= m.created_at - interval '1 day')) joined,
          coalesce(sum((select sum(case when p.kind = 'refund' then -p.amount else p.amount end) from public.payments p
                        where p.member_id = m.id and p.status = 'paid' and p.kind in ('payment', 'refund') and p.receipt_date >= v_today - 90)), 0) revenue
        from public.members m
        where m.studio_id = p_studio and m.deleted_at is null and not m.app_only and m.created_at >= now() - interval '90 days'
          and coalesce(m.source_promotion, '') <> 'Imported from YDL'
        group by 1) s), '[]'::jsonb),
    'can_edit', app.is_owner(p_studio));
end $$;
grant execute on function public.dashboard_growth(uuid) to authenticated;

create or replace function public.dashboard_growth_set(p_studio uuid, p_target numeric, p_breakeven numeric)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the target'; end if;
  if p_target is null or p_target <= 0 or p_target > 100000000 or p_breakeven is null or p_breakeven <= 0 or p_breakeven > 100000000 then
    raise exception 'Enter the target and the break-even in rupees';
  end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{growth}',
    coalesce(settings->'growth', '{}'::jsonb) || jsonb_build_object('target', round(p_target), 'breakeven', round(p_breakeven)))
  where id = p_studio;
  return app.growth_settings(p_studio);
end $$;
grant execute on function public.dashboard_growth_set(uuid, numeric, numeric) to authenticated;
$u20261222000094$;
  insert into app.schema_migrations (version) values ('20261222000094_growth_design');
end $bu20261222000094$;

-- ===== 20261222000095_program_library =====
do $bu20261222000095$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000095_program_library') then raise notice 'already has 20261222000095_program_library'; return; end if;
  execute $u20261222000095$
-- Part 79 (22 Dec 2026): the coach's own programs.
--
-- Programs are the coach's work: made in the coach app, kept as the coach's programs, and assigned to clients from
-- there. The two programs so far come in as Coach Sabir's: "8-Week Female Fat Loss" (for women: Roshini, Bhanu Sri)
-- and "Aesthetic Physique · Phase 1" (for men: Sashidhar). Each program says who it suits (women, men or anyone); a
-- client is only offered programs that suit them, and sending one that doesn't is refused. Changing a program changes
-- it for clients assigned it later; clients who already have it keep their own copy.

create table if not exists public.program_library (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  base text not null check (base in ('ffl8', 'aes6')),          -- the weeks and rules it runs on
  name text not null check (length(trim(name)) between 1 and 80),
  audience text not null default 'all' check (audience in ('women', 'men', 'all')),
  intro text check (intro is null or length(intro) <= 600),
  program jsonb check (program is null or (jsonb_typeof(program) = 'object' and jsonb_typeof(program->'days') = 'array')),
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  archived_at timestamptz
);
create index if not exists program_library_studio_idx on public.program_library (studio_id) where archived_at is null;
alter table public.program_library enable row level security;   -- through the functions below only

alter table public.program_runs add column if not exists library_id uuid references public.program_library(id) on delete set null;

-- Does a program suit this client? Women-only for women, men-only for men; a client with no gender recorded can have any.
create or replace function app.program_suits(p_audience text, p_gender text)
returns boolean language sql immutable set search_path = '' as $$
  select case p_audience when 'women' then coalesce(p_gender, 'female') <> 'male' when 'men' then coalesce(p_gender, 'male') <> 'female' else true end
$$;

-- The two programs so far, as the coach's own (once per studio: when it has none at all), and the clients who already
-- have them.
create or replace function app.ensure_program_library(p_studio uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  if exists (select 1 from public.program_library l where l.studio_id = p_studio) then return; end if;
  insert into public.program_library (studio_id, base, name, audience, intro, created_by)
  select p_studio, x.base, x.name, x.audience, x.intro,
    coalesce((select st.id from public.staff st where st.studio_id = p_studio and st.deleted_at is null and st.full_name ilike '%sabir%'
              order by (st.role = 'coach') desc, st.active desc, st.created_at limit 1),
             (select st.id from public.staff st where st.studio_id = p_studio and st.role = 'owner' and st.deleted_at is null order by st.created_at limit 1))
  from (values
    ('ffl8', '8-Week Female Fat Loss', 'women', 'Build strength, improve conditioning, keep muscle and build a steady training habit.'),
    ('aes6', 'Aesthetic Physique · Phase 1', 'men', 'Broader-looking shoulders, wider lats, a fuller upper chest, balanced arms and legs, a stronger core and better conditioning, keeping body weight steady.')
  ) x(base, name, audience, intro);
  update public.program_runs r set library_id = (select l.id from public.program_library l where l.studio_id = r.studio_id and l.base = r.code and l.archived_at is null order by l.created_at limit 1)
  where r.studio_id = p_studio and r.library_id is null;
end $$;
revoke all on function app.ensure_program_library(uuid) from public, anon, authenticated;
select app.ensure_program_library(s.id) from public.studios s;

-- The coach's programs, with who has each one now.
create or replace function public.coach_library(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  if not app.has_role(p_studio, array['owner', 'coach']::public.staff_role[]) then raise exception 'Only coaches can see the programs'; end if;
  perform app.ensure_program_library(p_studio);
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'base', l.base, 'name', l.name, 'audience', l.audience, 'intro', l.intro, 'program', l.program,
      'weeks', app.program_weeks(l.base), 'by', (select s.full_name from public.staff s where s.id = l.created_by), 'created_at', l.created_at, 'updated_at', l.updated_at,
      'assigned', coalesce((select jsonb_agg(jsonb_build_object('member_id', m.id, 'name', m.full_name, 'status', r.status, 'title', app.program_title(r)) order by m.full_name)
                            from public.program_runs r join public.members m on m.id = r.member_id
                            where r.library_id = l.id and r.status <> 'ended' and m.deleted_at is null), '[]'::jsonb))
    order by l.created_at)
    from public.program_library l where l.studio_id = p_studio and l.archived_at is null), '[]'::jsonb);
end $$;

-- Make or change one of the coach's programs: p {id?, base, name, audience, intro, program}.
create or replace function public.coach_library_save(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare l public.program_library; v_copy jsonb := case when jsonb_typeof(p->'program') = 'object' then p->'program' end;
begin
  if not app.has_role(p_studio, array['owner', 'coach']::public.staff_role[]) then raise exception 'Only coaches can make programs'; end if;
  if length(trim(coalesce(p->>'name', ''))) not between 1 and 80 then raise exception 'Give the program a name of up to 80 characters'; end if;
  if coalesce(p->>'audience', 'all') not in ('women', 'men', 'all') then raise exception 'Choose who it is for'; end if;
  if length(coalesce(p->>'intro', '')) > 600 then raise exception 'Keep the description under 600 characters'; end if;
  if not app.program_copy_ok(v_copy) then raise exception 'That program is too big or not complete'; end if;
  if nullif(p->>'id', '') is null then
    if coalesce(p->>'base', '') not in ('ffl8', 'aes6') then raise exception 'Choose the weeks and rules it runs on'; end if;
    insert into public.program_library (studio_id, base, name, audience, intro, program, created_by)
    values (p_studio, p->>'base', trim(p->>'name'), coalesce(p->>'audience', 'all'), nullif(trim(coalesce(p->>'intro', '')), ''), v_copy, app.my_staff_id(p_studio))
    returning * into l;
  else
    update public.program_library set name = trim(p->>'name'), audience = coalesce(p->>'audience', audience),
      intro = case when p ? 'intro' then nullif(trim(coalesce(p->>'intro', '')), '') else intro end,
      program = case when p ? 'program' then v_copy else program end, updated_at = now()
    where id = (p->>'id')::uuid and studio_id = p_studio and archived_at is null returning * into l;
    if l.id is null then raise exception 'That program is no longer there'; end if;
  end if;
  return jsonb_build_object('id', l.id);
end $$;

-- Put a program away (clients who have it keep theirs).
create or replace function public.coach_library_archive(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare l public.program_library;
begin
  select * into l from public.program_library where id = p_id;
  if l.id is null or not app.has_role(l.studio_id, array['owner', 'coach']::public.staff_role[]) then raise exception 'Only coaches can do this'; end if;
  update public.program_library set archived_at = now(), updated_at = now() where id = l.id;
end $$;

grant execute on function public.coach_library(uuid), public.coach_library_save(uuid, jsonb), public.coach_library_archive(uuid) to authenticated;
revoke all on function public.coach_library(uuid), public.coach_library_save(uuid, jsonb), public.coach_library_archive(uuid) from anon;

-- Send: as before, and from one of the coach's programs (p.library), refused when it doesn't suit the client.
create or replace function public.coach_program_send(p_member uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; r public.program_runs; v_code text := p->>'code'; v_start date; v_staff uuid; v_coach text; v_copy jsonb := case when jsonb_typeof(p->'program') = 'object' then p->'program' end;
  lib public.program_library; v_name text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.trains_member(p_member) or not app.may_plan(m.studio_id, 'allow_workout') then raise exception 'You can''t give this client a program'; end if;
  -- One of the coach's own programs (part 79): its structure, its exercises, its name; and it must suit the client.
  if nullif(p->>'library', '') is not null then
    select * into lib from public.program_library where id = (p->>'library')::uuid and studio_id = m.studio_id and archived_at is null;
    if lib.id is null then raise exception 'Choose one of your programs'; end if;
    if not app.program_suits(lib.audience, m.gender) then
      raise exception '% is for %, and % is %', lib.name, case lib.audience when 'women' then 'women' else 'men' end, m.first_name, case m.gender when 'female' then 'a woman' else 'a man' end;
    end if;
    v_code := lib.base;
    v_copy := coalesce(v_copy, lib.program);
  end if;
  v_name := coalesce(lib.name, app.program_name(v_code));
  if app.program_weeks(v_code) is null then raise exception 'Choose a program'; end if;
  if not app.program_copy_ok(v_copy) then raise exception 'That program is too big or not complete'; end if;
  v_staff := app.my_staff_id(m.studio_id);
  v_start := coalesce(nullif(p->>'start', '')::date, app.today(m.studio_id));
  if v_start < app.today(m.studio_id) - 28 or v_start > app.today(m.studio_id) + 60 then raise exception 'Choose a start date within four weeks back and two months ahead'; end if;
  if v_code = 'aes6' then v_start := v_start - ((extract(isodow from v_start)::int) - 1); end if;   -- Phase 1 runs Monday to Sunday
  if jsonb_typeof(coalesce(p->'flags', '{}')) <> 'object' or jsonb_typeof(coalesce(p->'choices', '{}')) <> 'object' then raise exception 'Settings must be an object'; end if;
  update public.program_runs set status = 'ended', ended_at = now(), updated_at = now() where member_id = m.id and status <> 'ended';
  insert into public.program_runs (studio_id, member_id, code, coach_id, start_date, flags, choices, note, coach_notes, created_by, title, program, library_id)
  values (m.studio_id, m.id, v_code, v_staff, v_start,
    (select coalesce(jsonb_object_agg(k, (p->'flags'->>k)::boolean), '{}'::jsonb) from jsonb_object_keys(coalesce(p->'flags', '{}')) k where k in ('beginner', 'hiitReady', 'cardioCleared', 'spo2')),
    (select coalesce(jsonb_object_agg(left(k, 40), left(p->'choices'->>k, 60)), '{}'::jsonb) from jsonb_object_keys(coalesce(p->'choices', '{}')) k),
    left(nullif(trim(coalesce(p->>'note', '')), ''), 1000), left(nullif(trim(coalesce(p->>'coach_notes', '')), ''), 3000), v_staff,
    left(coalesce(nullif(trim(p->>'title'), ''), m.first_name || '''s ' || v_name), 80), v_copy, lib.id)
  returning * into r;
  v_coach := coalesce((select full_name from public.staff where id = v_staff), 'Your coach');
  insert into public.notifications (studio_id, member_id, title, body)
  values (m.studio_id, m.id, 'Your personal program from ' || split_part(v_coach, ' ', 1),
          v_coach || ' made ' || app.program_title(r) || ' for you, from ' || to_char(r.start_date, 'FMDD Mon') || '. Open Plan › Program to start.');
  return app.program_run_json(r, true);
end $$;

revoke all on function public.coach_program_send(uuid, jsonb) from public, anon;
grant execute on function public.coach_program_send(uuid, jsonb) to authenticated;
$u20261222000095$;
  insert into app.schema_migrations (version) values ('20261222000095_program_library');
end $bu20261222000095$;

-- ===== 20261222000096_messages_work =====
do $bu20261222000096$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000096_messages_work') then raise notice 'already has 20261222000096_messages_work'; return; end if;
  execute $u20261222000096$
-- Shaan Fitness · part 80: the messages work, and YDL codes on the team.
-- 1. A bill made at the desk sends the client a link to their own receipt (www.shaanfitness.com/receipt/…), on
--    WhatsApp, and by email when "Email On Bill Generation" is on and they gave an email.
-- 2. Which automatic messages this app sends: a new choice, "This app's messages" (now the default): bills, payments
--    and enquiries made in this app go from here (YDL never knew of them); YDL keeps the daily reminders until switch
--    day. A studio that had "Website messages only" moves to it.
-- 3. When WhatsApp can't send (Green API's plan used up, the service off), the desk sees every message that's waiting
--    and sends each from its own WhatsApp with one tap, so nothing waits.
-- 4. Staff and trainers keep their YDL code (ydl_code), so their YDL photos find them.

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. YDL codes on staff and trainer records
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.staff add column if not exists ydl_code text;
create index if not exists staff_ydl_code_idx on public.staff (studio_id, ydl_code) where ydl_code is not null;
update public.staff set ydl_code = staff_code where ydl_code is null and staff_code ~ '^(YDL|SFT)-\d+$';

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Receipt links for bills
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.bill_links (
  subscription_id uuid primary key references public.subscriptions(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  token text not null unique check (length(token) >= 32),
  created_at timestamptz not null default now()
);
alter table public.bill_links enable row level security;
revoke all on public.bill_links from public, anon, authenticated;

-- The link for a bill (made the first time it's asked for).
create or replace function app.bill_link(p_sub uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare v_token text; v_studio uuid;
begin
  select token into v_token from public.bill_links where subscription_id = p_sub;
  if v_token is null then
    select studio_id into v_studio from public.subscriptions where id = p_sub;
    if v_studio is null then return null; end if;
    v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    insert into public.bill_links (subscription_id, studio_id, token) values (p_sub, v_studio, v_token)
    on conflict (subscription_id) do nothing;
    select token into v_token from public.bill_links where subscription_id = p_sub;
    select studio_id into v_studio from public.bill_links where subscription_id = p_sub;
  else
    select studio_id into v_studio from public.bill_links where subscription_id = p_sub;
  end if;
  return rtrim(coalesce(app.app_links(v_studio)->>'site', 'https://www.shaanfitness.com'), '/') || '/receipt/' || v_token;
end $$;
revoke all on function app.bill_link(uuid) from public, anon, authenticated;

-- The desk's copy of the link (Copy link / Send on WhatsApp on a bill).
create or replace function public.bill_link(p_sub uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid;
begin
  select studio_id into v_studio from public.subscriptions where id = p_sub;
  if v_studio is null or not app.is_staff(v_studio) then raise exception 'Only the team can share a bill'; end if;
  return app.bill_link(p_sub);
end $$;
revoke all on function public.bill_link(uuid) from public, anon;
grant execute on function public.bill_link(uuid) to authenticated;

-- The bill and its receipts, for whoever has the link (no phone or email of the client, nothing about other bills).
create or replace function public.bill_receipt(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare l public.bill_links; s public.subscriptions; st public.studios; m public.members; v_paid numeric; v_online boolean;
begin
  if coalesce(length(p_token), 0) < 32 then return null; end if;
  select * into l from public.bill_links where token = p_token;
  if l.subscription_id is null then return null; end if;
  select * into s from public.subscriptions where id = l.subscription_id;
  if s.id is null or s.deleted_at is not null then return null; end if;
  select * into st from public.studios where id = s.studio_id;
  select * into m from public.members where id = s.member_id;
  select coalesce(sum(p.amount), 0) into v_paid from public.payments p where p.subscription_id = s.id and p.status = 'paid' and p.kind = 'payment';
  v_online := coalesce(s.note, '') ilike 'Booked online%';
  return jsonb_build_object(
    'studio', jsonb_build_object('name', st.name, 'branch_name', st.branch_name, 'street1', st.street1, 'street2', st.street2, 'city', st.city,
      'state', st.state, 'pincode', st.pincode, 'mobile', st.mobile, 'email', st.email, 'gst_number', st.settings->'gst'->>'number'),
    'bill', jsonb_build_object('invoice_no', s.invoice_no, 'invoice_date', s.invoice_date, 'member_name', m.full_name,
      'client_code', coalesce(m.member_code, m.enquiry_code), 'plan_name', (select p.name from public.plans p where p.id = s.plan_id),
      'trainer_name', (select t.full_name from public.staff t where t.id = s.trainer_id),
      'start_date', s.start_date, 'end_date', s.end_date, 'selling_price', s.selling_price, 'sign_up_fee', s.sign_up_fee,
      'coupon_discount', s.coupon_discount, 'gst_rate', s.gst_rate, 'igst', s.igst, 'gst_amount', s.gst_amount, 'total_amount', s.total_amount,
      'paid_amount', v_paid, 'balance_amount', app.sub_balance(s.id), 'balance_due_date', s.balance_due_date,
      'cancelled', s.cancelled_at is not null),
    'receipts', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'receipt_no', p.receipt_no, 'receipt_date', p.receipt_date,
        'mode', p.mode, 'kind', p.kind, 'reference', p.reference, 'amount', p.amount) order by p.receipt_date, p.created_at)
      from public.payments p where p.subscription_id = s.id and p.status = 'paid'), '[]'::jsonb),
    'signed_by', coalesce((select t.full_name from public.staff t where t.id = s.bill_rep_id), case when v_online then 'Website Enrolled' end));
end $$;
revoke all on function public.bill_receipt(text) from public;
grant execute on function public.bill_receipt(text) to anon, authenticated;

-- New bill: the message with the receipt link (WhatsApp; and email when "Email On Bill Generation" is on).
create or replace function app.message_on_bill()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m public.members; v_plan text; v_text text; v_link text; v_id uuid; v_wa boolean; v_mail boolean;
begin
  if new.kind = 'trial' or new.deleted_at is not null or new.cancelled_at is not null then return null; end if;
  if app.importing() then return null; end if;
  v_wa := coalesce((app.whatsapp_setting(new.studio_id, 'on_bill') #>> '{}')::boolean, false);
  -- A bill booked and paid on the website: the website sends its own receipt by email (and on WhatsApp, in place of this one).
  v_mail := coalesce((app.center_setting(new.studio_id, 'email_on_bill') #>> '{}')::boolean, false) and coalesce(new.note, '') not ilike 'Booked online%';
  if not (v_wa or v_mail) then return null; end if;
  select * into m from public.members where id = new.member_id;
  select name into v_plan from public.plans where id = new.plan_id;
  v_link := app.bill_link(new.id);
  v_text := app.whatsapp_text('bill', m, jsonb_build_object(
    'membership', v_plan, 'total_amount', app.money_text(new.total_amount), 'start_date', to_char(new.start_date, 'DD-Mon-YYYY'),
    'end_date', to_char(new.end_date, 'DD-Mon-YYYY'), 'balance_amount', app.money_text(app.sub_balance(new.id)), 'receipt_link', coalesce(v_link, '')));
  if v_wa then perform app.queue_message(m, 'whatsapp', 'bill', v_text, null, 'bill:' || new.id); end if;
  if v_mail then
    v_id := app.queue_message(m, 'email', 'bill', v_text, 'Your receipt from ' || (select name from public.studios where id = new.studio_id), 'bill:' || new.id);
    if v_id is not null and v_link is not null then
      update public.messages set html = app.email_html(new.studio_id, 'Your receipt',
        '<p style="margin:0;font-size:15px;line-height:1.7">' || replace(replace(replace(v_text, '&', '&amp;'), '<', '&lt;'), E'\n', '<br>') || '</p>',
        'See your receipt', v_link)
      where id = v_id;
    end if;
  end if;
  return null;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Which automatic messages this app sends
-- ---------------------------------------------------------------------------------------------------------------------
update public.studios set settings = jsonb_set(settings, '{whatsapp,send_scope}', '"app"')
where settings->'whatsapp'->>'send_scope' = 'website';
create or replace function app.default_whatsapp_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "instance_id": null, "number": null, "send_scope": "app", "api_url": null, "waba_id": null,
  "birthday": true, "balance_due": true, "on_expiry": true, "before_expiry": true, "after_expiry": true, "irregular": true,
  "on_enquiry": true, "on_bill": true, "on_paid_balance": false,
  "auto_resend": true, "internationalization": true, "customized_bill": true,
  "salutation": "Dear", "before_expiry_days": 3, "after_expiry_days": 7, "irregular_days": 10,
  "birthday_template": "", "irregular_template": "", "enquiry_template": "", "customized_bill_template": "",
  "suffix_bill": "Feel free to contact us in case of any queries.",
  "suffix_before_expiry": "Renew Immediately to continue using the services.",
  "suffix_after_expiry": "Renew Immediately to continue using the services.",
  "suffix_on_expiry": "Renew Immediately to continue using the services.",
  "suffix_balance_due": "Renew Immediately to continue using the services.",
  "suffix_paid_balance": "Thank you for your payment."
}'::jsonb $$;

create or replace function public.save_message_settings(p_studio uuid, p_channel text, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_def jsonb; v_new jsonb; k text;
begin
  perform app.require(p_studio, 'broadcast', 'on', 'change the message settings');
  if p_channel = 'whatsapp' then v_def := app.default_whatsapp_settings();
  elsif p_channel = 'sms' then v_def := app.default_sms_settings();
  else raise exception 'Unknown channel'; end if;
  if ((p ? 'provider') or (p ? 'send_scope') or (p ? 'api_url')) and not app.is_owner(p_studio) then raise exception 'Only the owner can connect a message service'; end if;
  select coalesce(settings->p_channel, '{}'::jsonb) into v_new from public.studios where id = p_studio;
  for k in select jsonb_object_keys(p) loop
    if not (v_def ? k) then raise exception 'Unknown setting: %', k; end if;
    v_new := v_new || jsonb_build_object(k, p->k);
  end loop;
  if p_channel = 'whatsapp' then
    if coalesce(v_new->>'provider', 'none') not in ('none', 'ultramsg', 'greenapi', 'cloud_api') then raise exception 'Unknown WhatsApp service'; end if;
    if coalesce(v_new->>'send_scope', 'app') not in ('website', 'app', 'all') then raise exception 'Choose which messages this app sends'; end if;
    if nullif(trim(coalesce(v_new->>'api_url', '')), '') is not null
       and rtrim(trim(v_new->>'api_url'), '/') !~ '^https://([a-z0-9-]+\.)*(green-api|greenapi)\.com$' then
      raise exception 'The API URL is the one Green API shows for the instance, e.g. https://7103.api.greenapi.com';
    end if;
    if coalesce(v_new->>'salutation', 'Dear') not in ('Dear', 'Hello', 'Respected', 'Hi', 'Hey', 'Greetings') then raise exception 'Unknown salutation'; end if;
    if coalesce((v_new->>'before_expiry_days')::int, 3) not between 1 and 60 or coalesce((v_new->>'after_expiry_days')::int, 7) not between 1 and 60
       or coalesce((v_new->>'irregular_days')::int, 10) not between 3 and 90 then
      raise exception 'Days should be between 1 and 60 (irregular: 3 to 90)';
    end if;
  else
    if coalesce(v_new->>'provider', 'none') not in ('none', 'msg91', 'fast2sms', 'textlocal') then raise exception 'Unknown SMS service'; end if;
    if v_new->>'sender_id' is not null and v_new->>'sender_id' !~ '^[A-Za-z]{6}$' then raise exception 'The sender ID (header) is 6 letters, e.g. SHAANF'; end if;
    if jsonb_typeof(coalesce(v_new->'templates', '[]'::jsonb)) <> 'array' then raise exception 'Templates should be a list'; end if;
  end if;
  update public.studios set settings = jsonb_set(settings, array[p_channel], v_new) where id = p_studio;
end $$;

create or replace function app.whatsapp_text(p_kind text, m public.members, p jsonb default '{}')
returns text language plpgsql stable security definer set search_path = '' as $$
declare w jsonb; v_tpl text; v_hi text; v_text text; v_app text; v_links jsonb := app.app_links(m.studio_id); v_from numeric := app.dayclub_from(m.studio_id);
begin
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = m.studio_id;
  v_app := nullif(trim(coalesce(app.center_setting(m.studio_id, 'web_app_url') #>> '{}', '')), '');
  v_hi := (w->>'salutation') || ' ' || trim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')) || ',';
  v_tpl := nullif(trim(coalesce(w->>(p_kind || '_template'), '')), '');
  v_text := case p_kind
    when 'birthday' then coalesce(v_tpl, v_hi || ' Hope your special day brings you all that your heart desire! Happy Birthday From {fitness_center_name} Family.')
    when 'irregular' then coalesce(v_tpl, 'Hi {cust_first_name} {cust_last_name}, ' || E'\n\n' || 'It has been long time you have visited our center. ' || E'\n\n'
                                              || 'Please visit us and let us restart this wonderful journey together - {fitness_center_name}')
    -- The welcome (as YDL sends it): the app to install, the website, and how to reach the studio.
    when 'enquiry' then coalesce(v_tpl, 'Hi {cust_first_name}, welcome to {fitness_center_name}!' || E'\n\n'
                                            || 'Thank you for your interest. Our team will call you shortly.' || E'\n\n'
                                            || app.app_links_text(m.studio_id)
                                            || 'Website: {site_url}' || E'\n'
                                            || case when v_from is not null then 'Day Club, from Rs. {dayclub_from} a month: {site_url}/day-club' || E'\n' else '' end
                                            || 'Call us: {fitness_center_phone}')
    when 'bill' then case when (w->>'customized_bill')::boolean and nullif(trim(coalesce(w->>'customized_bill_template', '')), '') is not null
                          then w->>'customized_bill_template'
                          else v_hi || E'\n\n' || 'Thanks for subscribing ''{membership}'', Your Total Billing Amount is Rs. {total_amount}. '
                               || case when coalesce(p->>'receipt_link', '') <> '' then E'\n\n' || 'Your receipt: {receipt_link}' else '' end
                               || case when v_app is not null then E'\n' || 'You can see your plan and receipts in our app : ' || E'\n' || '{web_app_url}' else '' end
                               || E'\n' || coalesce(w->>'suffix_bill', '') end
    when 'before_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) is expiring in {days} Days ({end_date}). ' || coalesce(w->>'suffix_before_expiry', '')
    when 'on_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) is expiring today. ' || coalesce(w->>'suffix_on_expiry', '')
    when 'after_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) has expired {days} Days ago. ' || coalesce(w->>'suffix_after_expiry', '')
    when 'balance_due' then v_hi || E'\n' || 'A balance of Rs. {balance_amount} is due for your Membership Plan ({membership}). ' || coalesce(w->>'suffix_balance_due', '')
    when 'paid_balance' then v_hi || E'\n' || 'We have received Rs. {amount} for your Membership Plan ({membership}). Balance remaining: Rs. {balance_amount}. '
                                 || coalesce(w->>'suffix_paid_balance', '')
  end;
  return app.render_message(v_text, m, jsonb_build_object('site_url', v_links->>'site', 'android_app_url', coalesce(v_links->>'android', ''),
    'ios_app_url', coalesce(v_links->>'ios', ''), 'dayclub_from', app.money_text(v_from)) || coalesce(p, '{}'::jsonb));
end $$;

create or replace function app.run_message_sender(p_limit int default 30)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare x public.messages; r jsonb; v_n int := 0; v_t0 timestamptz := clock_timestamp();
begin
  -- "Website messages only": YDL sends every other automatic message. "This app's messages" (the default): bills,
  -- payments and enquiries made in this app go from here; YDL keeps the daily reminders (birthdays, renewals, balances,
  -- irregular clients) until switch day. "All": everything from here.
  update public.messages m set status = 'skipped', attempts = greatest(m.attempts, 3),
    error = case when coalesce(app.whatsapp_setting(m.studio_id, 'send_scope') #>> '{}', 'app') = 'website'
      then 'Not sent: YDL sends this one while it is in use. To send these from this app, choose "This app''s messages" or "All automatic messages" in WhatsApp settings.'
      else 'Not sent: YDL sends the daily reminders while it is in use. To send them from this app, choose "All automatic messages" in WhatsApp settings.' end
  where m.status = 'queued' and m.channel in ('whatsapp', 'email') and m.scope is null
    and ((m.source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry', 'after_expiry', 'irregular', 'enquiry', 'bill', 'paid_balance')
          and coalesce(app.whatsapp_setting(m.studio_id, 'send_scope') #>> '{}', 'app') = 'website')
      or (m.source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry', 'after_expiry', 'irregular')
          and coalesce(app.whatsapp_setting(m.studio_id, 'send_scope') #>> '{}', 'app') = 'app'));
  update public.messages set status = 'skipped', attempts = greatest(attempts, 3),
    error = 'Not sent: it waited more than 2 days. Resend it from Messages History if it is still needed.'
  where status = 'queued' and channel in ('whatsapp', 'email') and send_after < now() - interval '2 days';
  if not app.http_ready() then return 0; end if;
  for x in select m.* from public.messages m
           where m.status = 'queued' and m.channel in ('whatsapp', 'email') and m.send_after <= now() and app.channel_ready(m.studio_id, m.channel)
           order by m.send_after, m.created_at limit least(greatest(coalesce(p_limit, 30), 1), 200)
           for update of m skip locked loop
    exit when clock_timestamp() - v_t0 > interval '40 seconds';
    begin
      r := case x.channel when 'whatsapp' then app.deliver_whatsapp(x) else app.deliver_email(x) end;
    exception when others then r := jsonb_build_object('ok', false, 'error', left(sqlerrm, 300));
    end;
    if coalesce((r->>'wait')::boolean, false) then continue; end if;
    update public.messages set status = case when coalesce((r->>'ok')::boolean, false) then 'sent' else 'failed' end, attempts = attempts + 1,
      sent_at = now(), error = case when coalesce((r->>'ok')::boolean, false) then null else left(coalesce(r->>'error', 'Not sent'), 300) end,
      provider_id = left(r->>'id', 120)
    where id = x.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Sending by hand when WhatsApp can't
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.messages add column if not exists by_hand_at timestamptz;
alter table public.messages add column if not exists by_hand_by uuid references public.staff(id) on delete set null;

-- What's waiting: WhatsApp messages of the last few days that the service refused for a reason on the gym's side, or
-- that are still queued while WhatsApp is off or down. Codes never come here (they're never queued).
create or replace function public.messages_by_hand(p_studio uuid, p_days int default 3)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_ready boolean; v_down boolean; v_err text;
begin
  if not (app.is_desk(p_studio) or app.can(p_studio, 'broadcast', 'on')) then raise exception 'Only the owner and front desk can see this'; end if;
  v_ready := app.channel_ready(p_studio, 'whatsapp');
  v_down := app.channel_down(p_studio, 'whatsapp');
  select f.error into v_err from app.channel_faults f where f.studio_id = p_studio and f.channel = 'whatsapp';
  return jsonb_build_object(
    'ready', v_ready, 'down', v_down,
    'why', case when not v_ready then 'WhatsApp isn’t connected in Notification & WhatsApp › WhatsApp Settings.'
                when v_down and coalesce(v_err, '') ~* '\m466\M|quota' then 'WhatsApp is refusing messages: the Green API plan’s monthly limit is used up.'
                when v_down then 'WhatsApp is refusing messages: ' || left(coalesce(v_err, 'no answer from the service'), 160) end,
    'items', coalesce((select jsonb_agg(x order by x.created_at desc) from (
      select q.id, q.created_at, q.source, q.to_name, q.to_address, q.body, q.status, q.member_id
      from public.messages q
      where q.studio_id = p_studio and q.channel = 'whatsapp' and q.by_hand_at is null
        and q.created_at > now() - make_interval(days => least(greatest(coalesce(p_days, 3), 1), 14))
        and q.source not in ('test', 'report')
        and ((q.status = 'failed' and app.provider_fault(q.error))
          or (q.status = 'queued' and q.created_at < now() - interval '2 minutes' and (not v_ready or v_down)))
      order by q.created_at desc limit 200) x), '[]'::jsonb));
end $$;
revoke all on function public.messages_by_hand(uuid, int) from public, anon;
grant execute on function public.messages_by_hand(uuid, int) to authenticated;

-- Sent from the desk's WhatsApp (or not needed): it leaves the list and the sender never sends it again.
create or replace function public.message_by_hand(p_id uuid, p_action text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare x public.messages;
begin
  select * into x from public.messages where id = p_id for update;
  if x.id is null then raise exception 'This message is no longer there'; end if;
  if not (app.is_desk(x.studio_id) or app.can(x.studio_id, 'broadcast', 'on')) then raise exception 'Only the owner and front desk can do this'; end if;
  if p_action not in ('sent', 'skip') then raise exception 'Unknown choice'; end if;
  update public.messages set by_hand_at = now(), by_hand_by = (select s.id from public.staff s where s.studio_id = x.studio_id and s.user_id = (select auth.uid()) and s.deleted_at is null order by s.active desc limit 1),
    status = case when p_action = 'sent' then 'sent' else 'skipped' end, sent_at = case when p_action = 'sent' then now() else sent_at end,
    error = case when p_action = 'sent' then 'Sent by hand from the desk''s WhatsApp' else 'Not needed (marked at the desk)' end
  where id = x.id;
end $$;
revoke all on function public.message_by_hand(uuid, text) from public, anon;
grant execute on function public.message_by_hand(uuid, text) to authenticated;

$u20261222000096$;
  insert into app.schema_migrations (version) values ('20261222000096_messages_work');
end $bu20261222000096$;

-- ===== 20261222000097_details_anywhere =====
do $bu20261222000097$ begin
  if exists (select 1 from app.schema_migrations where version = '20261222000097_details_anywhere') then raise notice 'already has 20261222000097_details_anywhere'; return; end if;
  execute $u20261222000097$
-- Shaan Fitness · part 81: a client who lives outside India can give their details.
-- The details asked before training wanted an Indian PIN code and an Indian mobile for the emergency contact, so a
-- client in the UK (or anywhere else) couldn't get past them. Now:
-- * the address has a country (members.country, "India" when not given); outside India any postcode is taken
--   (2 to 10 letters, digits, spaces or dashes, as "SW1A 1AA");
-- * the emergency contact's number can be from any country: kept as +<country code><number> (+447700900123), and an
--   Indian mobile as its 10 digits as before;
-- * app members (signed up from anywhere for the app) are never sent to the details screen: they have no gym door.

create or replace function app.in_india(p_country text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(nullif(lower(trim(p_country)), ''), 'india') in ('india', 'in', 'ind', 'bharat');
$$;

-- A phone from anywhere: an Indian mobile as 10 digits, any other number as +<country code><number> (8 to 15 digits).
-- p_cc is the country code the person chose (+44); a number typed with its own + code wins.
create or replace function app.any_phone(p text, p_cc text default '+91')
returns text language plpgsql immutable set search_path = '' as $$
declare v_raw text := trim(coalesce(p, '')); v_d text := coalesce(app.digits(p), ''); v_cc text := coalesce(app.digits(p_cc), '91');
begin
  if v_d = '' then return null; end if;
  if left(v_raw, 1) = '+' or left(v_raw, 2) = '00' then
    v_d := regexp_replace(v_d, '^00', '');
    if left(v_d, 2) = '91' then return app.mobile10(v_d); end if;
    return case when v_d ~ '^[1-9][0-9]{7,14}$' then '+' || v_d end;
  end if;
  if v_cc in ('', '91') then return app.mobile10(v_d); end if;
  v_d := regexp_replace(v_d, '^0+', '');          -- a UK number is often written 07700 900123
  if v_d ~ ('^' || v_cc) and length(v_d) > length(v_cc) + 5 then v_d := substr(v_d, length(v_cc) + 1); end if;
  return case when (v_cc || v_d) ~ '^[1-9][0-9]{7,14}$' and length(v_d) between 5 and 13 then '+' || v_cc || v_d end;
end $$;

create or replace function app.postcode_ok(p_code text, p_country text)
returns boolean language sql immutable set search_path = '' as $$
  select case when app.in_india(p_country) then coalesce(p_code, '') ~ '^[1-9][0-9]{5}$'
              else coalesce(trim(p_code), '') ~ '^[A-Za-z0-9][A-Za-z0-9 -]{1,9}$' end;
$$;

create or replace function app.details_missing(m public.members)
returns text[] language sql stable set search_path = '' as $$
  select array_remove(array[
    case when nullif(trim(coalesce(m.photo_url, '')), '') is null then 'photo' end,
    case when m.date_of_birth is null then 'date_of_birth' end,
    case when m.gender is null then 'gender' end,
    case when nullif(trim(coalesce(m.street1, '')), '') is null or nullif(trim(coalesce(m.city, '')), '') is null
              or not app.postcode_ok(m.pincode, m.country) then 'address' end,
    case when nullif(trim(coalesce(m.emergency_first_name, '')), '') is null
              or (app.mobile10(m.emergency_phone) is null and coalesce(m.emergency_phone, '') !~ '^\+[1-9][0-9]{7,14}$')
              or nullif(trim(coalesce(m.emergency_relationship, '')), '') is null then 'emergency' end], null);
$$;

create or replace function public.my_details(p_member uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member(p_member);
begin
  if m.id is null then return null; end if;
  return jsonb_build_object('member_id', m.id, 'studio_id', m.studio_id, 'first_name', m.first_name, 'last_name', m.last_name,
    'phone', m.phone, 'country_code', m.country_code, 'email', m.email, 'photo_url', m.photo_url, 'date_of_birth', m.date_of_birth, 'gender', m.gender,
    'street1', m.street1, 'street2', m.street2, 'city', m.city, 'state', m.state, 'country', m.country, 'pincode', m.pincode,
    'app_country', m.app_country, 'app_only', m.app_only,
    'emergency_first_name', m.emergency_first_name, 'emergency_last_name', m.emergency_last_name, 'emergency_phone', m.emergency_phone,
    'emergency_relationship', m.emergency_relationship, 'phone_verified', m.phone_verified_at is not null,
    -- App members have no gym door, so the app never stops them for these.
    'has_plan', not m.app_only and exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null),
    'missing', to_jsonb(app.details_missing(m)));
end $$;
revoke all on function public.my_details(uuid) from public, anon;
grant execute on function public.my_details(uuid) to authenticated;

create or replace function public.save_my_details(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member(nullif(p->>'member_id', '')::uuid); v_dob date; v_photo text; v_em text; v_country text;
begin
  if m.id is null then raise exception 'Sign in with your own account to add your details'; end if;
  begin v_dob := nullif(p->>'date_of_birth', '')::date; exception when others then v_dob := null; end;
  if v_dob is null or v_dob > current_date - interval '10 years' or v_dob < current_date - interval '100 years' then
    raise exception 'Enter your date of birth.';
  end if;
  if coalesce(p->>'gender', '') not in ('male', 'female', 'other') then raise exception 'Choose your gender.'; end if;
  v_country := left(coalesce(nullif(trim(coalesce(p->>'country', '')), ''), 'India'), 60);
  if app.in_india(v_country) then v_country := 'India'; end if;
  if length(trim(coalesce(p->>'street1', ''))) not between 3 and 200 then raise exception 'Enter your address.'; end if;
  if length(trim(coalesce(p->>'city', ''))) not between 2 and 80 then raise exception 'Enter your city or town.'; end if;
  if not app.postcode_ok(trim(coalesce(p->>'pincode', '')), v_country) then
    raise exception '%', case when v_country = 'India' then 'Enter your 6-digit PIN code.' else 'Enter your postcode.' end;
  end if;
  if length(trim(coalesce(p->>'emergency_first_name', ''))) not between 2 and 80 then raise exception 'Enter an emergency contact''s name.'; end if;
  v_em := app.any_phone(p->>'emergency_phone', coalesce(nullif(p->>'emergency_cc', ''), '+91'));
  if v_em is null then raise exception 'Enter your emergency contact''s mobile number, with the right country code.'; end if;
  if v_em = app.mobile10(m.phone) or v_em = app.any_phone(m.phone, m.country_code) then raise exception 'The emergency contact needs a different number from yours.'; end if;
  if length(trim(coalesce(p->>'emergency_relationship', ''))) not between 2 and 40 then raise exception 'Say how they are related to you.'; end if;
  v_photo := nullif(trim(coalesce(p->>'photo_url', '')), '');
  if v_photo is not null and v_photo is distinct from m.photo_url and v_photo !~ ('^' || m.studio_id || '/' || m.id || '/selfie-[0-9]+\.jpg$') then
    raise exception 'Take your photo again.';
  end if;
  if coalesce(v_photo, m.photo_url) is null then raise exception 'Add your photo, so the team knows you at the door.'; end if;
  update public.members set
    date_of_birth = v_dob, gender = p->>'gender', street1 = left(trim(p->>'street1'), 200), street2 = left(nullif(trim(coalesce(p->>'street2', '')), ''), 200),
    city = left(trim(p->>'city'), 80), state = left(nullif(trim(coalesce(p->>'state', '')), ''), 80), country = v_country,
    pincode = case when v_country = 'India' then trim(p->>'pincode') else upper(regexp_replace(trim(p->>'pincode'), '\s+', ' ', 'g')) end,
    emergency_first_name = left(trim(p->>'emergency_first_name'), 80), emergency_last_name = left(nullif(trim(coalesce(p->>'emergency_last_name', '')), ''), 80),
    emergency_phone = v_em, emergency_relationship = left(trim(p->>'emergency_relationship'), 40),
    photo_url = coalesce(v_photo, photo_url)
  where id = m.id
  returning * into m;
  return jsonb_build_object('missing', to_jsonb(app.details_missing(m)));
end $$;
revoke all on function public.save_my_details(jsonb) from public, anon;
grant execute on function public.save_my_details(jsonb) to authenticated;
$u20261222000097$;
  insert into app.schema_migrations (version) values ('20261222000097_details_anywhere');
end $bu20261222000097$;

-- ===== 20261223000098_speed =====
do $bu20261223000098$ begin
  if exists (select 1 from app.schema_migrations where version = '20261223000098_speed') then raise notice 'already has 20261223000098_speed'; return; end if;
  execute $u20261223000098$
-- Shaan Fitness · part 82: faster dashboard, lists and app.
-- The row rules (RLS) asked "is this person the owner or front desk of this row's studio?" once for every row read:
-- with all of YDL's history in (2,187 clients, 3,500 bills, 34,000 check-ins, 9,000 follow-ups) the dashboard took
-- seconds. Now each rule asks once per query: "the studios where I'm owner / front desk / staff" and "the client
-- records that are mine" are worked out once and checked against each row. Who can see what is exactly the same.

-- The studios where the signed-in person has one of these roles (active staff only), worked out once per query.
create or replace function app.studios_with_role(p_roles public.staff_role[])
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct s.studio_id from public.staff s
  where s.user_id = (select auth.uid()) and s.active and s.role = any (p_roles);
$$;
create or replace function app.desk_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select app.studios_with_role(array['owner', 'front_desk']::public.staff_role[]);
$$;
create or replace function app.staff_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select app.studios_with_role(array['owner', 'front_desk', 'coach', 'doctor']::public.staff_role[]);
$$;
create or replace function app.owner_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select app.studios_with_role(array['owner']::public.staff_role[]);
$$;
-- Studios where the person sees every client (owner, or front desk not limited to their own clients).
create or replace function app.all_clients_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct s.studio_id from public.staff s
  where s.user_id = (select auth.uid()) and s.active
    and (s.role = 'owner' or (s.role = 'front_desk' and not coalesce((s.permissions->>'only_his_clients')::boolean, false)));
$$;
-- The client records of the signed-in person (a client may have more than one, at different branches).
create or replace function app.my_member_ids() returns setof uuid language sql stable security definer set search_path = '' as $$
  select m.id from public.members m where m.user_id = (select auth.uid());
$$;
-- The clients in the person's care (as coach or doctor on the care team, or as their trainer).
create or replace function app.my_care_members() returns setof uuid language sql stable security definer set search_path = '' as $$
  select c.member_id from public.care_team c join public.staff s on s.id = c.staff_id
  where c.role = any (array['coach', 'doctor']::public.care_role[]) and s.user_id = (select auth.uid()) and s.active
  union
  select m.id from public.members m join public.staff s on s.id = m.trainer_id
  where s.user_id = (select auth.uid()) and s.active;
$$;
revoke all on function app.studios_with_role(public.staff_role[]), app.desk_studios(), app.staff_studios(), app.owner_studios(),
  app.all_clients_studios(), app.my_member_ids(), app.my_care_members() from public, anon;
grant execute on function app.studios_with_role(public.staff_role[]), app.desk_studios(), app.staff_studios(), app.owner_studios(),
  app.all_clients_studios(), app.my_member_ids(), app.my_care_members() to authenticated;

-- Rewrite every row rule that asks per row into the once-per-query form. The meaning is the same:
--   app.is_desk(studio_id)           = studio_id IN (the studios where I'm owner or front desk)
--   app.is_staff(studio_id), app.is_owner(studio_id), app.has_role(studio_id, roles): likewise
--   app.is_self(member_id)           = member_id IN (my client records)
--   app.in_care_team(member_id)      = member_id IN (the clients in my care)
--   members: app.can_see_client(...) = studio IN (studios where I see every client) OR the per-row check (for front
--   desk limited to their own clients); app.in_care_team(id), id = my record: likewise.
do $$
declare p record; q text; c text; nq text; nc text; stmt text;
  function_rx constant text[] := array[
    'app\.is_desk\(studio_id\)', '(studio_id IN ( SELECT app.desk_studios() AS desk_studios))',
    'app\.is_staff\(studio_id\)', '(studio_id IN ( SELECT app.staff_studios() AS staff_studios))',
    'app\.is_owner\(studio_id\)', '(studio_id IN ( SELECT app.owner_studios() AS owner_studios))',
    'app\.has_role\(studio_id, (ARRAY\[[^]]*\])\)', '(studio_id IN ( SELECT app.studios_with_role(\1) AS studios_with_role))',
    'app\.is_self\(member_id\)', '(member_id IN ( SELECT app.my_member_ids() AS my_member_ids))',
    'app\.in_care_team\(member_id\)', '(member_id IN ( SELECT app.my_care_members() AS my_care_members))'];
  i int;
begin
  for p in select schemaname, tablename, policyname, cmd, qual, with_check from pg_policies where schemaname = 'public' loop
    q := p.qual; c := p.with_check; nq := q; nc := c;
    i := 1;
    while i < array_length(function_rx, 1) loop
      if nq is not null then nq := regexp_replace(nq, function_rx[i], function_rx[i + 1], 'g'); end if;
      if nc is not null then nc := regexp_replace(nc, function_rx[i], function_rx[i + 1], 'g'); end if;
      i := i + 2;
    end loop;
    if p.tablename = 'members' then
      if nq is not null then
        nq := regexp_replace(nq, 'app\.can_see_client\(studio_id, added_by, trainer_id\)',
          '((studio_id IN ( SELECT app.all_clients_studios() AS all_clients_studios)) OR app.can_see_client(studio_id, added_by, trainer_id))', 'g');
        nq := regexp_replace(nq, 'app\.in_care_team\(id\)', '(id IN ( SELECT app.my_care_members() AS my_care_members))', 'g');
      end if;
      if nc is not null then
        nc := regexp_replace(nc, 'app\.can_see_client\(studio_id, added_by, trainer_id\)',
          '((studio_id IN ( SELECT app.all_clients_studios() AS all_clients_studios)) OR app.can_see_client(studio_id, added_by, trainer_id))', 'g');
      end if;
    end if;
    if nq is distinct from q or nc is distinct from c then
      stmt := format('alter policy %I on %I.%I', p.policyname, p.schemaname, p.tablename);
      if nq is not null then stmt := stmt || format(' using (%s)', nq); end if;
      if nc is not null then stmt := stmt || format(' with check (%s)', nc); end if;
      execute stmt;
    end if;
  end loop;
end $$;

-- The dashboard's numbers: who's inside now reads only today's check-ins; balances come straight from the bills.
create or replace function public.dashboard_summary(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with d as (select app.today(p_studio) as today,
                    coalesce((select (s.settings->>'about_to_expire_days')::int from public.studios s where s.id = p_studio), 7) as soon,
                    (select s.capacity from public.studios s where s.id = p_studio) as capacity),
  pay as (
    select x.receipt_date, x.amount from public.payments x
    where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid'
  ),
  subs as (
    select s.*, app.subscription_state(s) as st from public.subscriptions s
    join public.members m on m.id = s.member_id
    where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
      and m.deleted_at is null and m.active and not m.app_only
  ),
  bal as (      -- what's still to pay on each bill (as subscription_overview works it out, without its other columns)
    select s.member_id, greatest(s.total_amount - coalesce(x.paid, 0) - coalesce(x.written_off, 0), 0) as balance_amount
    from public.subscriptions s
    left join lateral (
      select sum(case when y.kind = 'payment' then y.amount when y.kind = 'refund' then -y.amount else 0 end) as paid,
             sum(case when y.kind = 'write_off' then y.amount else 0 end) as written_off
      from public.payments y where y.subscription_id = s.id and y.purpose = 'subscription' and y.status = 'paid'
    ) x on true
    where s.studio_id = p_studio and app.subscription_state(s) not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')
  ),
  latest as (   -- each member's latest gym / PT subscription
    select distinct on (s.member_id, s.kind) s.member_id, s.kind, s.st, s.end_date
    from subs s where s.kind in ('gym', 'pt')
    order by s.member_id, s.kind, s.end_date desc
  ),
  live as (     -- members with a running gym / PT plan
    select distinct member_id from subs where kind in ('gym', 'pt') and st in ('active', 'frozen')
  ),
  soon as (     -- … ending within the "about to expire" days
    select distinct s.member_id from subs s, d where s.kind in ('gym', 'pt') and s.st in ('active', 'frozen') and s.end_date between d.today and d.today + d.soon
  ),
  owing as (select distinct member_id from bal where balance_amount > 0),
  had as (select distinct member_id from latest),
  -- YDL "current traffic": clients who checked in today; and yesterday's, for the quick links
  t_today as (select distinct a.member_id from public.attendance a, d where a.studio_id = p_studio and a.date = d.today and a.status = 'present'),
  t_yday as (select distinct a.member_id from public.attendance a, d where a.studio_id = p_studio and a.date = d.today - 1 and a.status = 'present'),
  inside as (select count(*) as n from public.attendance a, d where a.studio_id = p_studio and a.date = d.today and app.is_inside(a))
  select jsonb_build_object(
    'today', (select today from d),
    'today_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date = d.today),
    'month_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('month', d.today)::date and receipt_date <= d.today),
    'year_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('year', d.today)::date and receipt_date <= d.today),
    'balance_amount', (select coalesce(sum(balance_amount), 0) from bal),
    'balance_clients', (select count(*) from owing),
    'active_gym', (select count(*) from subs where kind = 'gym' and st in ('active', 'frozen')),
    -- YDL counts every subscription in status "Expired": ended and not renewed (a renewed one is "Used")
    'expired_gym', (select count(*) from subs s where s.kind = 'gym' and s.st = 'expired' and not exists (
                      select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                        and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)),
    'active_pt', (select count(*) from subs where kind = 'pt' and st in ('active', 'frozen')),
    'expired_pt', (select count(*) from subs s where s.kind = 'pt' and s.st = 'expired' and not exists (
                      select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                        and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)),
    'open_enquiries', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry'
                         and m.lead_status = 'open' and m.active and m.deleted_at is null),
    'active_members', (select count(*) from live),
    'members_total', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null),
    'present_checkins', (select n from inside),
    'checkins_today', (select count(*) from t_today),
    'capacity', (select capacity from d),
    'checkins_men', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'male'),
    'checkins_women', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'female'),
    'checkins_other', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'other'),
    'checkins_unknown', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender is null),
    'app_installs', (select count(*) from public.members m where m.studio_id = p_studio and m.deleted_at is null
                       and (m.user_id is not null or m.app_installed_at is not null)),
    -- the three alerts at the top: clients in today's traffic
    'present_expired', (select count(*) from t_today t where t.member_id in (select member_id from had) and t.member_id not in (select member_id from live)),
    'present_about', (select count(*) from t_today t where t.member_id in (select member_id from soon)),
    'present_balance', (select count(*) from t_today t where t.member_id in (select member_id from owing)),
    -- quick links: yesterday's traffic
    'yesterday_expired', (select count(*) from t_yday t where t.member_id in (select member_id from had) and t.member_id not in (select member_id from live)),
    'yesterday_balance', (select count(*) from t_yday t where t.member_id in (select member_id from owing)),
    -- kept for the registers' links
    'expired_recent', (select count(distinct l.member_id) from latest l, d where l.st = 'expired' and l.end_date >= d.today - 30
                         and l.member_id not in (select member_id from live)),
    'about_to_expire', (select count(*) from soon)
  );
$$;
$u20261223000098$;
  insert into app.schema_migrations (version) values ('20261223000098_speed');
end $bu20261223000098$;

-- ===== 20261223000099_plan_days =====
do $bu20261223000099$ begin
  if exists (select 1 from app.schema_migrations where version = '20261223000099_plan_days') then raise notice 'already has 20261223000099_plan_days'; return; end if;
  execute $u20261223000099$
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
$u20261223000099$;
  insert into app.schema_migrations (version) values ('20261223000099_plan_days');
end $bu20261223000099$;

-- ===== 20261223000100_switches =====
do $bu20261223000100$ begin
  if exists (select 1 from app.schema_migrations where version = '20261223000100_switches') then raise notice 'already has 20261223000100_switches'; return; end if;
  execute $u20261223000100$
-- Part 83: the Fitness Center and App Permission switches that saved but did nothing now do what they say. This file has
-- the rules the database keeps; the app's screens follow the rest.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. SMS Permissions: "Send Message On Enquiry / On Expiry / On Birthday" switch those automatic messages off (WhatsApp
--    and email; the gym has no SMS sender). A switched-off message is kept as "not sent" with the reason.
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.center_on(p_studio uuid, p_key text, p_default boolean default true)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.center_setting(p_studio, p_key) #>> '{}')::boolean, p_default);
$$;
create or replace function app.app_on(p_studio uuid, p_key text, p_default boolean default true)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.app_setting(p_studio, p_key) #>> '{}')::boolean, p_default);
$$;

create or replace function app.skip_switched_off_messages()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_n int;
begin
  update public.messages m set status = 'skipped', attempts = greatest(m.attempts, 3),
    error = 'Not sent: "' || case when m.source = 'enquiry' then 'Send Message On Enquiry' when m.source = 'birthday' then 'Send Message On Birthday'
                                  else 'Send Message On Expiry' end || '" is off in Fitness Center Settings.'
  where m.status = 'queued' and m.channel in ('whatsapp', 'email', 'sms') and m.scope is null
    and ((m.source = 'enquiry' and not app.center_on(m.studio_id, 'sms_on_enquiry'))
      or (m.source = 'birthday' and not app.center_on(m.studio_id, 'sms_on_birthday'))
      or (m.source in ('on_expiry', 'before_expiry', 'after_expiry') and not app.center_on(m.studio_id, 'sms_on_expiry')));
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- The sender looks at the switches first (the rest of it is part 80's, unchanged).
do $do$
declare v_def text;
begin
  select pg_get_functiondef('app.run_message_sender(int)'::regprocedure) into v_def;
  if v_def not like '%skip_switched_off_messages%' then
    v_def := regexp_replace(v_def, E'\nbegin\n', E'\nbegin\n  perform app.skip_switched_off_messages();\n');
    execute v_def;
  end if;
end $do$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Block Membership Upgrade: upgrades only in the first N days of the plan (0: always).
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.upgrade_subscription(p jsonb)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions; v_days int;
begin
  select * into s from public.subscriptions where id = (p->>'subscription_id')::uuid;
  if s.id is not null then
    v_days := coalesce((app.center_setting(s.studio_id, 'upgrade_block_days') #>> '{}')::int, 0);
    if v_days > 0 and app.today(s.studio_id) - s.start_date > v_days then
      raise exception 'Upgrades are allowed only in the first % days of a plan (Fitness Center Settings › Block Membership Upgrade). This plan started on %.',
        v_days, to_char(s.start_date, 'FMDD Mon YYYY');
    end if;
  end if;
  return app.change_plan(p, 'upgrade');
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. The door. "Deactivate Member From Device On Expiry / On Balance" (Fitness Center Settings) work together with the
--    Biometric Settings' own rules: a client is kept out only when both say so. "Allow Expired Members to Check-in/
--    Check Out" (App Permission) lets a client whose plan has ended in by the app's door QR.
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.member_has_access(p_member uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_set jsonb; v_today date;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or m.deleted_at is not null then return false; end if;
  select coalesce(settings->'biometric', '{}') into v_set from public.studios where id = m.studio_id;
  v_today := app.today(m.studio_id);
  -- a running membership (PT plans count when "Personal training filter" allows them)
  if not exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and (s.kind = 'gym' or (s.kind = 'pt' and coalesce((v_set->>'allow_pt_access')::boolean, true)))
                   and app.subscription_state(s) in ('active', 'frozen')) then
    return not (coalesce((v_set->>'block_users_expired')::boolean, true) and app.center_on(m.studio_id, 'bio_deactivate_on_expiry'));
  end if;
  if coalesce((v_set->>'block_users_freeze')::boolean, false) and not exists (
       select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
         and app.subscription_state(s) = 'active') then
    return false;
  end if;
  if coalesce((v_set->>'block_users_balance')::boolean, false) and app.center_on(m.studio_id, 'bio_deactivate_on_balance') and exists (
       select 1 from public.subscription_overview o where o.member_id = m.id and o.balance_amount > 0
         and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')) then
    return false;
  end if;
  return true;
end $$;

create or replace function app.member_app_access(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.member_has_access(p_member)
    or (app.app_on(m.studio_id, 'allow_expired_checkin', false)
        and exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'))
  from public.members m where m.id = p_member;
$$;

do $do$
declare v_def text;
begin
  select pg_get_functiondef('public.door_check_in(jsonb)'::regprocedure) into v_def;
  if v_def like '%app.member_has_access(m.id)%' then
    execute replace(v_def, 'app.member_has_access(m.id)', 'app.member_app_access(m.id)');
  end if;
  -- "Does Fitness Center Has ESSL Biometric Device: No": the morning check sends nothing to a device.
  select pg_get_functiondef('app.device_access_check(uuid)'::regprocedure) into v_def;
  if v_def not like '%has_essl%' then
    execute regexp_replace(v_def, E'\nbegin\n', E'\nbegin\n  if not app.center_on(p_studio, ''has_essl'') then return 0; end if;\n');
  end if;
end $do$;

-- Email Alerts (Biometric): when a device that was working hasn't been heard from for 30 minutes during the day, one
-- email a day to the alert address (it goes once Gmail is connected in Email Manager).
create or replace function app.device_offline_alerts()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare d record; v_n int := 0; v_to text; v_id uuid;
begin
  for d in select b.*, s.name as studio_name from public.biometric_devices b join public.studios s on s.id = b.studio_id and s.active
           where b.active and b.last_seen_at between now() - interval '2 days' and now() - interval '30 minutes'
             and extract(hour from now() at time zone s.timezone) between 5 and 22 loop
    continue when not app.center_on(d.studio_id, 'bio_email_alert') or not app.center_on(d.studio_id, 'has_essl');
    v_to := nullif(lower(trim(coalesce(app.center_setting(d.studio_id, 'bio_alert_email') #>> '{}', ''))), '');
    continue when v_to is null or v_to !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$';
    insert into public.messages (studio_id, channel, to_name, to_address, subject, body, source, dedupe_key)
    values (d.studio_id, 'email', d.studio_name, v_to, 'The fingerprint device "' || d.name || '" is offline',
      'The fingerprint device "' || d.name || '" (' || d.serial || ') was last heard from at '
      || to_char(d.last_seen_at at time zone 'Asia/Kolkata', 'FMHH12:MI AM, FMDD Mon') || '. Check its power and internet; clients can use the door QR meanwhile.',
      'single', 'device-offline:' || d.id || ':' || app.today(d.studio_id))
    on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing returning id into v_id;
    if v_id is not null then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $$;
revoke all on function app.device_offline_alerts(), app.skip_switched_off_messages() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-device-offline';
      perform cron.schedule('shaan-device-offline', '*/15 * * * *', 'select app.device_offline_alerts()');
    exception when others then raise notice 'Device alerts not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Send Data Export Emails: the Monday business report also goes to these addresses (comma-separated).
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.business_report_extra(p_studio uuid)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_main public.messages; v_to text; v_n int := 0;
begin
  select * into v_main from public.messages where studio_id = p_studio and channel = 'email' and source = 'report' and dedupe_key like 'report:%'
    and dedupe_key not like 'report:%:%' order by created_at desc limit 1;
  if v_main.id is null or v_main.created_at < now() - interval '1 day' then return 0; end if;
  for v_to in select distinct lower(trim(x)) from regexp_split_to_table(coalesce(app.center_setting(p_studio, 'export_emails') #>> '{}', ''), '[,;\s]+') x
              where trim(x) ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' and lower(trim(x)) <> v_main.to_address loop
    insert into public.messages (studio_id, channel, to_name, to_address, subject, body, html, source, dedupe_key)
    values (p_studio, 'email', v_to, v_to, v_main.subject, v_main.body, v_main.html, 'report', v_main.dedupe_key || ':' || v_to)
    on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
create or replace function app.run_business_report_emails()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare s record; v_n int := 0;
begin
  for s in select id from public.studios where active loop
    begin
      if app.business_report_email(s.id) = 'queued' then v_n := v_n + 1; end if;
      perform app.business_report_extra(s.id);
    exception when others then raise notice 'Weekly report for %: %', s.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;
revoke all on function app.business_report_extra(uuid), app.run_business_report_emails() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 5. Cancel/Reject/Delete PT Request Access: when "Only these can cancel" is Yes, only the owner and the team members
--    whose designation is ticked can cancel or delete an appointment (clients still cancel their own).
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.check_appointment_cancel()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_row public.appointments := case when tg_op = 'DELETE' then old else new end; st public.staff;
begin
  if tg_op = 'UPDATE' and (new.status is not distinct from old.status or new.status <> 'cancelled') then return new; end if;
  if not app.center_on(v_row.studio_id, 'pt_request_cancel_only', false) then return case when tg_op = 'DELETE' then old else new end; end if;
  select * into st from public.staff where id = app.my_staff_id(v_row.studio_id);
  if st.id is null or st.role = 'owner' then return case when tg_op = 'DELETE' then old else new end; end if;
  if not (coalesce(st.employee_type, '') = any (coalesce(array(select jsonb_array_elements_text(app.center_setting(v_row.studio_id, 'pt_cancel_access'))), '{}'))
          or coalesce(st.designation, '') = any (coalesce(array(select jsonb_array_elements_text(app.center_setting(v_row.studio_id, 'pt_cancel_access'))), '{}'))) then
    raise exception 'Only % can cancel or delete appointments (Fitness Center Settings › Cancel/Reject/Delete PT Request Access)',
      coalesce((select string_agg(x, ', ') from jsonb_array_elements_text(app.center_setting(v_row.studio_id, 'pt_cancel_access')) x), 'the owner');
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
drop trigger if exists appointments_cancel_access on public.appointments;
create trigger appointments_cancel_access before update of status or delete on public.appointments
  for each row execute function app.check_appointment_cancel();

-- ---------------------------------------------------------------------------------------------------------------------
-- 6. Push Notification to all Coaches: the coaches get a notice in the coach app for each event ticked.
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.coach_notices (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  staff_id uuid not null references public.staff(id) on delete cascade,
  kind text not null check (kind in ('CLASSBOOKED', 'CLASSCANCELLED', 'WAITINGLIST', 'FREEZED', 'MAKEPAY')),
  member_id uuid references public.members(id) on delete cascade,
  title text not null,
  body text,
  link text,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists coach_notices_staff_idx on public.coach_notices (staff_id, created_at desc);
alter table public.coach_notices enable row level security;
drop policy if exists coach_notices_own on public.coach_notices;
create policy coach_notices_own on public.coach_notices for select to authenticated using (staff_id in (select app.my_staff_ids()));
drop policy if exists coach_notices_read on public.coach_notices;
create policy coach_notices_read on public.coach_notices for update to authenticated using (staff_id in (select app.my_staff_ids())) with check (staff_id in (select app.my_staff_ids()));
grant select, update (read_at) on public.coach_notices to authenticated;

create or replace function app.notify_coaches(p_studio uuid, p_kind text, p_member uuid, p_title text, p_body text, p_link text)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_n int;
begin
  if not (app.center_setting(p_studio, 'push_to_coaches') ? p_kind) then return 0; end if;
  insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
  select p_studio, s.id, p_kind, p_member, p_title, p_body, p_link
  from public.staff s where s.studio_id = p_studio and s.role = 'coach' and s.active and s.user_id is not null;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function app.notify_coaches(uuid, text, uuid, text, text, text) from public, anon, authenticated;

create or replace function app.coach_notice_events()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text; v_what text;
begin
  select coalesce(m.full_name, 'A client') into v_name from public.members m where m.id = new.member_id;
  if tg_table_name = 'class_bookings' then
    select coalesce(b.name, 'a class') || ' on ' || to_char(new.class_date, 'FMDy FMDD Mon') into v_what from public.batches b where b.id = new.batch_id;
    if tg_op = 'INSERT' and new.deleted_at is null then
      perform app.notify_coaches(new.studio_id, case when new.status = 'waiting' then 'WAITINGLIST' else 'CLASSBOOKED' end, new.member_id,
        case when new.status = 'waiting' then v_name || ' is on the waiting list' else v_name || ' booked a class' end, v_what, '/classes');
    elsif tg_op = 'UPDATE' and new.cancelled_at is not null and old.cancelled_at is null then
      perform app.notify_coaches(new.studio_id, 'CLASSCANCELLED', new.member_id, v_name || ' cancelled a class', v_what, '/classes');
    end if;
  elsif tg_table_name = 'freezes' and tg_op = 'INSERT' then
    perform app.notify_coaches(new.studio_id, 'FREEZED', new.member_id, v_name || ' froze their plan',
      new.days || ' days from ' || to_char(new.start_date, 'FMDD Mon') || case when new.status = 'requested' then ' (asked in the app)' else '' end, '/clients/' || new.member_id);
  elsif tg_table_name = 'payments' and tg_op = 'INSERT' and new.kind = 'payment' and new.added_by is null and new.status = 'paid' then
    perform app.notify_coaches(new.studio_id, 'MAKEPAY', new.member_id, v_name || ' paid in the app', '₹' || to_char(new.amount, 'FM99,99,99,990'), '/clients/' || new.member_id);
  end if;
  return null;
end $$;
drop trigger if exists class_bookings_coach_notice on public.class_bookings;
create trigger class_bookings_coach_notice after insert or update of cancelled_at on public.class_bookings for each row execute function app.coach_notice_events();
drop trigger if exists freezes_coach_notice on public.freezes;
create trigger freezes_coach_notice after insert on public.freezes for each row execute function app.coach_notice_events();
drop trigger if exists payments_coach_notice on public.payments;
create trigger payments_coach_notice after insert on public.payments for each row execute function app.coach_notice_events();

-- ---------------------------------------------------------------------------------------------------------------------
-- 7. Customer and Trainer Prefix Name (App Permission): new client and trainer codes start with them.
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.next_code(p_studio uuid, p_kind text, p_date date default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v_cfg jsonb; v_key text; v_d date; v_code text; v_tries int := 0; v_prefix text;
begin
  select coalesce(s.settings->p_kind, '{}'::jsonb) into v_cfg from public.studios s where s.id = p_studio;
  v_prefix := case p_kind when 'member_code' then app.app_setting(p_studio, 'customer_prefix_name') #>> '{}'
                          when 'trainer_code' then app.app_setting(p_studio, 'trainer_prefix_name') #>> '{}' end;
  if nullif(trim(coalesce(v_prefix, '')), '') is not null then v_cfg := v_cfg || jsonb_build_object('prefix', trim(v_prefix)); end if;
  v_d = coalesce(p_date, app.today(p_studio));
  v_key = p_kind || case v_cfg->>'restart'
    when 'year' then ':' || to_char(v_d, 'YYYY')
    when 'financial_year' then ':FY' || to_char(v_d - interval '3 months', 'YYYY')
    when 'month' then ':' || to_char(v_d, 'YYYY-MM')
    else '' end;
  loop
    v_code := app.format_number(v_cfg, app.next_counter(p_studio, v_key, coalesce((v_cfg->>'start')::bigint, 1)));
    exit when not app.code_taken(p_studio, p_kind, v_code);
    v_tries := v_tries + 1;
    if v_tries >= 100000 then raise exception 'No free % number left in this series: change its numbering in Settings', p_kind; end if;
  end loop;
  return v_code;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 8. Glucose Tracker (App Permission): blood sugar on the Track page, fasting and two hours after a meal (mg/dL).
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.daily_logs add column if not exists glucose_fasting smallint check (glucose_fasting is null or glucose_fasting between 20 and 600);
alter table public.daily_logs add column if not exists glucose_after smallint check (glucose_after is null or glucose_after between 20 and 600);

-- ---------------------------------------------------------------------------------------------------------------------
-- 9. Hide Pincode (App Permission): the client's details don't ask for a PIN code or postcode (one given is still kept).
-- ---------------------------------------------------------------------------------------------------------------------
do $do$
declare v_def text;
begin
  select pg_get_functiondef('app.details_missing(public.members)'::regprocedure) into v_def;
  if v_def not like '%hide_pincode%' then
    execute replace(v_def, 'not app.postcode_ok(m.pincode, m.country)', 'not (app.app_on(m.studio_id, ''hide_pincode'', false) or app.postcode_ok(m.pincode, m.country))');
  end if;
  select pg_get_functiondef('public.save_my_details(jsonb)'::regprocedure) into v_def;
  if v_def not like '%hide_pincode%' then
    execute replace(v_def, 'if not app.postcode_ok(trim(coalesce(p->>''pincode'', '''')), v_country) then',
      'if not app.app_on(m.studio_id, ''hide_pincode'', false) and not app.postcode_ok(trim(coalesce(p->>''pincode'', '''')), v_country) then');
  end if;
end $do$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 10. Show Terms And Condition in Customer App (After Login): the client agrees once; the date is kept.
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.members add column if not exists terms_agreed_at timestamptz;
create or replace function public.agree_terms()
returns timestamptz language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member(null); v_at timestamptz := now();
begin
  if m.id is null then raise exception 'Sign in with your own account'; end if;
  update public.members set terms_agreed_at = v_at where id = m.id;
  return v_at;
end $$;
create or replace function public.my_terms_agreed()
returns timestamptz language sql stable security definer set search_path = '' as $$ select (app.my_member(null)).terms_agreed_at $$;
revoke all on function public.agree_terms(), public.my_terms_agreed() from public, anon;
grant execute on function public.agree_terms(), public.my_terms_agreed() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 11. Enable Cardio Analysis (App Permission and Fitness Center): cardio minutes a week on My analysis, from the cardio
--     the client ticked as done in their plan (timed moves and cardio exercises).
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.cardio_analysis(p_member uuid default null, p_weeks int default 8)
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
  return (
    select coalesce(jsonb_agg(jsonb_build_object('week', w.wk, 'minutes', coalesce(c.mins, 0)) order by w.wk), '[]'::jsonb)
    from (select g::date as wk from generate_series(v_from, v_today, interval '7 days') g) w
    left join (
      select date_trunc('week', l.date)::date as wk,
             round(sum(coalesce(l.sets_done, i.sets, 1) * coalesce(i.time, 0) * case i.time_unit when 'hours' then 60 when 'mins' then 1 else 1 / 60.0 end))::int as mins
      from public.workout_logs l join public.workout_plan_items i on i.id = l.item_id
      where l.member_id = v_member and l.date between v_from and v_today and coalesce(i.time, 0) > 0
        and (i.time_unit in ('mins', 'hours') or lower(coalesce(i.exercise_type, '') || ' ' || coalesce(i.body_part, '')) like '%cardio%')
      group by 1) c on c.wk = w.wk);
end $$;
revoke all on function public.cardio_analysis(uuid, int) from public, anon;
grant execute on function public.cardio_analysis(uuid, int) to authenticated;
$u20261223000100$;
  insert into app.schema_migrations (version) values ('20261223000100_switches');
end $bu20261223000100$;

-- ===== 20261223000101_ydl_history =====
do $bu20261223000101$ begin
  if exists (select 1 from app.schema_migrations where version = '20261223000101_ydl_history') then raise notice 'already has 20261223000101_ydl_history'; return; end if;
  execute $u20261223000101$
-- Part 83 (2): YDL's history registers come over as they were (deleted, cancelled, transferred, upgraded and
-- downgraded plans, trials, feedback), each row with YDL's own columns, linked to the client where the code or mobile
-- matches. Their effect on bills and balances came over already; this keeps the record. Filled by the YDL history paste.
create table if not exists public.ydl_history (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  register text not null check (register in ('deleted', 'cancelled', 'transfer', 'upgrade', 'downgrade', 'trial', 'feedback', 'writeoff', 'freeze', 'extension')),
  ydl_ref text not null,
  member_id uuid references public.members(id) on delete set null,
  client text,
  cols jsonb not null check (jsonb_typeof(cols) = 'object'),
  happened_on date,
  created_at timestamptz not null default now(),
  unique (studio_id, register, ydl_ref)
);
create index if not exists ydl_history_member_idx on public.ydl_history (member_id) where member_id is not null;
alter table public.ydl_history enable row level security;
drop policy if exists ydl_history_read on public.ydl_history;
create policy ydl_history_read on public.ydl_history for select to authenticated using (studio_id in (select app.desk_studios()));
grant select on public.ydl_history to authenticated;
$u20261223000101$;
  insert into app.schema_migrations (version) values ('20261223000101_ydl_history');
end $bu20261223000101$;

-- ===== 20261224000102_member_facts =====
do $bu20261224000102$ begin
  if exists (select 1 from app.schema_migrations where version = '20261224000102_member_facts') then raise notice 'already has 20261224000102_member_facts'; return; end if;
  execute $u20261224000102$
-- Part 84: the members list, the dashboard and every client list load fast. Each client's plan status, current plan,
-- check-ins and follow-ups were worked out again for all 2,000+ clients on every page load (and four times over for
-- the totals), which on the live database ran past its time limit. Now they are kept in member_facts, brought up to
-- date the moment a plan, freeze, check-in or follow-up changes, and each new day by the hourly job.

-- How a client's facts are worked out (the old member_overview's own rules, unchanged).
create or replace view app.member_facts_calc as
 SELECT m.id AS member_id,
    m.studio_id,
        CASE
            WHEN sub.any_active THEN 'active'::text
            WHEN sub.any_pending THEN 'pending'::text
            WHEN COALESCE(sub.n, 0::bigint) > 0 THEN 'inactive'::text
            ELSE 'none'::text
        END AS live_status,
    cur.id AS current_subscription_id,
    cur.plan_id AS current_plan_id,
    cur.plan_name AS current_plan_name,
    cur.service_ids AS current_service_ids,
    cur.start_date AS current_start_date,
    cur.end_date AS current_end_date,
    COALESCE(sub.n, 0::bigint) AS subscription_count,
    COALESCE(sub.had_trial, false) AS had_trial,
    COALESCE(sub.on_trial, false) AS on_trial,
    att.last_check_in,
    COALESCE(att.total, 0::bigint) AS checkins_total,
    COALESCE(att.now_in, false) AS checked_in_now,
    fu.last_note AS last_follow_up_note,
    fu.last_at AS last_follow_up_at,
    fu.next_due AS next_follow_up_at,
    app.today(m.studio_id) AS computed_on,
    now() AS computed_at
   FROM public.members m
     LEFT JOIN public.staff ab ON ab.id = m.added_by
     LEFT JOIN public.staff tr ON tr.id = m.trainer_id
     LEFT JOIN LATERAL ( SELECT count(*) FILTER (WHERE z.kind = ANY (ARRAY['gym'::text, 'pt'::text])) AS n,
            bool_or((z.kind = ANY (ARRAY['gym'::text, 'pt'::text])) AND (z.st = ANY (ARRAY['active'::text, 'frozen'::text]))) AS any_active,
            bool_or((z.kind = ANY (ARRAY['gym'::text, 'pt'::text])) AND z.st = 'pending'::text) AS any_pending,
            bool_or(z.kind = 'trial'::text) AS had_trial,
            bool_or(z.kind = 'trial'::text AND (z.st = ANY (ARRAY['active'::text, 'pending'::text, 'frozen'::text]))) AS on_trial
           FROM ( SELECT s.kind,
                    app.subscription_state(s.*) AS st
                   FROM public.subscriptions s
                  WHERE s.member_id = m.id AND s.deleted_at IS NULL AND s.cancelled_at IS NULL) z) sub ON true
     LEFT JOIN LATERAL ( SELECT s.id,
            s.plan_id,
            p.name AS plan_name,
            p.service_ids,
            s.start_date,
            s.end_date
           FROM public.subscriptions s
             JOIN public.plans p ON p.id = s.plan_id
          WHERE s.member_id = m.id AND s.deleted_at IS NULL AND s.cancelled_at IS NULL AND s.status = 'live'::text AND (s.kind = ANY (ARRAY['gym'::text, 'pt'::text]))
          ORDER BY (app.today(s.studio_id) >= s.start_date AND app.today(s.studio_id) <= s.end_date) DESC, s.end_date DESC
         LIMIT 1) cur ON true
     LEFT JOIN LATERAL ( SELECT max(a.check_in) AS last_check_in,
            count(*) FILTER (WHERE a.status = 'present'::text) AS total,
            bool_or(a.date = app.today(a.studio_id) AND a.status = 'present'::text AND a.check_out IS NULL) AS now_in
           FROM public.attendance a
          WHERE a.member_id = m.id) att ON true
     LEFT JOIN LATERAL ( SELECT ( SELECT COALESCE(f.response_note, f.notes) AS "coalesce"
                   FROM public.follow_ups f
                  WHERE f.member_id = m.id
                  ORDER BY (COALESCE(f.responded_at, f.created_at)) DESC
                 LIMIT 1) AS last_note,
            ( SELECT max(COALESCE(f.responded_at, f.created_at)) AS max
                   FROM public.follow_ups f
                  WHERE f.member_id = m.id) AS last_at,
            ( SELECT min(f.due_at) AS min
                   FROM public.follow_ups f
                  WHERE f.member_id = m.id AND f.status = 'open'::text) AS next_due) fu ON true
  WHERE m.deleted_at IS NULL;

create table if not exists public.member_facts as select * from app.member_facts_calc with no data;
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'public.member_facts'::regclass and contype = 'p') then
    alter table public.member_facts add primary key (member_id);
  end if;
end $$;
create index if not exists member_facts_day_idx on public.member_facts (computed_on);
alter table public.member_facts enable row level security;
drop policy if exists member_facts_read on public.member_facts;
create policy member_facts_read on public.member_facts for select to authenticated
  using (studio_id in (select app.staff_studios()) or member_id in (select app.my_member_ids()));
grant select on public.member_facts to authenticated;
revoke all on app.member_facts_calc from public, anon, authenticated;

create or replace function app.refresh_member_facts(p_ids uuid[])
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_n int;
begin
  if p_ids is null or cardinality(p_ids) = 0 then return 0; end if;
  -- A client deleted (or moved away) has no facts.
  delete from public.member_facts f where f.member_id = any (p_ids)
    and not exists (select 1 from public.members m where m.id = f.member_id and m.deleted_at is null);
  insert into public.member_facts select * from app.member_facts_calc c where c.member_id = any (p_ids)
  on conflict (member_id) do update set (studio_id, live_status, current_subscription_id, current_plan_id, current_plan_name, current_service_ids,
    current_start_date, current_end_date, subscription_count, had_trial, on_trial, last_check_in, checkins_total, checked_in_now,
    last_follow_up_note, last_follow_up_at, next_follow_up_at, computed_on, computed_at)
  = (excluded.studio_id, excluded.live_status, excluded.current_subscription_id, excluded.current_plan_id, excluded.current_plan_name, excluded.current_service_ids,
    excluded.current_start_date, excluded.current_end_date, excluded.subscription_count, excluded.had_trial, excluded.on_trial, excluded.last_check_in,
    excluded.checkins_total, excluded.checked_in_now, excluded.last_follow_up_note, excluded.last_follow_up_at, excluded.next_follow_up_at,
    excluded.computed_on, excluded.computed_at);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- A new day (plans start, end and unfreeze by the date): the facts not worked out today, a batch at a time.
create or replace function app.refresh_stale_member_facts(p_limit int default 5000)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_ids uuid[];
begin
  select array_agg(m.id) into v_ids from (
    select m.id from public.members m left join public.member_facts f on f.member_id = m.id
    where m.deleted_at is null and (f.member_id is null or f.computed_on < app.today(m.studio_id)) limit p_limit) m;
  return app.refresh_member_facts(v_ids);
end $$;
revoke all on function app.refresh_member_facts(uuid[]), app.refresh_stale_member_facts(int) from public, anon, authenticated;

-- Kept up to date by the changes themselves (once per statement, so an import of thousands of rows is one refresh).
create or replace function app.member_facts_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_ids uuid[];
begin
  if tg_table_name = 'plans' then
    select array_agg(distinct f.member_id) into v_ids from public.member_facts f where f.current_plan_id in (select id from new_rows);
  elsif tg_op = 'DELETE' then
    select array_agg(distinct member_id) into v_ids from old_rows where member_id is not null;
  elsif tg_op = 'UPDATE' then
    select array_agg(distinct x) into v_ids from (select member_id as x from new_rows union select member_id from old_rows) z where x is not null;
  else
    select array_agg(distinct member_id) into v_ids from new_rows where member_id is not null;
  end if;
  perform app.refresh_member_facts(v_ids);
  return null;
end $$;
create or replace function app.member_facts_new_member()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.refresh_member_facts((select array_agg(id) from new_rows));
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['subscriptions', 'freezes', 'attendance', 'follow_ups'] loop
    execute format('drop trigger if exists %I on public.%I', t || '_facts_ins', t);
    execute format('drop trigger if exists %I on public.%I', t || '_facts_upd', t);
    execute format('drop trigger if exists %I on public.%I', t || '_facts_del', t);
    execute format('create trigger %I after insert on public.%I referencing new table as new_rows for each statement execute function app.member_facts_changed()', t || '_facts_ins', t);
    execute format('create trigger %I after update on public.%I referencing new table as new_rows old table as old_rows for each statement execute function app.member_facts_changed()', t || '_facts_upd', t);
    execute format('create trigger %I after delete on public.%I referencing old table as old_rows for each statement execute function app.member_facts_changed()', t || '_facts_del', t);
  end loop;
end $$;
drop trigger if exists plans_facts_upd on public.plans;
create trigger plans_facts_upd after update on public.plans referencing new table as new_rows for each statement execute function app.member_facts_changed();
drop trigger if exists members_facts_ins on public.members;
create trigger members_facts_ins after insert on public.members referencing new table as new_rows for each statement execute function app.member_facts_new_member();
-- A client deleted, brought back or moved to another studio.
create or replace function app.member_facts_member_moved()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.refresh_member_facts((select array_agg(n.id) from new_rows n join old_rows o on o.id = n.id
    where n.deleted_at is distinct from o.deleted_at or n.studio_id is distinct from o.studio_id));
  return null;
end $$;
drop trigger if exists members_facts_upd on public.members;
create trigger members_facts_upd after update on public.members referencing new table as new_rows old table as old_rows for each statement execute function app.member_facts_member_moved();
delete from public.member_facts f where not exists (select 1 from public.members m where m.id = f.member_id and m.deleted_at is null);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'member_facts_member_fk') then
    alter table public.member_facts add constraint member_facts_member_fk foreign key (member_id) references public.members(id) on delete cascade;
  end if;
end $$;

-- Every hour: any facts from an earlier day (after midnight, plans that started or ended).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-member-facts';
      perform cron.schedule('shaan-member-facts', '2 * * * *', 'select app.refresh_stale_member_facts()');
    exception when others then raise notice 'Member facts not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;

-- Everyone now (about two seconds for 2,000 clients).
select app.refresh_member_facts(array(select id from public.members where deleted_at is null));

-- The members view reads the kept facts: the same columns, in the same order.
create or replace view public.member_overview with (security_invoker = true) as
 SELECT m.id,
    m.studio_id,
    m.user_id,
    m.kind,
    m.enquiry_code,
    m.member_code,
    m.first_name,
    m.last_name,
    m.full_name,
    m.email,
    m.country_code,
    m.phone,
    m.phone_withheld,
    m.alt_country_code,
    m.alt_phone,
    m.guardian_phone,
    m.date_of_birth,
    m.gender,
    m.enquiry_date,
    m.added_by,
    m.ref_no,
    m.trainer_id,
    m.source_promotion,
    m.source_enquiry,
    m.primary_tag,
    m.secondary_tag,
    m.employment_status,
    m.occupation,
    m.referred_by_staff_id,
    m.referred_by_member_id,
    m.third_party_referral,
    m.interested_service_ids,
    m.street1,
    m.street2,
    m.city,
    m.state,
    m.country,
    m.pincode,
    m.emergency_first_name,
    m.emergency_last_name,
    m.emergency_email,
    m.emergency_phone,
    m.emergency_relationship,
    m.notes,
    m.lead_status,
    m.convertibility,
    m.tapped,
    m.level,
    m.photo_url,
    m.preferred_language,
    m.app_installed_at,
    m.biometric_code,
    m.rfid,
    m.active,
    m.converted_at,
    m.joined_on,
    m.deleted_at,
    m.deleted_by,
    m.created_at,
    m.updated_at,
    COALESCE(m.member_code, m.enquiry_code) AS client_code,
    ab.full_name AS added_by_name,
    tr.full_name AS trainer_name,
    tr.staff_code AS trainer_code,
        CASE
            WHEN m.date_of_birth IS NULL THEN NULL::integer
            ELSE EXTRACT(year FROM age(app.today(m.studio_id)::timestamp with time zone, m.date_of_birth::timestamp with time zone))::integer
        END AS age,
    to_char(m.date_of_birth::timestamp with time zone, 'MM-DD'::text) AS birthday_md,
    to_char(m.joined_on::timestamp with time zone, 'MM-DD'::text) AS anniversary_md,
    COALESCE(f.live_status, 'none'::text) AS live_status,
    f.current_subscription_id,
    f.current_plan_id,
    f.current_plan_name,
    f.current_service_ids,
    f.current_start_date,
    f.current_end_date,
    COALESCE(f.subscription_count, 0::bigint) AS subscription_count,
    COALESCE(f.had_trial, false) AS had_trial,
    COALESCE(f.on_trial, false) AS on_trial,
    f.last_check_in,
    COALESCE(f.checkins_total, 0::bigint) AS checkins_total,
    COALESCE(f.checked_in_now, false) AS checked_in_now,
    f.last_follow_up_note,
    f.last_follow_up_at,
    f.next_follow_up_at,
    m.user_id IS NOT NULL OR m.app_installed_at IS NOT NULL AS has_app
   FROM public.members m
     LEFT JOIN public.staff ab ON ab.id = m.added_by
     LEFT JOIN public.staff tr ON tr.id = m.trainer_id
     LEFT JOIN public.member_facts f ON f.member_id = m.id
  WHERE m.deleted_at IS NULL;
-- The studio's date, worked out once per request instead of once per row: a dashboard asked for it 35,000 times.
create or replace function app.today(p_studio uuid)
returns date language plpgsql stable security definer set search_path = '' as $$
declare v_key text := 'sf.today_' || coalesce(replace(p_studio::text, '-', ''), 'none'); v text; v_d date;
begin
  v := current_setting(v_key, true);
  if v is not null and v <> '' then return v::date; end if;
  v_d := (now() at time zone coalesce((select s.timezone from public.studios s where s.id = p_studio), 'Asia/Kolkata'))::date;
  perform set_config(v_key, v_d::text, true);
  return v_d;
end $$;
$u20261224000102$;
  insert into app.schema_migrations (version) values ('20261224000102_member_facts');
end $bu20261224000102$;

-- ===== 20261224000103_online_training =====
do $bu20261224000103$ begin
  if exists (select 1 from app.schema_migrations where version = '20261224000103_online_training') then raise notice 'already has 20261224000103_online_training'; return; end if;
  execute $u20261224000103$
-- Part 84 (2): online training. Packages the gym sells to clients anywhere (a coach, plans made for them, a check-in each
-- week, video calls, chat), bought in the app or given at the desk; the coach answers each check-in; the dashboard has
-- the clients, the check-ins and the packages in one place.

create table if not exists public.online_packages (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) between 2 and 80),
  summary text check (summary is null or length(summary) <= 600),
  weeks int not null check (weeks between 1 and 104),
  includes text[] not null default '{}' check (cardinality(includes) <= 12),
  calls_per_month int not null default 0 check (calls_per_month between 0 and 30),
  checkin_days int not null default 7 check (checkin_days in (7, 14)),
  -- The price in each currency the gym sells in: {"INR": 4999, "USD": 79}. A client abroad pays in their own currency
  -- when it's set, else in US dollars.
  prices jsonb not null default '{}'::jsonb check (jsonb_typeof(prices) = 'object'),
  active boolean not null default true,
  sort int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists online_packages_studio_idx on public.online_packages (studio_id, active, sort);

create table if not exists public.online_clients (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  package_id uuid references public.online_packages(id) on delete set null,
  package_name text not null,
  weeks int not null check (weeks between 1 and 104),
  coach_id uuid references public.staff(id) on delete set null,
  status text not null default 'pending' check (status in ('pending', 'requested', 'active', 'paused', 'ended', 'cancelled')),
  start_date date,
  end_date date,
  amount numeric(12, 2),
  currency text not null default 'INR' check (currency ~ '^[A-Z]{3}$'),
  method text check (method is null or method in ('razorpay', 'cash', 'upi', 'card', 'bank', 'free')),
  rzp_order_id text,
  rzp_payment_id text,
  paid_at timestamptz,
  checkin_weekday smallint check (checkin_weekday is null or checkin_weekday between 1 and 7),
  call_link text check (call_link is null or call_link ~ '^https://'),
  notes text check (notes is null or length(notes) <= 2000),
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists online_clients_studio_idx on public.online_clients (studio_id, status);
create index if not exists online_clients_member_idx on public.online_clients (member_id, created_at desc);
create index if not exists online_clients_coach_idx on public.online_clients (coach_id) where coach_id is not null;

create table if not exists public.online_checkins (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  online_client_id uuid not null references public.online_clients(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  week_no int not null,
  checked_on date not null,
  weight numeric(5, 1) check (weight is null or weight between 20 and 400),
  waist numeric(5, 1) check (waist is null or waist between 30 and 250),
  sleep_hours numeric(3, 1) check (sleep_hours is null or sleep_hours between 0 and 16),
  energy smallint check (energy is null or energy between 1 and 5),
  workouts_done smallint check (workouts_done is null or workouts_done between 0 and 14),
  diet_score smallint check (diet_score is null or diet_score between 1 and 5),
  wins text check (wins is null or length(wins) <= 1000),
  struggles text check (struggles is null or length(struggles) <= 1000),
  question text check (question is null or length(question) <= 1000),
  coach_reply text check (coach_reply is null or length(coach_reply) <= 2000),
  replied_at timestamptz,
  replied_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (online_client_id, checked_on)
);
create index if not exists online_checkins_client_idx on public.online_checkins (online_client_id, checked_on desc);
create index if not exists online_checkins_open_idx on public.online_checkins (studio_id, created_at desc) where replied_at is null;

alter table public.online_packages enable row level security;
alter table public.online_clients enable row level security;
alter table public.online_checkins enable row level security;
drop policy if exists online_packages_read on public.online_packages;
create policy online_packages_read on public.online_packages for select to authenticated
  using (studio_id in (select app.staff_studios()) or (active and studio_id in (select m.studio_id from public.members m where m.id in (select app.my_member_ids()))));
drop policy if exists online_packages_desk on public.online_packages;
create policy online_packages_desk on public.online_packages for all to authenticated
  using (studio_id in (select app.desk_studios())) with check (studio_id in (select app.desk_studios()));
drop policy if exists online_clients_read on public.online_clients;
create policy online_clients_read on public.online_clients for select to authenticated
  using (studio_id in (select app.desk_studios()) or coach_id in (select app.my_staff_ids()) or member_id in (select app.my_member_ids()));
drop policy if exists online_checkins_read on public.online_checkins;
create policy online_checkins_read on public.online_checkins for select to authenticated
  using (studio_id in (select app.desk_studios()) or member_id in (select app.my_member_ids())
         or online_client_id in (select c.id from public.online_clients c where c.coach_id in (select app.my_staff_ids())));
grant select, insert, update, delete on public.online_packages to authenticated;
grant select on public.online_clients, public.online_checkins to authenticated;

-- The coach hears of new clients and check-ins (on the coach home, "For you").
alter table public.coach_notices drop constraint if exists coach_notices_kind_check;
alter table public.coach_notices add constraint coach_notices_kind_check
  check (kind in ('CLASSBOOKED', 'CLASSCANCELLED', 'WAITINGLIST', 'FREEZED', 'MAKEPAY', 'ONLINEJOIN', 'ONLINECHECKIN'));

-- The owner asked for online training (24 Dec), so the app's switch for it goes on with the first packages.
update public.studios s set settings = jsonb_set(coalesce(s.settings, '{}'::jsonb), '{app}', coalesce(s.settings->'app', '{}'::jsonb) || '{"is_online_training": true}'::jsonb, true)
where s.active and not exists (select 1 from public.online_packages p where p.studio_id = s.id);

-- Packages to start with, with no price: clients can ask about them, and they're sold in the app once the owner sets
-- the prices (Online training › Packages).
insert into public.online_packages (studio_id, name, summary, weeks, includes, calls_per_month, prices, sort)
select s.id, x.name, x.summary, x.weeks, x.includes, x.calls, x.prices, x.sort
from public.studios s
cross join (values
  ('Online Coaching · 4 weeks', 'Coach Sabir and the team train you wherever you are: a workout and a diet made for you, changed every week from your check-in.', 4,
   array['Workout plan made for you', 'Diet plan made for you', 'A check-in with your coach every week', 'A video call every 2 weeks', 'Chat with your coach'], 2,
   '{}'::jsonb, 1),
  ('Online Coaching · 12 weeks', 'Three months of coaching wherever you are, with a video call every week and a full review each month.', 12,
   array['Workout plan made for you', 'Diet plan made for you', 'A check-in with your coach every week', 'A video call every week', 'Chat with your coach', 'A full review every 4 weeks'], 4,
   '{}'::jsonb, 2)
) as x(name, summary, weeks, includes, calls, prices, sort)
where s.active and not exists (select 1 from public.online_packages p where p.studio_id = s.id);

-- Online training is coaching: the client gets everything coaching opens in the app.
create or replace function app.member_tier(p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and app.coaching_plan(p, s.kind))
      or exists (select 1 from public.subscriptions s where s.member_id = p_member and s.plan_id is null and s.kind = 'pt' and s.deleted_at is null
                   and s.cancelled_at is null and s.status = 'live' and app.subscription_state(s) in ('active', 'frozen'))
      or exists (select 1 from public.member_workouts w where w.member_id = p_member and w.active and w.assigned_by is not null and w.expires_on >= current_date)
      or exists (select 1 from public.member_diets d where d.member_id = p_member and d.active and d.assigned_by is not null and d.expires_on >= current_date)
      or exists (select 1 from public.online_clients o where o.member_id = p_member and o.status in ('active', 'paused') and coalesce(o.end_date, current_date) >= current_date)
      then 'coaching'
    when app.premium_until(p_member) is not null
      or exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and p.app_level = 'premium')
      then 'premium'
    else 'basic' end
$$;

-- The price of a package for a client: their own currency when the package has it, else US dollars, else rupees.
create or replace function app.online_price(p public.online_packages, p_currency text)
returns jsonb language sql stable set search_path = '' as $$
  select case
    when (p.prices->>coalesce(p_currency, 'INR')) is not null then jsonb_build_object('currency', coalesce(p_currency, 'INR'), 'amount', (p.prices->>coalesce(p_currency, 'INR'))::numeric)
    when coalesce(p_currency, 'INR') <> 'INR' and (p.prices->>'USD') is not null then jsonb_build_object('currency', 'USD', 'amount', (p.prices->>'USD')::numeric)
    when coalesce(p_currency, 'INR') = 'INR' or (p.prices->>'INR') is not null then jsonb_build_object('currency', 'INR', 'amount', (p.prices->>'INR')::numeric)
  end;
$$;

-- What the client sees: the packages with their price, and their own online training if they have it.
create or replace function public.online_offer()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_cur text; c public.online_clients;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  v_cur := coalesce(app.premium_offer(m.studio_id, coalesce(m.app_country, 'IN'))->>'currency', 'INR');
  select * into c from public.online_clients where member_id = m.id and status in ('active', 'paused', 'requested', 'pending')
    order by (status = 'active') desc, (status = 'paused') desc, created_at desc limit 1;
  return jsonb_build_object(
    'packages', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'summary', p.summary, 'weeks', p.weeks, 'includes', p.includes,
        'calls_per_month', p.calls_per_month, 'price', app.online_price(p, v_cur)) order by p.sort, p.weeks)
      from public.online_packages p where p.studio_id = m.studio_id and p.active), '[]'::jsonb),
    'pay_ready', app.pay_ready(m.studio_id),
    'mine', case when c.id is null then null else jsonb_build_object('id', c.id, 'package', c.package_name, 'weeks', c.weeks, 'status', c.status,
      'start_date', c.start_date, 'end_date', c.end_date, 'call_link', c.call_link, 'checkin_weekday', c.checkin_weekday,
      'week_no', case when c.start_date is null then null else greatest(1, (app.today(c.studio_id) - c.start_date) / 7 + 1) end,
      'coach', (select jsonb_build_object('name', s.full_name, 'photo', s.photo_url) from public.staff s where s.id = c.coach_id),
      'checked_this_week', exists (select 1 from public.online_checkins k where k.online_client_id = c.id and k.checked_on > app.today(c.studio_id) - 6),
      'checkins', coalesce((select jsonb_agg(to_jsonb(k) - 'studio_id' order by k.checked_on desc) from (
          select * from public.online_checkins k where k.online_client_id = c.id order by k.checked_on desc limit 8) k), '[]'::jsonb)) end);
end $$;

-- The client buys a package in the app (Razorpay, as App Premium); without online payment it becomes a request.
create or replace function public.online_start(p_package uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); p public.online_packages; v_price jsonb; c public.online_clients; x jsonb; st public.studios;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  select * into p from public.online_packages where id = p_package and studio_id = m.studio_id and active;
  if p.id is null then raise exception 'Choose a package'; end if;
  if exists (select 1 from public.online_clients where member_id = m.id and status in ('active', 'paused')) then
    raise exception 'You already have online training. Ask your coach to change or renew it.';
  end if;
  if (select count(*) from public.online_clients where member_id = m.id and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'Too many tries. Try again in an hour or message the gym.';
  end if;
  v_price := app.online_price(p, coalesce(app.premium_offer(m.studio_id, coalesce(m.app_country, 'IN'))->>'currency', 'INR'));
  if exists (select 1 from public.online_clients where member_id = m.id and status = 'requested' and package_id = p.id and created_at > now() - interval '2 days') then
    return jsonb_build_object('mode', 'request');
  end if;
  insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, amount, currency, created_by)
  values (m.studio_id, m.id, p.id, p.name, p.weeks, 'pending', nullif(v_price->>'amount', '')::numeric, coalesce(v_price->>'currency', 'INR'), (select auth.uid()))
  returning * into c;
  -- No price for them yet, or no online payment: a request the desk calls back about.
  if c.amount is null or c.amount <= 0 or not app.pay_ready(m.studio_id) then
    update public.online_clients set status = 'requested' where id = c.id;
    perform app.add_alert(m.studio_id, 'plan', m.id, 'Online training request: ' || m.full_name,
      m.full_name || coalesce(' (' || m.app_country || ')', '') || ' wants ' || p.name || coalesce(' (' || c.currency || ' ' || c.amount || ')', '')
      || '. Call them to agree the price and take the payment, then Online training › Start it.', '/online', c.id);
    return jsonb_build_object('mode', 'request');
  end if;
  x := app.razorpay(m.studio_id, 'POST', '/orders', jsonb_build_object('amount', round(c.amount * 100)::bigint, 'currency', c.currency,
         'receipt', 'ONL-' || left(replace(c.id::text, '-', ''), 12), 'notes', jsonb_build_object('online', c.id, 'member', m.member_code)));
  if coalesce((x->>'status')::int, 0) not between 200 and 299 or x->'body'->>'id' is null then
    update public.online_clients set status = 'requested' where id = c.id;
    perform app.add_alert(m.studio_id, 'plan', m.id, 'Online training request: ' || m.full_name,
      m.full_name || ' tried to pay for ' || p.name || ' and the payment did not start (' || coalesce(x->'body'->'error'->>'description', 'no answer from Razorpay') || '). Call them.', '/online', c.id);
    return jsonb_build_object('mode', 'request');
  end if;
  update public.online_clients set rzp_order_id = x->'body'->>'id' where id = c.id returning * into c;
  select * into st from public.studios where id = m.studio_id;
  return jsonb_build_object('mode', 'pay', 'token', c.id, 'key', app.booking_settings(m.studio_id)->>'key_id', 'order_id', c.rzp_order_id,
    'amount', round(c.amount * 100)::bigint, 'currency', c.currency, 'name', st.name, 'description', c.package_name,
    'prefill', jsonb_build_object('name', m.full_name, 'email', coalesce(m.email, ''), 'contact', case when coalesce(m.phone, '') <> '' then '+91' || m.phone else '' end));
end $$;

-- Paid: it starts today, the check-in day is today's weekday, the coach and the gym are told.
create or replace function app.online_paid(p_id uuid, p_payment text, p_method text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; v_today date; v_coach uuid; m public.members;
begin
  select * into c from public.online_clients where id = p_id for update;
  if c.id is null or c.status in ('active', 'paused', 'ended') then return; end if;
  select * into m from public.members where id = c.member_id;
  v_today := app.today(c.studio_id);
  v_coach := coalesce(c.coach_id, m.trainer_id, (select s.id from public.staff s where s.studio_id = c.studio_id and s.role = 'coach' and s.active
                                                  and s.user_id is not null order by (s.ydl_code = 'SFT-13633') desc nulls last, s.created_at limit 1));
  update public.online_clients set status = 'active', start_date = coalesce(start_date, v_today), end_date = coalesce(start_date, v_today) + weeks * 7 - 1,
    rzp_payment_id = coalesce(p_payment, rzp_payment_id), paid_at = coalesce(paid_at, now()), method = coalesce(method, p_method),
    checkin_weekday = coalesce(checkin_weekday, extract(isodow from coalesce(start_date, v_today))::smallint), coach_id = v_coach, updated_at = now()
  where id = c.id returning * into c;
  insert into public.notifications (studio_id, member_id, title, body)
  values (c.studio_id, c.member_id, 'Welcome to online training', 'Your ' || c.package_name || ' starts today. Your coach will send your plans; check in every '
          || to_char(c.start_date, 'FMDay') || ' in the app (Online training).');
  if v_coach is not null then
    insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
    values (c.studio_id, v_coach, 'ONLINEJOIN', c.member_id, m.full_name || ' started online training', c.package_name || ' · make their workout and diet', '/coach/clients/' || c.member_id);
  end if;
  perform app.add_alert(c.studio_id, 'plan', c.member_id, 'Online training sold: ' || m.full_name,
    c.package_name || ' · ' || c.currency || ' ' || c.amount || coalesce(' · ' || c.method, ''), '/online', c.id);
end $$;

create or replace function public.online_confirm(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); c public.online_clients; v_secret text;
begin
  select * into c from public.online_clients where id = nullif(p->>'token', '')::uuid and member_id = m.id;
  if c.id is null then raise exception 'We could not find that payment.'; end if;
  if c.status = 'active' then return jsonb_build_object('status', 'active'); end if;
  if c.rzp_order_id is distinct from p->>'order_id' or nullif(p->>'payment_id', '') is null then
    raise exception 'This payment does not match. If money was taken, message the gym with the payment ID.';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = c.studio_id and key = 'razorpay_key_secret';
  if v_secret is null or app.hmac_hex(c.rzp_order_id || '|' || (p->>'payment_id'), v_secret) <> lower(coalesce(p->>'signature', '')) then
    raise exception 'We could not check this payment yet. If money was taken it is safe: your coaching starts within the hour. Payment ID: %', p->>'payment_id';
  end if;
  perform app.online_paid(c.id, p->>'payment_id', 'razorpay');
  return jsonb_build_object('status', 'active');
end $$;

-- Every 15 minutes: a payment the app didn't hear back about (the phone closed), checked with Razorpay.
create or replace function app.online_check_pending()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; x jsonb; v_pay jsonb; v_n int := 0;
begin
  for c in select * from public.online_clients where status = 'pending' and rzp_order_id is not null and created_at > now() - interval '3 days' loop
    begin
      x := app.razorpay(c.studio_id, 'GET', '/orders/' || c.rzp_order_id || '/payments');
      select e into v_pay from jsonb_array_elements(coalesce(x->'body'->'items', '[]'::jsonb)) e where e->>'status' in ('captured', 'authorized') limit 1;
      if v_pay is not null then
        if v_pay->>'status' = 'authorized' then
          perform app.razorpay(c.studio_id, 'POST', '/payments/' || (v_pay->>'id') || '/capture', jsonb_build_object('amount', round(c.amount * 100)::bigint, 'currency', c.currency));
        end if;
        perform app.online_paid(c.id, v_pay->>'id', 'razorpay');
        v_n := v_n + 1;
      end if;
    exception when others then raise notice 'Online payment check %: %', c.id, sqlerrm;
    end;
  end loop;
  update public.online_clients set status = 'cancelled', updated_at = now() where status = 'pending' and created_at < now() - interval '3 days';
  return v_n;
end $$;

-- The desk starts online training for a client (paid at the desk, by UPI, or free), or a request after a call.
create or replace function public.online_enrol(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; pk public.online_packages; c public.online_clients; v_start date;
begin
  select * into m from public.members where id = (p->>'member_id')::uuid and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'You can''t start online training for this client'; end if;
  if coalesce(p->>'method', '') not in ('cash', 'upi', 'card', 'bank', 'free', 'razorpay') then raise exception 'Choose how they paid'; end if;
  if exists (select 1 from public.online_clients where member_id = m.id and status in ('active', 'paused')) then
    raise exception '% already has online training: renew it from their row instead', m.first_name;
  end if;
  select * into pk from public.online_packages where id = (p->>'package_id')::uuid and studio_id = m.studio_id;
  if pk.id is null then raise exception 'Choose a package'; end if;
  v_start := coalesce(nullif(p->>'start_date', '')::date, app.today(m.studio_id));
  select * into c from public.online_clients where member_id = m.id and status = 'requested' order by created_at desc limit 1;
  if c.id is null then
    insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, currency, created_by)
    values (m.studio_id, m.id, pk.id, pk.name, pk.weeks, 'pending', coalesce(nullif(p->>'currency', ''), 'INR'), (select auth.uid())) returning * into c;
  end if;
  update public.online_clients set package_id = pk.id, package_name = pk.name, weeks = pk.weeks, start_date = v_start,
    amount = case when p->>'method' = 'free' then 0 else coalesce(nullif(p->>'amount', '')::numeric, (pk.prices->>'INR')::numeric) end,
    currency = coalesce(nullif(p->>'currency', ''), currency, 'INR'), method = p->>'method',
    coach_id = coalesce(nullif(p->>'coach_id', '')::uuid, coach_id), call_link = coalesce(nullif(trim(coalesce(p->>'call_link', '')), ''), call_link),
    notes = coalesce(nullif(trim(coalesce(p->>'notes', '')), ''), notes)
  where id = c.id;
  perform app.online_paid(c.id, null, p->>'method');
  return c.id;
end $$;

-- The desk or the coach changes it: coach, pause or go on, end, extend, the call link, the check-in day.
create or replace function public.online_update(p_id uuid, p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; v_desk boolean;
begin
  select * into c from public.online_clients where id = p_id;
  if c.id is null then raise exception 'Not found'; end if;
  v_desk := app.is_desk(c.studio_id);
  if not v_desk and not (c.coach_id in (select app.my_staff_ids())) then raise exception 'You can''t change this client''s online training'; end if;
  if p ? 'coach_id' and not v_desk then raise exception 'Only the front desk changes the coach'; end if;
  if p ? 'status' and coalesce(p->>'status', '') not in ('active', 'paused', 'ended', 'cancelled') then raise exception 'Choose active, paused, ended or cancelled'; end if;
  update public.online_clients set
    coach_id = case when p ? 'coach_id' then nullif(p->>'coach_id', '')::uuid else coach_id end,
    status = coalesce(nullif(p->>'status', ''), status),
    end_date = case when p ? 'add_weeks' then coalesce(end_date, app.today(studio_id)) + 7 * greatest(0, least(104, (p->>'add_weeks')::int)) else coalesce(nullif(p->>'end_date', '')::date, end_date) end,
    weeks = case when p ? 'add_weeks' then weeks + greatest(0, least(104, (p->>'add_weeks')::int)) else weeks end,
    call_link = case when p ? 'call_link' then nullif(trim(p->>'call_link'), '') else call_link end,
    checkin_weekday = coalesce(nullif(p->>'checkin_weekday', '')::smallint, checkin_weekday),
    notes = case when p ? 'notes' then nullif(trim(p->>'notes'), '') else notes end,
    updated_at = now()
  where id = c.id;
end $$;

-- The client's weekly check-in.
create or replace function public.online_checkin_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); c public.online_clients; v_id uuid; v_today date;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  select * into c from public.online_clients where member_id = m.id and status = 'active' order by created_at desc limit 1;
  if c.id is null then raise exception 'You don''t have online training running'; end if;
  v_today := app.today(c.studio_id);
  insert into public.online_checkins (studio_id, online_client_id, member_id, week_no, checked_on, weight, waist, sleep_hours, energy, workouts_done, diet_score, wins, struggles, question)
  values (c.studio_id, c.id, m.id, greatest(1, (v_today - c.start_date) / 7 + 1), v_today,
    nullif(p->>'weight', '')::numeric, nullif(p->>'waist', '')::numeric, nullif(p->>'sleep_hours', '')::numeric, nullif(p->>'energy', '')::smallint,
    nullif(p->>'workouts_done', '')::smallint, nullif(p->>'diet_score', '')::smallint,
    nullif(trim(coalesce(p->>'wins', '')), ''), nullif(trim(coalesce(p->>'struggles', '')), ''), nullif(trim(coalesce(p->>'question', '')), ''))
  on conflict (online_client_id, checked_on) do update set weight = excluded.weight, waist = excluded.waist, sleep_hours = excluded.sleep_hours,
    energy = excluded.energy, workouts_done = excluded.workouts_done, diet_score = excluded.diet_score, wins = excluded.wins,
    struggles = excluded.struggles, question = excluded.question
  returning id into v_id;
  if c.coach_id is not null then
    insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
    values (c.studio_id, c.coach_id, 'ONLINECHECKIN', m.id, m.full_name || ' checked in', 'Week ' || greatest(1, (v_today - c.start_date) / 7 + 1) || ' · reply in Online training', '/online/checkins');
  end if;
  return v_id;
end $$;

create or replace function public.online_checkin_reply(p_id uuid, p_text text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare k public.online_checkins; c public.online_clients;
begin
  select * into k from public.online_checkins where id = p_id;
  select * into c from public.online_clients where id = k.online_client_id;
  if k.id is null or not (app.is_desk(k.studio_id) or c.coach_id in (select app.my_staff_ids())) then raise exception 'You can''t answer this check-in'; end if;
  if length(trim(coalesce(p_text, ''))) < 2 then raise exception 'Write your answer'; end if;
  update public.online_checkins set coach_reply = left(trim(p_text), 2000), replied_at = now(), replied_by = app.my_staff_id(k.studio_id) where id = k.id;
  update public.coach_notices set read_at = now() where member_id = k.member_id and kind = 'ONLINECHECKIN' and read_at is null;
  insert into public.notifications (studio_id, member_id, title, body)
  values (k.studio_id, k.member_id, 'Your coach answered your check-in', left(trim(p_text), 300));
end $$;

-- The dashboard and the coach app: the clients and the check-ins waiting for an answer.
create or replace function public.online_board(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_desk boolean := app.is_desk(p_studio); v_mine uuid[]; v_today date := app.today(p_studio);
begin
  if not v_desk and not app.is_staff(p_studio) then raise exception 'Not allowed'; end if;
  v_mine := array(select app.my_staff_ids());
  return jsonb_build_object(
    'clients', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'member_id', c.member_id, 'name', m.full_name, 'phone', m.phone, 'code', coalesce(m.member_code, m.enquiry_code),
        'country', m.app_country, 'package', c.package_name, 'weeks', c.weeks, 'status', c.status, 'start_date', c.start_date, 'end_date', c.end_date,
        'amount', c.amount, 'currency', c.currency, 'method', c.method, 'coach_id', c.coach_id, 'coach', s.full_name, 'call_link', c.call_link,
        'checkin_weekday', c.checkin_weekday, 'notes', c.notes, 'created_at', c.created_at,
        'last_checkin', (select max(k.checked_on) from public.online_checkins k where k.online_client_id = c.id),
        'open', (select count(*) from public.online_checkins k where k.online_client_id = c.id and k.replied_at is null),
        'due', c.status = 'active' and not exists (select 1 from public.online_checkins k where k.online_client_id = c.id and k.checked_on > v_today - 7)
               and c.start_date <= v_today - 7)
      order by (c.status = 'requested') desc, (c.status = 'active') desc, c.end_date nulls last, c.created_at desc)
      from public.online_clients c join public.members m on m.id = c.member_id left join public.staff s on s.id = c.coach_id
      where c.studio_id = p_studio and (v_desk or c.coach_id = any (v_mine)) and (c.status <> 'cancelled' or c.created_at > now() - interval '30 days')), '[]'::jsonb),
    'checkins', coalesce((select jsonb_agg(to_jsonb(k) - 'studio_id' || jsonb_build_object('name', m.full_name, 'package', c.package_name) order by k.created_at)
      from public.online_checkins k join public.online_clients c on c.id = k.online_client_id join public.members m on m.id = k.member_id
      where k.studio_id = p_studio and k.replied_at is null and (v_desk or c.coach_id = any (v_mine))), '[]'::jsonb),
    'coaches', case when v_desk then coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name) order by s.full_name)
      from public.staff s where s.studio_id = p_studio and s.role = 'coach' and s.active), '[]'::jsonb) else '[]'::jsonb end);
end $$;

-- Every morning: the check-in reminder on each client's day, the end of finished coaching, and renewals to call.
create or replace function app.online_daily()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare c record; v_n int := 0;
begin
  update public.online_clients set status = 'ended', updated_at = now() where status in ('active', 'paused') and end_date < app.today(studio_id);
  for c in select oc.*, m.full_name from public.online_clients oc join public.members m on m.id = oc.member_id
           where oc.status = 'active' and oc.checkin_weekday = extract(isodow from app.today(oc.studio_id))
             and oc.start_date < app.today(oc.studio_id)
             and not exists (select 1 from public.online_checkins k where k.online_client_id = oc.id and k.checked_on > app.today(oc.studio_id) - 6) loop
    insert into public.notifications (studio_id, member_id, title, body)
    values (c.studio_id, c.member_id, 'Check-in day', 'Two minutes for your coach: how this week went. Open Online training in the app.');
    v_n := v_n + 1;
  end loop;
  for c in select oc.*, m.full_name from public.online_clients oc join public.members m on m.id = oc.member_id
           where oc.status = 'active' and oc.end_date = app.today(oc.studio_id) + 5 loop
    perform app.add_alert(c.studio_id, 'plan', c.member_id, 'Online training ends in 5 days: ' || c.full_name,
      c.package_name || ' ends on ' || to_char(c.end_date, 'FMDD Mon') || '. Call them about renewing.', '/online', c.id);
  end loop;
  return v_n;
end $$;
revoke all on function app.online_paid(uuid, text, text), app.online_check_pending(), app.online_daily() from public, anon, authenticated;
revoke all on function public.online_offer(), public.online_start(uuid), public.online_confirm(jsonb), public.online_enrol(jsonb), public.online_update(uuid, jsonb),
  public.online_checkin_save(jsonb), public.online_checkin_reply(uuid, text), public.online_board(uuid) from public, anon;
grant execute on function public.online_offer(), public.online_start(uuid), public.online_confirm(jsonb), public.online_enrol(jsonb), public.online_update(uuid, jsonb),
  public.online_checkin_save(jsonb), public.online_checkin_reply(uuid, text), public.online_board(uuid) to authenticated;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname in ('shaan-online-pending', 'shaan-online-daily');
      perform cron.schedule('shaan-online-pending', '*/15 * * * *', 'select app.online_check_pending()');
      perform cron.schedule('shaan-online-daily', '12 3 * * *', 'select app.online_daily()');
    exception when others then raise notice 'Online training jobs not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;
$u20261224000103$;
  insert into app.schema_migrations (version) values ('20261224000103_online_training');
end $bu20261224000103$;

-- ===== 20261224000104_team_logins =====
do $bu20261224000104$ begin
  if exists (select 1 from app.schema_migrations where version = '20261224000104_team_logins') then raise notice 'already has 20261224000104_team_logins'; return; end if;
  execute $u20261224000104$
-- Part 85: team logins, staff times, and the door.
-- 1. The owner sets a staff member's or trainer's password: a confirmed login at once (no email link that never
--    arrives), the same login for their staff and trainer records, and their mobile number works for signing in.
-- 2. Signing in with a mobile number finds a login made with an email (staff, or clients who joined by email).
-- 3. Forgot password says when someone on file has no login yet, and who sets it up.
-- 4. A check-in time entered by hand corrects the time already there (one visit), instead of adding a second visit.

-- 1 ------------------------------------------------------------------------------------------------------------------
create or replace function public.staff_set_password(p_staff uuid, p_password text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare s public.staff; v_user uuid; v_email text; v_key text;
begin
  select * into s from public.staff where id = p_staff and deleted_at is null;
  if s.id is null then raise exception 'Staff not found'; end if;
  v_key := case when s.role = 'coach' then 'trainers' else 'staff_accounts' end;
  if not (app.is_owner(s.studio_id) or app.can(s.studio_id, v_key, 'edit') or app.can(s.studio_id, v_key, 'add')) then
    raise exception 'Only the owner (or someone allowed to edit the team) can set a password.';
  end if;
  perform app.check_password(p_password);
  v_user := s.user_id;
  -- Their other record (a trainer who is also on the staff) may have the login already.
  if v_user is null then
    select o.user_id into v_user from public.staff o
    where o.studio_id = s.studio_id and o.deleted_at is null and o.user_id is not null and o.id <> s.id
      and ((nullif(trim(s.email), '') is not null and lower(trim(o.email)) = lower(trim(s.email)))
           or (app.login_email(s.phone) is not null and app.same_phone(o.phone, s.phone)))
    order by o.created_at limit 1;
  end if;
  if v_user is null and nullif(trim(s.email), '') is not null then
    select u.id into v_user from auth.users u where lower(u.email) = lower(trim(s.email)) limit 1;
  end if;
  if v_user is null and app.login_email(s.phone) is not null then
    select u.id into v_user from auth.users u where lower(u.email) = app.login_email(s.phone) limit 1;
  end if;
  if v_user is null then
    v_email := coalesce(nullif(lower(trim(s.email)), ''), app.login_email(s.phone));
    if v_email is null then raise exception 'Add their email or 10-digit mobile number first: that is their login.'; end if;
    v_user := app.make_auth_user(v_email, trim(s.first_name || ' ' || coalesce(s.last_name, '')), s.phone);
  end if;
  if s.user_id is null and exists (select 1 from public.staff x where x.studio_id = s.studio_id and x.user_id = v_user and x.role = s.role and x.id <> s.id) then
    raise exception 'This login already belongs to another % here.', case when s.role = 'coach' then 'trainer' else 'staff account' end;
  end if;
  perform app.set_login_password(v_user, p_password);
  if app.auth_column('users', 'email_confirmed_at') then
    execute 'update auth.users set email_confirmed_at = coalesce(email_confirmed_at, now()) where id = $1' using v_user;
  end if;
  update public.staff set user_id = v_user where id = s.id and user_id is null;
  -- The same person's other records with no login (one per kind: staff, trainer).
  update public.staff o set user_id = v_user
  where o.studio_id = s.studio_id and o.deleted_at is null and o.user_id is null and o.id <> s.id
    and ((nullif(trim(s.email), '') is not null and lower(trim(o.email)) = lower(trim(s.email)))
         or (app.login_email(s.phone) is not null and app.same_phone(o.phone, s.phone)))
    and not exists (select 1 from public.staff x where x.studio_id = s.studio_id and x.user_id = v_user and x.role = o.role);
  select email into v_email from auth.users where id = v_user;
  return jsonb_build_object('login', v_email,
    'mobile', case when app.login_email(s.phone) is not null then right(app.digits(s.phone), 10) end);
end $$;
revoke all on function public.staff_set_password(uuid, text) from public, anon;
grant execute on function public.staff_set_password(uuid, text) to authenticated;

-- Logins the owner made for the team before this were left waiting for an email link (Supabase's mail reaches only
-- the project's own team): they work now.
do $$ begin
  if app.auth_column('users', 'email_confirmed_at') then
    execute 'update auth.users u set email_confirmed_at = now() where u.email_confirmed_at is null
             and exists (select 1 from public.staff s where s.user_id = u.id and s.deleted_at is null)';
  end if;
end $$;
-- And a person's second record (staff and trainer) shares the login the first has.
update public.staff o set user_id = f.user_id
from public.staff f
where o.user_id is null and o.deleted_at is null and f.user_id is not null and f.deleted_at is null and f.id <> o.id
  and f.studio_id = o.studio_id and f.role <> o.role
  and ((nullif(trim(o.email), '') is not null and lower(trim(f.email)) = lower(trim(o.email)))
       or (app.login_email(o.phone) is not null and app.same_phone(f.phone, o.phone)))
  and not exists (select 1 from public.staff x where x.studio_id = o.studio_id and x.user_id = f.user_id and x.role = o.role);

-- 2 ------------------------------------------------------------------------------------------------------------------
-- A mobile number whose login is an email: the password is checked here, and only then is the login's email given,
-- so a mobile number alone never tells anyone an email. Ten tries per number per 15 minutes.
create table if not exists app.login_tries (key text not null, at timestamptz not null default now());
create index if not exists login_tries_key_idx on app.login_tries (key, at);
revoke all on app.login_tries from public, anon, authenticated;

create or replace function public.login_for_mobile(p_login text, p_password text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare v_mobile text := app.mobile10(p_login); v_ext text := app.ext_schema('pgcrypto'); r record; v_ok boolean;
begin
  if v_mobile is null or coalesce(p_password, '') = '' or v_ext is null then return null; end if;
  delete from app.login_tries where at < now() - interval '1 day';
  if (select count(*) from app.login_tries where key = v_mobile and at > now() - interval '15 minutes') >= 10 then
    raise exception 'Too many tries with this mobile number. Wait 15 minutes, or use Forgot password.';
  end if;
  insert into app.login_tries (key) values (v_mobile);
  for r in
    select u.id, u.email, u.encrypted_password from auth.users u
    where u.id in (select st.user_id from public.staff st where st.user_id is not null and st.deleted_at is null and st.active and app.same_phone(st.phone, v_mobile)
                   union
                   select m.user_id from public.members m where m.user_id is not null and m.deleted_at is null and app.same_phone(m.phone, v_mobile))
      and lower(coalesce(u.email, '')) <> coalesce(app.login_email(v_mobile), '')
      and coalesce(u.encrypted_password, '') like '$2%'
  loop
    execute format('select %I.crypt($1, $2) = $2', v_ext) into v_ok using p_password, r.encrypted_password;
    if v_ok then
      delete from app.login_tries where key = v_mobile;
      return r.email;
    end if;
  end loop;
  return null;
end $$;
revoke all on function public.login_for_mobile(text, text) from public;
grant execute on function public.login_for_mobile(text, text) to anon, authenticated;

-- 3 ------------------------------------------------------------------------------------------------------------------
create or replace function public.password_reset_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_in text := trim(coalesce(p->>'login', '')); v_mobile text := app.mobile10(v_in); v_email text; v_user uuid; v_studio uuid;
  v_phone text; v_mail text; v_sent jsonb := '[]'::jsonb; v_token uuid; r jsonb;
begin
  if v_mobile is not null then
    select id into v_user from auth.users where lower(email) = app.login_email(v_mobile) limit 1;
    if v_user is null then
      select s.user_id into v_user from public.staff s where s.user_id is not null and s.active and app.same_phone(s.phone, v_mobile) limit 1;
    end if;
    if v_user is null then
      select m.user_id into v_user from public.members m where m.user_id is not null and m.deleted_at is null and app.same_phone(m.phone, v_mobile)
      order by m.created_at limit 1;
    end if;
    v_phone := v_mobile;
  else
    v_email := nullif(lower(v_in), '');
    if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Enter your mobile number or email.'; end if;
    select id into v_user from auth.users where lower(email) = v_email limit 1;
    v_mail := v_email;
  end if;
  if v_user is null then
    -- On file, but no login yet: say who sets it up.
    if exists (select 1 from public.staff s where s.deleted_at is null and s.active
               and ((v_mobile is not null and app.same_phone(s.phone, v_mobile)) or (v_email is not null and lower(s.email) = v_email))) then
      raise exception 'Your login isn''t set up yet. Ask the owner to set your password (Staff or Trainers › Edit › Password), then sign in with your mobile number or email.';
    end if;
    if exists (select 1 from public.members m where m.deleted_at is null
               and ((v_mobile is not null and app.same_phone(m.phone, v_mobile)) or (v_email is not null and lower(m.email) = v_email))) then
      raise exception 'This mobile number or email has no app login yet. Ask the front desk to send your login link.';
    end if;
    raise exception 'No account uses this mobile number or email. Check it, or ask the front desk.';
  end if;
  -- The studio, and the other way to reach them.
  select s.studio_id, coalesce(v_phone, app.mobile10(s.phone)), coalesce(v_mail, nullif(lower(s.email), ''))
    into v_studio, v_phone, v_mail from public.staff s where s.user_id = v_user and s.active limit 1;
  if v_studio is null then
    select m.studio_id, coalesce(v_phone, app.mobile10(m.phone)), coalesce(v_mail, nullif(lower(m.email), ''))
      into v_studio, v_phone, v_mail from public.members m where m.user_id = v_user and m.deleted_at is null order by m.created_at limit 1;
  end if;
  if v_studio is null then select id into v_studio from public.studios where active order by created_at limit 1; end if;
  if v_mail like '%@mobile.shaanfitness.com' then v_mail := null; end if;
  -- One code, on every way that works.
  if v_phone is not null and app.channel_ready(v_studio, 'whatsapp') then
    r := app.otp_issue(v_studio, 'reset', 'whatsapp', v_phone, v_user);
    if (r->>'sent')::boolean then v_token := (r->>'token')::uuid; v_sent := v_sent || jsonb_build_array('WhatsApp ' || (r->>'to')); end if;
  end if;
  if v_token is null and v_mail is not null and app.channel_ready(v_studio, 'email') then
    r := app.otp_issue(v_studio, 'reset', 'email', v_mail, v_user);
    if (r->>'sent')::boolean then v_token := (r->>'token')::uuid; v_sent := v_sent || jsonb_build_array('email ' || (r->>'to')); end if;
  end if;
  if v_token is null then
    -- Nothing connected yet: Supabase's own reset email for a real email address, else the front desk.
    return jsonb_build_object('sent', false, 'email_link', v_email is not null and v_email not like '%@mobile.shaanfitness.com');
  end if;
  return jsonb_build_object('sent', true, 'token', v_token, 'to', v_sent);
end $$;
revoke all on function public.password_reset_start(jsonb) from public;
grant execute on function public.password_reset_start(jsonb) to anon, authenticated;

-- 4 ------------------------------------------------------------------------------------------------------------------
-- A time entered by hand that overlaps a visit already there (the desk tapped Check In when she arrived later than
-- she came) corrects that visit: the earlier check-in, and the later check-out (or still in).
create or replace function public.staff_add_time(p_staff uuid, p_in timestamptz, p_out timestamptz)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.staff; v_id uuid; v_tz text; v_date date; a public.staff_attendance;
begin
  select * into s from public.staff where id = p_staff and deleted_at is null;
  if s.id is null then raise exception 'Staff not found'; end if;
  perform app.require(s.studio_id, case when s.role = 'coach' then 'trainers' else 'staff_accounts' end, 'view', 'mark attendance');
  if p_in is null then raise exception 'Enter the check in date and time'; end if;
  if p_out is not null and p_out < p_in then raise exception 'Check out is before check in'; end if;
  if p_in > now() + interval '5 minutes' then raise exception 'Check in can''t be in the future'; end if;
  select st.timezone into v_tz from public.studios st where st.id = s.studio_id;
  v_date := (p_in at time zone coalesce(v_tz, 'Asia/Kolkata'))::date;
  -- The visit this time overlaps, if any (a visit still open runs until now).
  select * into a from public.staff_attendance x
  where x.staff_id = s.id and x.date = v_date
    and x.check_in <= coalesce(p_out, greatest(now(), p_in)) and coalesce(x.check_out, greatest(now(), p_in)) >= p_in
  order by x.check_in limit 1;
  if a.id is not null then
    update public.staff_attendance set
      check_in = least(a.check_in, p_in),
      check_out = case when p_out is null then null when a.check_out is null then p_out else greatest(a.check_out, p_out) end,
      source = 'manual', marked_by = coalesce(app.my_staff_id(s.studio_id), marked_by)
    where id = a.id;
    -- Any other visit inside the corrected one is the same visit.
    delete from public.staff_attendance x where x.staff_id = s.id and x.date = v_date and x.id <> a.id
      and x.check_in >= least(a.check_in, p_in) and (p_out is null or coalesce(x.check_out, x.check_in) <= greatest(coalesce(a.check_out, p_out), p_out));
    return a.id;
  end if;
  insert into public.staff_attendance (studio_id, staff_id, date, check_in, check_out, source, marked_by)
  values (s.studio_id, s.id, v_date, p_in, p_out, 'manual', app.my_staff_id(s.studio_id))
  returning id into v_id;
  return v_id;
end $$;

-- Two visits open at once on the same day (a time entered by hand, then the desk's Check In, or the other way) are
-- one visit from the earlier time.
delete from public.staff_attendance x
using public.staff_attendance e
where x.staff_id = e.staff_id and x.date = e.date and x.id <> e.id
  and x.check_out is null and e.check_out is null and (e.check_in, e.id) < (x.check_in, x.id);

-- 5 ------------------------------------------------------------------------------------------------------------------
-- The door: this device opens only with AC_UNLOCK (tested 5 Dec; "CONTROL DEVICE 010101xx" gets an OK and the lock
-- stays shut), so that is the command when none is set, and a door still set to CONTROL DEVICE moves to it.
update public.studios s set settings = jsonb_set(s.settings, '{door,command}', '"AC_UNLOCK"')
where s.settings ? 'door' and (coalesce(trim(s.settings->'door'->>'command'), '') = '' or s.settings->'door'->>'command' ilike 'CONTROL DEVICE%');

do $do$
declare v_def text;
begin
  select pg_get_functiondef('app.door_open_say(uuid, text, text, uuid, text, text)'::regprocedure) into v_def;
  if v_def like '%''CONTROL DEVICE 010101'' || lpad(v_secs::text, 2, ''0'')%' then
    execute replace(v_def, '''CONTROL DEVICE 010101'' || lpad(v_secs::text, 2, ''0'')', '''AC_UNLOCK''');
  end if;
end $do$;

-- The phone asks how the door is doing every second or two. No answer from the device after 18 seconds (it's off,
-- without internet, or busy), or the device refused: the front desk's bell says so once, to open the door for them.
drop function if exists public.door_status(uuid);
create function public.door_status(p_op uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare o public.device_operations; d public.biometric_devices; v_member uuid; v_seen int; v_why text;
begin
  select * into o from public.device_operations x
  where x.id = p_op and x.operation = 'open_door' and x.payload->>'user' = (select auth.uid())::text;
  if o.id is null then return null; end if;
  select * into d from public.biometric_devices where id = o.device_id;
  v_seen := case when d.last_seen_at is null then null else greatest(0, extract(epoch from now() - d.last_seen_at))::int end;
  if not coalesce((o.payload->>'desk_told')::boolean, false)
     and ((o.status in ('queued', 'sent') and o.created_at < now() - interval '18 seconds') or (o.status = 'failed' and o.return_code is not null)) then
    update public.device_operations set payload = payload || '{"desk_told": true}'::jsonb where id = o.id;
    select m.id into v_member from public.members m
    where m.user_id = (o.payload->>'user')::uuid and m.studio_id = o.studio_id and m.deleted_at is null order by m.created_at limit 1;
    v_why := case
      when o.status = 'failed' then 'The door device refused the command (code ' || o.return_code || ').'
      when v_seen is null or v_seen > 60 then 'The door device hasn''t checked in since '
        || coalesce(to_char(d.last_seen_at at time zone 'Asia/Kolkata', 'FMHH12:MI AM, DD Mon'), 'it was added')
        || ': it''s off or without internet (check its power, network cable or Wi-Fi, and the router).'
      when o.status = 'sent' then 'The device collected the command but didn''t answer.'
      else 'The device is online but didn''t collect the command.' end;
    perform app.add_alert(o.studio_id, 'door', v_member,
      'Open the door for ' || coalesce(nullif(split_part(trim(coalesce(o.payload->>'name', '')), ' ', 1), ''), 'a client') || ': it didn''t open',
      v_why || ' Open it from Biometric Manager › Door QR, or at the door.', '/centers/biometric', o.id);
  end if;
  return jsonb_build_object('status', o.status, 'result', o.result, 'return_code', o.return_code, 'device_seen', v_seen);
end $$;
revoke all on function public.door_status(uuid) from public, anon;
grant execute on function public.door_status(uuid) to authenticated;
$u20261224000104$;
  insert into app.schema_migrations (version) values ('20261224000104_team_logins');
end $bu20261224000104$;

-- ===== 20261225000105_push =====
do $bu20261225000105$ begin
  if exists (select 1 from app.schema_migrations where version = '20261225000105_push') then raise notice 'already has 20261225000105_push'; return; end if;
  execute $u20261225000105$
-- Part 86: phone notifications (Web Push), without the store apps.
-- Each person turns them on for each phone or computer (Settings › Notifications on this phone). The browser gives a
-- subscription (an address at Google, Apple, Mozilla or Microsoft, and the keys to encrypt for that phone); it's kept
-- here. What reaches them:
-- * clients: everything that lands in their app notifications (the gym's notices, new chat messages, online training,
--   welcome and plan news);
-- * the owner and front desk: the bell's alerts (the door that didn't open comes at once and stays on the screen);
-- * coaches: "For you" (bookings, cancellations, online check-ins) and new chat messages.
-- Messages wait in an outbox; every minute they go to the website (POST /push/send), which encrypts and signs each one
-- (the database has no cryptography for it) and posts it to the push service. The gym's notification keys (VAPID) are
-- made once by the website and kept with the studio's other secrets.

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  studio_id uuid references public.studios(id) on delete cascade,
  endpoint text not null unique check (endpoint ~ '^https://' and length(endpoint) <= 1000),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{80,100}$'),
  auth text not null check (auth ~ '^[A-Za-z0-9_-]{16,30}$'),
  device text check (device is null or length(device) <= 120),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  last_ok_at timestamptz,
  fails int not null default 0
);
create index if not exists push_subscriptions_user_idx on public.push_subscriptions (user_id);
alter table public.push_subscriptions enable row level security;
drop policy if exists push_subscriptions_own on public.push_subscriptions;
create policy push_subscriptions_own on public.push_subscriptions for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.push_subscriptions from anon;
grant select on public.push_subscriptions to authenticated;

-- What each person doesn't want on their phone (kinds: app, chat, alert, door, coach).
create table if not exists public.push_prefs (
  user_id uuid primary key,
  off text[] not null default '{}',
  updated_at timestamptz not null default now()
);
alter table public.push_prefs enable row level security;
drop policy if exists push_prefs_own on public.push_prefs;
create policy push_prefs_own on public.push_prefs for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.push_prefs from anon;
grant select on public.push_prefs to authenticated;

create table if not exists app.push_outbox (
  id bigserial primary key,
  studio_id uuid not null,
  user_id uuid not null,
  kind text not null,
  title text not null,
  body text,
  url text,
  tag text,
  urgent boolean not null default false,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  result text
);
create index if not exists push_outbox_wait_idx on app.push_outbox (created_at) where sent_at is null;
revoke all on app.push_outbox from public, anon, authenticated;

-- The gym's notification keys sit with its other secrets.
do $do$
declare c record; v_keys text[];
begin
  for c in select conname, pg_get_constraintdef(oid) def from pg_constraint where conrelid = 'public.studio_secrets'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%key%' loop
    select array_agg(distinct m[1]) into v_keys from regexp_matches(c.def, '''([a-z0-9_]+)''', 'g') m;
    if not ('push_vapid_private' = any (v_keys)) then
      execute format('alter table public.studio_secrets drop constraint %I', c.conname);
      execute format('alter table public.studio_secrets add constraint %I check (key = any (%L::text[]))', c.conname,
        array(select distinct k from unnest(v_keys || array['push_vapid_public', 'push_vapid_private']) k order by 1));
    end if;
  end loop;
end $do$;

-- The website's address for the relay, as for WhatsApp and email.
create or replace function app.push_http(p_studio uuid, p_path text, p_body text, p_timeout_ms int default 12000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_site text := app.app_links(p_studio)->>'site';
begin
  if coalesce(v_site, '') !~ '^https://[A-Za-z0-9.-]+$' then raise exception 'The website address (Fitness Center Settings › Links) is needed for phone notifications'; end if;
  return app.http_full('POST', v_site || p_path, '{}', 'application/json', p_body, p_timeout_ms);
end $$;
revoke all on function app.push_http(uuid, text, text, int) from public, anon, authenticated;

-- The gym's notification keys, made once.
create or replace function app.push_keys(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_pub text; v_priv text; r jsonb; j jsonb;
begin
  select max(value) filter (where key = 'push_vapid_public'), max(value) filter (where key = 'push_vapid_private') into v_pub, v_priv
  from public.studio_secrets where studio_id = p_studio and key in ('push_vapid_public', 'push_vapid_private');
  if v_pub is null or v_priv is null then
    r := app.push_http(p_studio, '/push/keys', '{}', 15000);
    j := app.try_json(r->>'body');
    if (r->>'status')::int <> 200 or coalesce(j->>'public', '') !~ '^[A-Za-z0-9_-]{86,88}$' or coalesce(j->>'private', '') !~ '^[A-Za-z0-9_-]{42,44}$' then
      raise exception 'Phone notifications aren''t ready: the website didn''t make the keys (%).', coalesce(r->>'status', '?');
    end if;
    v_pub := j->>'public'; v_priv := j->>'private';
    insert into public.studio_secrets (studio_id, key, value) values (p_studio, 'push_vapid_public', v_pub), (p_studio, 'push_vapid_private', v_priv)
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = now();
  end if;
  return jsonb_build_object('public', v_pub, 'private', v_priv);
end $$;
revoke all on function app.push_keys(uuid) from public, anon, authenticated;

create or replace function app.push_my_studio()
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select s.studio_id from public.staff s where s.user_id = (select auth.uid()) and s.active and s.deleted_at is null order by s.created_at limit 1),
    (select m.studio_id from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1));
$$;
revoke all on function app.push_my_studio() from public, anon, authenticated;

-- For the app: the gym's public key (the browser needs it to subscribe), whether this person has a phone on, and what
-- they turned off.
create or replace function public.push_config()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.push_my_studio();
begin
  if (select auth.uid()) is null or v_studio is null then raise exception 'Sign in first'; end if;
  return jsonb_build_object('public_key', app.push_keys(v_studio)->>'public',
    'devices', (select count(*) from public.push_subscriptions where user_id = (select auth.uid())),
    'off', coalesce((select to_jsonb(off) from public.push_prefs where user_id = (select auth.uid())), '[]'::jsonb));
end $$;

create or replace function public.push_subscribe(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid; v_studio uuid := app.push_my_studio();
begin
  if (select auth.uid()) is null or v_studio is null then raise exception 'Sign in first'; end if;
  if coalesce(p->>'endpoint', '') !~ '^https://' then raise exception 'This browser gave no notification address'; end if;
  -- The phone belongs to whoever is signed in on it now.
  insert into public.push_subscriptions (user_id, studio_id, endpoint, p256dh, auth, device)
  values ((select auth.uid()), v_studio, p->>'endpoint', p->'keys'->>'p256dh', p->'keys'->>'auth', left(nullif(trim(coalesce(p->>'device', '')), ''), 120))
  on conflict (endpoint) do update set user_id = excluded.user_id, studio_id = excluded.studio_id, p256dh = excluded.p256dh, auth = excluded.auth,
    device = coalesce(excluded.device, push_subscriptions.device), last_seen_at = now(), fails = 0
  returning id into v_id;
  -- Ten phones and computers a person at most: the oldest goes.
  delete from public.push_subscriptions x where x.user_id = (select auth.uid()) and x.id in (
    select y.id from public.push_subscriptions y where y.user_id = (select auth.uid()) order by y.last_seen_at desc offset 10);
  return v_id;
end $$;

create or replace function public.push_unsubscribe(p_endpoint text)
returns void language sql volatile security definer set search_path = '' as $$
  delete from public.push_subscriptions where endpoint = p_endpoint and user_id = (select auth.uid());
$$;

create or replace function public.push_prefs_save(p_off text[])
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then raise exception 'Sign in first'; end if;
  insert into public.push_prefs (user_id, off) values ((select auth.uid()),
    array(select distinct k from unnest(coalesce(p_off, '{}')) k where k in ('app', 'chat', 'alert', 'door', 'coach')))
  on conflict (user_id) do update set off = excluded.off, updated_at = now();
end $$;

-- Put a notification in the outbox for these people (those with a phone on, who haven't turned this kind off).
create or replace function app.push_queue(p_studio uuid, p_users uuid[], p_kind text, p_title text, p_body text, p_url text, p_tag text, p_urgent boolean default false)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_n int;
begin
  insert into app.push_outbox (studio_id, user_id, kind, title, body, url, tag, urgent)
  select p_studio, u, p_kind, left(coalesce(nullif(trim(p_title), ''), 'Shaan Fitness'), 120), left(p_body, 400), coalesce(p_url, '/'), left(p_tag, 60), coalesce(p_urgent, false)
  from (select distinct unnest(p_users) u) x
  where u is not null
    and exists (select 1 from public.push_subscriptions s where s.user_id = x.u)
    and not exists (select 1 from public.push_prefs f where f.user_id = x.u and p_kind = any (f.off));
  get diagnostics v_n = row_count;
  if v_n > 0 and coalesce(p_urgent, false) then
    begin perform app.push_flush(50, 6000); exception when others then raise notice 'push now: %', sqlerrm; end;
  end if;
  return v_n;
end $$;
revoke all on function app.push_queue(uuid, uuid[], text, text, text, text, text, boolean) from public, anon, authenticated;

-- Send what's waiting: up to p_max messages, in batches of 100 per studio.
create or replace function app.push_flush(p_max int default 300, p_timeout_ms int default 12000)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid; v_keys jsonb; v_rows bigint[]; v_msgs jsonb; v_map jsonb; r jsonb; v_res jsonb; v_sent int := 0; i int; v_st int;
begin
  update app.push_outbox set sent_at = now(), result = 'expired' where sent_at is null and created_at < now() - interval '1 day';
  for v_studio in select distinct o.studio_id from app.push_outbox o where o.sent_at is null loop
    exit when v_sent >= p_max;
    select array_agg(o.id order by o.urgent desc, o.id) into v_rows from (
      select o.id, o.urgent from app.push_outbox o where o.studio_id = v_studio and o.sent_at is null order by o.urgent desc, o.id limit 60 for update skip locked) o;
    continue when v_rows is null;
    select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth, 'urgency', case when o.urgent then 'high' else 'normal' end,
             'ttl', case when o.urgent then 600 else 86400 end, 'topic', case when o.tag ~ '^[A-Za-z0-9_-]{1,32}$' then o.tag end,
             'payload', jsonb_build_object('title', o.title, 'body', coalesce(o.body, ''), 'url', o.url, 'tag', o.tag, 'urgent', o.urgent, 'kind', o.kind)) order by o.id, s.id), '[]'::jsonb),
           coalesce(jsonb_agg(jsonb_build_object('o', o.id, 's', s.id) order by o.id, s.id), '[]'::jsonb)
      into v_msgs, v_map
    from (select * from app.push_outbox where id = any (v_rows)) o join public.push_subscriptions s on s.user_id = o.user_id;
    if jsonb_array_length(v_msgs) = 0 then
      update app.push_outbox set sent_at = now(), result = 'no phone' where id = any (v_rows);
      continue;
    end if;
    begin
      v_keys := app.push_keys(v_studio);
      r := app.push_http(v_studio, '/push/send', jsonb_build_object('vapid', jsonb_build_object('public', v_keys->>'public', 'private', v_keys->>'private',
             'subject', coalesce(app.app_links(v_studio)->>'site', 'https://www.shaanfitness.com')), 'messages', v_msgs)::text, p_timeout_ms);
      v_res := app.try_json(r->>'body')->'results';
    exception when others then
      update app.push_outbox set result = left('not sent: ' || sqlerrm, 300) where id = any (v_rows);
      raise notice 'push: %', sqlerrm;
      continue;
    end;
    if (r->>'status')::int <> 200 or jsonb_typeof(v_res) <> 'array' then
      update app.push_outbox set result = left('website answered ' || coalesce(r->>'status', '?'), 300) where id = any (v_rows);
      continue;
    end if;
    for i in 0 .. jsonb_array_length(v_map) - 1 loop
      v_st := coalesce((v_res->i->>'status')::int, 0);
      if v_st between 200 and 299 then
        update public.push_subscriptions set last_ok_at = now(), fails = 0 where id = (v_map->i->>'s')::uuid;
        v_sent := v_sent + 1;
      elsif v_st in (404, 410) then
        delete from public.push_subscriptions where id = (v_map->i->>'s')::uuid;   -- the phone turned them off or the app was removed
      else
        update public.push_subscriptions set fails = fails + 1 where id = (v_map->i->>'s')::uuid;
      end if;
    end loop;
    delete from public.push_subscriptions where fails >= 8;
    update app.push_outbox o set sent_at = now(), result = (
      select string_agg(coalesce(v_res->((e.n - 1)::int)->>'status', '?'), ' ')
      from jsonb_array_elements(v_map) with ordinality e(x, n) where (e.x->>'o')::bigint = o.id)
    where o.id = any (v_rows);
  end loop;
  delete from app.push_outbox where sent_at < now() - interval '14 days';
  return v_sent;
end $$;
revoke all on function app.push_flush(int, int) from public, anon, authenticated;

-- "Send me a test": a notification to this person's phones now.
create or replace function public.push_test()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.push_my_studio(); v_n int; v_sent int;
begin
  if (select auth.uid()) is null or v_studio is null then raise exception 'Sign in first'; end if;
  if (select count(*) from app.push_outbox where user_id = (select auth.uid()) and kind = 'test' and created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'Five tests in ten minutes is the most. Try again later.';
  end if;
  insert into app.push_outbox (studio_id, user_id, kind, title, body, url, tag)
  values (v_studio, (select auth.uid()), 'test', 'Notifications are on', 'This is how Shaan Fitness reaches you on this phone.', '/', 'test');
  get diagnostics v_n = row_count;
  v_sent := app.push_flush(20, 10000);
  return jsonb_build_object('sent', v_sent, 'result', (select result from app.push_outbox where user_id = (select auth.uid()) and kind = 'test' order by id desc limit 1));
end $$;
revoke all on function public.push_config(), public.push_subscribe(jsonb), public.push_unsubscribe(text), public.push_prefs_save(text[]), public.push_test() from public, anon;
grant execute on function public.push_config(), public.push_subscribe(jsonb), public.push_unsubscribe(text), public.push_prefs_save(text[]), public.push_test() to authenticated;

-- What goes out ------------------------------------------------------------------------------------------------------
-- A client's app notification.
create or replace function app.push_on_notification()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_user uuid; v_chat boolean;
begin
  select m.user_id into v_user from public.members m where m.id = new.member_id;
  if v_user is null then return null; end if;
  v_chat := new.title like 'New message from %' or new.title like '% wants to send you a message';
  perform app.push_queue(new.studio_id, array[v_user], case when v_chat then 'chat' else 'app' end, new.title, new.body,
    case when v_chat then '/app/chat' else '/app/notifications' end, case when v_chat then 'chat' else 'n' || left(replace(new.id::text, '-', ''), 12) end);
  return null;
exception when others then raise notice 'push notification: %', sqlerrm; return null;
end $$;
drop trigger if exists notifications_push on public.notifications;
create trigger notifications_push after insert on public.notifications for each row execute function app.push_on_notification();

-- The bell's alerts, for the owner and the front desk. The door that didn't open goes at once and stays on screen.
create or replace function app.push_on_alert()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_door boolean := new.kind = 'door' and new.title like 'Open the door for %';
begin
  perform app.push_queue(new.studio_id,
    array(select s.user_id from public.staff s where s.studio_id = new.studio_id and s.active and s.deleted_at is null and s.user_id is not null
          and s.role in ('owner', 'front_desk')),
    case when new.kind = 'door' then 'door' else 'alert' end, new.title, new.body, coalesce(nullif(new.link, ''), '/notifications'),
    case when v_door then 'door' else 'a' || left(replace(new.id::text, '-', ''), 12) end, v_door);
  return null;
exception when others then raise notice 'push alert: %', sqlerrm; return null;
end $$;
drop trigger if exists staff_alerts_push on public.staff_alerts;
create trigger staff_alerts_push after insert on public.staff_alerts for each row execute function app.push_on_alert();

-- A coach's "For you".
create or replace function app.push_on_coach_notice()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.push_queue(new.studio_id, array(select s.user_id from public.staff s where s.id = new.staff_id and s.user_id is not null),
    'coach', new.title, new.body, coalesce(nullif(new.link, ''), '/coach'), 'c' || left(replace(new.id::text, '-', ''), 12));
  return null;
exception when others then raise notice 'push coach: %', sqlerrm; return null;
end $$;
drop trigger if exists coach_notices_push on public.coach_notices;
create trigger coach_notices_push after insert on public.coach_notices for each row execute function app.push_on_coach_notice();

-- A chat message to someone on the team (clients hear of theirs through their app notifications).
create or replace function app.push_on_dm()
returns trigger language plpgsql security definer set search_path = '' as $$
declare t public.dm_threads; v_to text; v_user uuid; v_from text;
begin
  select * into t from public.dm_threads where id = new.thread_id;
  v_to := case when t.a = new.sender then t.b else t.a end;
  if left(v_to, 1) <> 's' or (case when t.a = v_to then t.a_blocked else t.b_blocked end) then return null; end if;
  select st.user_id into v_user from public.staff st
  where st.studio_id = new.studio_id and st.active and st.user_id is not null and app.person_key(null, st.id) = v_to limit 1;
  if v_user is null then return null; end if;
  v_from := coalesce(app.dm_person(new.studio_id, new.sender)->>'name', 'Someone');
  perform app.push_queue(new.studio_id, array[v_user], 'chat', v_from, left(new.body, 140), '/chat/' || new.thread_id, 'chat' || left(replace(new.thread_id::text, '-', ''), 12));
  return null;
exception when others then raise notice 'push chat: %', sqlerrm; return null;
end $$;
drop trigger if exists dm_messages_push on public.dm_messages;
create trigger dm_messages_push after insert on public.dm_messages for each row execute function app.push_on_dm();

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-push';
      perform cron.schedule('shaan-push', '* * * * *', 'select app.push_flush()');
    exception when others then raise notice 'Phone notifications job not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;
$u20261225000105$;
  insert into app.schema_migrations (version) values ('20261225000105_push');
end $bu20261225000105$;

-- ===== 20261225000106_privacy_and_keys =====
do $bu20261225000106$ begin
  if exists (select 1 from app.schema_migrations where version = '20261225000106_privacy_and_keys') then raise notice 'already has 20261225000106_privacy_and_keys'; return; end if;
  execute $u20261225000106$
-- Part 87 (25 Dec 2026, Phase 0): keys out of reach, and medical details for those who care for the client.
--
-- 1. The Justdial link key moves from studios.settings (which every signed-in client of the gym can read, because the
--    app reads its settings) into studio_secrets, which no login can read. The link keeps working: the same key moves.
--    The owner's Justdial card still shows the link (owner only), and "Make a new link" now writes the new key there.
-- 2. Medical answers (member_medical) and medical documents (member_documents of a medical type, and their files in
--    the member-files bucket) are no longer readable by the front desk. They stay readable by the owner, the client's
--    coach and doctor (care team) and the client. The desk can still record a client's answers the first time (at
--    joining) but can't read them back or overwrite them. The owner can let the desk read them again only by giving a
--    written reason (Fitness Center Settings › Privacy), which is kept with the date and who decided.
-- Nothing else changes. Safe to run twice.

-- 1. Justdial key ---------------------------------------------------------------------------------------------------
-- studio_secrets only takes known key names. Part 86 rewrote the check as '{a,b}'::text[], so the names are read with
-- a pattern that fits both spellings (every name has an underscore; SQL words don't), plus any name already stored,
-- plus part 86's two notification keys (so the result never depends on which earlier step last rewrote the check).
do $do$
declare c record; v_keys text[];
begin
  for c in select conname, pg_get_constraintdef(oid) def from pg_constraint where conrelid = 'public.studio_secrets'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%key%' loop
    select array_agg(distinct m[1]) into v_keys from regexp_matches(c.def, '([a-z][a-z0-9]*_[a-z0-9_]+)', 'g') m;
    v_keys := coalesce(v_keys, '{}') || coalesce((select array_agg(distinct key) from public.studio_secrets), '{}');
    if not ('justdial_key' = any (v_keys)) then
      execute format('alter table public.studio_secrets drop constraint %I', c.conname);
      execute format('alter table public.studio_secrets add constraint %I check (key = any (%L::text[]))', c.conname,
        array(select distinct k from unnest(v_keys || array['justdial_key', 'push_vapid_public', 'push_vapid_private']) k order by 1));
    end if;
  end loop;
end $do$;

insert into public.studio_secrets (studio_id, key, value, updated_at)
select id, 'justdial_key', settings->'justdial'->>'key', coalesce((settings->'justdial'->>'since')::timestamptz, now())
from public.studios where nullif(settings->'justdial'->>'key', '') is not null
-- A key in the settings is the one in use (only the functions before part 87 write it there), so it wins.
on conflict (studio_id, key) do update set value = excluded.value, updated_at = excluded.updated_at;
update public.studios set settings = settings #- '{justdial,key}' where settings->'justdial' ? 'key';

create or replace function app.justdial_key(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select value from public.studio_secrets where studio_id = p_studio and key = 'justdial_key';
$$;
revoke all on function app.justdial_key(uuid) from public, anon, authenticated;

create or replace function public.justdial_lead(p_key text, p jsonb)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid; v_lead text; v_name text; v_phone text; v_email text; v_cat text; v_area text; v_city text; v_when text; v_req text;
  v_member uuid; v_known text; v_first text; v_last text; v_id uuid; v_today date; v_raw_phone text; v_note text;
begin
  if coalesce(length(p_key), 0) < 32 then return 'INVALID KEY'; end if;
  select s.studio_id into v_studio from public.studio_secrets s join public.studios st on st.id = s.studio_id
  where s.key = 'justdial_key' and s.value = p_key and coalesce((st.settings->'justdial'->>'active')::boolean, true) limit 1;
  if v_studio is null then return 'INVALID KEY'; end if;
  perform pg_advisory_xact_lock(hashtext('justdial:' || v_studio::text));
  if (select count(*) from public.justdial_leads where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 120 then
    return 'TOO MANY';
  end if;
  p := coalesce(p, '{}'::jsonb);

  v_name := trim(coalesce(app.jd_pick(p, 'prefix', 'salutation'), '') || ' '
                 || coalesce(app.jd_pick(p, 'name', 'fullname', 'customername', 'leadname', 'contactname', 'personname', 'username', 'company', 'companyname'), ''));
  v_name := left(regexp_replace(v_name, '\s+', ' ', 'g'), 80);
  v_name := nullif(regexp_replace(v_name, '^(Mr|Mrs|Ms|Miss|Dr)\.?\s+', '', 'i'), '');
  v_name := nullif(regexp_replace(v_name, '^(Mr|Mrs|Ms|Miss|Dr)\.?$', '', 'i'), '');
  v_phone := coalesce(app.india_mobile(app.jd_pick(p, 'mobile', 'mobileno', 'mobilenumber', 'customermobile', 'cellno', 'contactmobile')),
                      app.india_mobile(app.jd_pick(p, 'phone', 'phoneno', 'phonenumber', 'contact', 'contactno', 'contactnumber', 'landline'), true));
  v_raw_phone := app.jd_pick(p, 'mobile', 'mobileno', 'mobilenumber', 'customermobile', 'cellno', 'contactmobile', 'phone', 'phoneno', 'phonenumber', 'contact', 'contactno', 'contactnumber', 'landline');
  v_email := lower(app.jd_pick(p, 'email', 'emailid', 'emailaddress', 'customeremail', 'mail'));
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := null; end if;
  v_cat := left(app.jd_pick(p, 'category', 'categoryname', 'service', 'servicename', 'searchedfor', 'keyword'), 120);
  v_req := left(regexp_replace(app.jd_pick(p, 'requirement', 'requirements', 'message', 'comments', 'comment', 'remarks', 'remark', 'query', 'enquiry', 'description', 'notes'), '\s+', ' ', 'g'), 300);
  v_area := left(app.jd_pick(p, 'area', 'brancharea', 'locality', 'location'), 120);
  v_city := left(app.jd_pick(p, 'city', 'branchcity'), 80);
  v_when := coalesce(nullif(trim(coalesce(app.jd_pick(p, 'date', 'leaddate'), '') || ' ' || coalesce(app.jd_pick(p, 'time', 'leadtime'), '')), ''),
                     app.jd_pick(p, 'datetime', 'createdat', 'leaddatetime'));
  v_lead := left(app.jd_pick(p, 'leadid', 'enquiryid', 'id'), 64);
  if v_lead is null then v_lead := 'JD-' || coalesce(v_phone, 'x') || '-' || coalesce(v_when, to_char(now(), 'YYYYMMDDHH24MI')); end if;

  -- A test from the dashboard: kept in the list, nothing else.
  if coalesce(p->>'test', '') = '1' then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, 'test', p) on conflict (studio_id, lead_id) do nothing;
    return 'RECEIVED';
  end if;
  -- The same lead again: taken once.
  if exists (select 1 from public.justdial_leads where studio_id = v_studio and lead_id = v_lead) then return 'RECEIVED'; end if;
  if v_phone is null then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_name, nullif(app.digits(v_raw_phone), ''), v_email, v_cat, v_req, v_area, v_city, 'no_mobile', p);
    return 'RECEIVED';
  end if;
  -- The same mobile within a day under another lead id: listed, but the desk already has a call for them.
  select l.member_id into v_member from public.justdial_leads l
  where l.studio_id = v_studio and l.phone = v_phone and l.result in ('new', 'known', 'repeat') and l.created_at > now() - interval '24 hours'
  order by l.created_at desc limit 1;
  if found then
    insert into public.justdial_leads (studio_id, lead_id, member_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_member, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, 'repeat', p);
    return 'RECEIVED';
  end if;

  v_today := app.today(v_studio);
  select m.id, coalesce(m.member_code, m.enquiry_code, '') || ' ' || m.full_name into v_member, v_known
  from public.members m
  where m.studio_id = v_studio and m.deleted_at is null and app.same_phone(m.phone, v_phone)
  order by (m.kind = 'member') desc, m.created_at desc limit 1;
  if v_member is null then
    v_first := left(coalesce(split_part(v_name, ' ', 1), 'Justdial'), 60);
    v_last := left(coalesce(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), case when v_name is null then 'lead' end), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, v_email, 'Just Dial', v_today,
            'From Justdial' || coalesce(': ' || v_cat, '') || coalesce(', ' || v_area, '') || coalesce(', ' || v_city, '')
            || coalesce('. They wrote: "' || v_req || '"', ''))
    returning id into v_member;
    v_known := null;
  end if;

  v_note := 'New Justdial lead' || coalesce(': searched "' || v_cat || '"', '')
          || coalesce(' in ' || nullif(concat_ws(', ', v_area, v_city), ''), '')
          || coalesce(' on ' || v_when, '')
          || coalesce('. They wrote: "' || v_req || '"', '')
          || case when v_known is not null then '. Already with you as ' || trim(v_known) || coalesce(' (gave the name ' || v_name || ')', '') else '' end
          || '. Call them now: Justdial sends the same enquiry to other gyms nearby.';
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, v_member, 'Enquiry', now(), 'open', 'Phone', v_note, 'system')
  on conflict do nothing
  returning id into v_id;
  -- They already have an open enquiry call for today (one per client a day): the lead goes on it and the desk is told.
  -- (In part 40 this stopped the lead with an error, and Justdial would have sent it again.)
  if v_id is null then
    update public.follow_ups f set notes = left(coalesce(f.notes || E'\n', '') || v_note, 4000)
    where f.id = (select x.id from public.follow_ups x where x.member_id = v_member and x.type = 'Enquiry' and x.status = 'open'
                    and (x.due_at at time zone 'Asia/Kolkata')::date = (now() at time zone 'Asia/Kolkata')::date order by x.created_at desc limit 1)
    returning f.id into v_id;
    perform app.add_alert(v_studio, 'lead', v_member, 'New Justdial lead: ' || (select m.full_name from public.members m where m.id = v_member),
                          v_note, '/clients/' || v_member || '/follow-ups', v_id);
  end if;

  insert into public.justdial_leads (studio_id, lead_id, member_id, name, phone, email, category, requirement, area, city, result, raw)
  values (v_studio, v_lead, v_member, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, case when v_known is null then 'new' else 'known' end, p);
  return 'RECEIVED';
end $$;
revoke all on function public.justdial_lead(text, jsonb) from public;
grant execute on function public.justdial_lead(text, jsonb) to anon, authenticated;

-- The owner's card: as in part 65, with the key from studio_secrets.
create or replace function public.justdial_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb; v_key text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  v_key := app.justdial_key(p_studio);
  return jsonb_build_object(
    'active', coalesce((v->>'active')::boolean, true) and v_key is not null, 'key', v_key, 'since', v->>'since',
    'today', (select count(*) from public.justdial_leads where studio_id = p_studio and result not in ('test', 'repeat') and created_at >= (app.today(p_studio)::timestamp at time zone 'Asia/Kolkata')),
    'total', (select count(*) from public.justdial_leads where studio_id = p_studio and result not in ('test', 'repeat')),
    'leads', coalesce((select jsonb_agg(jsonb_build_object('at', l.created_at, 'name', l.name, 'phone', l.phone, 'category', l.category, 'requirement', l.requirement,
               'area', nullif(concat_ws(', ', l.area, l.city), ''), 'result', l.result, 'member_id', l.member_id) order by l.created_at desc)
             from (select * from public.justdial_leads where studio_id = p_studio order by created_at desc limit 20) l), '[]'::jsonb));
end $$;
revoke all on function public.justdial_admin(uuid) from public, anon;
grant execute on function public.justdial_admin(uuid) to authenticated;

-- Turn it on or off, or make a new key (the old link stops working at once).
create or replace function public.justdial_save(p_studio uuid, p_active boolean, p_new_key boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  if p_new_key or app.justdial_key(p_studio) is null then
    insert into public.studio_secrets (studio_id, key, value, updated_at)
    values (p_studio, 'justdial_key', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), now())
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = excluded.updated_at;
    v := v || jsonb_build_object('since', now());
  end if;
  v := (v - 'key') || jsonb_build_object('active', coalesce(p_active, true));
  update public.studios set settings = jsonb_set(settings, '{justdial}', v) where id = p_studio;
  return public.justdial_admin(p_studio);
end $$;
revoke all on function public.justdial_save(uuid, boolean, boolean) from public, anon;
grant execute on function public.justdial_save(uuid, boolean, boolean) to authenticated;

-- 2. Medical details ---------------------------------------------------------------------------------------------------
-- The owner's decision, kept in settings.privacy: {desk_medical, reason, decided_at, decided_by}. Off unless decided.
create or replace function app.desk_sees_medical(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (settings->'privacy'->>'desk_medical')::boolean from public.studios where id = p_studio), false);
$$;
revoke all on function app.desk_sees_medical(uuid) from public, anon;
grant execute on function app.desk_sees_medical(uuid) to authenticated;

-- Document types that hold health information (the YDL list has "Medical History" and "CLIENT FITNESS DOCUMENTS").
create or replace function app.is_medical_doc_type(p_type text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_type, '') ~* '(medical|health|fitness|par-?q|doctor|prescription|report)';
$$;
grant execute on function app.is_medical_doc_type(text) to authenticated;

-- Whether a stored file is a medical document (reads member_documents whatever the caller may see).
create or replace function app.is_medical_document(p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.member_documents d where d.path = p_path and app.is_medical_doc_type(d.doc_type));
$$;
revoke all on function app.is_medical_document(text) from public, anon;
grant execute on function app.is_medical_document(text) to authenticated;

-- Who reads a client's medical details: the owner, the desk only if the owner decided so, the care team, the client.
create or replace function app.sees_medical(p_studio uuid, p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_owner(p_studio) or (app.is_desk(p_studio) and app.desk_sees_medical(p_studio))
      or app.in_care_team(p_member) or app.is_self(p_member);
$$;
revoke all on function app.sees_medical(uuid, uuid) from public, anon;
grant execute on function app.sees_medical(uuid, uuid) to authenticated;

drop policy if exists medical_read on public.member_medical;
create policy medical_read on public.member_medical for select to authenticated
  using (studio_id in (select app.owner_studios())
         or (studio_id in (select app.desk_studios()) and app.desk_sees_medical(studio_id))
         or member_id in (select app.my_care_members())
         or member_id in (select app.my_member_ids()));

drop policy if exists documents_read on public.member_documents;
create policy documents_read on public.member_documents for select to authenticated
  using (studio_id in (select app.owner_studios())
         or (studio_id in (select app.desk_studios()) and (not app.is_medical_doc_type(doc_type) or app.desk_sees_medical(studio_id)))
         or member_id in (select app.my_care_members())
         or member_id in (select app.my_member_ids()));

do $$
begin
  if to_regclass('storage.objects') is null then return; end if;
  execute $p$ drop policy if exists member_files_read on storage.objects $p$;
  execute $p$ create policy member_files_read on storage.objects for select to authenticated
    using (bucket_id = 'member-files' and (
             (app.is_desk((split_part(name, '/', 1))::uuid)
              and (app.is_owner((split_part(name, '/', 1))::uuid) or app.desk_sees_medical((split_part(name, '/', 1))::uuid)
                   or not app.is_medical_document(name)))
             or app.in_care_team((split_part(name, '/', 2))::uuid) or app.is_self((split_part(name, '/', 2))::uuid))) $p$;
end $$;

-- The desk records a client's answers the first time; changing recorded answers is for those who can read them.
create or replace function public.save_medical(p_member uuid, p_answers jsonb, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_member;
  if m.id is null then raise exception 'Client not found'; end if;
  if not (app.is_desk(m.studio_id) or app.in_care_team(m.id) or app.is_self(m.id)) then raise exception 'Not allowed'; end if;
  if not app.sees_medical(m.studio_id, m.id)
     and exists (select 1 from public.member_medical where member_id = m.id and (answers <> '{}'::jsonb or note is not null)) then
    raise exception 'This client''s medical answers are already recorded. The owner or the client''s coach can change them.';
  end if;
  insert into public.member_medical (member_id, studio_id, answers, note, updated_by, updated_at)
  values (m.id, m.studio_id, coalesce(p_answers, '{}'::jsonb), nullif(trim(p_note), ''), app.my_staff_id(m.studio_id), now())
  on conflict (member_id) do update set answers = excluded.answers, note = excluded.note, updated_by = excluded.updated_by, updated_at = now();
end $$;

-- What the client profile may show: 'full', or for the desk 'record' (nothing yet: may record) / 'recorded' (on file, hidden).
create or replace function public.medical_access(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_at timestamptz;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or not (app.is_staff(m.studio_id) or app.is_self(m.id)) then raise exception 'Client not found'; end if;
  if app.sees_medical(m.studio_id, m.id) then return jsonb_build_object('access', 'full'); end if;
  if not app.is_desk(m.studio_id) then return jsonb_build_object('access', 'none'); end if;
  select updated_at into v_at from public.member_medical where member_id = m.id and (answers <> '{}'::jsonb or note is not null);
  return jsonb_build_object('access', case when v_at is null then 'record' else 'recorded' end, 'recorded_at', v_at);
end $$;
revoke all on function public.medical_access(uuid) from public, anon;
grant execute on function public.medical_access(uuid) to authenticated;

-- The owner's decision. Turning desk access on needs a reason (a business or legal requirement), kept in the settings
-- and in the activity log.
create or replace function public.privacy_save(p_studio uuid, p_desk_medical boolean, p_reason text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change who sees medical details'; end if;
  if coalesce(p_desk_medical, false) and length(trim(coalesce(p_reason, ''))) < 15 then
    raise exception 'Write the business or legal reason the front desk needs medical details (at least 15 characters).';
  end if;
  v := jsonb_build_object('desk_medical', coalesce(p_desk_medical, false),
                          'reason', case when coalesce(p_desk_medical, false) then trim(p_reason) end,
                          'decided_at', now(), 'decided_by', auth.uid());
  update public.studios set settings = jsonb_set(settings, '{privacy}', v) where id = p_studio;
  insert into public.activity_log (studio_id, actor, table_name, row_id, action, changes)
  values (p_studio, auth.uid(), 'studios', p_studio, 'update', jsonb_build_object('privacy', v));
  return v;
end $$;
revoke all on function public.privacy_save(uuid, boolean, text) from public, anon;
grant execute on function public.privacy_save(uuid, boolean, text) to authenticated;
$u20261225000106$;
  insert into app.schema_migrations (version) values ('20261225000106_privacy_and_keys');
end $bu20261225000106$;

-- ===== 20261227000107_partner_referrals =====
do $bu20261227000107$ begin
  if exists (select 1 from app.schema_migrations where version = '20261227000107_partner_referrals') then raise notice 'already has 20261227000107_partner_referrals'; return; end if;
  execute $u20261227000107$
-- Part 88 (27 Dec 2026): referral partners.
--
-- A partner (a local influencer like Youga, a doctor, anyone who sends people) has a client account at Shaan Fitness and
-- a link to the coaching pop-up: www.shaanfitness.com/book?ref=<code> (utm_source=<code>&utm_medium=referral is added
-- for the funnel). The questions decide the plan, as for everyone. Whoever comes through the link and leaves their
-- details is that partner's referral, whatever the questions point them to (Advanced Training, Elite or VIP Coaching,
-- Day Club): members.referred_by_member_id is the partner's client account, so Clients › Client Referrals and the
-- partner's own client profile list them, like a client's referral.
-- * The owner adds a partner in Online booking › Referral partners: name, mobile, type and link code. Their client
--   account is the one with that mobile, or a new one; they sign in to the app like any client.
-- * Partners by profession: influencers and creators; doctors, physiotherapists, dietitians; coaches and trainers;
--   companies (HR, wellness); others. Each has a profile for their work (an influencer's handle and audience, a
--   doctor's specialty and clinic, a company's team size), which they keep up to date themselves in the app.
-- * The app gives each partner a dashboard for their profession: their link at work for creators (how many opened it,
--   came, are pending, joined and paid); "refer a patient" or "refer someone" for doctors, therapists, coaches and
--   companies, with what the coach should know, and how regularly that person trains when they agreed to share it.
--   For each referral: their first name and initial, plan, dates, amount paid and status. Never a mobile, email,
--   photo or other personal detail, and nothing a partner can change but their own profile.
-- * A link's code is kept on the visitor's phone for 30 days (like a team member's link). A team member's code is
--   always the team member's.
-- * Recorded at the WhatsApp-number step (booking_plan_lead), when a booking becomes an enquiry for the desk
--   (app.booking_lead) and when it's paid (app.booking_finalize): both set the booking's client.
-- * First come, first kept: someone already referred (by a client, the team or anyone), or known to the studio before,
--   keeps what they have. A partner is never their own referral.
-- * When a partner is added, people who came through their code in the 30 days before are added too (Youga's link went
--   out on 27 Dec 2026, before this part).
-- Rewards for partners are for later: the referral statuses are what they would be paid on.

create table if not exists public.referral_partners (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  code text not null check (code ~ '^[a-z0-9-]{2,24}$'),
  kind text not null default 'other' check (kind in ('influencer', 'doctor', 'physio', 'dietitian', 'coach', 'corporate', 'other')),
  -- Their profile, by profession: handle, audience, niche; specialty, practice, registration, qualification;
  -- discipline, organisation; company, team_size; profession; city, about.
  profile jsonb not null default '{}'::jsonb,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index if not exists referral_partners_code_idx on public.referral_partners (studio_id, code);
create unique index if not exists referral_partners_member_idx on public.referral_partners (member_id);
alter table public.referral_partners enable row level security;
drop policy if exists referral_partners_read on public.referral_partners;
create policy referral_partners_read on public.referral_partners for select to authenticated using (app.is_desk(studio_id));
grant select on public.referral_partners to authenticated;
-- People a partner referred directly from the app (a doctor's patient, a coach's athlete): what the coach should know,
-- and whether they agreed to share how regularly they train with the partner.
create table if not exists public.partner_referrals (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  partner_id uuid not null references public.referral_partners(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  note text check (length(note) <= 400),
  share_progress boolean not null default false,
  created_at timestamptz not null default now(),
  unique (partner_id, member_id)
);
alter table public.partner_referrals enable row level security;
drop policy if exists partner_referrals_read on public.partner_referrals;
create policy partner_referrals_read on public.partner_referrals for select to authenticated using (app.is_desk(studio_id));
grant select on public.partner_referrals to authenticated;

-- The partner whose link someone came through (with referred_by_member_id, the partner's client account).
alter table public.members add column if not exists referral_partner_id uuid references public.referral_partners(id) on delete set null;
create index if not exists members_referral_partner_idx on public.members (referral_partner_id) where referral_partner_id is not null;

-- The partner a visitor's link names: ?ref=<code> (the source's "staff"), or utm_source=<code> with utm_medium=referral.
create or replace function app.partner_of(p_studio uuid, p_source jsonb)
returns uuid language sql stable security definer set search_path = '' as $$
  with c as (select lower(nullif(trim(p_source->>'staff'), '')) as ref,
                    case when p_source->>'utm_medium' = 'referral' then lower(nullif(trim(p_source->>'utm_source'), '')) end as utm)
  select r.id from public.referral_partners r, c
  where r.studio_id = p_studio and r.active
    and ((r.code = c.ref and not exists (select 1 from public.staff s where s.studio_id = p_studio and s.active and lower(s.ref_code) = c.ref))
         or r.code = c.utm)
  order by (r.code = c.ref) desc nulls last
  limit 1
$$;

create or replace function app.credit_partner(p_member uuid, p_source jsonb, p_since timestamptz default null, p_partner uuid default null)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; r public.referral_partners; n int;
begin
  if p_member is null or p_source is null then return false; end if;
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null then return false; end if;
  select * into r from public.referral_partners where id = app.partner_of(m.studio_id, p_source) and (p_partner is null or id = p_partner);
  if r.id is null or r.member_id = m.id then return false; end if;
  update public.members set referred_by_member_id = r.member_id, referral_partner_id = r.id
  where id = m.id and referral_partner_id is null and referred_by_member_id is null and referred_by_staff_id is null
    and nullif(trim(coalesce(third_party_referral, '')), '') is null
    and created_at > coalesce(p_since, now() - interval '1 day');
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- A booking gets its client when it becomes an enquiry for the desk or is paid: credit the link's partner then.
create or replace function app.online_booking_partner()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.member_id is not null and new.member_id is distinct from old.member_id then
    perform app.credit_partner(new.member_id, new.source);
  end if;
  return new;
end $$;
drop trigger if exists online_bookings_partner on public.online_bookings;
create trigger online_bookings_partner after update of member_id on public.online_bookings
  for each row execute function app.online_booking_partner();

-- People who came through a partner's code since p_since: their bookings keep the link's source; a plan asked for on
-- WhatsApp keeps "Came from: <utm_source>." in its follow-up.
create or replace function app.partner_backfill(p_partner uuid, p_since timestamptz)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r public.referral_partners; x record; n int := 0;
begin
  select * into r from public.referral_partners where id = p_partner;
  if r.id is null then return 0; end if;
  for x in select b.member_id, b.source from public.online_bookings b
           where b.studio_id = r.studio_id and b.member_id is not null and b.source is not null and b.created_at >= p_since
             and (lower(b.source->>'staff') = r.code or lower(b.source->>'utm_source') = r.code) order by b.created_at loop
    if app.credit_partner(x.member_id, x.source, p_since, r.id) then n := n + 1; end if;
  end loop;
  for x in select f.member_id from public.follow_ups f
           where f.studio_id = r.studio_id and f.created_at >= p_since and f.notes like 'Asked for their plan on WhatsApp:%'
             and f.notes like '%Came from: ' || r.code || '.%' order by f.created_at loop
    if app.credit_partner(x.member_id, jsonb_build_object('utm_source', r.code, 'utm_medium', 'referral'), p_since, r.id) then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- A referral's status, as the partner sees it: pending (left their details), joined (a plan, payment still due),
-- paid (a plan paid in full). With their latest plan.
create or replace function app.referral_status(p_member uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((
    select jsonb_build_object('status', case when app.sub_balance(s.id) > 0 then 'joined' else 'paid' end,
      'plan', p.name, 'start', s.start_date, 'end', s.base_end_date,
      'paid', coalesce((select sum(case when x.kind = 'payment' then x.amount when x.kind = 'refund' then -x.amount else 0 end)
                        from public.payments x where x.member_id = p_member and x.status = 'paid'), 0),
      'due', app.sub_balance(s.id))
    from public.subscriptions s left join public.plans p on p.id = s.plan_id
    where s.member_id = p_member and s.deleted_at is null and s.kind <> 'trial'
    order by s.start_date desc, s.created_at desc limit 1),
    jsonb_build_object('status', 'pending', 'paid', 0, 'due', 0))
$$;
revoke all on function app.partner_of(uuid, jsonb), app.credit_partner(uuid, jsonb, timestamptz, uuid), app.online_booking_partner(),
  app.partner_backfill(uuid, timestamptz), app.referral_status(uuid) from public, anon, authenticated;

-- A partner's profile, kept to the fields for their work: short text, no markup.
create or replace function app.clean_partner_profile(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) from (
    select k, left(regexp_replace(trim(p->>k), '\s+', ' ', 'g'), case when k = 'about' then 300 else 120 end) as v
    from unnest(array['handle', 'audience', 'niche', 'specialty', 'practice', 'registration', 'qualification', 'discipline',
                      'organisation', 'company', 'team_size', 'profession', 'city', 'about']) k
    where jsonb_typeof(p) = 'object' and nullif(trim(coalesce(p->>k, '')), '') is not null) x
$$;
create or replace function app.partner_kinds() returns text[] language sql immutable as $$
  select array['influencer', 'doctor', 'physio', 'dietitian', 'coach', 'corporate', 'other'] $$;

-- Online booking › Referral partners (owner and front desk): each partner, their code and how their referrals stand.
create or replace function public.referral_partners_list(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see referral partners'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'member_id', r.member_id, 'name', pm.full_name, 'phone', pm.phone, 'code', r.code,
      'kind', r.kind, 'profile', r.profile, 'active', r.active, 'created_at', r.created_at, 'has_login', pm.user_id is not null,
      'came', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null),
      'pending', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'pending'),
      'joined', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'joined'),
      'paid', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'paid'))
      order by r.active desc, pm.full_name)
    from public.referral_partners r join public.members pm on pm.id = r.member_id where r.studio_id = p_studio), '[]'::jsonb);
end $$;

-- The owner adds a partner (name, mobile, type, link code), or changes a partner's type, or pauses or restarts them. The
-- code can't change once added: it's in the links already shared. Their client account is the one with that mobile, or
-- a new one (an enquiry; they sign in to the app like any client).
create or replace function public.referral_partner_save(p_studio uuid, p_id uuid, p_name text default null, p_phone text default null,
  p_kind text default 'other', p_code text default null, p_active boolean default true, p_profile jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_name text := left(regexp_replace(regexp_replace(trim(coalesce(p_name, '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 60);
  v_code text := lower(trim(coalesce(p_code, ''))); v_kind text := coalesce(nullif(p_kind, ''), 'other');
  v_digits text := coalesce(app.digits(p_phone), ''); v_phone text; m public.members; r public.referral_partners; v_added int := 0;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change referral partners'; end if;
  if v_kind <> all (app.partner_kinds()) then raise exception 'Choose the partner''s type.'; end if;
  if p_id is not null then
    update public.referral_partners set kind = v_kind, active = coalesce(p_active, active),
      profile = case when p_profile is null then profile else profile || app.clean_partner_profile(p_profile) end
    where id = p_id and studio_id = p_studio returning * into r;
    if r.id is null then raise exception 'Partner not found.'; end if;
    return jsonb_build_object('id', r.id, 'code', r.code, 'kind', r.kind, 'active', r.active, 'member_id', r.member_id);
  end if;
  if v_name = '' then raise exception 'Enter the partner''s name.'; end if;
  v_phone := case when length(v_digits) = 10 then v_digits when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter the partner''s 10-digit mobile number.'; end if;
  if v_code !~ '^[a-z0-9-]{2,24}$' then raise exception 'The link code is 2 to 24 small letters, numbers or dashes.'; end if;
  if exists (select 1 from public.staff s where s.studio_id = p_studio and lower(s.ref_code) = v_code) then
    raise exception 'A team member''s booking link already uses "%". Choose another code.', v_code; end if;
  if exists (select 1 from public.referral_partners x where x.studio_id = p_studio and x.code = v_code) then
    raise exception 'Another partner already uses "%". Choose another code.', v_code; end if;
  -- Same mobile number = same person.
  select x.* into m from public.members x
  where x.studio_id = p_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at limit 1;
  if m.id is null then
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (p_studio, 'enquiry', split_part(v_name, ' ', 1), nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), v_phone,
            'Other', app.today(p_studio), 'Referral partner (' || v_kind || ').')
    returning * into m;
  end if;
  if exists (select 1 from public.referral_partners x where x.member_id = m.id) then
    raise exception '% is already a referral partner.', m.full_name; end if;
  insert into public.referral_partners (studio_id, member_id, code, kind, active, created_by, profile)
  values (p_studio, m.id, v_code, v_kind, coalesce(p_active, true), app.my_staff_id(p_studio), app.clean_partner_profile(p_profile)) returning * into r;
  -- People who came through this code in the last 30 days (the code is kept on a phone for 30 days).
  v_added := app.partner_backfill(r.id, now() - interval '30 days');
  return jsonb_build_object('id', r.id, 'code', r.code, 'kind', r.kind, 'active', r.active, 'member_id', r.member_id, 'name', m.full_name, 'added', v_added);
end $$;

-- The app's "My referrals" for a partner: their link code, the counts, and each referral without personal details.
create or replace function public.my_partner_referrals()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare me public.members := app.my_member_row(); r public.referral_partners;
begin
  if me.id is null then return null; end if;
  select * into r from public.referral_partners where member_id = me.id and active;
  if r.id is null then return null; end if;
  return jsonb_build_object('code', r.code, 'kind', r.kind, 'since', r.created_at, 'name', me.first_name, 'full_name', trim(me.first_name || coalesce(' ' || nullif(trim(me.last_name), ''), '')), 'profile', r.profile,
    -- An influencer's link at work: the people who opened the booking pop-up through it (each visit once), all time and
    -- in the last 7 days. Only counts: the funnel keeps no names or numbers.
    'opened', (select count(distinct e.session) from public.booking_events e where e.studio_id = r.studio_id and e.event = 'open' and app.partner_of(r.studio_id, e.source) = r.id),
    'opened_week', (select count(distinct e.session) from public.booking_events e where e.studio_id = r.studio_id and e.event = 'open'
                    and e.created_at > now() - interval '7 days' and app.partner_of(r.studio_id, e.source) = r.id),
    'referrals', coalesce((
      select jsonb_agg(jsonb_build_object('n', q.n, 'name', q.label, 'came', q.came, 'direct', q.pr_id is not null, 'note', q.note) || q.st
        -- How regularly they train, only for someone who agreed to share it with this partner (a doctor's patient).
        || case when q.share then jsonb_build_object('sessions_30', (select count(*) from public.attendance a where a.member_id = q.mid
                  and a.status = 'present' and a.date > app.today(r.studio_id) - 30),
                'last_visit', (select max(a.date) from public.attendance a where a.member_id = q.mid and a.status = 'present')) else '{}'::jsonb end
        order by q.came desc)
      from (select row_number() over (order by m.created_at) as n, m.id as mid, m.created_at as came, app.referral_status(m.id) as st,
                   trim(m.first_name || coalesce(' ' || left(nullif(trim(m.last_name), ''), 1) || '.', '')) as label,
                   pr.id as pr_id, pr.note, coalesce(pr.share_progress, false) as share
            from public.members m left join public.partner_referrals pr on pr.member_id = m.id and pr.partner_id = r.id
            where m.referral_partner_id = r.id and m.deleted_at is null) q), '[]'::jsonb));
end $$;

-- A partner refers someone from the app (a doctor's patient, a coach's athlete, a company's employee): their name, mobile
-- and what the coach should know. They become an enquiry for the front desk, with a follow-up to call them, and the
-- partner's referral (first come, first kept: someone already known keeps what they had, and the partner isn't told
-- whether they were). Up to 20 a day.
create or replace function public.partner_refer(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me public.members := app.my_member_row(); r public.referral_partners; m public.members; v_name text; v_digits text; v_phone text;
  v_note text := nullif(left(regexp_replace(trim(coalesce(p->>'note', '')), '\s+', ' ', 'g'), 400), ''); v_first text; v_last text; v_who text; v_new boolean := false;
begin
  select * into r from public.referral_partners where member_id = me.id and active;
  if me.id is null or r.id is null then raise exception 'This is for Shaan Fitness referral partners.'; end if;
  v_name := left(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 60);
  if v_name = '' then raise exception 'Enter their name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter their 10-digit mobile number.'; end if;
  if app.same_phone(me.phone, v_phone) then raise exception 'That''s your own number. Enter the mobile number of the person you''re referring.'; end if;
  if (select count(*) from public.partner_referrals x where x.partner_id = r.id and x.created_at > now() - interval '1 day') >= 20 then
    raise exception 'That''s 20 referrals today. The team will call them; add more tomorrow.'; end if;
  select x.* into m from public.members x where x.studio_id = r.studio_id and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := split_part(v_name, ' ', 1); v_last := left(nullif(trim(substr(v_name, length(v_first) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes, referred_by_member_id, referral_partner_id)
    values (r.studio_id, 'enquiry', v_first, v_last, v_phone, 'Other', app.today(r.studio_id), 'Referred by ' || me.full_name || '.', r.member_id, r.id)
    returning * into m;
    v_new := true;
  end if;
  if m.referral_partner_id = r.id then
    insert into public.partner_referrals (studio_id, partner_id, member_id, note, share_progress)
    values (r.studio_id, r.id, m.id, v_note, coalesce((p->>'share_progress')::boolean, false))
    on conflict (partner_id, member_id) do update set note = coalesce(excluded.note, partner_referrals.note), share_progress = excluded.share_progress;
  end if;
  v_who := me.full_name || ' (' || case r.kind when 'doctor' then 'doctor' when 'physio' then 'physiotherapist' when 'dietitian' then 'dietitian'
    when 'coach' then 'coach' when 'corporate' then 'company' when 'influencer' then 'influencer' else 'partner' end || ')';
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (r.studio_id, m.id, 'Referral', now(), 'open', 'Phone',
    'Referred by ' || v_who || ': ' || v_name || '.' || coalesce(' What the coach should know: ' || v_note, '')
    || case when v_new then '' else ' (Already in our records.)' end || ' Call to book their first session.', 'system');
  perform app.add_alert(r.studio_id, 'booking', m.id, me.full_name || ' referred ' || v_name, coalesce(v_note, 'Call to book their first session.'), '/clients/' || m.id, null);
  return jsonb_build_object('ok', true);
end $$;

-- A partner keeps their own profile up to date (the fields for their work only).
create or replace function public.partner_profile_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me public.members := app.my_member_row(); r public.referral_partners;
begin
  if me.id is null then raise exception 'This is for Shaan Fitness referral partners.'; end if;
  update public.referral_partners set profile = app.clean_partner_profile(p) where member_id = me.id and active returning * into r;
  if r.id is null then raise exception 'This is for Shaan Fitness referral partners.'; end if;
  return r.profile;
end $$;

revoke all on function app.clean_partner_profile(jsonb) from public, anon;
revoke all on function public.referral_partners_list(uuid), public.referral_partner_save(uuid, uuid, text, text, text, text, boolean, jsonb),
  public.my_partner_referrals(), public.partner_refer(jsonb), public.partner_profile_save(jsonb) from public, anon;
grant execute on function public.referral_partners_list(uuid), public.referral_partner_save(uuid, uuid, text, text, text, text, boolean, jsonb),
  public.my_partner_referrals(), public.partner_refer(jsonb), public.partner_profile_save(jsonb) to authenticated;

-- Their WhatsApp number for their plan (part 29), now crediting the link's partner. Otherwise as it was.
create or replace function public.booking_plan_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_summary text; v_url text; v_text text; v_source jsonb := app.clean_source(p->'source'); v_msg uuid;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  v_prog := app.booking_program(cfg, p->>'recommended');
  if v_prog is null then raise exception 'Choose a program first.'; end if;
  -- Only letters and spaces: this goes into a message sent from the studio's number.
  v_name := left(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 40);
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30
     or (select count(*) from public.follow_ups f join public.members x on x.id = f.member_id
         where x.studio_id = v_studio and app.same_phone(x.phone, v_phone) and f.notes like 'Asked for their plan on WhatsApp%' and f.created_at > now() - interval '1 day') >= 2 then
    return jsonb_build_object('ok', true);   -- already sent today: no second message
  end if;
  v_summary := nullif(left(trim(coalesce(p->'consult'->>'summary', '')), 600), '');

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := coalesce(nullif(split_part(v_name, ' ', 1), ''), 'Website');
    v_last := left(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  end if;

  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/book?plan=' || (v_prog->>'code');
  v_text := 'Hi ' || coalesce(nullif(split_part(v_name, ' ', 1), ''), m.first_name) || ', here is the plan our consultation picked for you at Shaan Fitness:' || E'\n\n'
    || (v_prog->>'name') || coalesce(': ' || (v_prog->>'format'), '') || '.' || E'\n\n'
    || 'See the live times and prices and book your seat: ' || v_url || E'\n'
    || 'Questions? Reply here and a coach will help.';
  v_msg := app.queue_message(m, 'whatsapp', 'enquiry', v_text, null, 'plan:' || m.id || ':' || to_char(now(), 'YYYYMMDD'));
  update public.messages set scope = 'website' where id = v_msg;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, m.id, 'Ready To Sign Up', now(), 'open', 'Phone',
    'Asked for their plan on WhatsApp: ' || (v_prog->>'name') || ' recommended.' || coalesce(' ' || v_summary, '')
    || coalesce(' Came from: ' || app.source_name(v_source) || '.', '') || ' Call to help them pick a time and book.', 'system')
  on conflict do nothing;
  perform app.add_alert(v_studio, 'booking', m.id, coalesce(nullif(v_name, ''), m.first_name) || ' asked for their plan: ' || (v_prog->>'name'),
    coalesce(v_summary, 'From the website consultation.'), '/online-bookings', null);
  perform app.credit_partner(m.id, v_source);   -- part 88: a partner's link makes them the partner's referral
  perform app.track_event(v_studio, p->>'session', 'lead', v_prog->>'code', null, v_source);
  return jsonb_build_object('ok', true);
end $$;

$u20261227000107$;
  insert into app.schema_migrations (version) values ('20261227000107_partner_referrals');
end $bu20261227000107$;

-- ===== 20261227000108_group_calendar =====
do $bu20261227000108$ begin
  if exists (select 1 from app.schema_migrations where version = '20261227000108_group_calendar') then raise notice 'already has 20261227000108_group_calendar'; return; end if;
  execute $u20261227000108$
-- Part 89 (27 Dec 2026): group calendars for coached groups (Advanced Training).
--
-- A coached group runs in groups of 12 weeks (its longest whole-4-weeks length on sale), the first on a set Monday, with
-- a week (or more) between groups: Mon 4 Jan to Sun 28 Mar 2027, then Mon 5 Apr to Sun 27 Jun, and so on.
-- * 12 weeks start only on a group's first day, and the next one can always be pre-booked (past the usual window).
-- * 4 weeks start only at a 4-week block of a group: 4 Jan, 1 Feb, 1 Mar; then 5 Apr, 3 May, 31 May.
-- * Any other length (1 day, 1 week, own length) starts once the first group has begun, and finishes by the end of the
--   group it starts in, or within the weeks between groups.
-- * Before the first group starts: 12 weeks or 4 weeks, both from its first day.
-- The website offers only these dates; booking_start and booking_request refuse any other (a check on new bookings).
-- Settings: programs[].group = {"first": "2027-01-04", "gap_weeks": 1}, in Online booking. A coached group can also
-- sell 1 day, 1 week and own lengths, priced by the system from 4 and 12 weeks: a longer stay never costs more a day.
-- Advanced Training gets its calendar and those lengths: 1 day ₹799, 1 week ₹1,999, own lengths in between.

-- The calendar of a program: its first group, its length (the longest whole-4-weeks length on sale), the 4-week block
-- and the cycle (the group and the weeks after it). Null for a program without one.
create or replace function app.group_info(prog jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(prog->'group') = 'object' and nullif(prog->'group'->>'first', '') is not null and l.len is not null then
    jsonb_build_object('first', (prog->'group'->>'first')::date, 'len', l.len, 'block', 28,
      'cycle', l.len + 7 * coalesce(nullif(prog->'group'->>'gap_weeks', '')::int, 1)) end
  from (select max((t->>'days')::int) as len from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
        where coalesce(t->>'sale', 'on') = 'on' and not coalesce((t->>'auto')::boolean, false) and (t->>'days')::int >= 28 and (t->>'days')::int % 28 = 0) l
$$;

-- The first day of the first group starting on or after p_from.
create or replace function app.group_next_start(g jsonb, p_from date)
returns date language sql immutable as $$
  select case when g is null then null
    when p_from <= (g->>'first')::date then (g->>'first')::date
    else (g->>'first')::date + (g->>'cycle')::int * ceil((p_from - (g->>'first')::date)::numeric / (g->>'cycle')::int)::int end
$$;

-- Why a start date isn't open for a length of a program with a calendar, or null when it is.
create or replace function app.group_start_problem(prog jsonb, term jsonb, p_start date, p_today date)
returns text language plpgsql immutable as $$
declare g jsonb := app.group_info(prog); v_first date; v_len int; v_cycle int; v_days int := (term->>'days')::int; v_k int; v_s date; v_off int; v_end date;
begin
  if g is null or term is null or p_start is null then return null; end if;
  v_first := (g->>'first')::date; v_len := (g->>'len')::int; v_cycle := (g->>'cycle')::int;
  if v_days = v_len or (v_days % 28 = 0 and v_days >= 28 and not coalesce((term->>'flexible')::boolean, false)) then
    -- A group (12 weeks) on a group's first day; whole 4 weeks at a block.
    if p_start < v_first then return format('%s start on %s.', term->>'label', to_char(v_first, 'FMDay FMDD Mon')); end if;
    v_k := (p_start - v_first) / v_cycle; v_s := v_first + v_k * v_cycle; v_off := p_start - v_s;
    if v_days = v_len then
      if v_off <> 0 then return format('%s start on a group''s first day: %s.', term->>'label', to_char(app.group_next_start(g, p_start), 'FMDay FMDD Mon')); end if;
    elsif v_off % 28 <> 0 or v_off + v_days > v_len then
      return format('%s start at the beginning of a 4-week block of the group, like %s.', term->>'label',
        to_char(case when v_off < v_len - v_days + 1 then v_s + 28 * ceil(v_off / 28.0)::int else app.group_next_start(g, p_start) end, 'FMDay FMDD Mon'));
    end if;
    return null;
  end if;
  -- Any other length: once the first group has begun, inside one group or the weeks between groups.
  if p_today < v_first or p_start < v_first then
    return format('Until the group starts on %s, book 12 weeks or 4 weeks from that day.', to_char(v_first, 'FMDay FMDD Mon'));
  end if;
  v_k := (p_start - v_first) / v_cycle; v_s := v_first + v_k * v_cycle;
  v_end := case when p_start - v_s < v_len then v_s + v_len - 1 else v_s + v_cycle - 1 end;
  if p_start + v_days - 1 > v_end then
    return format('%s from %s would run past %s, when this group ends. Pick a shorter length or another start.', term->>'label',
      to_char(p_start, 'FMDD Mon'), to_char(v_end, 'FMDay FMDD Mon'));
  end if;
  return null;
end $$;

-- New online bookings keep to the calendar (booking_start and booking_request both make one).
create or replace function app.online_booking_group_check()
returns trigger language plpgsql security definer set search_path = '' as $$
declare cfg jsonb := app.booking_settings(new.studio_id); prog jsonb := app.booking_program(cfg, new.program); v_problem text;
begin
  if app.group_info(prog) is null then return new; end if;
  v_problem := app.group_start_problem(prog, app.booking_term(prog, new.term), new.start_date, app.today(new.studio_id));
  if v_problem is not null then raise exception '%', v_problem; end if;
  return new;
end $$;
revoke all on function app.online_booking_group_check() from public, anon, authenticated;
drop trigger if exists online_bookings_group_check on public.online_bookings;
create trigger online_bookings_group_check before insert on public.online_bookings
  for each row execute function app.online_booking_group_check();

-- The booking window (part 32), now reaching a group's next first day.
create or replace function app.booking_window(p_studio uuid, prog jsonb, cfg jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_first date; v_min date; v_max date; g jsonb := app.group_info(prog); v_next date;
begin
  -- Self training (Day Club, 5AM Club) can start today while one of its times is still to come today; coaching starts
  -- tomorrow at the earliest, so the coach can plan the first session.
  v_first := case when prog->>'family' = 'general' and exists (
      select 1 from public.online_slots s where s.studio_id = p_studio and s.program = prog->>'code' and s.active and not s.restricted
        and s.start_time > app.now_time(p_studio)) then v_today else v_today + 1 end;
  v_min := greatest(v_first, coalesce(nullif(prog->>'start_from', '')::date, v_first));
  if extract(isodow from v_min) = 7 then v_min := v_min + 1; end if;
  v_max := v_min + least(greatest(coalesce((cfg->>'days_ahead')::int, 60), 7), 180);
  -- Part 89: a group's next first day can always be pre-booked, even past the usual window.
  if g is not null then
    v_next := app.group_next_start(g, v_min);
    if v_next is not null and v_next > v_max then v_max := v_next; end if;
  end if;
  return jsonb_build_object('min', v_min, 'max', v_max,
    'open', nullif(prog->>'sale_from', '') is null or v_today >= (prog->>'sale_from')::date,
    'opens', nullif(prog->>'sale_from', ''));
end $$;


-- Programs as saved from Online booking (part 39), now with group calendars and short lengths for coached groups.
create or replace function app.clean_booking_programs(p jsonb)
returns jsonb language plpgsql immutable as $$
declare o jsonb; t jsonb; v_out jsonb := '[]'::jsonb; v_terms jsonb; v_codes text[] := '{}'; v_tcodes text[]; v_name text; v_code text; v_tcode text;
  v_days int; v_sessions int; v_ext int; v_price numeric; v_gp numeric; v_inc jsonb; v_sale text; v_auto boolean; v_day numeric; v_week numeric;
  v_short boolean; v_group jsonb; v_gfirst date; v_ggap int;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) = 0 then raise exception 'Add at least one program'; end if;
  if jsonb_array_length(p) > 10 then raise exception 'At most 10 programs'; end if;
  for o in select * from jsonb_array_elements(p) loop
    v_code := lower(trim(coalesce(o->>'code', '')));
    v_name := left(regexp_replace(trim(coalesce(o->>'name', '')), '\s+', ' ', 'g'), 60);
    if v_code !~ '^[a-z0-9_]{2,20}$' then raise exception 'A program code must be 2 to 20 letters or numbers (%)', coalesce(nullif(v_name, ''), v_code); end if;
    if v_code = any (v_codes) then raise exception 'Two programs have the code %', v_code; end if;
    v_codes := v_codes || v_code;
    if v_name = '' then raise exception 'Every program needs a name'; end if;
    if coalesce(o->>'family', '') not in ('coaching', 'general') then raise exception 'Choose coaching or general for %', v_name; end if;
    if coalesce(o->>'kind', '') not in ('gym', 'pt') then raise exception 'Choose gym or personal training for %', v_name; end if;
    if jsonb_typeof(o->'terms') <> 'array' or jsonb_array_length(o->'terms') = 0 then raise exception 'Add a plan length to %', v_name; end if;
    if jsonb_array_length(o->'terms') > 8 then raise exception '% has more than 8 plan lengths', v_name; end if;
    -- Part 89: a coached group (gym, not personal training) can also sell 1 day, 1 week and own lengths.
    v_short := o->>'family' = 'general' or (o->>'family' = 'coaching' and o->>'kind' = 'gym');
    begin
      perform nullif(o->>'sale_from', '')::date, nullif(o->>'start_from', '')::date;
    exception when others then raise exception 'Check the dates of %', v_name;
    end;
    v_terms := '[]'::jsonb; v_tcodes := '{}';
    for t in select * from jsonb_array_elements(o->'terms') loop
      v_tcode := lower(trim(coalesce(t->>'code', '')));
      if v_tcode !~ '^[a-z0-9]{1,8}$' then raise exception 'A plan length code must be 1 to 8 letters or numbers (%)', v_name; end if;
      if v_tcode ~ '^[dm][0-9]+$' then raise exception 'Plan length codes like % are kept for flexible lengths (%)', v_tcode, v_name; end if;
      v_sale := coalesce(nullif(t->>'sale', ''), 'on');
      if v_sale not in ('on', 'shown', 'off') then raise exception 'Choose on sale, shown or hidden for each plan length (%)', v_name; end if;
      v_auto := coalesce((t->>'auto')::boolean, false) and v_short;
      if v_tcode = any (v_tcodes) then raise exception '% has two plan lengths with the code %', v_name, v_tcode; end if;
      v_tcodes := v_tcodes || v_tcode;
      begin
        v_days := round(nullif(trim(t->>'days'), '')::numeric)::int;
        v_sessions := round(nullif(trim(t->>'sessions'), '')::numeric)::int;
        v_ext := coalesce(round(nullif(trim(t->>'extension_days'), '')::numeric)::int, 0);
        v_price := round(nullif(trim(t->>'price'), '')::numeric);
        v_gp := round(nullif(trim(t->>'general_price'), '')::numeric);
      exception when others then raise exception 'Days, sessions and prices must be numbers (%)', v_name;
      end;
      if v_days is null or v_days < 1 or v_days > 400 then raise exception 'Days must be between 1 and 400 (%)', v_name; end if;
      if v_sessions is not null and (v_sessions < 1 or v_sessions > 400) then raise exception 'Sessions must be between 1 and 400 (%)', v_name; end if;
      if v_ext < 0 or v_ext > 120 then raise exception 'Extension must be 0 to 120 days (%)', v_name; end if;
      if v_price is not null and (v_price < 1 or v_price > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
      if v_gp is not null and (v_gp < 1 or v_gp > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
      if o->>'family' = 'coaching' and v_price is null and v_sale <> 'off' and not v_auto then raise exception 'Give % a price for %', v_name, coalesce(nullif(trim(t->>'label'), ''), v_tcode); end if;
      v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', v_tcode,
        'label', coalesce(left(nullif(trim(t->>'label'), ''), 30), v_tcode), 'days', v_days, 'sessions', v_sessions, 'extension_days', v_ext,
        'price', v_price, 'general_price', v_gp, 'steam', left(nullif(trim(coalesce(t->>'steam', '')), ''), 120),
        'sale', v_sale, 'auto', v_auto));
    end loop;
    if not exists (select 1 from jsonb_array_elements(v_terms) x where x->>'sale' = 'on' and not (x->>'auto')::boolean) and coalesce((o->>'active')::boolean, true) then
      raise exception 'Keep at least one plan length of 1 month or more on sale for %, or stop selling it online', v_name;
    end if;
    begin
      v_day := coalesce(nullif(o->'pricing'->>'day', '')::numeric, 0.22); v_week := coalesce(nullif(o->'pricing'->>'week', '')::numeric, 0.45);
    exception when others then raise exception 'The day pass and week prices are a share of 1 month, like 0.22 (%)', v_name;
    end;
    if v_day not between 0.05 and 1 or v_week not between 0.1 and 1 or v_week <= v_day then
      raise exception 'A day pass costs 5%% to 100%% of a month, and a week more than a day (%)', v_name;
    end if;
    -- Part 89: the group calendar (the first group's first day, a Monday, and the weeks between groups).
    v_group := null;
    if o->>'family' = 'coaching' and o->>'kind' = 'gym' and jsonb_typeof(o->'group') = 'object' and nullif(o->'group'->>'first', '') is not null then
      begin
        v_gfirst := (o->'group'->>'first')::date;
        v_ggap := coalesce(round(nullif(trim(o->'group'->>'gap_weeks'), '')::numeric)::int, 1);
      exception when others then raise exception 'Check the group dates of %', v_name;
      end;
      if extract(isodow from v_gfirst) <> 1 then raise exception 'A group starts on a Monday (%)', v_name; end if;
      if v_ggap < 0 or v_ggap > 12 then raise exception 'Between groups: 0 to 12 weeks (%)', v_name; end if;
      if not exists (select 1 from jsonb_array_elements(v_terms) x where x->>'sale' = 'on' and not (x->>'auto')::boolean and (x->>'days')::int >= 28 and (x->>'days')::int % 28 = 0) then
        raise exception 'A group needs a length of whole 4 weeks on sale (%)', v_name; end if;
      v_group := jsonb_build_object('first', v_gfirst, 'gap_weeks', v_ggap);
    end if;
    v_inc := coalesce((select jsonb_agg(left(trim(x), 120)) from jsonb_array_elements_text(case when jsonb_typeof(o->'includes') = 'array' then o->'includes' else '[]'::jsonb end) x
                       where trim(x) <> ''), '[]'::jsonb);
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', v_code, 'name', v_name, 'family', o->>'family', 'kind', o->>'kind',
      'active', coalesce((o->>'active')::boolean, true),
      'format', left(nullif(trim(coalesce(o->>'format', '')), ''), 120), 'summary', left(nullif(trim(coalesce(o->>'summary', '')), ''), 200),
      'sale_from', nullif(o->>'sale_from', ''), 'start_from', nullif(o->>'start_from', ''), 'includes', v_inc, 'terms', v_terms,
      'flexible', coalesce((o->>'flexible')::boolean, false) and v_short,
      'pricing', jsonb_build_object('day', round(v_day, 3), 'week', round(v_week, 3)),
      'group', v_group));
  end loop;
  return v_out;
end $$;


-- Advanced Training: its calendar (first group Mon 4 Jan 2027, a week between groups), and 1 day, 1 week and own
-- lengths: 1 day 16% and 1 week 40% of 4 weeks (₹799 and ₹1,999 at ₹4,999), own lengths priced in between. Only
-- where Advanced Training has no calendar yet, so running this again changes nothing.
update public.studios s set settings = jsonb_set(s.settings, '{booking,programs}', (
  select jsonb_agg(case when p->>'code' = 'advanced' and p->'group' is null then
    p || jsonb_build_object('group', jsonb_build_object('first', '2027-01-04', 'gap_weeks', 1), 'flexible', true,
      'pricing', jsonb_build_object('day', 0.16, 'week', 0.4),
      'terms', jsonb_build_array(
        jsonb_build_object('code', '1d', 'label', '1 day', 'days', 1, 'sessions', 1, 'extension_days', 0, 'price', null, 'general_price', null, 'steam', null, 'sale', 'on', 'auto', true),
        jsonb_build_object('code', '1w', 'label', '1 week', 'days', 7, 'sessions', null, 'extension_days', 0, 'price', null, 'general_price', null, 'steam', null, 'sale', 'on', 'auto', true))
        || (select coalesce(jsonb_agg(t), '[]'::jsonb) from jsonb_array_elements(p->'terms') t where t->>'code' not in ('1d', '1w')))
    else p end order by o)
  from jsonb_array_elements(app.booking_settings(s.id)->'programs') with ordinality x(p, o)))
where s.settings ? 'booking' and jsonb_typeof(s.settings->'booking'->'programs') = 'array'
  and exists (select 1 from jsonb_array_elements(s.settings->'booking'->'programs') p where p->>'code' = 'advanced' and p->'group' is null);
$u20261227000108$;
  insert into app.schema_migrations (version) values ('20261227000108_group_calendar');
end $bu20261227000108$;

-- ===== 20261227000109_online_billing =====
do $bu20261227000109$ begin
  if exists (select 1 from app.schema_migrations where version = '20261227000109_online_billing') then raise notice 'already has 20261227000109_online_billing'; return; end if;
  execute $u20261227000109$
-- Part 90: online training in billing, and the app for online clients.
-- 1. Every online package is a plan in billing (category "Online Training"), kept in step both ways: the desk bills it
--    like any plan (Add or Renew Subscription), and the bill starts or renews the client's online training.
-- 2. Online training sold in the app (Razorpay) or started from Online Training makes its bill and receipt, so it shows
--    in billing, receipts, registers and reports like everything else.
-- 3. An online plan is not a studio membership: it doesn't open the door or the fingerprint device, and the studio's
--    "we miss you" messages and at-risk checks (both about coming to the studio) leave it out.
-- 4. The app knows who trains online (no studio plan running or booked): their app is built around online coaching
--    until they choose to train at the studio.

alter table public.plans add column if not exists online_package_id uuid references public.online_packages(id) on delete set null;
create unique index if not exists plans_online_package_uidx on public.plans (online_package_id) where online_package_id is not null;
alter table public.online_clients add column if not exists subscription_id uuid references public.subscriptions(id) on delete set null;
create index if not exists online_clients_subscription_idx on public.online_clients (subscription_id) where subscription_id is not null;
alter table public.online_clients drop constraint if exists online_clients_method_check;
alter table public.online_clients add constraint online_clients_method_check
  check (method is null or method in ('razorpay', 'cash', 'upi', 'card', 'bank', 'free', 'bill'));

-- The membership category online plans sit in (not listed among the studio's services in the app), made when first needed.
create or replace function app.online_service(p_studio uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid;
begin
  select id into v_id from public.services where studio_id = p_studio and name = 'Online Training';
  if v_id is null then
    insert into public.services (studio_id, name, show_in_app, active, sort) values (p_studio, 'Online Training', false, true, 990)
    on conflict (studio_id, name) do nothing returning id into v_id;
    if v_id is null then select id into v_id from public.services where studio_id = p_studio and name = 'Online Training'; end if;
  end if;
  return v_id;
end $$;

create or replace function app.is_online_plan(p_plan uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_plan is not null and exists (select 1 from public.plans p where p.id = p_plan and p.online_package_id is not null)
$$;

-- A package's plan: same name, length (weeks in days) and rupee price; on or off with the package.
create or replace function app.online_package_plan(p public.online_packages)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid; v_service uuid := app.online_service(p.studio_id); v_price numeric := coalesce(nullif(p.prices->>'INR', '')::numeric, 0);
begin
  select id into v_id from public.plans where online_package_id = p.id;
  if v_id is null then
    insert into public.plans (studio_id, name, kind, service_ids, show_in_app, terms, tenure_value, tenure_unit, price, active,
      unlimited_sessions, includes_personal_coach, app_level, app_sequence, online_package_id)
    values (p.studio_id, p.name, 'gym', case when v_service is null then '{}'::uuid[] else array[v_service] end, false, p.summary,
      p.weeks * 7, 'days', v_price, p.active, true, true, 'coaching', 900 + p.sort, p.id)
    returning id into v_id;
  else
    update public.plans set name = p.name, tenure_value = p.weeks * 7, tenure_unit = 'days', price = v_price, discount_price = null, active = p.active,
      service_ids = case when v_service = any (service_ids) then service_ids else service_ids || v_service end
    where id = v_id and ((name, tenure_value, tenure_unit, price, discount_price, active) is distinct from (p.name, p.weeks * 7, 'days', v_price, null::numeric, p.active)
                         or not (v_service = any (service_ids)));
  end if;
  return v_id;
end $$;

create or replace function app.online_package_synced()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.online_package_plan(new);
  return null;
end $$;
drop trigger if exists online_packages_plan on public.online_packages;
create trigger online_packages_plan after insert or update of name, weeks, prices, active, summary on public.online_packages
  for each row execute function app.online_package_synced();

-- The other way: the plan changed in Membership Plans changes its package (name, price, on or off, whole weeks).
create or replace function app.online_plan_synced()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_price numeric := coalesce(new.discount_price, new.price);
begin
  if new.online_package_id is null then return null; end if;
  update public.online_packages set name = new.name, active = new.active,
    prices = case when v_price > 0 then prices || jsonb_build_object('INR', v_price) else prices - 'INR' end,
    weeks = case when new.tenure_unit = 'days' and new.tenure_value % 7 = 0 and new.tenure_value between 7 and 728 then new.tenure_value / 7 else weeks end,
    updated_at = now()
  where id = new.online_package_id
    and (name, active, nullif(prices->>'INR', '')::numeric, weeks) is distinct from
        (new.name, new.active, nullif(v_price, 0),
         case when new.tenure_unit = 'days' and new.tenure_value % 7 = 0 and new.tenure_value between 7 and 728 then new.tenure_value / 7 else weeks end);
  return null;
end $$;
drop trigger if exists plans_online_package on public.plans;
create trigger plans_online_package after update of name, price, discount_price, active, tenure_value, tenure_unit on public.plans
  for each row when (new.online_package_id is not null) execute function app.online_plan_synced();

select app.online_package_plan(p) from public.online_packages p;

-- Online training sold in the app or started from Online Training: its bill, and the receipt for what was paid.
-- The bill is in rupees: what was paid when it was rupees, else the package's rupee price (the payment's own currency
-- is on the bill's note).
create or replace function app.online_bill(p_id uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; pk public.online_packages; pl public.plans; st public.studios; v_plan uuid; v_today date;
  v_full numeric; v_net numeric; v_rate numeric := 0; v_sub public.subscriptions; v_date date; v_mode text;
begin
  select * into c from public.online_clients where id = p_id for update;
  if c.id is null or c.subscription_id is not null or c.status not in ('active', 'paused') then return c.subscription_id; end if;
  select * into pk from public.online_packages where id = c.package_id;
  if pk.id is null then return null; end if;
  v_plan := app.online_package_plan(pk);
  select * into pl from public.plans where id = v_plan;
  select * into st from public.studios where id = c.studio_id;
  v_today := app.today(c.studio_id);
  v_date := least(v_today, coalesce((c.paid_at at time zone coalesce(nullif(st.timezone, ''), 'Asia/Kolkata'))::date, v_today));
  v_full := case when c.method = 'free' then 0 when c.currency = 'INR' then coalesce(c.amount, 0) else coalesce(nullif(pk.prices->>'INR', '')::numeric, 0) end;
  -- Prices include tax: with GST on, the bill is split so its total is what was paid (as online booking does).
  if coalesce((st.settings->'gst'->>'enabled')::boolean, false) then v_rate := coalesce((st.settings->'gst'->>'rate')::numeric, 0); end if;
  v_net := v_full;
  if v_rate > 0 and v_full > 0 then
    v_net := floor(v_full / (1 + v_rate / 100) * 100) / 100;
    -- To the paisa: the largest price before tax whose total isn't more than what was paid.
    while v_net + 0.01 + round((v_net + 0.01) * v_rate / 100, 2) <= v_full loop v_net := v_net + 0.01; end loop;
    while v_net > 0 and v_net + round(v_net * v_rate / 100, 2) > v_full loop v_net := v_net - 0.01; end loop;
  end if;
  perform set_config('app.online_bill', 'on', true);
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, base_price, selling_price, gst_rate,
    trainer_id, note, balance_due_date)
  values (c.studio_id, c.member_id, pl.id, 'gym', v_date, c.start_date, c.end_date, greatest(pl.price, v_full), v_net, v_rate, c.coach_id,
    left('Online training' || case c.method when 'razorpay' then ', paid in the app' when 'free' then ', given free' else ', started from Online Training' end
      || case when c.currency <> 'INR' and c.amount is not null then ' (' || c.currency || ' ' || c.amount || ')' else '' end
      || coalesce('. Razorpay ' || c.rzp_payment_id, '') || '.', 500),
    c.start_date)
  returning * into v_sub;
  update public.online_clients set subscription_id = v_sub.id, updated_at = now() where id = c.id;
  if v_full > 0 then
    v_mode := case c.method when 'razorpay' then 'RazorPay' when 'cash' then 'CASH' when 'upi' then 'UPI' when 'card' then 'Card'
                            when 'bank' then 'NEFT or Bank Transfer' else 'ONLINE' end;
    insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status, reference, note)
    values (c.studio_id, c.member_id, v_sub.id, 'payment', 'subscription', v_date, least(v_full, v_sub.total_amount), v_mode, 'paid', c.rzp_payment_id,
            case when c.method = 'razorpay' then 'Paid in the app' else 'Online training' end);
  end if;
  perform set_config('app.online_bill', '', true);
  return v_sub.id;
end $$;

-- The desk bills an online plan (Add or Renew Subscription): that starts the client's online training, or renews the
-- one running to the new bill's end.
create or replace function app.online_from_bill()
returns trigger language plpgsql security definer set search_path = '' as $$
declare pk public.online_packages; c public.online_clients; v_weeks int;
begin
  if new.kind = 'trial' or new.plan_id is null or coalesce(current_setting('app.online_bill', true), '') = 'on' then return null; end if;
  select k.* into pk from public.plans p join public.online_packages k on k.id = p.online_package_id where p.id = new.plan_id;
  if pk.id is null then return null; end if;
  v_weeks := greatest(1, least(104, ceil((new.end_date - new.start_date + 1) / 7.0)::int));
  select * into c from public.online_clients where member_id = new.member_id and status in ('active', 'paused') order by created_at desc limit 1;
  if c.id is not null then
    update public.online_clients set package_id = pk.id, package_name = pk.name, subscription_id = new.id,
      end_date = greatest(coalesce(end_date, new.end_date), new.end_date),
      weeks = greatest(1, least(104, ceil((greatest(coalesce(end_date, new.end_date), new.end_date) - coalesce(start_date, new.start_date) + 1) / 7.0)::int)),
      coach_id = coalesce(new.trainer_id, coach_id), updated_at = now()
    where id = c.id returning * into c;
    insert into public.notifications (studio_id, member_id, title, body)
    values (c.studio_id, c.member_id, 'Online training renewed', 'Your ' || c.package_name || ' now runs until ' || to_char(c.end_date, 'FMDD Mon YYYY') || '.');
    return null;
  end if;
  select * into c from public.online_clients where member_id = new.member_id and status in ('requested', 'pending') order by created_at desc limit 1;
  if c.id is null then
    insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, currency, created_by)
    values (new.studio_id, new.member_id, pk.id, pk.name, v_weeks, 'pending', 'INR', (select auth.uid())) returning * into c;
  end if;
  update public.online_clients set package_id = pk.id, package_name = pk.name, weeks = v_weeks, start_date = new.start_date, end_date = new.end_date,
    amount = new.total_amount, currency = 'INR', method = 'bill', coach_id = coalesce(new.trainer_id, coach_id), subscription_id = new.id,
    rzp_order_id = null, updated_at = now()
  where id = c.id;
  perform app.online_paid(c.id, null, 'bill');
  return null;
end $$;
drop trigger if exists subscriptions_online on public.subscriptions;
create trigger subscriptions_online after insert on public.subscriptions for each row execute function app.online_from_bill();

-- The bill changes: new dates (an extension, a freeze, an edit) move the online training's end; a deleted or cancelled
-- bill stops it; a bill upgraded, downgraded or transferred away ends it (a new online bill starts or renews it again).
create or replace function app.online_bill_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(current_setting('app.online_bill', true), '') = 'on' then return null; end if;
  if new.deleted_at is not null or new.cancelled_at is not null then
    update public.online_clients set status = 'cancelled', updated_at = now() where subscription_id = new.id and status in ('active', 'paused');
  elsif new.status <> 'live' then
    update public.online_clients set status = 'ended', end_date = least(coalesce(end_date, app.today(studio_id)), app.today(studio_id)), updated_at = now()
    where subscription_id = new.id and status in ('active', 'paused');
  elsif new.end_date is distinct from old.end_date or new.start_date is distinct from old.start_date then
    update public.online_clients set end_date = new.end_date, start_date = case when start_date = old.start_date then new.start_date else start_date end,
      updated_at = now()
    where subscription_id = new.id and status in ('active', 'paused');
  end if;
  return null;
end $$;
drop trigger if exists subscriptions_online_changed on public.subscriptions;
create trigger subscriptions_online_changed after update on public.subscriptions
  for each row when (old.deleted_at is distinct from new.deleted_at or old.cancelled_at is distinct from new.cancelled_at or old.status is distinct from new.status
                     or old.start_date is distinct from new.start_date or old.base_end_date is distinct from new.base_end_date
                     or old.extension_days is distinct from new.extension_days or old.frozen_days is distinct from new.frozen_days)
  execute function app.online_bill_changed();

-- The desk makes the bill for online training started before this part (Online Training › a client › Make the bill).
create or replace function public.online_make_bill(p_id uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; v_id uuid;
begin
  select * into c from public.online_clients where id = p_id;
  if c.id is null or not app.is_desk(c.studio_id) then raise exception 'You can''t bill this client''s online training'; end if;
  if c.subscription_id is not null then raise exception 'This online training already has its bill'; end if;
  if c.status not in ('active', 'paused') then raise exception 'Only running online training can be billed'; end if;
  v_id := app.online_bill(c.id);
  if v_id is null then raise exception 'This online training has no package to bill'; end if;
  return v_id;
end $$;
revoke all on function public.online_make_bill(uuid) from public, anon;
grant execute on function public.online_make_bill(uuid) to authenticated;
revoke all on function app.online_bill(uuid), app.online_package_plan(public.online_packages), app.online_service(uuid) from public, anon, authenticated;

-- Online clients train online: their app is built around online coaching until a studio plan is running or booked.
create or replace function app.training_mode(p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when exists (select 1 from public.online_clients o where o.member_id = p_member and o.status in ('active', 'paused')
                             and coalesce(o.end_date, app.today(o.studio_id)) >= app.today(o.studio_id))
               and not exists (select 1 from public.subscriptions s where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null
                                 and s.status = 'live' and s.kind in ('gym', 'pt') and not app.is_online_plan(s.plan_id)
                                 and app.subscription_state(s) in ('active', 'frozen', 'pending'))
         then 'online' else 'studio' end
$$;

-- An online plan doesn't open the studio's door or fingerprint device.
create or replace function app.member_has_access(p_member uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_set jsonb; v_today date;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or m.deleted_at is not null then return false; end if;
  select coalesce(settings->'biometric', '{}') into v_set from public.studios where id = m.studio_id;
  v_today := app.today(m.studio_id);
  -- a running membership (PT plans count when "Personal training filter" allows them)
  if not exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and (s.kind = 'gym' or (s.kind = 'pt' and coalesce((v_set->>'allow_pt_access')::boolean, true)))
                   and not app.is_online_plan(s.plan_id)
                   and app.subscription_state(s) in ('active', 'frozen')) then
    return not (coalesce((v_set->>'block_users_expired')::boolean, true) and app.center_on(m.studio_id, 'bio_deactivate_on_expiry'));
  end if;
  if coalesce((v_set->>'block_users_freeze')::boolean, false) and not exists (
       select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
         and not app.is_online_plan(s.plan_id) and app.subscription_state(s) = 'active') then
    return false;
  end if;
  if coalesce((v_set->>'block_users_balance')::boolean, false) and app.center_on(m.studio_id, 'bio_deactivate_on_balance') and exists (
       select 1 from public.subscription_overview o where o.member_id = m.id and o.balance_amount > 0
         and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')) then
    return false;
  end if;
  return true;
end $$;

-- "We miss you" is about missed studio sessions: online plans aren't counted.
create or replace function app.run_absence_messages()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r record; m public.members; cfg jsonb; v_n int := 0; v_today date; v_after date; v_missed int; v_text text; v_second boolean;
begin
  for r in select distinct on (s.member_id) s.member_id, s.studio_id, s.id as sub_id, s.start_date, b.days, b.start_time, mm.absence_from
           from public.subscriptions s
           join public.studios st on st.id = s.studio_id and st.active
           join public.members mm on mm.id = s.member_id and mm.deleted_at is null and mm.active
           left join public.batches b on b.id = s.batch_id
           where s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
             and not app.is_online_plan(s.plan_id)
             and app.subscription_state(s) = 'active'
           order by s.member_id, s.end_date desc loop
    v_today := app.today(r.studio_id);
    cfg := app.door_settings(r.studio_id);
    continue when not coalesce((cfg->>'miss_you')::boolean, true);
    continue when extract(isodow from v_today) = 7 or app.is_holiday(r.studio_id, v_today);   -- the gym is closed
    -- Since they last came, or since the plan started (or since they came over from YDL).
    v_after := greatest(r.start_date - 1, coalesce((select max(a.date) from public.attendance a where a.member_id = r.member_id and a.status = 'present'), r.start_date - 1),
                        coalesce(nullif(cfg->>'miss_you_from', '')::date, v_today) - 1,
                        coalesce(r.absence_from, r.start_date) - 1);     -- a client brought over from YDL: from the day they came
    v_missed := app.missed_days(r.studio_id, r.days, v_after, v_today);
    continue when v_missed < 3;
    v_second := v_missed >= 7;
    continue when exists (select 1 from public.member_nudges n where n.member_id = r.member_id
                            and n.kind = case when v_second then 'absent7' else 'absent3' end and n.key = v_after::text);
    -- A client who already got the first message for this absence gets only the second one at 7 days, and the
    -- other way round: someone found at 7 days for the first time gets the second (it says "a while").
    insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'absent3', v_after::text) on conflict do nothing;
    if v_second then
      insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'absent7', v_after::text) on conflict do nothing;
    end if;
    select * into m from public.members where id = r.member_id;
    v_text := app.miss_you_text(m, v_missed, case when r.start_time is not null then app.clock_text(r.start_time) end, v_second);
    insert into public.notifications (studio_id, member_id, title, body) values (r.studio_id, m.id, 'We miss you', v_text);
    perform app.queue_site_message(m, 'whatsapp', 'irregular', v_text, null, 'absent:' || m.id || ':' || v_after || ':' || case when v_second then '7' else '3' end);
    if v_second then
      insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, subscription_id, source)
      values (r.studio_id, m.id, 'Irregular Member', now(), 'open', 'Phone',
        'Hasn''t come in for ' || v_missed || ' training days (last came ' || coalesce(to_char(nullif(v_after, r.start_date - 1), 'FMDD Mon'), 'never, plan started ' || to_char(r.start_date, 'FMDD Mon'))
        || '). Two encouraging messages have gone. Call to check how they are and help them back.', r.sub_id, 'system');
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- At-risk is about coming to the studio: online plans aren't counted (online training has its own check-ins and
-- end-of-plan alert).
create or replace function app.risk_reasons(p_member uuid, p_today date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s record; cfg jsonb; v_after date; v_last date; v_missed int; v_recent int; v_before int; v_days int; v_out jsonb := '[]'::jsonb;
  v_from date; v_weeks numeric;
begin
  select sub.*, b.days as batch_days, m.absence_from, m.studio_id as m_studio into s
  from public.subscriptions sub join public.members m on m.id = sub.member_id
  left join public.batches b on b.id = sub.batch_id
  where sub.member_id = p_member and sub.deleted_at is null and sub.cancelled_at is null and sub.status = 'live' and sub.kind in ('gym', 'pt')
    and not app.is_online_plan(sub.plan_id)
    and app.subscription_state(sub) = 'active'
  order by sub.end_date desc limit 1;
  if s.id is null then return v_out; end if;
  cfg := app.door_settings(s.studio_id);
  v_last := (select max(a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date <= p_today);
  -- Away / never came: training days missed in a row, from the same start as "we miss you".
  v_after := greatest(s.start_date - 1, coalesce(v_last, s.start_date - 1),
                      coalesce(nullif(cfg->>'miss_you_from', '')::date, p_today) - 1, coalesce(s.absence_from, s.start_date) - 1);
  v_missed := app.missed_days(s.studio_id, s.batch_days, v_after, p_today);
  if v_missed >= 3 and (v_last is null or v_last < s.start_date) and s.start_date >= coalesce(s.absence_from, s.start_date) then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'never', 'level', 3,
      'text', 'Hasn''t come in since the plan started on ' || to_char(s.start_date, 'FMDD Mon') || ' (' || v_missed || ' training days)'));
  elsif v_missed >= 3 then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'away', 'level', case when v_missed >= 7 then 3 else 2 end,
      'text', 'Away ' || v_missed || ' training days' || coalesce(' (last came ' || to_char(v_last, 'FMDD Mon') || ')', '')));
  else
    -- Slowing down: the last 14 days against their usual weeks (the 8 weeks before), only with enough history.
    v_recent := (select count(distinct a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date between p_today - 13 and p_today);
    v_from := greatest(p_today - 69, s.start_date);
    v_before := (select count(distinct a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date between v_from and p_today - 14);
    v_weeks := greatest((p_today - 14 - v_from + 1) / 7.0, 0);
    -- Two weeks with no more visits than one usual week.
    if v_weeks >= 4 and v_before >= 6 and v_before / v_weeks >= 2 and v_recent <= v_before / v_weeks then
      v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'slowing', 'level', 1,
        'text', 'Coming less: ' || v_recent || ' visit' || case when v_recent = 1 then '' else 's' end || ' in 2 weeks (usually about '
          || round(v_before / v_weeks)::int || ' a week)'));
    end if;
  end if;
  -- Ending with nothing after it.
  v_days := s.end_date - p_today;
  if v_days between 0 and 7 and not exists (
       select 1 from public.subscriptions n where n.member_id = p_member and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
         and n.status = 'live' and n.end_date > s.end_date) then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'ending', 'level', case when v_days <= 3 then 2 else 1 end,
      'text', 'Plan ends ' || case v_days when 0 then 'today' when 1 then 'tomorrow' else 'on ' || to_char(s.end_date, 'Dy FMDD Mon') end || ', not renewed yet'));
  end if;
  return v_out;
end $$;

-- Paid or started: as before, and now billed (part 90); a start on a later day says so; a bill's own end date is kept.
create or replace function app.online_paid(p_id uuid, p_payment text, p_method text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; v_today date; v_coach uuid; m public.members;
begin
  select * into c from public.online_clients where id = p_id for update;
  if c.id is null or c.status in ('active', 'paused', 'ended') then return; end if;
  select * into m from public.members where id = c.member_id;
  v_today := app.today(c.studio_id);
  v_coach := coalesce(c.coach_id, m.trainer_id, (select s.id from public.staff s where s.studio_id = c.studio_id and s.role = 'coach' and s.active
                                                  and s.user_id is not null order by (s.ydl_code = 'SFT-13633') desc nulls last, s.created_at limit 1));
  update public.online_clients set status = 'active', start_date = coalesce(start_date, v_today), end_date = coalesce(end_date, coalesce(start_date, v_today) + weeks * 7 - 1),
    rzp_payment_id = coalesce(p_payment, rzp_payment_id), paid_at = coalesce(paid_at, now()), method = coalesce(method, p_method),
    checkin_weekday = coalesce(checkin_weekday, extract(isodow from coalesce(start_date, v_today))::smallint), coach_id = v_coach, updated_at = now()
  where id = c.id returning * into c;
  insert into public.notifications (studio_id, member_id, title, body)
  values (c.studio_id, c.member_id, 'Welcome to online training', 'Your ' || c.package_name
          || case when c.start_date > v_today then ' starts on ' || to_char(c.start_date, 'FMDay FMDD Mon') else ' starts today' end
          || '. Your coach will send your plans; check in every ' || to_char(c.start_date, 'FMDay') || ' in the app (Online training).');
  if v_coach is not null then
    insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
    values (c.studio_id, v_coach, 'ONLINEJOIN', c.member_id, m.full_name || ' started online training', c.package_name || ' · make their workout and diet', '/coach/clients/' || c.member_id);
  end if;
  perform app.add_alert(c.studio_id, 'plan', c.member_id, 'Online training sold: ' || m.full_name,
    c.package_name || ' · ' || c.currency || ' ' || c.amount || coalesce(' · ' || c.method, ''), '/online', c.id);
  -- Part 90: sold in the app or started from Online Training, it's billed like any plan (a bill and its receipt).
  if coalesce(p_method, '') <> 'bill' then perform app.online_bill(c.id); end if;
end $$;

-- The clients' bills on the Online Training board.
create or replace function public.online_board(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_desk boolean := app.is_desk(p_studio); v_mine uuid[]; v_today date := app.today(p_studio);
begin
  if not v_desk and not app.is_staff(p_studio) then raise exception 'Not allowed'; end if;
  v_mine := array(select app.my_staff_ids());
  return jsonb_build_object(
    'clients', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'member_id', c.member_id, 'name', m.full_name, 'phone', m.phone, 'code', coalesce(m.member_code, m.enquiry_code),
        'country', m.app_country, 'package', c.package_name, 'weeks', c.weeks, 'status', c.status, 'start_date', c.start_date, 'end_date', c.end_date,
        'amount', c.amount, 'currency', c.currency, 'method', c.method, 'coach_id', c.coach_id, 'coach', s.full_name, 'call_link', c.call_link,
        'checkin_weekday', c.checkin_weekday, 'notes', c.notes, 'created_at', c.created_at, 'subscription_id', c.subscription_id,
        'invoice_no', (select b.invoice_no from public.subscriptions b where b.id = c.subscription_id),
        'last_checkin', (select max(k.checked_on) from public.online_checkins k where k.online_client_id = c.id),
        'open', (select count(*) from public.online_checkins k where k.online_client_id = c.id and k.replied_at is null),
        'due', c.status = 'active' and not exists (select 1 from public.online_checkins k where k.online_client_id = c.id and k.checked_on > v_today - 7)
               and c.start_date <= v_today - 7)
      order by (c.status = 'requested') desc, (c.status = 'active') desc, c.end_date nulls last, c.created_at desc)
      from public.online_clients c join public.members m on m.id = c.member_id left join public.staff s on s.id = c.coach_id
      where c.studio_id = p_studio and (v_desk or c.coach_id = any (v_mine)) and (c.status <> 'cancelled' or c.created_at > now() - interval '30 days')), '[]'::jsonb),
    'checkins', coalesce((select jsonb_agg(to_jsonb(k) - 'studio_id' || jsonb_build_object('name', m.full_name, 'package', c.package_name) order by k.created_at)
      from public.online_checkins k join public.online_clients c on c.id = k.online_client_id join public.members m on m.id = k.member_id
      where k.studio_id = p_studio and k.replied_at is null and (v_desk or c.coach_id = any (v_mine))), '[]'::jsonb),
    'coaches', case when v_desk then coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name) order by s.full_name)
      from public.staff s where s.studio_id = p_studio and s.role = 'coach' and s.active), '[]'::jsonb) else '[]'::jsonb end);
end $$;

-- The app's level, now with how the client trains (online or at the studio).
create or replace function public.my_app_tier()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; prem jsonb; offer jsonb;
begin
  if m.id is null then return null; end if;
  cfg := app.booking_settings(m.studio_id);
  prem := app.premium_settings(m.studio_id);
  offer := app.premium_offer(m.studio_id, m.app_country);
  return jsonb_build_object(
    'tier', app.member_tier(m.id),
    'premium_until', app.premium_until(m.id),
    'app_only', m.app_only, 'country', coalesce(m.app_country, 'IN'), 'mode', app.training_mode(m.id),
    'premium', jsonb_build_object('enabled', prem->'enabled', 'pay', app.pay_ready(m.studio_id), 'terms', offer->'terms', 'currency', offer->>'currency', 'region', offer->>'region'),
    'coaching', case when m.app_only then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('code', pr->>'code', 'name', pr->>'name', 'format', pr->>'format', 'summary', pr->>'summary',
        'terms', (select coalesce(jsonb_agg(jsonb_build_object('code', t->>'code', 'label', t->>'label', 'days', (t->>'days')::int,
                    'price', coalesce(nullif(t->>'price', '')::numeric, nullif(t->>'general_price', '')::numeric))), '[]'::jsonb)
                  from jsonb_array_elements(pr->'terms') t where coalesce(t->>'sale', 'on') = 'on' and coalesce(t->>'auto', 'false') <> 'true'
                    and coalesce(t->>'flexible', 'false') <> 'true' and coalesce(nullif(t->>'price', ''), nullif(t->>'general_price', '')) is not null)))
      from jsonb_array_elements(coalesce(cfg->'programs', '[]'::jsonb)) pr
      where pr->>'family' = 'coaching' and coalesce(pr->>'active', 'true') <> 'false'), '[]'::jsonb) end);
end $$;
$u20261227000109$;
  insert into app.schema_migrations (version) values ('20261227000109_online_billing');
end $bu20261227000109$;

-- ===== 20261227000110_lead_first =====
do $bu20261227000110$ begin
  if exists (select 1 from app.schema_migrations where version = '20261227000110_lead_first') then raise notice 'already has 20261227000110_lead_first'; return; end if;
  execute $u20261227000110$
-- Part 91: the lead first. The coaching questions on the website start with the person's name and WhatsApp number, kept
-- at once as a lead for the front desk: an enquiry (same mobile = same person), a follow-up to call them if they don't
-- go on, an alert, and the referral partner's credit when they came through a partner's link. Nothing is sent to them
-- yet: their plan goes on WhatsApp once they've answered the questions (booking_plan_lead, which now takes over the
-- follow-up and counts the lead once).

create or replace function public.booking_start_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_source jsonb := app.clean_source(p->'source'); v_from text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  -- Only letters and spaces: the name may go into a message sent from the studio's number.
  v_name := left(trim(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g')), 40);
  if length(regexp_replace(v_name, '[^[:alpha:]]', '', 'g')) < 2 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('ok', true);   -- a flood: the lead isn't kept, the visitor goes on
  end if;

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := split_part(v_name, ' ', 1);
    v_last := left(nullif(trim(substr(v_name, length(v_first) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio), 'Started the coaching questions on the website.')
    returning * into m;
  end if;
  perform app.credit_partner(m.id, v_source);   -- part 88: a partner's link makes them the partner's referral
  v_from := app.source_name(v_source);
  -- One follow-up and one alert while it's open: call them if they don't finish or book (their plan replaces it).
  if not exists (select 1 from public.follow_ups f where f.member_id = m.id and f.status = 'open' and f.source = 'system'
                   and f.notes like 'Started the coaching questions%') then
    insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
    values (v_studio, m.id, 'Enquiry', now() + interval '2 hours', 'open', 'Phone',
      'Started the coaching questions on the website as ' || v_name || case when m.kind = 'member' then ' (already a client)' else '' end || '.'
      || coalesce(' Came from: ' || v_from || '.', '') || ' If they haven''t finished the questions or booked, call them.', 'system')
    on conflict do nothing;
    perform app.add_alert(v_studio, 'lead', m.id, v_name || ' started the coaching questions',
      'Name and WhatsApp number left at the start of the website''s coaching questions' || coalesce(' (came from ' || v_from || ')', '') || '.',
      '/clients/' || m.id, null);
  end if;
  perform app.track_event(v_studio, p->>'session', 'lead', null, null, v_source);
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.booking_start_lead(jsonb) from public;
grant execute on function public.booking_start_lead(jsonb) to anon, authenticated;

-- Their plan on WhatsApp (parts 29, 88), now after a lead kept at the start.
create or replace function public.booking_plan_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_summary text; v_url text; v_text text; v_source jsonb := app.clean_source(p->'source'); v_msg uuid;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  v_prog := app.booking_program(cfg, p->>'recommended');
  if v_prog is null then raise exception 'Choose a program first.'; end if;
  -- Only letters and spaces: this goes into a message sent from the studio's number.
  v_name := left(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 40);
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30
     or (select count(*) from public.follow_ups f join public.members x on x.id = f.member_id
         where x.studio_id = v_studio and app.same_phone(x.phone, v_phone) and f.notes like 'Asked for their plan on WhatsApp%' and f.created_at > now() - interval '1 day') >= 2 then
    return jsonb_build_object('ok', true);   -- already sent today: no second message
  end if;
  v_summary := nullif(left(trim(coalesce(p->'consult'->>'summary', '')), 600), '');

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := coalesce(nullif(split_part(v_name, ' ', 1), ''), 'Website');
    v_last := left(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  end if;

  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/book?plan=' || (v_prog->>'code');
  v_text := 'Hi ' || coalesce(nullif(split_part(v_name, ' ', 1), ''), m.first_name) || ', here is the plan our consultation picked for you at Shaan Fitness:' || E'\n\n'
    || (v_prog->>'name') || coalesce(': ' || (v_prog->>'format'), '') || '.' || E'\n\n'
    || 'See the live times and prices and book your seat: ' || v_url || E'\n'
    || 'Questions? Reply here and a coach will help.';
  v_msg := app.queue_message(m, 'whatsapp', 'enquiry', v_text, null, 'plan:' || m.id || ':' || to_char(now(), 'YYYYMMDD'));
  update public.messages set scope = 'website' where id = v_msg;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, m.id, 'Ready To Sign Up', now(), 'open', 'Phone',
    'Asked for their plan on WhatsApp: ' || (v_prog->>'name') || ' recommended.' || coalesce(' ' || v_summary, '')
    || coalesce(' Came from: ' || app.source_name(v_source) || '.', '') || ' Call to help them pick a time and book.', 'system')
  on conflict do nothing;
  perform app.add_alert(v_studio, 'booking', m.id, coalesce(nullif(v_name, ''), m.first_name) || ' asked for their plan: ' || (v_prog->>'name'),
    coalesce(v_summary, 'From the website consultation.'), '/online-bookings', null);
  perform app.credit_partner(m.id, v_source);   -- part 88: a partner's link makes them the partner's referral
  -- Part 91: they gave their number at the start of the questions; the plan's follow-up takes over from that one, and
  -- the funnel counts the lead once.
  update public.follow_ups set status = 'done', notes = left(notes || ' Went on to their plan.', 2000)
  where member_id = m.id and status = 'open' and source = 'system' and notes like 'Started the coaching questions%';
  if not exists (select 1 from public.booking_events e where e.session = p->>'session' and e.event = 'lead') then
    perform app.track_event(v_studio, p->>'session', 'lead', v_prog->>'code', null, v_source);
  end if;
  return jsonb_build_object('ok', true);
end $$;
$u20261227000110$;
  insert into app.schema_migrations (version) values ('20261227000110_lead_first');
end $bu20261227000110$;

-- ===== 20261227000111_partner_codes =====
do $bu20261227000111$ begin
  if exists (select 1 from app.schema_migrations where version = '20261227000111_partner_codes') then raise notice 'already has 20261227000111_partner_codes'; return; end if;
  execute $u20261227000111$
-- Part 92: a referral code for every partner, and a partner's credit however people come.
-- Sabir, 27 Dec 14:22: "Not only through link, either through walk-in or WhatsApp etc., also based on his promotion! And
-- source of promotion will be @kakinadaautographs, his Insta ID ... give each one a short and unique creative referral
-- code, where using the code can directly add into their source of promotion and their referral, and visible on their
-- dashboard too."
-- 1. Each partner has a short code made from their name and a word from training (YOUGAFIT, RAMESHLIFT…), unique in the
--    studio (no partner or team member's link uses it), and a Source of Promotion label: their Instagram handle
--    (@kakinadaautographs), else their name. The label is added to the studio's Source of Promotion list.
-- 2. The code works everywhere: in a link (?ref=YOUGAFIT), typed on the website, or given at the studio (walk-in,
--    WhatsApp, a call: the desk types it, picks the partner's Source of Promotion, or enters them as "Referred by").
-- 3. Credited by any of these, the person is the partner's referral, their Source of Promotion is the partner's label,
--    and the partner's dashboard shows how they came (link, code, at the studio, or referred from the app). First come,
--    first kept, and never their own referral.

alter table public.referral_partners add column if not exists promo_code text;
alter table public.referral_partners add column if not exists source_label text;
alter table public.referral_partners drop constraint if exists referral_partners_promo_check;
alter table public.referral_partners add constraint referral_partners_promo_check check (promo_code is null or promo_code ~ '^[A-Z0-9]{4,12}$');
alter table public.referral_partners drop constraint if exists referral_partners_label_check;
alter table public.referral_partners add constraint referral_partners_label_check check (source_label is null or length(trim(source_label)) between 2 and 60);
create unique index if not exists referral_partners_promo_uidx on public.referral_partners (studio_id, promo_code) where promo_code is not null;
alter table public.members add column if not exists referral_via text;
alter table public.members drop constraint if exists members_referral_via_check;
alter table public.members add constraint members_referral_via_check check (referral_via is null or referral_via in ('link', 'code', 'studio', 'app'));

-- Taken: a partner's link code or referral code, or a team member's booking link code, in this studio.
create or replace function app.partner_code_taken(p_studio uuid, p_code text, p_except uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.referral_partners r where r.studio_id = p_studio and r.id is distinct from p_except
                   and (upper(r.promo_code) = upper(p_code) or upper(r.code) = upper(p_code)))
      or exists (select 1 from public.staff s where s.studio_id = p_studio and upper(s.ref_code) = upper(p_code))
$$;

-- Their name (a title like Dr. left out, 6 letters at most) and a word from training: YOUGAFIT, RAMESHLIFT, then
-- YOUGAFIT2 … when all are taken.
create or replace function app.new_promo_code(p_studio uuid, p_name text, p_except uuid default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v_words text[] := regexp_split_to_array(upper(trim(coalesce(p_name, ''))), '\s+'); v_base text; w text; v text; n int := 1;
begin
  v_base := regexp_replace(coalesce(v_words[1], ''), '[^A-Z]', '', 'g');
  if v_base in ('DR', 'MR', 'MRS', 'MS', 'SRI', 'SMT') and array_length(v_words, 1) > 1 then v_base := regexp_replace(v_words[2], '[^A-Z]', '', 'g'); end if;
  if length(v_base) > 6 then v_base := left(v_base, 5); end if;
  if length(v_base) < 2 then v_base := 'SF'; end if;
  foreach w in array array['FIT', 'LIFT', 'FLEX', 'PUMP', 'RISE', 'MOVE', 'BURN'] loop
    v := v_base || w;
    if not app.partner_code_taken(p_studio, v, p_except) then return v; end if;
  end loop;
  loop
    n := n + 1; v := v_base || 'FIT' || n;
    exit when not app.partner_code_taken(p_studio, v, p_except);
  end loop;
  return v;
end $$;

-- How the partner shows as a Source of Promotion: their Instagram handle (@kakinadaautographs), else their name.
create or replace function app.partner_label(r public.referral_partners)
returns text language sql stable security definer set search_path = '' as $$
  select left(coalesce(
    nullif(trim(r.source_label), ''),
    case when nullif(trim(r.profile->>'handle'), '') is not null then '@' || ltrim(regexp_replace(trim(r.profile->>'handle'), '^https?://(www\.)?instagram\.com/', ''), '@') end,
    (select nullif(trim(m.first_name || coalesce(' ' || nullif(trim(m.last_name), ''), '')), '') from public.members m where m.id = r.member_id),
    'Referral partner'), 60)
$$;

-- Every partner gets their code and label when added (or when they have none); the label joins the studio's Source of
-- Promotion list so the desk can pick it.
create or replace function app.referral_partners_fill_codes()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.promo_code is null then
    new.promo_code := app.new_promo_code(new.studio_id, (select m.first_name || ' ' || coalesce(m.last_name, '') from public.members m where m.id = new.member_id), new.id);
  end if;
  new.source_label := app.partner_label(new);
  return new;
end $$;
drop trigger if exists referral_partners_codes on public.referral_partners;
create trigger referral_partners_codes before insert or update of promo_code, source_label, profile on public.referral_partners
  for each row execute function app.referral_partners_fill_codes();

create or replace function app.referral_partners_source_list()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.list_items (studio_id, list, label, sort)
  values (new.studio_id, 'source_promotion', new.source_label, 5)
  on conflict (studio_id, list, label) do update set active = true;
  return null;
end $$;
drop trigger if exists referral_partners_source_list on public.referral_partners;
create trigger referral_partners_source_list after insert or update of source_label on public.referral_partners
  for each row execute function app.referral_partners_source_list();

-- Partners already added: their codes and labels now (one at a time, so two with the same name get different codes).
do $$ declare v_id uuid; begin
  for v_id in select id from public.referral_partners where promo_code is null or source_label is null order by created_at loop
    update public.referral_partners set promo_code = promo_code where id = v_id;
  end loop;
end $$;

-- A link or a typed code (?ref=youga, ?ref=YOUGAFIT, a code typed on the website): the partner it names.
create or replace function app.partner_of(p_studio uuid, p_source jsonb)
returns uuid language sql stable security definer set search_path = '' as $$
  with c as (select lower(nullif(trim(p_source->>'staff'), '')) as ref,
                    case when p_source->>'utm_medium' = 'referral' then lower(nullif(trim(p_source->>'utm_source'), '')) end as utm)
  select r.id from public.referral_partners r, c
  where r.studio_id = p_studio and r.active
    and (((r.code = c.ref or lower(r.promo_code) = c.ref)
          and not exists (select 1 from public.staff s where s.studio_id = p_studio and s.active and lower(s.ref_code) = c.ref))
         or r.code = c.utm or lower(r.promo_code) = c.utm)
  order by (r.code = c.ref or lower(r.promo_code) = c.ref) desc nulls last
  limit 1
$$;

-- Credited from the website (a link or a typed code): as before (someone new, or who came since), now with how they
-- came and the partner's Source of Promotion (in place of the website's own "Website").
create or replace function app.credit_partner(p_member uuid, p_source jsonb, p_since timestamptz default null, p_partner uuid default null)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; r public.referral_partners; n int;
begin
  if p_member is null or p_source is null then return false; end if;
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null then return false; end if;
  select * into r from public.referral_partners where id = app.partner_of(m.studio_id, p_source) and (p_partner is null or id = p_partner);
  if r.id is null or r.member_id = m.id then return false; end if;
  update public.members set referred_by_member_id = r.member_id, referral_partner_id = r.id,
    referral_via = case when r.promo_code is not null and upper(r.promo_code) in (upper(coalesce(p_source->>'staff', '')), upper(coalesce(p_source->>'utm_source', ''))) then 'code' else 'link' end,
    source_promotion = case when coalesce(source_promotion, '') in ('', 'Website', 'Unknown', 'Other', 'Enquiry QR or Link') then r.source_label else source_promotion end
  where id = m.id and referral_partner_id is null and referred_by_member_id is null and referred_by_staff_id is null
    and nullif(trim(coalesce(third_party_referral, '')), '') is null
    and created_at > coalesce(p_since, now() - interval '1 day');
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- At the studio (a walk-in, a WhatsApp chat, a call): the desk picks the partner's Source of Promotion, or enters the
-- partner as "Referred by", or types the code (which fills both). Any of these makes them the partner's referral, with
-- the partner's label as their Source of Promotion. Someone already referred (by a partner, a team member, another
-- member or a third party) keeps who referred them; a partner is never their own referral. Referred from the partner's
-- app, it's marked so.
create or replace function app.members_partner_source()
returns trigger language plpgsql security definer set search_path = '' as $$
declare r public.referral_partners;
begin
  if new.referral_partner_id is not null then
    if tg_op = 'INSERT' and new.referral_via is null then   -- partner_refer: referred from the partner's app
      select * into r from public.referral_partners where id = new.referral_partner_id;
      new.referral_via := 'app';
      new.source_promotion := coalesce(r.source_label, new.source_promotion);
    end if;
    return new;
  end if;
  if new.referred_by_member_id is not null and (tg_op = 'INSERT' or new.referred_by_member_id is distinct from old.referred_by_member_id) then
    select * into r from public.referral_partners where member_id = new.referred_by_member_id and studio_id = new.studio_id and active;
  end if;
  if r.id is null and nullif(trim(coalesce(new.source_promotion, '')), '') is not null
     and (tg_op = 'INSERT' or new.source_promotion is distinct from old.source_promotion) then
    select * into r from public.referral_partners where studio_id = new.studio_id and active and lower(source_label) = lower(trim(new.source_promotion))
    order by created_at limit 1;
  end if;
  if r.id is null or r.member_id = new.id then return new; end if;
  if new.referred_by_staff_id is not null or nullif(trim(coalesce(new.third_party_referral, '')), '') is not null
     or (new.referred_by_member_id is not null and new.referred_by_member_id <> r.member_id) then
    return new;
  end if;
  new.referral_partner_id := r.id;
  new.referred_by_member_id := r.member_id;
  new.referral_via := coalesce(new.referral_via, 'studio');
  new.source_promotion := r.source_label;
  return new;
end $$;
drop trigger if exists members_partner_source on public.members;
create trigger members_partner_source before insert or update of source_promotion, referred_by_member_id on public.members
  for each row execute function app.members_partner_source();

-- Referrals credited before this part: how they came, and the partner's Source of Promotion where the website's was.
update public.members m set referral_via = case when exists (select 1 from public.partner_referrals pr where pr.member_id = m.id and pr.partner_id = m.referral_partner_id) then 'app' else 'link' end
where m.referral_partner_id is not null and m.referral_via is null;
update public.members m set source_promotion = r.source_label
from public.referral_partners r
where r.id = m.referral_partner_id and coalesce(m.source_promotion, '') in ('', 'Website', 'Unknown', 'Other', 'Enquiry QR or Link');

-- The desk types a code (a walk-in, a WhatsApp chat): whose it is, to fill Source of Promotion and "Referred by".
create or replace function public.referral_code_find(p_studio uuid, p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r public.referral_partners; m public.members;
begin
  if not app.is_staff(p_studio) then raise exception 'Not allowed'; end if;
  select * into r from public.referral_partners where studio_id = p_studio and active
    and (upper(promo_code) = upper(trim(coalesce(p_code, ''))) or upper(code) = upper(trim(coalesce(p_code, '')))) limit 1;
  if r.id is null then return null; end if;
  select * into m from public.members where id = r.member_id;
  return jsonb_build_object('partner_id', r.id, 'member_id', m.id, 'name', m.full_name, 'client_code', coalesce(m.member_code, m.enquiry_code),
    'promo_code', r.promo_code, 'source_label', r.source_label, 'kind', r.kind);
end $$;

-- The website checks a typed code (only that it's a partner's, and their first name to thank).
create or replace function public.booking_referral_code(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); r public.referral_partners;
begin
  if v_studio is null or length(trim(coalesce(p->>'code', ''))) not between 2 and 24 then return jsonb_build_object('ok', false); end if;
  select * into r from public.referral_partners where studio_id = v_studio and active
    and (upper(promo_code) = upper(trim(p->>'code')) or upper(code) = upper(trim(p->>'code'))) limit 1;
  if r.id is null then return jsonb_build_object('ok', false); end if;
  return jsonb_build_object('ok', true, 'code', coalesce(r.promo_code, r.code), 'name', (select m.first_name from public.members m where m.id = r.member_id));
end $$;

-- The owner changes a partner's code or their Source of Promotion label.
create or replace function public.referral_partner_codes_save(p_id uuid, p_promo text, p_label text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.referral_partners; v_code text := upper(regexp_replace(coalesce(p_promo, ''), '\s', '', 'g')); v_old text;
begin
  select * into r from public.referral_partners where id = p_id;
  if r.id is null or not app.is_owner(r.studio_id) then raise exception 'Only the owner can change referral partners'; end if;
  if v_code !~ '^[A-Z0-9]{4,12}$' then raise exception 'The referral code is 4 to 12 letters or numbers.'; end if;
  if app.partner_code_taken(r.studio_id, v_code, r.id) then raise exception '"%" is already someone''s code. Choose another.', v_code; end if;
  v_old := r.source_label;
  update public.referral_partners set promo_code = v_code, source_label = nullif(left(trim(coalesce(p_label, '')), 60), '') where id = r.id returning * into r;
  -- Their referrals follow a new label.
  if r.source_label is distinct from v_old then
    update public.members set source_promotion = r.source_label where referral_partner_id = r.id and source_promotion is not distinct from v_old;
  end if;
  return jsonb_build_object('promo_code', r.promo_code, 'source_label', r.source_label);
end $$;

-- The owner's list and the partner's dashboard, with the code, the label and how each referral came.
create or replace function public.referral_partners_list(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see referral partners'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'member_id', r.member_id, 'name', pm.full_name, 'phone', pm.phone, 'code', r.code,
      'kind', r.kind, 'profile', r.profile, 'active', r.active, 'promo_code', r.promo_code, 'source_label', r.source_label, 'created_at', r.created_at, 'has_login', pm.user_id is not null,
      'came', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null),
      'pending', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'pending'),
      'joined', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'joined'),
      'paid', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'paid'))
      order by r.active desc, pm.full_name)
    from public.referral_partners r join public.members pm on pm.id = r.member_id where r.studio_id = p_studio), '[]'::jsonb);
end $$;

create or replace function public.my_partner_referrals()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare me public.members := app.my_member_row(); r public.referral_partners;
begin
  if me.id is null then return null; end if;
  select * into r from public.referral_partners where member_id = me.id and active;
  if r.id is null then return null; end if;
  return jsonb_build_object('code', r.code, 'kind', r.kind, 'since', r.created_at, 'name', me.first_name, 'full_name', trim(me.first_name || coalesce(' ' || nullif(trim(me.last_name), ''), '')), 'profile', r.profile,
    'promo_code', r.promo_code, 'source_label', r.source_label,
    -- An influencer's link at work: the people who opened the booking pop-up through it (each visit once), all time and
    -- in the last 7 days. Only counts: the funnel keeps no names or numbers.
    'opened', (select count(distinct e.session) from public.booking_events e where e.studio_id = r.studio_id and e.event = 'open' and app.partner_of(r.studio_id, e.source) = r.id),
    'opened_week', (select count(distinct e.session) from public.booking_events e where e.studio_id = r.studio_id and e.event = 'open'
                    and e.created_at > now() - interval '7 days' and app.partner_of(r.studio_id, e.source) = r.id),
    'referrals', coalesce((
      select jsonb_agg(jsonb_build_object('n', q.n, 'name', q.label, 'came', q.came, 'direct', q.pr_id is not null, 'note', q.note, 'via', q.via) || q.st
        -- How regularly they train, only for someone who agreed to share it with this partner (a doctor's patient).
        || case when q.share then jsonb_build_object('sessions_30', (select count(*) from public.attendance a where a.member_id = q.mid
                  and a.status = 'present' and a.date > app.today(r.studio_id) - 30),
                'last_visit', (select max(a.date) from public.attendance a where a.member_id = q.mid and a.status = 'present')) else '{}'::jsonb end
        order by q.came desc)
      from (select row_number() over (order by m.created_at) as n, m.id as mid, m.created_at as came, app.referral_status(m.id) as st,
                   trim(m.first_name || coalesce(' ' || left(nullif(trim(m.last_name), ''), 1) || '.', '')) as label,
                   pr.id as pr_id, pr.note, coalesce(pr.share_progress, false) as share,
                   case when pr.id is not null then 'app' else m.referral_via end as via
            from public.members m left join public.partner_referrals pr on pr.member_id = m.id and pr.partner_id = r.id
            where m.referral_partner_id = r.id and m.deleted_at is null) q), '[]'::jsonb));
end $$;

revoke all on function public.referral_code_find(uuid, text), public.referral_partner_codes_save(uuid, text, text) from public, anon;
grant execute on function public.referral_code_find(uuid, text), public.referral_partner_codes_save(uuid, text, text) to authenticated;
revoke all on function public.booking_referral_code(jsonb) from public;
grant execute on function public.booking_referral_code(jsonb) to anon, authenticated;
revoke all on function app.new_promo_code(uuid, text, uuid), app.partner_code_taken(uuid, text, uuid) from public, anon, authenticated;
$u20261227000111$;
  insert into app.schema_migrations (version) values ('20261227000111_partner_codes');
end $bu20261227000111$;

-- ===== 20261231000112_meta_event_ids =====
do $bu20261231000112$ begin
  if exists (select 1 from app.schema_migrations where version = '20261231000112_meta_event_ids') then raise notice 'already has 20261231000112_meta_event_ids'; return; end if;
  execute $u20261231000112$
-- Shaan Fitness · part 93 (31 Dec 2026): Meta checkouts and purchases from the browser too, counted once.
--
-- * The website's pixel now sends InitiateCheckout when Razorpay opens and Purchase once the payment is confirmed, as
--   the database already does through the Conversions API. Both use the same event ID, so Meta counts each one once:
--   checkout-<first 32 of SHA-256 of the booking's receipt token> and purchase-<the same>. (The token itself is the
--   receipt link's key, so only its hash goes to Meta.) Bookings from before this part keep their old IDs.
-- * Events are kept even while sending to Meta is switched off or no access token is saved, so once it is, the last
--   7 days still reach Meta (Meta takes nothing older).
-- * "Send a test event": with a test event code set, it also sends a test checkout and purchase shaped like the last
--   paid online booking (value, INR, plan, order ID TEST-<receipt>). They show only in Events Manager › Test events
--   and never count for ads. Without a test code it sends the page view alone, as before.

create or replace function app.meta_queue(p_studio uuid, p_name text, p_event_id text, p_time timestamptz, p_user jsonb,
                                          p_custom jsonb, p_url text, p_booking uuid default null)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  -- Kept even while sending is off or no token is saved: once it is, the last 7 days still reach Meta.
  insert into public.meta_events (studio_id, event_name, event_id, booking_id, payload)
  values (p_studio, p_name, p_event_id, p_booking, jsonb_strip_nulls(jsonb_build_object(
    'event_name', p_name, 'event_time', extract(epoch from coalesce(p_time, now()))::bigint, 'event_id', p_event_id,
    'action_source', 'website', 'event_source_url', p_url, 'user_data', p_user, 'custom_data', p_custom)))
  on conflict (studio_id, event_id) do nothing;
exception when others then
  raise warning 'Meta event % not queued: %', p_event_id, sqlerrm;   -- never stop a booking over ads measurement
end $$;

create or replace function app.booking_meta()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_site text := app.app_links(new.studio_id)->>'site'; v_url text; v_custom jsonb; v_user jsonb;
begin
  v_url := v_site || case when coalesce(new.page, '') ~ '^/[A-Za-z0-9/_-]{0,80}$' then new.page else '/book' end;
  v_custom := jsonb_build_object('currency', 'INR', 'value', new.amount, 'content_name', new.program_name || ' · ' || new.term_label,
    'content_ids', jsonb_build_array(new.program || '-' || new.term), 'content_type', 'product', 'content_category', new.program, 'num_items', 1);
  v_user := app.meta_user(new.studio_id, new.name, new.phone, new.email, coalesce(new.source, '{}'::jsonb));
  if tg_op = 'INSERT' then
    if new.status = 'held' then
      perform app.meta_queue(new.studio_id, 'InitiateCheckout', 'checkout-' || left(app.sha(new.token), 32), new.created_at, v_user, v_custom, v_url, new.id);
    elsif new.status = 'requested' then
      perform app.meta_queue(new.studio_id, 'Schedule', 'schedule-' || new.id, new.created_at, v_user, v_custom - 'value' - 'currency', v_url, new.id);
    end if;
  elsif new.status = 'paid' and old.status is distinct from 'paid' then
    perform app.meta_queue(new.studio_id, 'Purchase', 'purchase-' || left(app.sha(new.token), 32), coalesce(new.paid_at, now()), v_user,
      v_custom || jsonb_strip_nulls(jsonb_build_object('order_id', coalesce(new.receipt_no, new.id::text))), v_url, new.id);
  end if;
  return null;
exception when others then
  return null;
end $$;

create or replace function public.meta_test(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb := app.request_client(); v_at bigint := extract(epoch from clock_timestamp())::bigint;
        v_code text := nullif(app.meta_settings(p_studio)->>'test_code', ''); v_user jsonb; v_custom jsonb; v_url text;
        b record; v_events jsonb := '[]'::jsonb; e jsonb; r jsonb; ok boolean;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can test Meta ads'; end if;
  v_url := app.app_links(p_studio)->>'site';
  v_user := jsonb_strip_nulls(jsonb_build_object('client_ip_address', c->>'ip', 'client_user_agent', c->>'ua',
                                                 'external_id', jsonb_build_array(app.sha('dashboard-test'))));
  v_events := v_events || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
    'event_name', 'PageView', 'event_time', v_at, 'event_id', 'test-' || v_at, 'action_source', 'website', 'event_source_url', v_url,
    'user_data', v_user, 'custom_data', jsonb_build_object('content_name', 'Test from the dashboard'))));
  -- With a test event code only (they then show in Test events and never count for ads): a checkout and a purchase
  -- shaped like the last paid online booking, so the value, currency, plan and order ID can be checked in Events Manager.
  if v_code is not null then
    select ob.program, ob.term, ob.program_name, ob.term_label, ob.amount, ob.receipt_no into b
    from public.online_bookings ob where ob.studio_id = p_studio and ob.status = 'paid' order by ob.paid_at desc nulls last limit 1;
    v_custom := jsonb_build_object('currency', 'INR', 'value', coalesce(b.amount, 1499),
      'content_name', 'Test · ' || coalesce(b.program_name || ' · ' || b.term_label, 'Day Club · 1 month'),
      'content_ids', jsonb_build_array(coalesce(b.program || '-' || b.term, 'dayclub-m1')), 'content_type', 'product',
      'content_category', coalesce(b.program, 'dayclub'), 'num_items', 1);
    v_events := v_events
      || jsonb_build_array(jsonb_build_object('event_name', 'InitiateCheckout', 'event_time', v_at, 'event_id', 'test-checkout-' || v_at,
           'action_source', 'website', 'event_source_url', v_url || '/book', 'user_data', v_user, 'custom_data', v_custom))
      || jsonb_build_array(jsonb_build_object('event_name', 'Purchase', 'event_time', v_at, 'event_id', 'test-purchase-' || v_at,
           'action_source', 'website', 'event_source_url', v_url || '/book', 'user_data', v_user,
           'custom_data', v_custom || jsonb_build_object('order_id', 'TEST-' || coalesce(b.receipt_no, v_at::text))));
  end if;
  r := app.meta_post(p_studio, v_events);
  ok := coalesce((r->>'ok')::boolean, false);
  for e in select x from jsonb_array_elements(v_events) x loop
    insert into public.meta_events (studio_id, event_name, event_id, payload, status, tries, result, sent_at)
    values (p_studio, e->>'event_name', e->>'event_id', e, case when ok then 'sent' else 'failed' end, 1,
            case when ok then 'Received by Meta (test)' else r->>'error' end, case when ok then now() end)
    on conflict (studio_id, event_id) do nothing;
  end loop;
  return r || jsonb_build_object('test_code', v_code,
    'events', (select jsonb_agg(x->>'event_name') from jsonb_array_elements(v_events) x));
end $$;
revoke all on function public.meta_test(uuid) from public, anon;
grant execute on function public.meta_test(uuid) to authenticated;
$u20261231000112$;
  insert into app.schema_migrations (version) values ('20261231000112_meta_event_ids');
end $bu20261231000112$;

-- ===== 20261231000113_meta_lead =====
do $bu20261231000113$ begin
  if exists (select 1 from app.schema_migrations where version = '20261231000113_meta_lead') then raise notice 'already has 20261231000113_meta_lead'; return; end if;
  execute $u20261231000113$
-- Shaan Fitness · part 94 (31 Dec 2026): Meta's Lead at the name and WhatsApp number (the start of the coaching
-- questions), from the database and the website's pixel, counted once.
--
-- * booking_start_lead (part 91) queues a Lead for the Conversions API: the hashed name and mobile, the visitor's IP and
--   browser, Meta's browser and click IDs, and the plan when they came for one (content_name, content_category). It
--   returns the event ID (meta_id), and the website's pixel sends the same Lead under it, so Meta counts it once.
--   The ID is lead-<first 32 of SHA-256 of the visit and the mobile>: asking again in the same visit adds nothing.
-- * "Send a test event" with a test event code: a test lead too, with the page view, checkout and purchase (part 93).
-- * Needs part 93 (event IDs, and events kept while sending is off).

create or replace function public.booking_start_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_source jsonb := app.clean_source(p->'source'); v_from text; v_meta text; v_prog jsonb;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  -- Only letters and spaces: the name may go into a message sent from the studio's number.
  v_name := left(trim(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g')), 40);
  if length(regexp_replace(v_name, '[^[:alpha:]]', '', 'g')) < 2 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('ok', true);   -- a flood: the lead isn't kept, the visitor goes on
  end if;

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := split_part(v_name, ' ', 1);
    v_last := left(nullif(trim(substr(v_name, length(v_first) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio), 'Started the coaching questions on the website.')
    returning * into m;
  end if;
  perform app.credit_partner(m.id, v_source);   -- part 88: a partner's link makes them the partner's referral
  v_from := app.source_name(v_source);
  -- One follow-up and one alert while it's open: call them if they don't finish or book (their plan replaces it).
  if not exists (select 1 from public.follow_ups f where f.member_id = m.id and f.status = 'open' and f.source = 'system'
                   and f.notes like 'Started the coaching questions%') then
    insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
    values (v_studio, m.id, 'Enquiry', now() + interval '2 hours', 'open', 'Phone',
      'Started the coaching questions on the website as ' || v_name || case when m.kind = 'member' then ' (already a client)' else '' end || '.'
      || coalesce(' Came from: ' || v_from || '.', '') || ' If they haven''t finished the questions or booked, call them.', 'system')
    on conflict do nothing;
    perform app.add_alert(v_studio, 'lead', m.id, v_name || ' started the coaching questions',
      'Name and WhatsApp number left at the start of the website''s coaching questions' || coalesce(' (came from ' || v_from || ')', '') || '.',
      '/clients/' || m.id, null);
  end if;
  perform app.track_event(v_studio, p->>'session', 'lead', null, null, v_source);
  -- Part 94: Meta's Lead, from here and from the website's pixel under the same event ID (returned below), so Meta counts
  -- it once. Once per visit and number: asking again in the same visit adds nothing. The plan, when they came for one.
  v_meta := 'lead-' || left(app.sha(coalesce(nullif(p->>'session', ''), gen_random_uuid()::text) || '|' || v_phone), 32);
  v_prog := app.booking_program(app.booking_settings(v_studio), nullif(p->>'program', ''));
  perform app.meta_queue(v_studio, 'Lead', v_meta, now(),
    app.meta_user(v_studio, v_name, v_phone, null, coalesce(v_source, '{}'::jsonb) || app.request_client()),
    jsonb_strip_nulls(jsonb_build_object('content_name', v_prog->>'name', 'content_category', v_prog->>'code', 'lead_type', 'booking_start')),
    (app.app_links(v_studio)->>'site') || '/book');
  return jsonb_build_object('ok', true, 'meta_id', v_meta);
end $$;
revoke all on function public.booking_start_lead(jsonb) from public;
grant execute on function public.booking_start_lead(jsonb) to anon, authenticated;

create or replace function public.meta_test(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb := app.request_client(); v_at bigint := extract(epoch from clock_timestamp())::bigint;
        v_code text := nullif(app.meta_settings(p_studio)->>'test_code', ''); v_user jsonb; v_custom jsonb; v_url text;
        b record; v_events jsonb := '[]'::jsonb; e jsonb; r jsonb; ok boolean;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can test Meta ads'; end if;
  v_url := app.app_links(p_studio)->>'site';
  v_user := jsonb_strip_nulls(jsonb_build_object('client_ip_address', c->>'ip', 'client_user_agent', c->>'ua',
                                                 'external_id', jsonb_build_array(app.sha('dashboard-test'))));
  v_events := v_events || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
    'event_name', 'PageView', 'event_time', v_at, 'event_id', 'test-' || v_at, 'action_source', 'website', 'event_source_url', v_url,
    'user_data', v_user, 'custom_data', jsonb_build_object('content_name', 'Test from the dashboard'))));
  -- With a test event code only (they then show in Test events and never count for ads): a lead, a checkout and a purchase
  -- shaped like the last paid online booking, so the value, currency, plan and order ID can be checked in Events Manager.
  if v_code is not null then
    select ob.program, ob.term, ob.program_name, ob.term_label, ob.amount, ob.receipt_no into b
    from public.online_bookings ob where ob.studio_id = p_studio and ob.status = 'paid' order by ob.paid_at desc nulls last limit 1;
    v_custom := jsonb_build_object('currency', 'INR', 'value', coalesce(b.amount, 1499),
      'content_name', 'Test · ' || coalesce(b.program_name || ' · ' || b.term_label, 'Day Club · 1 month'),
      'content_ids', jsonb_build_array(coalesce(b.program || '-' || b.term, 'dayclub-m1')), 'content_type', 'product',
      'content_category', coalesce(b.program, 'dayclub'), 'num_items', 1);
    v_events := v_events
      || jsonb_build_array(jsonb_build_object('event_name', 'Lead', 'event_time', v_at, 'event_id', 'test-lead-' || v_at,
           'action_source', 'website', 'event_source_url', v_url || '/book', 'user_data', v_user,
           'custom_data', jsonb_build_object('content_name', 'Test · ' || coalesce(b.program_name, 'Day Club'),
                                             'content_category', coalesce(b.program, 'dayclub'), 'lead_type', 'booking_start')))
      || jsonb_build_array(jsonb_build_object('event_name', 'InitiateCheckout', 'event_time', v_at, 'event_id', 'test-checkout-' || v_at,
           'action_source', 'website', 'event_source_url', v_url || '/book', 'user_data', v_user, 'custom_data', v_custom))
      || jsonb_build_array(jsonb_build_object('event_name', 'Purchase', 'event_time', v_at, 'event_id', 'test-purchase-' || v_at,
           'action_source', 'website', 'event_source_url', v_url || '/book', 'user_data', v_user,
           'custom_data', v_custom || jsonb_build_object('order_id', 'TEST-' || coalesce(b.receipt_no, v_at::text))));
  end if;
  r := app.meta_post(p_studio, v_events);
  ok := coalesce((r->>'ok')::boolean, false);
  for e in select x from jsonb_array_elements(v_events) x loop
    insert into public.meta_events (studio_id, event_name, event_id, payload, status, tries, result, sent_at)
    values (p_studio, e->>'event_name', e->>'event_id', e, case when ok then 'sent' else 'failed' end, 1,
            case when ok then 'Received by Meta (test)' else r->>'error' end, case when ok then now() end)
    on conflict (studio_id, event_id) do nothing;
  end loop;
  return r || jsonb_build_object('test_code', v_code,
    'events', (select jsonb_agg(x->>'event_name') from jsonb_array_elements(v_events) x));
end $$;
revoke all on function public.meta_test(uuid) from public, anon;
grant execute on function public.meta_test(uuid) to authenticated;
$u20261231000113$;
  insert into app.schema_migrations (version) values ('20261231000113_meta_lead');
end $bu20261231000113$;

commit;

select (select max(version) from app.schema_migrations) as latest,
       (select count(*) from public.plans where active) as active_plans,
       (select count(*) from public.batches where active) as active_batches,
       'Shaan Fitness database is up to date' as status;
