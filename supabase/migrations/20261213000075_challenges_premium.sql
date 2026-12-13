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
