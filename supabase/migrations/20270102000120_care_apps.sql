-- Part 96 · Doctor, physio and dietitian apps, and what links them to the coach and the client.
-- * A physiotherapist and a dietitian sign in as care staff, like a doctor (staff.role 'doctor'); staff.employee_type says
--   which, so nothing that checks roles changes. Only a doctor (or the owner) can record the health decision.
-- * care_limits: what a client must not do for now. The coach's maker leaves those exercises out until it's lifted.
-- * pain_reports: the client says where and how it hurts; the coach and care team see it, and the client sees when they have.
-- * care_tasks / care_task_logs: home exercises and small habits, ticked off by the client.
-- * care_visits: notes. Private ones are read only by the client's care staff; the client sees only what was written for them.

alter table public.staff add column if not exists licence_no text, add column if not exists licence_until date;

create or replace function app.care_kind_of(p_type text)
returns text language sql immutable set search_path = '' as $$
  select case when p_type ilike '%physio%' then 'physio' when p_type ilike '%diet%' or p_type ilike '%nutrition%' then 'dietitian' else 'doctor' end;
$$;
/* doctor, physio or dietitian: what the signed-in care staff member is. Null for everyone else. */
create or replace function app.my_care_kind(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select app.care_kind_of(s.employee_type) from public.staff s
  where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.role = 'doctor' limit 1;
$$;
/* May see and act on this client's care: the owner, or a doctor, physio or dietitian on their care team. */
create or replace function app.cares_for(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.in_care_team(p_member, array['doctor']::public.care_role[])
      or exists (select 1 from public.members m where m.id = p_member and m.deleted_at is null and app.is_owner(m.studio_id));
$$;
/* Who may read a client's limits and pain: care staff, their coach, the owner, and the client. Not the front desk. */
create or replace function app.sees_care(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.cares_for(p_member) or app.in_care_team(p_member) or app.is_self(p_member);
$$;
revoke all on function app.care_kind_of(text), app.my_care_kind(uuid), app.cares_for(uuid), app.sees_care(uuid) from public, anon;
grant execute on function app.care_kind_of(text), app.my_care_kind(uuid), app.cares_for(uuid), app.sees_care(uuid) to authenticated, service_role;

create or replace function app.guard_doctor_decision()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then return new; end if;
  if (tg_op = 'INSERT' and (new.doctor_decision <> 'pending' or new.doctor_limits is not null))
     or (tg_op = 'UPDATE' and (new.doctor_decision is distinct from old.doctor_decision or new.doctor_limits is distinct from old.doctor_limits)) then
    if not (app.is_owner(new.studio_id)
            or (app.in_care_team(new.member_id, array['doctor']::public.care_role[]) and app.my_care_kind(new.studio_id) = 'doctor')) then
      raise exception 'Only the member''s doctor can record a health decision';
    end if;
    new.decided_by = (select s.id from public.staff s where s.user_id = auth.uid() and s.studio_id = new.studio_id and s.active limit 1);
    new.decided_at = now();
  end if;
  return new;
end $$;

-- Tables --------------------------------------------------------------------------------------------------------------------
create table if not exists public.care_limits (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  kind text not null check (kind in ('doctor', 'physio', 'dietitian')),
  avoid text[] not null check (cardinality(avoid) between 1 and 12
    and avoid <@ array['overhead', 'jumping', 'running', 'deep_knee', 'lunges', 'spine_load', 'bending', 'twisting', 'crunches', 'hanging', 'floor_push', 'grip', 'heavy', 'hiit']),
  note text check (length(note) <= 500),
  until date,
  set_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  lifted_at timestamptz,
  lifted_by uuid references public.staff(id) on delete set null
);
create index if not exists care_limits_member_idx on public.care_limits (member_id) where lifted_at is null;

create table if not exists public.pain_reports (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  area text not null check (area in ('knee', 'lower_back', 'shoulder', 'neck', 'wrist', 'ankle', 'hip', 'upper_back', 'chest', 'other')),
  side text check (side in ('left', 'right', 'both')),
  feel text not null check (feel in ('ache', 'sharp', 'burning', 'tingling', 'stiff', 'pressure')),
  level smallint not null check (level between 1 and 10),
  doing text check (length(doing) <= 120),
  note text check (length(note) <= 500),
  created_at timestamptz not null default now(),
  seen_at timestamptz, seen_by uuid references public.staff(id) on delete set null,
  answer text check (length(answer) <= 500)
);
create index if not exists pain_reports_member_idx on public.pain_reports (member_id, created_at desc);

create table if not exists public.care_tasks (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  kind text not null check (kind in ('doctor', 'physio', 'dietitian')),
  title text not null check (length(trim(title)) between 1 and 120),
  dose text check (length(dose) <= 120),
  how text check (length(how) <= 600),
  library_key text,
  until date,
  set_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  stopped_at timestamptz
);
create index if not exists care_tasks_member_idx on public.care_tasks (member_id) where stopped_at is null;
create table if not exists public.care_task_logs (
  task_id uuid not null references public.care_tasks(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  date date not null,
  pain smallint check (pain between 0 and 10),
  created_at timestamptz not null default now(),
  primary key (task_id, date)
);
create index if not exists care_task_logs_member_idx on public.care_task_logs (member_id, date desc);

create table if not exists public.care_visits (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  kind text not null check (kind in ('doctor', 'physio', 'dietitian')),
  staff_id uuid references public.staff(id) on delete set null,
  visited_on date not null,
  private_note text check (length(private_note) <= 4000),
  shared_note text check (length(shared_note) <= 1500),
  findings jsonb not null default '{}'::jsonb check (jsonb_typeof(findings) = 'object' and length(findings::text) <= 4000),
  follow_up date,
  created_at timestamptz not null default now()
);
create index if not exists care_visits_member_idx on public.care_visits (member_id, visited_on desc);

alter table public.care_limits enable row level security;
alter table public.pain_reports enable row level security;
alter table public.care_tasks enable row level security;
alter table public.care_task_logs enable row level security;
alter table public.care_visits enable row level security;
drop policy if exists care_limits_read on public.care_limits;
create policy care_limits_read on public.care_limits for select to authenticated using (app.sees_care(member_id));
drop policy if exists pain_reports_read on public.pain_reports;
create policy pain_reports_read on public.pain_reports for select to authenticated using (app.sees_care(member_id));
drop policy if exists care_tasks_read on public.care_tasks;
create policy care_tasks_read on public.care_tasks for select to authenticated using (app.sees_care(member_id));
drop policy if exists care_task_logs_read on public.care_task_logs;
create policy care_task_logs_read on public.care_task_logs for select to authenticated using (app.sees_care(member_id));
-- Visit notes: the client's doctor, physio and dietitian, and whoever wrote it. Not the coach, the desk, or the owner (unless they wrote it).
drop policy if exists care_visits_read on public.care_visits;
create policy care_visits_read on public.care_visits for select to authenticated
  using (staff_id in (select app.my_staff_ids()) or app.in_care_team(member_id, array['doctor']::public.care_role[]));
revoke all on public.care_limits, public.pain_reports, public.care_tasks, public.care_task_logs, public.care_visits from anon, authenticated;
grant select on public.care_limits, public.pain_reports, public.care_tasks, public.care_task_logs, public.care_visits to authenticated;

-- Writing -------------------------------------------------------------------------------------------------------------------
/* The client, if the signed-in person may act on their care as this kind. */
create or replace function app.care_client(p_member uuid, p_kind text)
returns public.members language plpgsql stable security definer set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.cares_for(p_member) then raise exception 'This client isn''t on your care list'; end if;
  if p_kind not in ('doctor', 'physio', 'dietitian') then raise exception 'Unknown kind of care'; end if;
  if not app.is_owner(m.studio_id) and app.my_care_kind(m.studio_id) is distinct from p_kind then raise exception 'Open the app for your own profession'; end if;
  return m;
end $$;
revoke all on function app.care_client(uuid, text) from public, anon, authenticated;

/* Tell the client's coach and care staff, each with a link into their own app. Never the front desk. */
create or replace function app.tell_care(p_member uuid, p_title text, p_body text)
returns void language sql security definer set search_path = '' as $$
  insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
  select distinct m.studio_id, s.id, 'care', m.id, left(p_title, 200), left(p_body, 500),
    case when s.role = 'doctor' then '/care/' || app.care_kind_of(s.employee_type) || '/' || m.id else '/coach/clients/' || m.id || '?tab=care' end
  from public.members m join public.staff s on s.active and s.deleted_at is null and s.role in ('coach', 'doctor', 'owner')
    and (s.id = m.trainer_id or exists (select 1 from public.care_team c where c.member_id = m.id and c.staff_id = s.id))
  where m.id = p_member and s.user_id is distinct from (select auth.uid());
$$;
revoke all on function app.tell_care(uuid, text, text) from public, anon, authenticated;

alter table public.coach_notices drop constraint if exists coach_notices_kind_check;
alter table public.coach_notices add constraint coach_notices_kind_check
  check (kind in ('CLASSBOOKED', 'CLASSCANCELLED', 'WAITINGLIST', 'FREEZED', 'MAKEPAY', 'ONLINEJOIN', 'ONLINECHECKIN', 'care'));

create or replace function public.care_limit_save(p_member uuid, p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.care_client(p_member, p->>'kind'); v_id uuid; v_avoid text[]; v_until date := nullif(p->>'until', '')::date; v_staff uuid;
begin
  select array_agg(distinct x) into v_avoid from jsonb_array_elements_text(case when jsonb_typeof(p->'avoid') = 'array' then p->'avoid' else '[]'::jsonb end) x;
  if coalesce(cardinality(v_avoid), 0) = 0 then raise exception 'Choose at least one thing to avoid'; end if;
  if v_until is not null and v_until < app.today(m.studio_id) then raise exception 'Choose an end date from today on'; end if;
  v_staff := app.my_staff_id(m.studio_id);
  insert into public.care_limits (studio_id, member_id, kind, avoid, note, until, set_by)
  values (m.studio_id, m.id, p->>'kind', v_avoid, left(nullif(trim(coalesce(p->>'note', '')), ''), 500), v_until, v_staff) returning id into v_id;
  perform app.tell_care(m.id, m.full_name || ': new training limit', 'Their workouts leave these moves out until it''s lifted.');
  insert into public.notifications (studio_id, member_id, title, body) values (m.studio_id, m.id, 'Your training was adjusted', 'A limit was added to keep you safe. See it in your app, under My care.');
  return v_id;
end $$;
create or replace function public.care_limit_lift(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare l public.care_limits; m public.members; v_staff uuid;
begin
  select * into l from public.care_limits where id = p_id and lifted_at is null;
  if l.id is null then raise exception 'This limit was already lifted'; end if;
  m := app.care_client(l.member_id, l.kind);
  v_staff := app.my_staff_id(m.studio_id);
  update public.care_limits set lifted_at = now(), lifted_by = v_staff where id = p_id;
  perform app.tell_care(m.id, m.full_name || ': a training limit was lifted', 'You can use those moves again. Build back up slowly.');
end $$;
create or replace function public.care_task_save(p_member uuid, p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.care_client(p_member, p->>'kind'); v_id uuid;
begin
  if nullif(trim(coalesce(p->>'title', '')), '') is null then raise exception 'Write what to do'; end if;
  if (select count(*) from public.care_tasks where member_id = m.id and stopped_at is null) >= 20 then raise exception 'Twenty at a time is plenty: stop one first'; end if;
  insert into public.care_tasks (studio_id, member_id, kind, title, dose, how, library_key, until, set_by)
  values (m.studio_id, m.id, p->>'kind', left(trim(p->>'title'), 120), left(nullif(trim(coalesce(p->>'dose', '')), ''), 120), left(nullif(trim(coalesce(p->>'how', '')), ''), 600),
    left(nullif(p->>'library_key', ''), 80), nullif(p->>'until', '')::date, app.my_staff_id(m.studio_id)) returning id into v_id;
  return v_id;
end $$;
create or replace function public.care_task_stop(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare t public.care_tasks;
begin
  select * into t from public.care_tasks where id = p_id;
  if t.id is null then raise exception 'Not found'; end if;
  perform app.care_client(t.member_id, t.kind);
  update public.care_tasks set stopped_at = coalesce(stopped_at, now()) where id = p_id;
end $$;
create or replace function public.care_visit_save(p_member uuid, p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.care_client(p_member, p->>'kind'); v_id uuid; v_shared text := left(nullif(trim(coalesce(p->>'shared_note', '')), ''), 1500); v_private text := left(nullif(trim(coalesce(p->>'private_note', '')), ''), 4000);
begin
  if v_shared is null and v_private is null and coalesce(p->'findings', '{}'::jsonb) = '{}'::jsonb then raise exception 'Write something first'; end if;
  insert into public.care_visits (studio_id, member_id, kind, staff_id, visited_on, private_note, shared_note, findings, follow_up)
  values (m.studio_id, m.id, p->>'kind', app.my_staff_id(m.studio_id), coalesce(nullif(p->>'visited_on', '')::date, app.today(m.studio_id)), v_private, v_shared,
    case when jsonb_typeof(p->'findings') = 'object' then p->'findings' else '{}'::jsonb end, nullif(p->>'follow_up', '')::date) returning id into v_id;
  if v_shared is not null then
    insert into public.notifications (studio_id, member_id, title, body) values (m.studio_id, m.id, 'A note from your care team', 'Open My care in your app to read it.');
  end if;
  return v_id;
end $$;

create or replace function public.pain_report(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_id uuid; v_level smallint := (p->>'level')::smallint;
begin
  if m.id is null then raise exception 'Sign in to your client app'; end if;
  if (select count(*) from public.pain_reports where member_id = m.id and created_at > now() - interval '1 day') >= 10 then raise exception 'You''ve reported this today. Please call the studio.'; end if;
  insert into public.pain_reports (studio_id, member_id, area, side, feel, level, doing, note)
  values (m.studio_id, m.id, p->>'area', nullif(p->>'side', ''), p->>'feel', v_level, left(nullif(trim(coalesce(p->>'doing', '')), ''), 120), left(nullif(trim(coalesce(p->>'note', '')), ''), 500))
  returning id into v_id;
  perform app.tell_care(m.id, m.full_name || ': pain reported, ' || v_level || ' out of 10', 'Open their page to see where, and answer them.');
  return v_id;
end $$;
/* Seen, with an answer if there is one. The coach can answer too. */
create or replace function public.pain_seen(p_id uuid, p_answer text default null)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare r public.pain_reports; v_answer text := left(nullif(trim(coalesce(p_answer, '')), ''), 500);
begin
  select * into r from public.pain_reports where id = p_id;
  if r.id is null or not (app.cares_for(r.member_id) or app.in_care_team(r.member_id)) then raise exception 'Not found'; end if;
  update public.pain_reports set seen_at = coalesce(seen_at, now()), seen_by = coalesce(seen_by, app.my_staff_id(r.studio_id)), answer = coalesce(v_answer, answer) where id = p_id;
  if v_answer is not null then
    insert into public.notifications (studio_id, member_id, title, body) values (r.studio_id, r.member_id, 'Your pain report was answered', 'Open My care in your app to read it.');
  end if;
end $$;
create or replace function public.care_task_tick(p_task uuid, p_done boolean, p_pain int default null)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_day date;
begin
  if m.id is null or not exists (select 1 from public.care_tasks t where t.id = p_task and t.member_id = m.id and t.stopped_at is null) then raise exception 'Not found'; end if;
  v_day := app.today(m.studio_id);
  if p_done then insert into public.care_task_logs (task_id, member_id, date, pain) values (p_task, m.id, v_day, p_pain::smallint) on conflict (task_id, date) do update set pain = excluded.pain;
  else delete from public.care_task_logs where task_id = p_task and date = v_day; end if;
end $$;

-- Reading -------------------------------------------------------------------------------------------------------------------
/* The client's own care, in one call: who looks after them, limits, things to do, answers and the notes written for them. */
create or replace function public.my_care()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_day date;
begin
  if m.id is null then return null; end if;
  v_day := app.today(m.studio_id);
  return jsonb_build_object('today', v_day,
    'team', (select coalesce(jsonb_agg(jsonb_build_object('name', s.full_name, 'photo', s.photo_url, 'kind', case when s.role = 'doctor' then app.care_kind_of(s.employee_type) else 'coach' end,
               'title', s.designation) order by s.role, s.full_name), '[]'::jsonb)
             from public.staff s where s.active and s.deleted_at is null and (s.id = m.trainer_id or exists (select 1 from public.care_team c where c.member_id = m.id and c.staff_id = s.id))),
    'limits', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'avoid', l.avoid, 'note', l.note, 'until', l.until, 'by', s.full_name) order by l.created_at desc), '[]'::jsonb)
               from public.care_limits l left join public.staff s on s.id = l.set_by where l.member_id = m.id and l.lifted_at is null and (l.until is null or l.until >= v_day)),
    'tasks', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'kind', t.kind, 'title', t.title, 'dose', t.dose, 'how', t.how, 'library_key', t.library_key, 'by', s.full_name,
                'done', exists (select 1 from public.care_task_logs g where g.task_id = t.id and g.date = v_day),
                'week', (select count(*) from public.care_task_logs g where g.task_id = t.id and g.date > v_day - 7)) order by t.created_at), '[]'::jsonb)
              from public.care_tasks t left join public.staff s on s.id = t.set_by where t.member_id = m.id and t.stopped_at is null and (t.until is null or t.until >= v_day)),
    'pain', (select coalesce(jsonb_agg(x order by x->>'at' desc), '[]'::jsonb) from (select jsonb_build_object('id', r.id, 'area', r.area, 'side', r.side, 'feel', r.feel, 'level', r.level, 'doing', r.doing,
               'note', r.note, 'at', r.created_at, 'seen', r.seen_at, 'by', s.full_name, 'answer', r.answer) as x
             from public.pain_reports r left join public.staff s on s.id = r.seen_by where r.member_id = m.id order by r.created_at desc limit 30) y),
    'notes', (select coalesce(jsonb_agg(x order by x->>'on' desc), '[]'::jsonb) from (select jsonb_build_object('id', v.id, 'kind', v.kind, 'on', v.visited_on, 'text', v.shared_note, 'by', s.full_name, 'follow_up', v.follow_up) as x
             from public.care_visits v left join public.staff s on s.id = v.staff_id where v.member_id = m.id and v.shared_note is not null order by v.visited_on desc limit 20) y));
end $$;

/* A care app's home: each client this person looks after, with what has changed. The owner sees every client with a current plan. */
create or replace function public.care_day(p_kind text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_staff public.staff; v_day date;
begin
  select * into v_staff from public.staff s where s.user_id = (select auth.uid()) and s.active and s.role in ('owner', 'doctor') order by (s.role = 'owner') desc limit 1;
  if v_staff.id is null or p_kind not in ('doctor', 'physio', 'dietitian') then raise exception 'This app is for doctors, physiotherapists and dietitians'; end if;
  if v_staff.role = 'doctor' and app.care_kind_of(v_staff.employee_type) <> p_kind then raise exception 'Open the app for your own profession'; end if;
  v_day := app.today(v_staff.studio_id);
  return jsonb_build_object('today', v_day, 'kind', p_kind, 'name', v_staff.full_name, 'owner', v_staff.role = 'owner', 'clients', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('id', m.id, 'name', m.full_name, 'first', m.first_name, 'photo', m.photo_url, 'phone', m.phone, 'country_code', m.country_code,
      'decision', coalesce((select h.doctor_decision::text from public.member_health h where h.member_id = m.id), 'pending'),
      'conditions', (select b.conditions from public.client_briefs b where b.member_id = m.id),
      'injuries', (select b.injuries from public.client_briefs b where b.member_id = m.id),
      'risk', (select b.risk from public.client_briefs b where b.member_id = m.id),
      'came14', (select count(distinct a.date) from public.attendance a where a.member_id = m.id and a.status = 'present' and a.date > v_day - 14),
      'last_in', (select max(a.date) from public.attendance a where a.member_id = m.id and a.status = 'present'),
      'pain', (select jsonb_build_object('id', r.id, 'area', r.area, 'side', r.side, 'level', r.level, 'feel', r.feel, 'doing', r.doing, 'at', r.created_at, 'seen', r.seen_at) from public.pain_reports r
               where r.member_id = m.id and r.created_at > now() - interval '30 days' order by (r.seen_at is null) desc, r.created_at desc limit 1),
      'pain_week', (select round(avg(r.level), 1) from public.pain_reports r where r.member_id = m.id and r.created_at > now() - interval '7 days'),
      'pain_before', (select round(avg(r.level), 1) from public.pain_reports r where r.member_id = m.id and r.created_at between now() - interval '28 days' and now() - interval '7 days'),
      'limits', (select count(*) from public.care_limits l where l.member_id = m.id and l.lifted_at is null and (l.until is null or l.until >= v_day)),
      'limit_ends', (select min(l.until) from public.care_limits l where l.member_id = m.id and l.lifted_at is null and l.until between v_day and v_day + 7),
      'tasks', (select count(*) from public.care_tasks t where t.member_id = m.id and t.kind = p_kind and t.stopped_at is null),
      'ticks7', (select count(*) from public.care_task_logs g join public.care_tasks t on t.id = g.task_id where g.member_id = m.id and t.kind = p_kind and t.stopped_at is null and g.date > v_day - 7),
      'last_visit', (select max(v.visited_on) from public.care_visits v where v.member_id = m.id and v.kind = p_kind),
      'follow_up', (select v.follow_up from public.care_visits v where v.member_id = m.id and v.kind = p_kind order by v.visited_on desc, v.created_at desc limit 1),
      'food', case when p_kind = 'dietitian' then (select jsonb_build_object('last', max(f.date), 'days', count(distinct f.date) filter (where f.date > v_day - 7),
                 'kcal', round(sum(f.calories) filter (where f.date > v_day - 7) / nullif(count(distinct f.date) filter (where f.date > v_day - 7), 0)),
                 'protein', round(sum(f.protein) filter (where f.date > v_day - 7) / nullif(count(distinct f.date) filter (where f.date > v_day - 7), 0)),
                 'carbs', round(sum(f.carbs) filter (where f.date > v_day - 7) / nullif(count(distinct f.date) filter (where f.date > v_day - 7), 0)),
                 'fats', round(sum(f.fats) filter (where f.date > v_day - 7) / nullif(count(distinct f.date) filter (where f.date > v_day - 7), 0)))
               from public.food_logs f where f.member_id = m.id and f.date > v_day - 60) end,
      'target', case when p_kind = 'dietitian' then (select jsonb_build_object('kcal', g.calories, 'protein', g.protein_g) from public.member_goals g where g.member_id = m.id) end,
      'diet_on', p_kind = 'dietitian' and exists (select 1 from public.member_diets d where d.member_id = m.id and d.active),
      'diet_ends', case when p_kind = 'dietitian' then (select d.expires_on from public.member_diets d where d.member_id = m.id and d.active limit 1) end) as x
    from public.members m
    where m.studio_id = v_staff.studio_id and m.deleted_at is null
      and case when v_staff.role = 'owner' then exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and app.subscription_state(s) in ('active', 'frozen'))
               else exists (select 1 from public.care_team c where c.member_id = m.id and c.staff_id = v_staff.id and c.role = 'doctor') end
    order by m.full_name limit 300) y));
