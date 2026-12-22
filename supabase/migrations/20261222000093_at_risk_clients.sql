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
