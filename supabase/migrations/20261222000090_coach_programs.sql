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
