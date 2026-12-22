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