end $$;

do $$ declare f text; begin
  foreach f in array array['care_limit_save(uuid, jsonb)', 'care_limit_lift(uuid)', 'care_task_save(uuid, jsonb)', 'care_task_stop(uuid)', 'care_visit_save(uuid, jsonb)', 'pain_report(jsonb)',
    'pain_seen(uuid, text)', 'care_task_tick(uuid, boolean, int)', 'my_care()', 'care_day(text)'] loop
    execute format('revoke all on function public.%s from public, anon; grant execute on function public.%s to authenticated;', f, f);
  end loop;
end $$;

-- A dietitian can send a diet to the clients on their list, with the same maker the coach has --------------------------------
create or replace function app.diets_for(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.trains_member(p_member) or exists (select 1 from public.members m where m.id = p_member and m.deleted_at is null
    and app.in_care_team(m.id, array['doctor']::public.care_role[]) and app.my_care_kind(m.studio_id) = 'dietitian');
$$;
revoke all on function app.diets_for(uuid) from public, anon;
grant execute on function app.diets_for(uuid) to authenticated, service_role;
create or replace function app.may_plan(p_studio uuid, p_switch text)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_desk(p_studio) or exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active
      and ((s.role = 'coach' and coalesce((s.permissions->>p_switch)::boolean, true))
           or (s.role = 'doctor' and p_switch = 'allow_diet' and app.care_kind_of(s.employee_type) = 'dietitian'))
  );
$$;
do $$
declare v text;
begin
  v := pg_get_functiondef('public.coach_diet_save(uuid,jsonb)'::regprocedure);
  if position('app.diets_for(p_member)' in v) = 0 then
    if position('app.trains_member(p_member)' in v) = 0 then raise exception 'coach_diet_save is not as expected'; end if;
    execute replace(v, 'app.trains_member(p_member)', 'app.diets_for(p_member)');
  end if;
  v := pg_get_functiondef('public.coach_plan_extras_save(uuid,text,jsonb)'::regprocedure);
  if position('app.diets_for(v_member)' in v) = 0 then
    if position('app.trains_member(v_member)' in v) = 0 then raise exception 'coach_plan_extras_save is not as expected'; end if;
    execute replace(v, 'not app.trains_member(v_member)', 'not (app.trains_member(v_member) or (p_kind = ''diet'' and app.diets_for(v_member)))');
  end if;
end $$;
