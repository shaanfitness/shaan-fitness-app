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
