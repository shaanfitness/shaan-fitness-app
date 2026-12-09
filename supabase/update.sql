-- Shaan Fitness · database update (up to 20261209000054_justdial)
-- Paste everything into Supabase → SQL Editor → New query, then click Run.
-- Safe to run more than once: parts the database already has are skipped.
begin;

do $guard$ begin
  if to_regclass('app.schema_migrations') is null then raise exception 'This database is not set up yet. Run setup-all.sql instead.'; end if;
  if not exists (select 1 from app.schema_migrations where version = '20261205000041_meta_conversions') then
    raise exception 'This update needs % first. Ask Claude for the right update file.', '20261205000041_meta_conversions'; end if;
end $guard$;

-- ===== 20261205000042_meta_test_recorded =====
do $bu20261205000042$ begin
  if exists (select 1 from app.schema_migrations where version = '20261205000042_meta_test_recorded') then raise notice 'already has 20261205000042_meta_test_recorded'; return; end if;
  execute $u20261205000042$
-- Shaan Fitness · part 28b (5 Dec 2026): "Send a test event" is recorded like every other event, so the Meta ads card
-- shows it in its list and its counts, with Meta's answer (before, the test was sent but never shown there).

create or replace function public.meta_test(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb := app.request_client(); v_id text := 'test-' || extract(epoch from clock_timestamp())::bigint; e jsonb; r jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can test Meta ads'; end if;
  e := jsonb_strip_nulls(jsonb_build_object(
    'event_name', 'PageView', 'event_time', extract(epoch from now())::bigint, 'event_id', v_id,
    'action_source', 'website', 'event_source_url', app.app_links(p_studio)->>'site',
    'user_data', jsonb_strip_nulls(jsonb_build_object('client_ip_address', c->>'ip', 'client_user_agent', c->>'ua',
                                                      'external_id', jsonb_build_array(app.sha('dashboard-test')))),
    'custom_data', jsonb_build_object('content_name', 'Test from the dashboard')));
  r := app.meta_post(p_studio, jsonb_build_array(e));
  insert into public.meta_events (studio_id, event_name, event_id, payload, status, tries, result, sent_at)
  values (p_studio, 'PageView', v_id, e, case when coalesce((r->>'ok')::boolean, false) then 'sent' else 'failed' end, 1,
          case when coalesce((r->>'ok')::boolean, false) then 'Received by Meta (test)' else r->>'error' end,
          case when coalesce((r->>'ok')::boolean, false) then now() end)
  on conflict (studio_id, event_id) do nothing;
  return r || jsonb_build_object('test_code', nullif(app.meta_settings(p_studio)->>'test_code', ''));
end $$;
revoke all on function public.meta_test(uuid) from public, anon;
grant execute on function public.meta_test(uuid) to authenticated;
$u20261205000042$;
  insert into app.schema_migrations (version) values ('20261205000042_meta_test_recorded');
end $bu20261205000042$;

-- ===== 20261208000043_start_times =====
do $bu20261208000043$ begin
  if exists (select 1 from app.schema_migrations where version = '20261208000043_start_times') then raise notice 'already has 20261208000043_start_times'; return; end if;
  execute $u20261208000043$
-- Shaan Fitness · part 29: start times.
--
-- * Before a client's session starts (30 minutes, setting) they get a WhatsApp and a notice in the app, as they do
--   before it ends.
-- * The door QR lets a client in only around their start time: from 15 minutes before to 15 minutes after (settings),
--   or while their session is still on after they came in. At another time the app says so and asks them to call the
--   front desk; the desk sees them waiting (Biometric Manager › Door QR, and the notifications) and can let them in.
-- * A client can move to another start time that cost the same as theirs when they bought their plan (for their plan
--   length), while seats are free, until the plan ends. Times that cost the same only later, or that cost something
--   else, go through the front desk at that time's price. The times are kept with the plan when it is sold.
-- * A client who misses three training days in a row gets a warm, encouraging WhatsApp and app notice (once each time);
--   after seven, a second one, and the front desk gets a call to make.
-- * Only Day Club and the coaching programs are sold: the 5AM Club (and Evening) are off the website, and the old
--   general plans (Signature, Strengthening, …) are off the app and the desk's plan list. Their members keep their plans.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Settings (Biometric Manager › Door QR)
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.door_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select '{"code": null, "open_seconds": 5, "command": null, "near_meters": null, "lat": null, "lng": null, "device_id": null,
           "session_reminder": true, "reminder_minutes": 10, "session_minutes": 90,
           "window": true, "early_minutes": 15, "late_minutes": 15, "start_reminder": true, "start_minutes": 30,
           "miss_you": true, "miss_you_from": null}'::jsonb
         || coalesce(s.settings->'door', '{}'::jsonb)
  from public.studios s where s.id = p_studio;
$$;

create or replace function public.save_door(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb := coalesce((select settings->'door' from public.studios where id = p_studio), '{}'::jsonb); k text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the door QR'; end if;
  for k in select jsonb_object_keys(p) loop
    if k not in ('new_code', 'off', 'open_seconds', 'command', 'near_meters', 'lat', 'lng', 'device_id', 'session_reminder', 'reminder_minutes',
                 'session_minutes', 'window', 'early_minutes', 'late_minutes', 'start_reminder', 'start_minutes', 'miss_you') then
      raise exception 'Unknown setting: %', k;
    end if;
  end loop;
  if coalesce((p->>'new_code')::boolean, false) then
    v := v || jsonb_build_object('code', substr(replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 1, 20));
  end if;
  if coalesce((p->>'off')::boolean, false) then v := v || '{"code": null}'::jsonb; end if;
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

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. The client's start time at the door
-- ---------------------------------------------------------------------------------------------------------------------
-- Minutes since midnight, for windows that never wrap round midnight.
create or replace function app.minute_of(t time)
returns int language sql immutable as $$ select (extract(hour from t) * 60 + extract(minute from t))::int $$;

create or replace function app.minute_text(p int)
returns text language sql immutable as $$ select app.clock_text(make_time(least(greatest(p, 0), 1439) / 60, least(greatest(p, 0), 1439) % 60, 0)) $$;

-- A coaching window (Elite, VIP: "your coach fixes the exact time with you") rather than a start time.
create or replace function app.batch_is_window(p_batch uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.online_slots o where o.batch_id = p_batch
                   and app.booking_program(app.booking_settings(o.studio_id), o.program)->>'kind' = 'pt');
$$;

-- May this client come in now? {ok: true, sub} inside their window (or while their session is on, or when their plan
-- has no start time), else {ok: false, start, from, to, today} for the message. A coaching window lets them in from
-- before it opens until 30 minutes before it closes.
create or replace function app.door_time(p_member uuid, p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  cfg jsonb := app.door_settings(p_studio); v_tz text; v_today date; v_now int; v_dow smallint; r record; v_any boolean := false;
  v_early int; v_late int; v_gap int; v_best_gap int; v_s int; v_to int; v_pick time; v_pick_to int; v_pick_today boolean := false;
begin
  if not coalesce((cfg->>'window')::boolean, true) then return '{"ok": true}'::jsonb; end if;
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = p_studio;
  v_today := app.today(p_studio);
  v_now := app.minute_of((now() at time zone v_tz)::time);
  v_dow := extract(isodow from v_today)::smallint;
  v_early := coalesce((cfg->>'early_minutes')::int, 15);
  v_late := coalesce((cfg->>'late_minutes')::int, 15);
  -- Back in during a session they already started today.
  if exists (select 1 from public.attendance a where a.member_id = p_member and a.date = v_today and a.status = 'present' and app.session_end(a) > now()) then
    return '{"ok": true, "again": true}'::jsonb;
  end if;
  for r in select s.id, b.id as batch_id, b.start_time, b.end_time, b.days from public.subscriptions s join public.batches b on b.id = s.batch_id
           where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
             and app.subscription_state(s) = 'active'
           order by b.start_time loop
    v_any := true;
    v_s := app.minute_of(r.start_time);
    v_to := case when app.batch_is_window(r.batch_id) then greatest(app.minute_of(r.end_time) - 30, v_s + v_late) else v_s + v_late end;
    if v_dow = any (r.days) then
      if v_now between v_s - v_early and v_to then
        return jsonb_build_object('ok', true, 'sub', r.id);
      end if;
      v_gap := least(abs(v_now - v_s), abs(v_now - v_to));
      if not v_pick_today or v_gap < v_best_gap then v_pick := r.start_time; v_pick_to := v_to; v_best_gap := v_gap; v_pick_today := true; end if;
    elsif v_pick is null then
      v_pick := r.start_time; v_pick_to := v_to;
    end if;
  end loop;
  if not v_any then return '{"ok": true}'::jsonb; end if;   -- no start time on their plan: any time
  return jsonb_build_object('ok', false, 'today', v_pick_today, 'start', app.clock_text(v_pick),
    'from', app.minute_text(app.minute_of(v_pick) - v_early), 'to', app.minute_text(v_pick_to));
end $$;
revoke all on function app.door_time(uuid, uuid) from public, anon, authenticated;

-- Clients waiting at the door outside their time, for the front desk.
create table if not exists public.door_requests (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  detail text,
  status text not null default 'waiting' check (status in ('waiting', 'let_in', 'declined')),
  op_id uuid,
  handled_by uuid references public.staff(id) on delete set null,
  handled_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists door_requests_studio_idx on public.door_requests (studio_id, status, created_at desc);
alter table public.door_requests enable row level security;
drop policy if exists door_requests_read on public.door_requests;
create policy door_requests_read on public.door_requests for select to authenticated using (app.is_desk(studio_id));
revoke all on public.door_requests from anon, authenticated;
grant select on public.door_requests to authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time'));

-- Scanned at the door, signed in: check in and open. Returns {ok, …} or {ok: false, reason, message}.
create or replace function public.door_check_in(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.door_studio(p->>'code'); cfg jsonb; v_staff uuid; st public.staff; m public.members; v_today date;
  v_att uuid; v_at timestamptz; v_op uuid; v_dist numeric; v_missing text[]; v_name text; v_kind text; v_time jsonb; v_req uuid; v_detail text;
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
    select a.id, a.check_in into v_att, v_at from public.staff_attendance a
    where a.staff_id = st.id and a.date = v_today and a.check_out is null order by a.check_in desc limit 1;
    if v_att is null then
      insert into public.staff_attendance (studio_id, staff_id, date, check_in, source, marked_by)
      values (v_studio, st.id, v_today, now(), 'app', st.id) returning id, check_in into v_att, v_at;
    end if;
  else
    select * into m from public.members where user_id = (select auth.uid()) and studio_id = v_studio and deleted_at is null order by created_at limit 1;
    if m.id is null then
      return jsonb_build_object('ok', false, 'reason', 'unknown', 'message', 'This account isn''t a member here. Ask the front desk.');
    end if;
    v_missing := app.details_missing(m);
    if coalesce(array_length(v_missing, 1), 0) > 0 then
      return jsonb_build_object('ok', false, 'reason', 'details', 'missing', to_jsonb(v_missing),
                                'message', 'Add your details in the app first: photo, date of birth, address and emergency contact.');
    end if;
    if not app.member_has_access(m.id) then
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
  return jsonb_build_object('ok', true, 'name', v_name, 'kind', v_kind, 'checked_in_at', v_at, 'op', v_op, 'door', v_op is not null);
end $$;
revoke all on function public.door_check_in(jsonb) from public, anon;
grant execute on function public.door_check_in(jsonb) to authenticated;

-- The client's check-in for today (one per start time; coming back during the session uses the same one).
create or replace function app.door_attend(m public.members, p_studio uuid, p_sub uuid, p_source text, p_by uuid default null)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_att uuid; s record;
begin
  select a.id into v_att from public.attendance a
  where a.member_id = m.id and a.date = v_today and a.status = 'present' and a.check_out is null order by a.check_in desc limit 1;
  if v_att is not null then return v_att; end if;
  select x.id, x.batch_id into s from public.subscriptions x
  where x.member_id = m.id and x.deleted_at is null and x.cancelled_at is null and x.status = 'live' and app.subscription_state(x) = 'active'
  order by (x.id = p_sub) desc nulls last, x.end_date desc limit 1;
  if not exists (select 1 from public.attendance a where a.member_id = m.id and a.date = v_today and a.batch_id is not distinct from s.batch_id) then
    insert into public.attendance (studio_id, member_id, subscription_id, batch_id, date, check_in, source, status, marked_by)
    values (p_studio, m.id, s.id, s.batch_id, v_today, now(), p_source, 'present', p_by) returning id into v_att;
  end if;
  if v_att is null then   -- already checked in for this start time today: entering again
    select a.id into v_att from public.attendance a where a.member_id = m.id and a.date = v_today order by a.check_in desc limit 1;
  end if;
  return v_att;
end $$;
revoke all on function app.door_attend(public.members, uuid, uuid, text, uuid) from public, anon, authenticated;

-- The client's waiting request: whether the desk let them in.
create or replace function public.door_request_status(p_request uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('status', r.status, 'op', r.op_id)
  from public.door_requests r join public.members m on m.id = r.member_id
  where r.id = p_request and m.user_id = (select auth.uid());
$$;
revoke all on function public.door_request_status(uuid) from public, anon;
grant execute on function public.door_request_status(uuid) to authenticated;

-- The front desk: who is waiting at the door (the last 30 minutes).
create or replace function public.door_waiting(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see who is at the door'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'member_id', m.id, 'name', m.full_name, 'phone', m.phone, 'detail', r.detail,
                                                     'at', r.created_at, 'photo', m.photo_url) order by r.created_at desc)
                   from public.door_requests r join public.members m on m.id = r.member_id
                   where r.studio_id = p_studio and r.status = 'waiting' and r.created_at > now() - interval '30 minutes'), '[]'::jsonb);
end $$;
revoke all on function public.door_waiting(uuid) from public, anon;
grant execute on function public.door_waiting(uuid) to authenticated;

-- Let them in (checks them in and opens the door) or not.
create or replace function public.door_answer(p_request uuid, p_let_in boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.door_requests; m public.members; v_op uuid; v_staff uuid;
begin
  select * into r from public.door_requests where id = p_request;
  if r.id is null then raise exception 'That request is no longer there'; end if;
  if not app.is_desk(r.studio_id) then raise exception 'Only the owner and front desk can let people in'; end if;
  v_staff := app.my_staff_id(r.studio_id);
  if r.status <> 'waiting' then return jsonb_build_object('status', r.status, 'op', r.op_id); end if;
  if p_let_in then
    select * into m from public.members where id = r.member_id;
    perform app.door_attend(m, r.studio_id, null, 'manual', v_staff);
    v_op := app.door_open(r.studio_id, m.full_name, 'member', coalesce(m.user_id, gen_random_uuid()));
  end if;
  update public.door_requests set status = case when p_let_in then 'let_in' else 'declined' end, op_id = v_op, handled_by = v_staff, handled_at = now()
  where id = r.id;
  update public.staff_alerts set done_at = now(), done_by = v_staff where ref_id = r.id and done_at is null;
  return jsonb_build_object('status', case when p_let_in then 'let_in' else 'declined' end, 'op', v_op, 'door', v_op is not null);
end $$;
revoke all on function public.door_answer(uuid, boolean) from public, anon;
grant execute on function public.door_answer(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. "Your session starts soon"
-- ---------------------------------------------------------------------------------------------------------------------
-- Messages the app sends a client once per occasion (start reminders, "we miss you").
create table if not exists public.member_nudges (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  kind text not null,
  key text not null,
  created_at timestamptz not null default now(),
  unique (member_id, kind, key)
);
alter table public.member_nudges enable row level security;
revoke all on public.member_nudges from anon, authenticated;

create or replace function app.is_holiday(p_studio uuid, p_date date)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.holidays h where h.studio_id = p_studio and h.event_date = p_date and h.is_holiday and h.active
                   and h.audience in ('customer', 'all', 'both'));
$$;

-- Every minute: clients whose session starts within the reminder time get a WhatsApp and a notice (once a day).
create or replace function app.run_start_reminders()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r record; m public.members; cfg jsonb; v_n int := 0; v_text text; v_start timestamptz; v_mins int; v_left int; v_door text;
begin
  for r in select s.studio_id, s.member_id, b.id as batch_id, b.start_time, app.today(s.studio_id) as today, coalesce(st.timezone, 'Asia/Kolkata') as tz
           from public.subscriptions s
           join public.batches b on b.id = s.batch_id
           join public.studios st on st.id = s.studio_id and st.active
           join public.members mm on mm.id = s.member_id and mm.deleted_at is null and mm.active
           where s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and app.subscription_state(s) = 'active'
             and extract(isodow from app.today(s.studio_id))::smallint = any (b.days)
           order by b.start_time loop
    cfg := app.door_settings(r.studio_id);
    continue when not coalesce((cfg->>'start_reminder')::boolean, true);
    continue when app.batch_is_window(r.batch_id);   -- coaching windows: the coach fixes the hour with them
    v_mins := coalesce((cfg->>'start_minutes')::int, 30);
    v_start := (r.today + r.start_time) at time zone r.tz;
    continue when now() < v_start - make_interval(mins => v_mins) or now() >= v_start;
    continue when app.is_holiday(r.studio_id, r.today);
    continue when exists (select 1 from public.attendance a where a.member_id = r.member_id and a.date = r.today and a.status = 'present');
    continue when exists (select 1 from public.member_nudges n where n.member_id = r.member_id and n.kind = 'start' and n.key = r.today::text);
    select * into m from public.members where id = r.member_id;
    v_left := greatest(1, ceil(extract(epoch from v_start - now()) / 60))::int;
    v_door := case when coalesce((cfg->>'window')::boolean, true) and app.door_on(r.studio_id)
      then ' Scan the door QR between ' || app.minute_text(app.minute_of(r.start_time) - coalesce((cfg->>'early_minutes')::int, 15)) || ' and '
        || app.minute_text(app.minute_of(r.start_time) + coalesce((cfg->>'late_minutes')::int, 15)) || '.' else '' end;
    v_text := 'Hi ' || coalesce(m.first_name, m.full_name) || ', your session today starts at ' || app.clock_text(r.start_time)
      || ' (in about ' || v_left || ' minutes).' || v_door || ' See you soon!';
    insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, m.id, 'start', r.today::text) on conflict do nothing;
    insert into public.notifications (studio_id, member_id, title, body) values (r.studio_id, m.id, 'Your session starts soon', v_text);
    perform app.queue_site_message(m, 'whatsapp', 'session', v_text, null, 'start:' || m.id || ':' || r.today);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function app.run_start_reminders() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. "We miss you": three training days in a row without coming in
-- ---------------------------------------------------------------------------------------------------------------------
-- Training days a client could have come since p_after (exclusive) up to yesterday: their start time's days
-- (Monday to Saturday without one), not holidays.
create or replace function app.missed_days(p_studio uuid, p_days smallint[], p_after date, p_today date)
returns int language sql stable security definer set search_path = '' as $$
  select count(*)::int from generate_series(p_after + 1, p_today - 1, interval '1 day') g(d)
  where extract(isodow from g.d)::smallint = any (coalesce(p_days, '{1,2,3,4,5,6}'::smallint[]))
    and not app.is_holiday(p_studio, g.d::date);
$$;

create or replace function app.miss_you_text(m public.members, p_days int, p_time text, p_second boolean)
returns text language plpgsql immutable as $$
declare v_first text := coalesce(nullif(m.first_name, ''), split_part(m.full_name, ' ', 1)); v_at text := coalesce(p_time, 'your usual time');
  v_pick int := abs(hashtext(m.id::text || p_days::text)) % 6;
begin
  if p_second then
    return 'Hi ' || v_first || ', it''s been ' || p_days || ' training days since we saw you, and we care about how you''re doing. '
      || 'If something has come up, work, health or anything else, just reply here and we''ll plan around it with you. '
      || 'Your goal is still within reach, and we''d love to see you back at ' || v_at || '. 🙏';
  end if;
  return 'Hi ' || v_first || ', ' || case v_pick
    when 0 then 'we missed you at the gym these last ' || p_days || ' days. Every comeback starts with one session, and your ' || v_at || ' spot is ready for you. 💪'
    when 1 then 'it''s been ' || p_days || ' days since your last workout. Life gets busy, that''s okay. One session today keeps your progress alive. See you at ' || v_at || '?'
    when 2 then 'small steps every day beat big steps once in a while. You''ve already done the hardest part by starting, so let''s keep it going. See you at ' || v_at || '?'
    when 3 then 'your body remembers every session you''ve put in. Don''t let ' || p_days || ' days turn into a month: come in at ' || v_at || ' and we''ll ease you back in.'
    when 4 then 'missing a few days happens to everyone. What matters is the next session, and we''re here to help you through it. See you at ' || v_at || '!'
    else 'progress isn''t about being perfect, it''s about showing up again. Your trainer and your ' || v_at || ' spot are waiting when you are ready.'
  end || ' If something is holding you back, just reply here. We''re with you.';
end $$;

-- Every morning: a client with a running plan who has missed 3 training days in a row gets "we miss you" (once for that
-- absence), and after 7 a second message, with a call for the front desk.
create or replace function app.run_absence_messages()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r record; m public.members; cfg jsonb; v_n int := 0; v_today date; v_after date; v_missed int; v_text text; v_second boolean;
begin
  for r in select distinct on (s.member_id) s.member_id, s.studio_id, s.id as sub_id, s.start_date, b.days, b.start_time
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
    -- Since they last came, or since the plan started.
    v_after := greatest(r.start_date - 1, coalesce((select max(a.date) from public.attendance a where a.member_id = r.member_id and a.status = 'present'), r.start_date - 1),
                        coalesce(nullif(cfg->>'miss_you_from', '')::date, v_today) - 1);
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

-- ---------------------------------------------------------------------------------------------------------------------
-- 5. Moving to another start time with the same price
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.subscriptions add column if not exists time_options uuid[];   -- online start times this plan may move between

-- A start time's batch (members on it take its seats), made when it has none.
create or replace function app.slot_batch(p_slot uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare sl public.online_slots; v_id uuid; v_name text;
begin
  select * into sl from public.online_slots where id = p_slot;
  if sl.id is null then return null; end if;
  if sl.batch_id is not null then return sl.batch_id; end if;
  v_name := left(coalesce((select p->>'name' from jsonb_array_elements(app.booking_settings(sl.studio_id)->'programs') p where p->>'code' = sl.program limit 1),
                          sl.label) || ' · ' || app.clock_text(sl.start_time), 80);
  insert into public.batches (studio_id, name, capacity, start_time, end_time, info)
  values (sl.studio_id, v_name, sl.capacity, sl.start_time, sl.end_time, 'Start time from the website') returning id into v_id;
  update public.online_slots set batch_id = v_id where id = sl.id;
  return v_id;
end $$;
revoke all on function app.slot_batch(uuid) from public, anon, authenticated;

-- The start times that cost the same as this plan's, for its length, at the moment it is sold.
create or replace function app.time_options_for(p_studio uuid, p_batch uuid, p_start date, p_end date)
returns uuid[] language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; sl public.online_slots; prog jsonb; t jsonb; v_days int; v_price numeric; v uuid[];
begin
  if p_batch is null then return null; end if;
  select * into sl from public.online_slots where studio_id = p_studio and batch_id = p_batch order by active desc, created_at limit 1;
  if sl.id is null then return null; end if;
  cfg := app.booking_settings(p_studio);
  select p into prog from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) p
  where p->>'code' = sl.program limit 1;
  if prog is null then return array[sl.id]; end if;
  v_days := p_end - p_start + 1;
  select x into t from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) x
  where (x->>'days')::int = v_days limit 1;
  t := coalesce(app.booking_term(prog, t->>'code'), app.booking_term(prog, 'd' || v_days), app.booking_term(prog, '1m'),
                (select x from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) x limit 1));
  if t is null then return array[sl.id]; end if;
  v_price := app.slot_price(sl.prices, t);
  select array_agg(s.id order by s.start_time) into v from public.online_slots s
  where s.studio_id = p_studio and s.program = sl.program and (s.active or s.id = sl.id)
    and app.slot_price(s.prices, t) is not distinct from v_price;
  return coalesce(v, array[sl.id]);
end $$;
revoke all on function app.time_options_for(uuid, uuid, date, date) from public, anon, authenticated;

create or replace function app.subscription_time_options()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.time_options is null and new.batch_id is not null then
    new.time_options := app.time_options_for(new.studio_id, new.batch_id, new.start_date, coalesce(new.base_end_date, new.end_date));
  end if;
  return new;
end $$;
drop trigger if exists subscriptions_time_options on public.subscriptions;
create trigger subscriptions_time_options before insert or update of batch_id, time_options on public.subscriptions
  for each row execute function app.subscription_time_options();

-- Every start time on sale gets its batch; online plans sold on a time that had none are put on it.
do $$
declare sl record; v_batch uuid; b record;
begin
  for sl in select id from public.online_slots where active and batch_id is null loop perform app.slot_batch(sl.id); end loop;
  for b in select ob.id, ob.subscription_id, ob.member_id, ob.studio_id, s.batch_id as slot_batch
           from public.online_bookings ob join public.online_slots s on s.id = ob.slot_id
           join public.subscriptions x on x.id = ob.subscription_id
           where ob.status = 'paid' and s.batch_id is not null and x.batch_id is null and x.deleted_at is null and x.cancelled_at is null loop
    update public.subscriptions set batch_id = b.slot_batch where id = b.subscription_id;
    update public.online_bookings set batch_id = b.slot_batch where id = b.id;
    insert into public.batch_members (batch_id, member_id, studio_id) values (b.slot_batch, b.member_id, b.studio_id) on conflict do nothing;
  end loop;
end $$;

-- Plans already running: the times that cost the same as theirs today.
update public.subscriptions s set time_options = app.time_options_for(s.studio_id, s.batch_id, s.start_date, coalesce(s.base_end_date, s.end_date))
where s.time_options is null and s.batch_id is not null and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
  and s.end_date >= app.today(s.studio_id);

create table if not exists public.time_changes (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  from_slot uuid references public.online_slots(id) on delete set null,
  to_slot uuid references public.online_slots(id) on delete set null,
  from_text text,
  to_text text,
  created_at timestamptz not null default now()
);
create index if not exists time_changes_member_idx on public.time_changes (member_id, created_at desc);
alter table public.time_changes enable row level security;
drop policy if exists time_changes_read on public.time_changes;
create policy time_changes_read on public.time_changes for select to authenticated using (app.is_desk(studio_id));
revoke all on public.time_changes from anon, authenticated;
grant select on public.time_changes to authenticated;

-- The client's plan with a start time they can change (running, or starting later).
create or replace function app.my_timed_plan(m public.members)
returns public.subscriptions language sql stable security definer set search_path = '' as $$
  select s.* from public.subscriptions s
  where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.batch_id is not null
    and app.subscription_state(s) in ('active', 'pending', 'frozen')
  order by (app.subscription_state(s) = 'active') desc, s.start_date, s.end_date desc limit 1;
$$;
revoke all on function app.my_timed_plan(public.members) from public, anon, authenticated;

-- The client's start time and the ones they can move to, with seats left for the rest of their plan.
create or replace function public.my_times()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member(null); s public.subscriptions; cur public.online_slots; v_from date; v_today date; b public.batches;
begin
  if m.id is null then return null; end if;
  s := app.my_timed_plan(m);
  if s.id is null then return null; end if;
  v_today := app.today(m.studio_id);
  v_from := greatest(v_today, s.start_date);
  select * into b from public.batches where id = s.batch_id;
  select * into cur from public.online_slots where batch_id = s.batch_id order by active desc limit 1;
  return jsonb_build_object(
    'subscription_id', s.id, 'ends', s.end_date,
    'start', to_char(b.start_time, 'HH24:MI'), 'end', to_char(b.end_time, 'HH24:MI'), 'name', b.name,
    'trained_today', exists (select 1 from public.attendance a where a.member_id = m.id and a.date = v_today and a.status = 'present'),
    'options', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'label', o.label, 'start', to_char(o.start_time, 'HH24:MI'), 'end', to_char(o.end_time, 'HH24:MI'),
        'current', o.id = cur.id,
        'left', case when o.id = cur.id then null when o.restricted or not o.active then 0 else greatest(o.capacity - app.slot_taken(o.id, v_from, s.end_date), 0) end)
        order by o.start_time)
      from public.online_slots o where o.id = any (coalesce(s.time_options, '{}')) and (o.id = cur.id or (o.active and not o.restricted))), '[]'::jsonb));
end $$;
revoke all on function public.my_times() from public, anon;
grant execute on function public.my_times() to authenticated;

create or replace function public.change_my_time(p_slot uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member(null); s public.subscriptions; sl public.online_slots; cur public.online_slots; v_batch uuid; v_today date; v_from date;
begin
  if m.id is null then raise exception 'Sign in to change your start time'; end if;
  s := app.my_timed_plan(m);
  if s.id is null then raise exception 'Your plan has no start time to change. Ask the front desk.'; end if;
  v_today := app.today(m.studio_id);
  select * into cur from public.online_slots where batch_id = s.batch_id order by active desc limit 1;
  if cur.id = p_slot then return public.my_times(); end if;
  if exists (select 1 from public.attendance a where a.member_id = m.id and a.date = v_today and a.status = 'present') then
    raise exception 'You''ve trained today. You can change your start time from tomorrow.';
  end if;
  select * into sl from public.online_slots where id = p_slot and studio_id = m.studio_id;
  if sl.id is null or not (p_slot = any (coalesce(s.time_options, '{}'))) then
    raise exception 'That start time has a different price from your plan. Ask the front desk to move you; that time''s price applies.';
  end if;
  if not sl.active or sl.restricted then raise exception 'That start time is full. Please pick another.'; end if;
  v_from := greatest(v_today, s.start_date);
  perform 1 from public.online_slots where id = p_slot for update;   -- one move into a time at a time
  if app.slot_taken(p_slot, v_from, s.end_date) >= sl.capacity then
    raise exception 'That start time is full on some days of your plan. Please pick another.';
  end if;
  v_batch := app.slot_batch(p_slot);
  update public.subscriptions set batch_id = v_batch where id = s.id;
  update public.online_bookings set slot_id = p_slot, batch_id = v_batch where subscription_id = s.id and status = 'paid';
  if not exists (select 1 from public.subscriptions x where x.member_id = m.id and x.batch_id = s.batch_id and x.id <> s.id and x.deleted_at is null
                   and x.cancelled_at is null and x.status = 'live' and x.end_date >= v_today) then
    delete from public.batch_members where batch_id = s.batch_id and member_id = m.id;
  end if;
  insert into public.batch_members (batch_id, member_id, studio_id) values (v_batch, m.id, m.studio_id) on conflict do nothing;
  insert into public.time_changes (studio_id, member_id, subscription_id, from_slot, to_slot, from_text, to_text)
  values (m.studio_id, m.id, s.id, cur.id, sl.id, app.clock_text(coalesce(cur.start_time, (select start_time from public.batches where id = s.batch_id))),
          app.clock_text(sl.start_time));
  perform app.add_alert(m.studio_id, 'time', m.id, m.full_name || ' changed their start time',
    'From ' || app.clock_text(coalesce(cur.start_time, (select start_time from public.batches where id = s.batch_id))) || ' to ' || app.clock_text(sl.start_time)
    || ' (same price), in the app.', '/clients/' || m.id, null);
  return public.my_times();
end $$;
revoke all on function public.change_my_time(uuid) from public, anon;
grant execute on function public.change_my_time(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 6. Only Day Club and coaching on sale
-- ---------------------------------------------------------------------------------------------------------------------
update public.studios st set settings = jsonb_set(coalesce(st.settings, '{}'::jsonb), '{booking}', coalesce(st.settings->'booking', '{}'::jsonb)
  || jsonb_build_object('programs', (select jsonb_agg(case when p->>'code' in ('club5am', 'evening') then p || '{"active": false}'::jsonb else p end order by o)
                                     from jsonb_array_elements(app.booking_settings(st.id)->'programs') with ordinality x(p, o))))
where jsonb_typeof(app.booking_settings(st.id)->'programs') = 'array';
update public.online_slots set active = false, updated_at = now() where program in ('club5am', 'evening') and active;
-- The old general plans (Signature, Strengthening, One Day, 5AM Club, …) and free trials: not sold any more; their
-- members keep their plans.
update public.plans set active = false, show_in_app = false
where (active or show_in_app)
  and (is_free_trial or name ~* '\m(free trial|free trail|trial)\M'
       or (kind = 'gym' and (coalesce(plan_code, '') like 'WEB-CLUB5AM-%' or coalesce(plan_code, '') like 'WEB-EVENING-%'
           or (coalesce(plan_code, '') not like 'WEB-%' and name !~* '(advanced|elite|vip|coach|group|personal|training|day ?club)'))));

-- "We miss you" counts training days from today on (attendance before the switch from YDL isn't all here).
update public.studios set settings = jsonb_set(settings, '{door}', coalesce(settings->'door', '{}'::jsonb) || jsonb_build_object('miss_you_from', app.today(id)))
where nullif(settings->'door'->>'miss_you_from', '') is null;

-- ---------------------------------------------------------------------------------------------------------------------
-- 7. Schedules
-- ---------------------------------------------------------------------------------------------------------------------
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname in ('shaan-session-start', 'shaan-absent');
      perform cron.schedule('shaan-session-start', '* * * * *', 'select app.run_start_reminders()');
      perform cron.schedule('shaan-absent', '30 3 * * *', 'select app.run_absence_messages()');   -- 9:00 AM in India
    exception when others then
      raise notice 'Start reminders and "we miss you" not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;
$u20261208000043$;
  insert into app.schema_migrations (version) values ('20261208000043_start_times');
end $bu20261208000043$;

-- ===== 20261208000044_community_social =====
do $bu20261208000044$ begin
  if exists (select 1 from app.schema_migrations where version = '20261208000044_community_social') then raise notice 'already has 20261208000044_community_social'; return; end if;
  execute $u20261208000044$
-- Shaan Fitness · part 30: the community, like Instagram, inside the gym.
--
-- * Posts can carry up to 10 photos (swiped through). Comments, likes (the existing claps) and reporting a post.
-- * Stories: a photo with a line of text that lasts 24 hours, seen in a row of circles at the top; seen ones go grey.
-- * Each person has a community profile: a picture, a short line about them, their posts in a grid, and their training
--   this month (days at the gym, challenges joined) from the app. Other members still see a first name and an initial.
-- * Members' posts and stories follow the gym's approval setting (App Settings › Community: auto-approve); the team's
--   go up at once. Anyone can report a post; the desk gets a notification.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Photos, profiles, comments, stories
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.community_posts add column if not exists media jsonb;   -- [{"path", "w", "h"}], up to 10; media_path is the first
alter table public.members add column if not exists community_avatar text;
alter table public.members add column if not exists community_bio text;
alter table public.staff add column if not exists community_avatar text;
alter table public.members drop constraint if exists members_community_bio_check;
alter table public.members add constraint members_community_bio_check check (community_bio is null or length(community_bio) <= 150);

create table if not exists public.post_comments (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  post_id uuid not null references public.community_posts(id) on delete cascade,
  author_member_id uuid references public.members(id) on delete cascade,
  author_staff_id uuid references public.staff(id) on delete set null,
  body text not null check (length(trim(body)) between 1 and 1000),
  created_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index if not exists post_comments_post_idx on public.post_comments (post_id, created_at) where deleted_at is null;
alter table public.post_comments enable row level security;
revoke all on public.post_comments from anon, authenticated;

create table if not exists public.stories (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  author_member_id uuid references public.members(id) on delete cascade,
  author_staff_id uuid references public.staff(id) on delete set null,
  media_path text not null,
  w int, h int,
  caption text check (caption is null or length(caption) <= 200),
  status text not null default 'pending' check (status in ('pending', 'active', 'declined')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '24 hours',
  deleted_at timestamptz,
  check (author_member_id is not null or author_staff_id is not null)
);
create index if not exists stories_studio_idx on public.stories (studio_id, expires_at desc) where deleted_at is null;
alter table public.stories enable row level security;
revoke all on public.stories from anon, authenticated;

create table if not exists public.story_views (
  story_id uuid not null references public.stories(id) on delete cascade,
  user_id uuid not null,
  viewed_at timestamptz not null default now(),
  primary key (story_id, user_id)
);
alter table public.story_views enable row level security;
revoke all on public.story_views from anon, authenticated;

create table if not exists public.post_reports (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  post_id uuid not null references public.community_posts(id) on delete cascade,
  user_id uuid not null,
  reason text,
  created_at timestamptz not null default now(),
  unique (post_id, user_id)
);
alter table public.post_reports enable row level security;
revoke all on public.post_reports from anon, authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time'));

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Who is posting
-- ---------------------------------------------------------------------------------------------------------------------
-- The signed-in person in this gym: a team member (staff id) or a member (member id).
create or replace function app.me_in(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case
    when app.my_staff_id(p_studio) is not null then jsonb_build_object('staff', app.my_staff_id(p_studio))
    else (select jsonb_build_object('member', m.id) from public.members m where m.studio_id = p_studio and m.user_id = (select auth.uid()) and m.deleted_at is null
          order by m.created_at limit 1) end;
$$;

-- A stable key for a person's community profile (no record ids are shown to other members).
create or replace function app.person_key(p_member uuid, p_staff uuid)
returns text language sql immutable as $$
  select case when p_staff is not null then 's' || left(md5('staff:' || p_staff::text), 16) else 'm' || left(md5('member:' || p_member::text), 16) end;
$$;

create or replace function app.person(p_studio uuid, p_member uuid, p_staff uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when p_staff is not null then
      (select jsonb_build_object('key', app.person_key(null, st.id), 'name', st.full_name, 'avatar', st.community_avatar, 'staff', true,
         'mine', st.user_id = (select auth.uid())) from public.staff st where st.id = p_staff)
    else
      (select jsonb_build_object('key', app.person_key(m.id, null), 'name', case when app.is_staff(p_studio) then m.full_name else app.public_name(m) end,
         'avatar', m.community_avatar, 'staff', false, 'mine', m.user_id = (select auth.uid())) from public.members m where m.id = p_member) end;
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. The feed
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.social_feed(p_studio uuid, p_before timestamptz default null, p_limit int default 20, p_person text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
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
      and (p_person is null or app.person_key(p.author_member_id, p.author_staff_id) = p_person)
    order by p.created_at desc
    limit least(greatest(coalesce(p_limit, 20), 1), 60)) y), '[]'::jsonb);
end $$;
revoke all on function public.social_feed(uuid, timestamptz, int, text) from public, anon;
grant execute on function public.social_feed(uuid, timestamptz, int, text) to authenticated;

-- A new post with up to 10 photos.
create or replace function public.social_post(p_studio uuid, p_body text, p_media jsonb default '[]')
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio); v_media jsonb := coalesce(p_media, '[]'::jsonb); v_id uuid; v_status text; e jsonb;
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if jsonb_typeof(v_media) <> 'array' or jsonb_array_length(v_media) > 10 then raise exception 'Up to 10 photos in a post'; end if;
  for e in select * from jsonb_array_elements(v_media) loop
    if split_part(coalesce(e->>'path', ''), '/', 1) <> p_studio::text then raise exception 'That picture is not this gym''s'; end if;
  end loop;
  if nullif(trim(coalesce(p_body, '')), '') is null and jsonb_array_length(v_media) = 0 then raise exception 'Add a photo or write something'; end if;
  if length(coalesce(p_body, '')) > 2200 then raise exception 'A post is at most 2,200 characters'; end if;
  insert into public.community_posts (studio_id, author_member_id, author_staff_id, body, media_path, media_type, media)
  values (p_studio, (me->>'member')::uuid, (me->>'staff')::uuid, nullif(trim(p_body), ''),
          v_media->0->>'path', case when jsonb_array_length(v_media) > 0 then 'image' end, case when jsonb_array_length(v_media) > 0 then v_media end)
  returning id, status into v_id, v_status;
  return jsonb_build_object('id', v_id, 'status', v_status);
end $$;
revoke all on function public.social_post(uuid, text, jsonb) from public, anon;
grant execute on function public.social_post(uuid, text, jsonb) to authenticated;

create or replace function public.social_delete_post(p_post uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare p public.community_posts;
begin
  select * into p from public.community_posts where id = p_post;
  if p.id is null then return; end if;
  if not (app.is_self(p.author_member_id) or (p.author_staff_id is not null and p.author_staff_id = app.my_staff_id(p.studio_id)) or app.is_desk(p.studio_id)) then
    raise exception 'Only the author or the front desk can delete this post';
  end if;
  update public.community_posts set deleted_at = now() where id = p_post;
end $$;
revoke all on function public.social_delete_post(uuid) from public, anon;
grant execute on function public.social_delete_post(uuid) to authenticated;

create or replace function public.report_post(p_post uuid, p_reason text default null)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare p public.community_posts;
begin
  select * into p from public.community_posts where id = p_post and deleted_at is null;
  if p.id is null or not app.in_studio(p.studio_id) then raise exception 'Post not found'; end if;
  insert into public.post_reports (studio_id, post_id, user_id, reason) values (p.studio_id, p.id, (select auth.uid()), left(nullif(trim(p_reason), ''), 300))
  on conflict (post_id, user_id) do nothing;
  if found then
    perform app.add_alert(p.studio_id, 'post', p.author_member_id, 'A post was reported', coalesce(left(nullif(trim(p_reason), ''), 300), 'No reason given')
      || '. Post: ' || left(coalesce(p.body, 'a photo'), 120), '/community', p.id);
  end if;
end $$;
revoke all on function public.report_post(uuid, text) from public, anon;
grant execute on function public.report_post(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Comments
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.post_comment_list(p_post uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare p public.community_posts;
begin
  select * into p from public.community_posts where id = p_post and deleted_at is null;
  if p.id is null or not app.in_studio(p.studio_id) then raise exception 'Post not found'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'author', app.person(p.studio_id, c.author_member_id, c.author_staff_id), 'body', c.body, 'at', c.created_at,
                                                     'mine', app.is_self(c.author_member_id) or (c.author_staff_id is not null and c.author_staff_id = app.my_staff_id(p.studio_id)))
                                   order by c.created_at)
                   from public.post_comments c where c.post_id = p.id and c.deleted_at is null), '[]'::jsonb);
end $$;
revoke all on function public.post_comment_list(uuid) from public, anon;
grant execute on function public.post_comment_list(uuid) to authenticated;

create or replace function public.post_comment(p_post uuid, p_body text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare p public.community_posts; me jsonb;
begin
  select * into p from public.community_posts where id = p_post and deleted_at is null and status = 'active';
  if p.id is null or not app.in_studio(p.studio_id) then raise exception 'Post not found'; end if;
  me := app.me_in(p.studio_id);
  if nullif(trim(coalesce(p_body, '')), '') is null then raise exception 'Write a comment'; end if;
  insert into public.post_comments (studio_id, post_id, author_member_id, author_staff_id, body)
  values (p.studio_id, p.id, (me->>'member')::uuid, (me->>'staff')::uuid, left(trim(p_body), 1000));
  return public.post_comment_list(p_post);
end $$;
revoke all on function public.post_comment(uuid, text) from public, anon;
grant execute on function public.post_comment(uuid, text) to authenticated;

create or replace function public.post_comment_delete(p_comment uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare c public.post_comments;
begin
  select * into c from public.post_comments where id = p_comment;
  if c.id is null then return; end if;
  if not (app.is_self(c.author_member_id) or (c.author_staff_id is not null and c.author_staff_id = app.my_staff_id(c.studio_id)) or app.is_desk(c.studio_id)) then
    raise exception 'Only the author or the front desk can delete this comment';
  end if;
  update public.post_comments set deleted_at = now() where id = c.id;
end $$;
revoke all on function public.post_comment_delete(uuid) from public, anon;
grant execute on function public.post_comment_delete(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 5. Stories
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.story_add(p_studio uuid, p_path text, p_w int default null, p_h int default null, p_caption text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio); v_id uuid; v_status text;
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if split_part(coalesce(p_path, ''), '/', 1) <> p_studio::text then raise exception 'That picture is not this gym''s'; end if;
  v_status := case when me ? 'staff' or coalesce((app.center_setting(p_studio, 'auto_approve_community') #>> '{}')::boolean, false) then 'active' else 'pending' end;
  insert into public.stories (studio_id, author_member_id, author_staff_id, media_path, w, h, caption, status)
  values (p_studio, (me->>'member')::uuid, (me->>'staff')::uuid, p_path, p_w, p_h, left(nullif(trim(p_caption), ''), 200), v_status)
  returning id into v_id;
  if v_status = 'pending' then
    perform app.add_alert(p_studio, 'post', (me->>'member')::uuid,
      (select m.full_name from public.members m where m.id = (me->>'member')::uuid) || ' added a story', coalesce(left(nullif(trim(p_caption), ''), 200), 'A photo'),
      '/community', v_id);
  end if;
  return jsonb_build_object('id', v_id, 'status', v_status);
end $$;
revoke all on function public.story_add(uuid, text, int, int, text) from public, anon;
grant execute on function public.story_add(uuid, text, int, int, text) to authenticated;

-- The stories of the last 24 hours, by person: theirs first, then the ones not seen yet.
create or replace function public.story_rings(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.in_studio(p_studio) then raise exception 'Not a member of this gym'; end if;
  return coalesce((select jsonb_agg(g order by (g->'author'->>'mine')::boolean desc, (g->>'seen')::boolean, (g->>'last') desc) from (
    select jsonb_build_object('author', app.person(p_studio, s.author_member_id, s.author_staff_id),
      'seen', bool_and(exists (select 1 from public.story_views v where v.story_id = s.id and v.user_id = (select auth.uid()))),
      'last', max(s.created_at),
      'items', jsonb_agg(jsonb_build_object('id', s.id, 'path', s.media_path, 'w', s.w, 'h', s.h, 'caption', s.caption, 'at', s.created_at, 'status', s.status,
                                            'views', case when app.is_self(s.author_member_id) or s.author_staff_id = app.my_staff_id(p_studio) or app.is_desk(p_studio)
                                                          then (select count(*) from public.story_views v where v.story_id = s.id
                                                                and v.user_id is distinct from coalesce((select m.user_id from public.members m where m.id = s.author_member_id),
                                                                                                         (select st.user_id from public.staff st where st.id = s.author_staff_id))) end) order by s.created_at)) g
    from public.stories s
    where s.studio_id = p_studio and s.deleted_at is null and s.expires_at > now()
      and (s.status = 'active' or app.is_self(s.author_member_id) or (s.author_staff_id is not null and s.author_staff_id = app.my_staff_id(p_studio)))
    group by s.author_member_id, s.author_staff_id) x), '[]'::jsonb);
end $$;
revoke all on function public.story_rings(uuid) from public, anon;
grant execute on function public.story_rings(uuid) to authenticated;

create or replace function public.story_seen(p_story uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.stories;
begin
  select * into s from public.stories where id = p_story and deleted_at is null;
  if s.id is null or not app.in_studio(s.studio_id) then return; end if;
  insert into public.story_views (story_id, user_id) values (s.id, (select auth.uid())) on conflict do nothing;
end $$;
revoke all on function public.story_seen(uuid) from public, anon;
grant execute on function public.story_seen(uuid) to authenticated;

create or replace function public.story_delete(p_story uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.stories;
begin
  select * into s from public.stories where id = p_story;
  if s.id is null then return; end if;
  if not (app.is_self(s.author_member_id) or (s.author_staff_id is not null and s.author_staff_id = app.my_staff_id(s.studio_id)) or app.is_desk(s.studio_id)) then
    raise exception 'Only the author or the front desk can delete this story';
  end if;
  update public.stories set deleted_at = now() where id = s.id;
end $$;
revoke all on function public.story_delete(uuid) from public, anon;
grant execute on function public.story_delete(uuid) to authenticated;

-- The desk approves or declines a waiting story.
create or replace function public.story_decide(p_story uuid, p_active boolean)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.stories;
begin
  select * into s from public.stories where id = p_story;
  if s.id is null then return; end if;
  if not app.is_desk(s.studio_id) then raise exception 'Only the front desk can approve stories'; end if;
  update public.stories set status = case when p_active then 'active' else 'declined' end where id = s.id;
  update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(s.studio_id) where ref_id = s.id and done_at is null;
end $$;
revoke all on function public.story_decide(uuid, boolean) from public, anon;
grant execute on function public.story_decide(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 6. Profiles
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.social_profile(p_studio uuid, p_person text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio); v_member uuid; v_staff uuid; v_month date;
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if p_person is null then v_member := (me->>'member')::uuid; v_staff := (me->>'staff')::uuid;
  elsif left(p_person, 1) = 's' then
    select st.id into v_staff from public.staff st where st.studio_id = p_studio and app.person_key(null, st.id) = p_person;
  else
    select m.id into v_member from public.members m where m.studio_id = p_studio and m.deleted_at is null and app.person_key(m.id, null) = p_person;
  end if;
  if v_member is null and v_staff is null then return null; end if;
  v_month := date_trunc('month', app.today(p_studio))::date;
  return app.person(p_studio, v_member, v_staff) || jsonb_build_object(
    'bio', case when v_member is not null then (select community_bio from public.members where id = v_member) end,
    'title', case when v_staff is not null then (select coalesce(nullif(designation, ''), 'Coach') from public.staff where id = v_staff) end,
    'posts', (select count(*) from public.community_posts p where p.studio_id = p_studio and p.deleted_at is null and p.challenge_id is null and p.status = 'active'
                and p.author_member_id is not distinct from v_member and p.author_staff_id is not distinct from v_staff),
    'likes', (select count(*) from public.post_claps c join public.community_posts p on p.id = c.post_id where p.deleted_at is null
                and p.author_member_id is not distinct from v_member and p.author_staff_id is not distinct from v_staff),
    'days', case when v_member is not null then (select count(distinct a.date) from public.attendance a where a.member_id = v_member and a.status = 'present' and a.date >= v_month)
                 else (select count(distinct a.date) from public.staff_attendance a where a.staff_id = v_staff and a.date >= v_month) end,
    'challenges', case when v_member is not null then (select count(*) from public.challenge_participants cp where cp.member_id = v_member) else 0 end);
end $$;
revoke all on function public.social_profile(uuid, text) from public, anon;
grant execute on function public.social_profile(uuid, text) to authenticated;

create or replace function public.save_social_profile(p_studio uuid, p_avatar text default null, p_bio text default null, p_clear_avatar boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio);
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if p_avatar is not null and split_part(p_avatar, '/', 1) <> p_studio::text then raise exception 'That picture is not this gym''s'; end if;
  if length(coalesce(p_bio, '')) > 150 then raise exception 'A line of at most 150 characters'; end if;
  if me ? 'staff' then
    update public.staff set community_avatar = case when p_clear_avatar then null else coalesce(p_avatar, community_avatar) end where id = (me->>'staff')::uuid;
  else
    update public.members set community_avatar = case when p_clear_avatar then null else coalesce(p_avatar, community_avatar) end,
      community_bio = case when p_bio is null then community_bio else nullif(trim(p_bio), '') end
    where id = (me->>'member')::uuid;
  end if;
  return public.social_profile(p_studio, null);
end $$;
revoke all on function public.save_social_profile(uuid, text, text, boolean) from public, anon;
grant execute on function public.save_social_profile(uuid, text, text, boolean) to authenticated;
$u20261208000044$;
  insert into app.schema_migrations (version) values ('20261208000044_community_social');
end $bu20261208000044$;

-- ===== 20261208000045_own_plans =====
do $bu20261208000045$ begin
  if exists (select 1 from app.schema_migrations where version = '20261208000045_own_plans') then raise notice 'already has 20261208000045_own_plans'; return; end if;
  execute $u20261208000045$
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
$u20261208000045$;
  insert into app.schema_migrations (version) values ('20261208000045_own_plans');
end $bu20261208000045$;

-- ===== 20261209000046_library_barcodes =====
do $bu20261209000046$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000046_library_barcodes') then raise notice 'already has 20261209000046_library_barcodes'; return; end if;
  execute $u20261209000046$
-- Shaan Fitness · part 32: the exercise library in plans, training yourself with what you have, packaged foods by barcode,
-- and the fitness tools on for every client who signs in.
--
-- * A plan's exercise can point at the app's exercise library (library_key), for its moving figure and how-to.
-- * Workouts a client does on their own (a quick workout made from their goal, time and equipment) are saved as sessions:
--   they count in the week's sets by muscle and as a day trained.
-- * Packaged foods: a barcode on the gym's food list. A client adds a product only by scanning its barcode (the check digit
--   must be right); the app fills it from Open Food Facts when it knows the product, otherwise from the label.
-- * Adding food, goals, plans and workout tracking are on for every client.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Plans and the exercise library
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.workout_plan_items add column if not exists library_key text;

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
    insert into public.workout_plan_items (studio_id, plan_id, day, seq, exercise_id, exercise_name, exercise_type, body_part, sets, reps, time, time_unit, weight_kg, rest_secs, notes, library_key)
    values (m.studio_id, v_id, least(greatest(coalesce((i->>'day')::int, 1), 1), cardinality(v_days)), v_n,
      (select e.id from public.exercises e where e.id = nullif(i->>'exercise_id', '')::uuid and (e.studio_id is null or e.studio_id = m.studio_id)),
      left(coalesce(nullif(trim(i->>'exercise_name'), ''), 'Exercise'), 120), nullif(i->>'exercise_type', ''), nullif(i->>'body_part', ''),
      app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 100)::int, app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      app.clamp_num(nullif(i->>'time', '')::numeric, 0, 9999), case when i->>'time_unit' in ('secs', 'mins', 'hours') then i->>'time_unit' else 'secs' end,
      app.clamp_num(nullif(i->>'weight_kg', '')::numeric, 0, 9999), app.clamp_num(nullif(i->>'rest_secs', '')::numeric, 0, 3600)::int, left(nullif(i->>'notes', ''), 300),
      left(nullif(i->>'library_key', ''), 60));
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

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Workouts done on your own
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.workout_sessions (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  date date not null,
  title text not null check (length(trim(title)) > 0),
  focus text,
  goal text,
  equipment text[] not null default '{}',
  minutes int check (minutes is null or minutes between 1 and 300),
  items jsonb not null default '[]'::jsonb,     -- [{key, name, part, sets, reps, secs, kg}]
  created_at timestamptz not null default now()
);
create index if not exists workout_sessions_member_idx on public.workout_sessions (member_id, date desc);
alter table public.workout_sessions enable row level security;
drop policy if exists workout_sessions_read on public.workout_sessions;
create policy workout_sessions_read on public.workout_sessions for select to authenticated using (app.sees_member(member_id) or app.is_self(member_id));
grant select on public.workout_sessions to authenticated;

-- Save a finished workout: {title, focus, goal, equipment: [], minutes, items: [{key, name, part, sets, reps, secs, kg}]}.
create or replace function public.my_session_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_id uuid; v_items jsonb;
begin
  if m.id is null then raise exception 'Sign in as a member to save your workout'; end if;
  if jsonb_typeof(p->'items') is distinct from 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'Do at least one exercise'; end if;
  if jsonb_array_length(p->'items') > 60 then raise exception 'At most 60 exercises in a workout'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'key', left(i->>'key', 60), 'name', left(coalesce(nullif(trim(i->>'name'), ''), 'Exercise'), 120), 'part', left(i->>'part', 40),
      'sets', app.clamp_num(nullif(i->>'sets', '')::numeric, 0, 50)::int, 'reps', app.clamp_num(nullif(i->>'reps', '')::numeric, 0, 1000)::int,
      'secs', app.clamp_num(nullif(i->>'secs', '')::numeric, 0, 7200)::int, 'kg', app.clamp_num(nullif(i->>'kg', '')::numeric, 0, 999))), '[]'::jsonb)
  into v_items from jsonb_array_elements(p->'items') i;
  insert into public.workout_sessions (studio_id, member_id, date, title, focus, goal, equipment, minutes, items)
  values (m.studio_id, m.id, app.today(m.studio_id), left(coalesce(nullif(trim(p->>'title'), ''), 'Workout'), 80), left(p->>'focus', 40), left(p->>'goal', 40),
    coalesce((select array_agg(left(x, 30)) from jsonb_array_elements_text(coalesce(p->'equipment', '[]')) x), '{}'),
    app.clamp_num(nullif(p->>'minutes', '')::numeric, 1, 300)::int, v_items)
  returning id into v_id;
  return v_id;
end $$;
revoke all on function public.my_session_save(jsonb) from public, anon;
grant execute on function public.my_session_save(jsonb) to authenticated;

-- Sets this week by muscle: exercises ticked off in plans, and workouts done on your own.
create or replace function public.my_muscle_week()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_from date;
begin
  if m.id is null then return '[]'::jsonb; end if;
  v_from := date_trunc('week', app.today(m.studio_id))::date;
  return coalesce((select jsonb_agg(jsonb_build_object('part', x.part, 'sets', x.sets) order by x.sets desc, x.part) from (
    select part, sum(sets)::int as sets from (
      select coalesce(nullif(trim(i.body_part), ''), nullif(trim(e.body_part), ''), 'Other') as part, coalesce(l.sets_done, i.sets, 1) as sets
      from public.workout_logs l
      join public.workout_plan_items i on i.id = l.item_id
      left join public.exercises e on e.id = i.exercise_id
      where l.member_id = m.id and l.date >= v_from
      union all
      select coalesce(nullif(trim(it->>'part'), ''), 'Other'), coalesce(nullif(it->>'sets', '')::int, 1)
      from public.workout_sessions s, jsonb_array_elements(s.items) it
      where s.member_id = m.id and s.date >= v_from) y
    group by part) x), '[]'::jsonb);
end $$;
revoke all on function public.my_muscle_week() from public, anon;
grant execute on function public.my_muscle_week() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Packaged foods by barcode
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.foods add column if not exists barcode text;
alter table public.foods add column if not exists brand text;
alter table public.foods add column if not exists source text not null default 'gym';
alter table public.foods add column if not exists image_url text;
alter table public.foods add column if not exists serving_qty numeric(8,2);
alter table public.foods add column if not exists serving_label text;
alter table public.foods add column if not exists added_by_member uuid references public.members(id) on delete set null;
do $$ begin
  alter table public.foods add constraint foods_source_check check (source in ('gym', 'member', 'off'));
exception when duplicate_object then null; end $$;
create unique index if not exists foods_barcode_uq on public.foods (coalesce(studio_id, '00000000-0000-0000-0000-000000000000'::uuid), barcode) where barcode is not null;

-- EAN-8, UPC-A (12), EAN-13 and GTIN-14: digits only, and the last digit is the GS1 check digit.
create or replace function app.barcode_ok(p text)
returns boolean language plpgsql immutable set search_path = '' as $$
declare v int := 0; n int; d int;
begin
  if p is null or p !~ '^[0-9]+$' or length(p) not in (8, 12, 13, 14) then return false; end if;
  n := length(p);
  for i in 1 .. n - 1 loop
    d := substr(p, n - i, 1)::int;
    v := v + case when i % 2 = 1 then d * 3 else d end;
  end loop;
  return (10 - v % 10) % 10 = substr(p, n, 1)::int;
end $$;

-- Add a packaged food (only with its barcode): {barcode, name, brand, unit: g|ml|piece, basis: 100|serving, serving_qty,
-- serving_label, calories, protein, carbs, fats, fibre, is_veg, source: member|off, image_url}. Returns the food's id (the one
-- already on the list, if the barcode is there).
create or replace function public.food_add_packaged(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid; v_member uuid; v_code text := regexp_replace(coalesce(p->>'barcode', ''), '\s', '', 'g'); v_id uuid; v_name text;
  v_unit text := case when p->>'unit' in ('g', 'ml', 'piece') then p->>'unit' else 'g' end;
  v_serv numeric := nullif(p->>'serving_qty', '')::numeric; v_k numeric; v_qty numeric;
begin
  select m.studio_id, m.id into v_studio, v_member from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1;
  if v_studio is null then
    select s.studio_id into v_studio from public.staff s where s.user_id = (select auth.uid()) and s.active order by s.created_at limit 1;
  end if;
  if v_studio is null then raise exception 'Sign in to add a food'; end if;
  if not app.barcode_ok(v_code) then raise exception 'Scan the product''s barcode to add it'; end if;
  select f.id into v_id from public.foods f where f.barcode = v_code and (f.studio_id = v_studio or f.studio_id is null) order by f.studio_id nulls last limit 1;
  if v_id is not null then return v_id; end if;
  v_name := left(trim(concat_ws(' ', nullif(trim(p->>'brand'), ''), nullif(trim(p->>'name'), ''))), 110);
  if coalesce(nullif(trim(p->>'name'), ''), '') = '' then raise exception 'Type the product''s name'; end if;
  if nullif(p->>'calories', '') is null then raise exception 'Type the calories from the label'; end if;
  -- Kept per 100 g/ml (per 1 piece for pieces); a label read per serving is worked back.
  if v_unit = 'piece' then v_qty := 1; v_k := 1;
  else
    v_qty := 100;
    v_k := case when p->>'basis' = 'serving' then (case when coalesce(v_serv, 0) > 0 then 100 / v_serv else null end) else 1 end;
    if v_k is null then raise exception 'Type the serving size in % to use the label''s per-serving numbers', v_unit; end if;
  end if;
  if exists (select 1 from public.foods f where coalesce(f.studio_id, '00000000-0000-0000-0000-000000000000'::uuid) = v_studio and lower(f.name) = lower(v_name)) then
    v_name := left(v_name, 100) || ' · ' || right(v_code, 4);
  end if;
  insert into public.foods (studio_id, name, quantity, unit, calories, protein, fats, carbs, fibre, is_veg, is_verified, active, barcode, brand, source, image_url,
    serving_qty, serving_label, added_by_member)
  values (v_studio, v_name, v_qty, v_unit,
    round(app.clamp_num((p->>'calories')::numeric * v_k, 0, 9999), 1), round(app.clamp_num(coalesce(nullif(p->>'protein', '')::numeric, 0) * v_k, 0, 999), 1),
    round(app.clamp_num(coalesce(nullif(p->>'fats', '')::numeric, 0) * v_k, 0, 999), 1), round(app.clamp_num(coalesce(nullif(p->>'carbs', '')::numeric, 0) * v_k, 0, 999), 1),
    round(app.clamp_num(coalesce(nullif(p->>'fibre', '')::numeric, 0) * v_k, 0, 999), 1),
    coalesce((p->>'is_veg')::boolean, true), false, true, v_code, nullif(left(trim(p->>'brand'), 60), ''),
    case when p->>'source' = 'off' then 'off' else 'member' end,
    case when p->>'image_url' ~ '^https://images\.openfoodfacts\.org/' then left(p->>'image_url', 300) end,
    case when v_unit <> 'piece' and coalesce(v_serv, 0) > 0 then v_serv end, nullif(left(trim(p->>'serving_label'), 40), ''), v_member)
  returning id into v_id;
  return v_id;
end $$;
revoke all on function public.food_add_packaged(jsonb) from public, anon;
grant execute on function public.food_add_packaged(jsonb) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. The fitness tools for every client who signs in
-- ---------------------------------------------------------------------------------------------------------------------
update public.studios s set settings = jsonb_set(coalesce(s.settings, '{}'::jsonb), '{app}', coalesce(s.settings->'app', '{}'::jsonb)
  || '{"can_add_food": true, "can_set_goal": true, "is_woplan_allowed": true, "allow_workout": true, "show_diary": true}'::jsonb);
$u20261209000046$;
  insert into app.schema_migrations (version) values ('20261209000046_library_barcodes');
end $bu20261209000046$;

-- ===== 20261209000047_more_foods =====
do $bu20261209000047$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000047_more_foods') then raise notice 'already has 20261209000047_more_foods'; return; end if;
  execute $u20261209000047$
-- Shaan Fitness · part 33: 165 more everyday foods for the general food list (written by scripts/make-foods.py).
-- Andhra and South Indian meals, North Indian dishes, snacks, sweets, drinks, fruit, nuts and eating out, in usual servings.
insert into public.foods (studio_id, name, quantity, unit, calories, protein, fats, carbs, fibre, is_veg, is_verified, source)
select null, x.name, x.q, x.u, x.kcal, x.p, x.f, x.c, x.fi, x.veg, true, 'gym' from (values
  ('Pesarattu', 1, 'piece', 140, 7, 3.5, 20, 3, true),
  ('Masala dosa', 1, 'piece', 300, 6, 12, 42, 3, true),
  ('Rava dosa', 1, 'piece', 180, 4, 7, 26, 1, true),
  ('Onion uttapam', 1, 'piece', 200, 5, 6, 31, 2, true),
  ('Set dosa', 1, 'piece', 120, 3, 3, 21, 1, true),
  ('Ragi dosa', 1, 'piece', 110, 3, 3, 18, 2, true),
  ('Medu vada', 1, 'piece', 135, 4, 8, 12, 2, true),
  ('Mysore bonda', 1, 'piece', 110, 2.5, 6, 12, 0.5, true),
  ('Punugulu (5 pieces)', 5, 'piece', 180, 4, 9, 21, 1, true),
  ('Ven pongal', 1, 'cup', 300, 8, 10, 44, 2, true),
  ('Rava idli', 1, 'piece', 90, 2.5, 3, 13, 0.5, true),
  ('Semiya upma', 1, 'cup', 230, 5, 7, 37, 1.5, true),
  ('Lemon rice', 1, 'cup', 290, 5, 9, 46, 1.5, true),
  ('Pulihora (tamarind rice)', 1, 'cup', 320, 5, 11, 50, 2, true),
  ('Curd rice', 1, 'cup', 230, 7, 6, 36, 0.5, true),
  ('Coconut chutney', 30, 'g', 70, 1, 6, 3, 1.5, true),
  ('Peanut chutney', 30, 'g', 95, 4, 7, 4, 1.5, true),
  ('Tomato chutney', 30, 'g', 40, 0.7, 2.5, 4, 0.8, true),
  ('Gongura pachadi', 15, 'g', 45, 0.5, 4, 2, 1, true),
  ('Avakaya (mango pickle)', 15, 'g', 50, 0.3, 5, 1.5, 0.5, true),
  ('Sambar', 1, 'cup', 130, 6, 4, 18, 4, true),
  ('Rasam', 1, 'cup', 60, 2, 2, 8, 1, true),
  ('Pappu (dal tadka)', 1, 'cup', 200, 10, 6, 26, 5, true),
  ('Tomato pappu', 1, 'cup', 190, 9, 6, 25, 4, true),
  ('Palakura pappu (spinach dal)', 1, 'cup', 180, 10, 5, 23, 5, true),
  ('Majjiga pulusu', 1, 'cup', 110, 3, 6, 10, 1, true),
  ('Gutti vankaya curry', 150, 'g', 210, 4, 15, 15, 5, true),
  ('Bendakaya fry (okra)', 100, 'g', 140, 2, 10, 10, 3, true),
  ('Dondakaya fry (ivy gourd)', 100, 'g', 130, 2, 9, 10, 3, true),
  ('Aloo fry', 100, 'g', 170, 2, 9, 21, 2, true),
  ('Cabbage poriyal', 100, 'g', 90, 2, 6, 8, 3, true),
  ('Mixed vegetable curry', 150, 'g', 160, 4, 9, 16, 5, true),
  ('Chana masala', 1, 'cup', 280, 12, 10, 36, 10, true),
  ('Rajma masala', 1, 'cup', 260, 12, 8, 34, 10, true),
  ('Palak paneer', 1, 'cup', 290, 14, 22, 10, 4, true),
  ('Paneer butter masala', 1, 'cup', 380, 14, 30, 14, 2, true),
  ('Kadai paneer', 1, 'cup', 330, 15, 25, 12, 3, true),
  ('Paneer bhurji', 100, 'g', 270, 15, 20, 6, 1, true),
  ('Dal makhani', 1, 'cup', 300, 11, 16, 28, 8, true),
  ('Aloo gobi', 150, 'g', 160, 4, 8, 18, 4, true),
  ('Soya chunks curry', 1, 'cup', 210, 18, 8, 15, 5, true),
  ('Sprouts salad', 100, 'g', 110, 7, 1.5, 18, 4, true),
  ('Tofu', 100, 'g', 76, 8, 4.8, 1.9, 0.3, true),
  ('Egg curry (2 eggs)', 1, 'serving', 280, 15, 20, 9, 2, false),
  ('Egg bhurji (2 eggs)', 1, 'serving', 220, 13, 17, 4, 1, false),
  ('Omelette (2 eggs)', 1, 'serving', 190, 13, 14, 2, 0.5, false),
  ('Egg white omelette (4 whites)', 1, 'serving', 75, 15, 0.5, 1.5, 0, false),
  ('Chicken curry', 1, 'cup', 320, 28, 20, 8, 2, false),
  ('Andhra chicken fry', 100, 'g', 260, 24, 16, 5, 1, false),
  ('Chicken 65', 100, 'g', 290, 20, 18, 12, 1, false),
  ('Tandoori chicken (leg piece)', 1, 'piece', 260, 32, 13, 4, 0.5, false),
  ('Chicken thigh (cooked)', 100, 'g', 210, 26, 11, 0, 0, false),
  ('Chicken liver (cooked)', 100, 'g', 170, 25, 6.5, 1, 0, false),
  ('Mutton curry', 1, 'cup', 360, 28, 24, 7, 1.5, false),
  ('Keema', 1, 'cup', 340, 24, 24, 7, 2, false),
  ('Fish curry (Andhra style)', 1, 'cup', 260, 24, 15, 7, 2, false),
  ('Fish fry', 100, 'g', 230, 22, 13, 6, 0.5, false),
  ('Rohu fish (cooked)', 100, 'g', 130, 20, 5, 0, 0, false),
  ('Salmon (cooked)', 100, 'g', 206, 22, 12, 0, 0, false),
  ('Tuna, canned in water', 100, 'g', 116, 26, 1, 0, 0, false),
  ('Prawn curry', 1, 'cup', 250, 24, 14, 7, 1.5, false),
  ('Crab curry', 1, 'cup', 220, 22, 12, 6, 1, false),
  ('Chicken biryani', 1, 'plate', 520, 24, 18, 64, 2, false),
  ('Mutton biryani', 1, 'plate', 600, 26, 26, 64, 2, false),
  ('Egg biryani', 1, 'plate', 480, 18, 16, 64, 2, false),
  ('Veg biryani', 1, 'plate', 420, 9, 14, 64, 4, true),
  ('Bagara rice', 1, 'cup', 300, 5, 9, 50, 1, true),
  ('Jeera rice', 1, 'cup', 260, 5, 6, 46, 1, true),
  ('Veg pulao', 1, 'cup', 260, 6, 7, 43, 3, true),
  ('Quinoa (cooked)', 100, 'g', 120, 4.4, 1.9, 21, 2.8, true),
  ('Foxtail millet (cooked)', 100, 'g', 120, 3.5, 1, 23, 2, true),
  ('Ragi mudde (ragi ball)', 1, 'piece', 200, 4.5, 1, 43, 5, true),
  ('Paratha, plain', 1, 'piece', 260, 5, 13, 32, 3, true),
  ('Aloo paratha', 1, 'piece', 300, 6, 14, 38, 3.5, true),
  ('Puri', 1, 'piece', 100, 1.8, 6, 10, 0.5, true),
  ('Naan', 1, 'piece', 260, 8, 5, 45, 2, true),
  ('Butter naan', 1, 'piece', 310, 8, 10, 46, 2, true),
  ('Jowar roti', 1, 'piece', 110, 3.5, 1, 22, 3, true),
  ('Bajra roti', 1, 'piece', 120, 3.5, 2, 22, 3, true),
  ('Multigrain bread', 1, 'slice', 75, 3.5, 1, 13, 2, true),
  ('Pav', 1, 'piece', 110, 3.5, 1.5, 20, 1, true),
  ('Samosa', 1, 'piece', 260, 4, 17, 24, 2.5, true),
  ('Mirchi bajji', 1, 'piece', 140, 3, 9, 13, 2, true),
  ('Onion pakoda', 100, 'g', 320, 7, 20, 30, 3, true),
  ('Pani puri (6 pieces)', 6, 'piece', 220, 4, 8, 34, 3, true),
  ('Bhel puri', 1, 'plate', 280, 6, 10, 42, 4, true),
  ('Pav bhaji', 1, 'plate', 480, 11, 20, 64, 8, true),
  ('Vada pav', 1, 'piece', 300, 6, 14, 38, 3, true),
  ('Dhokla (2 pieces)', 2, 'piece', 130, 5, 3.5, 20, 1.5, true),
  ('Murukku', 30, 'g', 150, 3, 8, 17, 1, true),
  ('Banana chips', 30, 'g', 160, 0.7, 10, 17, 2, true),
  ('Marie biscuit', 1, 'piece', 30, 0.5, 0.8, 5.3, 0.1, true),
  ('Digestive biscuit', 1, 'piece', 70, 1, 3, 10, 0.5, true),
  ('Popcorn, plain', 1, 'cup', 30, 1, 0.4, 6, 1.2, true),
  ('Makhana, roasted', 30, 'g', 110, 3, 1, 22, 3, true),
  ('Peanut chikki', 1, 'piece', 120, 4, 6, 13, 1, true),
  ('Instant noodles', 1, 'pack', 320, 7, 13, 44, 2, true),
  ('Protein bar (check your brand)', 1, 'piece', 220, 20, 8, 22, 5, true),
  ('Pizza, cheese', 1, 'slice', 270, 11, 10, 33, 2, true),
  ('Veg burger', 1, 'piece', 350, 9, 14, 46, 3, true),
  ('Chicken burger', 1, 'piece', 420, 20, 18, 42, 2, false),
  ('French fries (medium)', 1, 'serving', 365, 4, 17, 48, 4.4, true),
  ('Veg momos (6 pieces)', 6, 'piece', 220, 6, 5, 36, 2, true),
  ('Chicken momos (6 pieces)', 6, 'piece', 260, 15, 8, 32, 1, false),
  ('Veg fried rice', 1, 'plate', 400, 8, 14, 60, 3, true),
  ('Chicken fried rice', 1, 'plate', 470, 18, 16, 62, 2, false),
  ('Veg hakka noodles', 1, 'plate', 420, 9, 15, 62, 3, true),
  ('Chicken shawarma', 1, 'piece', 450, 26, 20, 40, 3, false),
  ('Veg grilled sandwich', 1, 'piece', 250, 8, 9, 34, 3, true),
  ('Pootharekulu', 1, 'piece', 120, 1, 5, 18, 0.3, true),
  ('Bobbatlu (puran poli)', 1, 'piece', 280, 6, 9, 46, 3, true),
  ('Ariselu', 1, 'piece', 150, 1.5, 6, 23, 0.5, true),
  ('Gulab jamun', 1, 'piece', 150, 2, 6, 22, 0.3, true),
  ('Rasgulla', 1, 'piece', 120, 2, 2, 24, 0, true),
  ('Besan laddu', 1, 'piece', 180, 3.5, 10, 20, 1, true),
  ('Kaju katli', 1, 'piece', 60, 1, 3, 7, 0.2, true),
  ('Jalebi', 50, 'g', 200, 1, 8, 31, 0.3, true),
  ('Payasam / kheer', 1, 'cup', 250, 6, 8, 38, 0.5, true),
  ('Suji halwa', 100, 'g', 330, 4, 15, 45, 1, true),
  ('Mysore pak', 1, 'piece', 190, 2, 14, 15, 0.5, true),
  ('Ice cream, vanilla', 1, 'scoop', 140, 2.5, 7, 17, 0.4, true),
  ('Dark chocolate 70%', 20, 'g', 120, 1.6, 8.5, 9, 2.2, true),
  ('Milk chocolate', 20, 'g', 108, 1.5, 6, 12, 0.5, true),
  ('Filter coffee with milk and sugar', 1, 'cup', 90, 3, 3, 13, 0, true),
  ('Sweet lassi', 1, 'glass', 220, 8, 7, 32, 0, true),
  ('Badam milk', 1, 'glass', 230, 8, 8, 32, 1, true),
  ('Sugarcane juice', 1, 'glass', 180, 0.5, 0.2, 45, 0, true),
  ('Orange juice, fresh', 1, 'glass', 110, 1.7, 0.5, 26, 0.5, true),
  ('Cola / soft drink', 1, 'can', 140, 0, 0, 35, 0, true),
  ('Lemon water with sugar', 1, 'glass', 60, 0, 0, 15, 0, true),
  ('Green tea', 1, 'cup', 2, 0, 0, 0, 0, true),
  ('Protein shake with toned milk', 1, 'glass', 250, 32, 6, 16, 0, true),
  ('Beer', 330, 'ml', 150, 1.6, 0, 13, 0, true),
  ('Skimmed milk', 250, 'ml', 85, 8.5, 0.5, 12, 0, true),
  ('Soy milk, unsweetened', 250, 'ml', 80, 7, 4, 4, 1, true),
  ('Almond milk, unsweetened', 250, 'ml', 35, 1, 2.5, 1.5, 0.5, true),
  ('Hung curd', 100, 'g', 110, 9, 5, 6, 0, true),
  ('Cheese slice', 1, 'slice', 60, 3.6, 4.8, 0.8, 0, true),
  ('Mozzarella', 30, 'g', 85, 6, 6, 1, 0, true),
  ('Khoya', 30, 'g', 125, 6, 9, 5, 0, true),
  ('Condensed milk', 20, 'g', 65, 1.6, 1.7, 11, 0, true),
  ('Mayonnaise', 15, 'g', 100, 0.1, 11, 0.1, 0, true),
  ('Tomato ketchup', 15, 'g', 17, 0.2, 0, 4, 0.1, true),
  ('Cornflakes', 30, 'g', 115, 2, 0.3, 26, 1, true),
  ('Muesli', 40, 'g', 150, 4, 3, 27, 3, true),
  ('Sapota (chikoo)', 100, 'g', 83, 0.4, 1.1, 20, 5.3, true),
  ('Custard apple', 100, 'g', 94, 2, 0.3, 24, 4.4, true),
  ('Jackfruit', 100, 'g', 95, 1.7, 0.6, 23, 1.5, true),
  ('Muskmelon', 100, 'g', 34, 0.8, 0.2, 8, 0.9, true),
  ('Pear', 1, 'piece', 100, 0.6, 0.3, 27, 5.5, true),
  ('Kiwi', 1, 'piece', 42, 0.8, 0.4, 10, 2, true),
  ('Strawberries', 100, 'g', 32, 0.7, 0.3, 7.7, 2, true),
  ('Raisins', 30, 'g', 90, 1, 0.1, 24, 1.1, true),
  ('Dried figs (anjeer)', 2, 'piece', 50, 0.7, 0.2, 13, 2, true),
  ('Coconut, fresh', 30, 'g', 106, 1, 10, 4.6, 2.7, true),
  ('Avocado', 100, 'g', 160, 2, 15, 9, 7, true),
  ('Pistachios', 30, 'g', 170, 6, 13.5, 8, 3, true),
  ('Sunflower seeds', 30, 'g', 175, 6, 15, 6, 2.6, true),
  ('Sesame seeds', 9, 'g', 52, 1.6, 4.5, 2, 1, true),
  ('Mixed salad', 150, 'g', 40, 2, 0.3, 8, 3, true),
  ('Brinjal', 100, 'g', 25, 1, 0.2, 6, 3, true),
  ('Drumstick (moringa pods)', 100, 'g', 37, 2.1, 0.2, 8.5, 3.2, true),
  ('Capsicum', 100, 'g', 20, 0.9, 0.2, 4.6, 1.7, true),
  ('Bitter gourd', 100, 'g', 17, 1, 0.2, 3.7, 2.8, true),
  ('Ridge gourd', 100, 'g', 20, 1.2, 0.2, 4.4, 1.1, true)
) as x(name, q, u, kcal, p, f, c, fi, veg)
on conflict do nothing;
$u20261209000047$;
  insert into app.schema_migrations (version) values ('20261209000047_more_foods');
end $bu20261209000047$;

-- ===== 20261209000048_diet_foods =====
do $bu20261209000048$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000048_diet_foods') then raise notice 'already has 20261209000048_diet_foods'; return; end if;
  execute $u20261209000048$
-- Shaan Fitness · part 34: what every food on the general list is, for making diets (written by scripts/make-diet-foods.py),
-- and 55 world foods (Mediterranean, continental, East Asian, high-protein staples).
--
-- category: grain, bread, tiffin (breakfast dishes), dal (pulses), protein, curry (vegetable dishes), veg, fruit, dairy, nuts,
--           fat, sweet, snack, drink, meal (a whole plate), condiment, ingredient (cooked with, not eaten as it is)
-- meals:    b breakfast, l lunch, d dinner, s snack
-- tags:     what it contains: egg, meat, beef, pork, fish, shellfish, dairy, honey, gluten, nuts, peanut, soy, root (potato, onion,
--           garlic, ginger: not for Jain diets), alcohol; and sugar, highgi, fried
-- cuisine:  south (Andhra and South Indian), north (North Indian), global, any
alter table public.foods add column if not exists category text;
alter table public.foods add column if not exists meals text;
alter table public.foods add column if not exists cuisine text;
alter table public.foods add column if not exists tags text[] not null default '{}';

insert into public.foods (studio_id, name, quantity, unit, calories, protein, fats, carbs, fibre, is_veg, is_verified, source)
select null, x.name, x.q, x.u, x.kcal, x.p, x.f, x.c, x.fi, x.veg, true, 'gym' from (values
  ('Whole wheat pasta (cooked)', 100, 'g', 124, 5.3, 0.5, 26.5, 4.5, true),
  ('Pasta, white (cooked)', 100, 'g', 158, 5.8, 0.9, 31, 1.8, true),
  ('Couscous (cooked)', 100, 'g', 112, 3.8, 0.2, 23, 1.4, true),
  ('Bulgur wheat (cooked)', 100, 'g', 83, 3.1, 0.2, 18.6, 4.5, true),
  ('Buckwheat (cooked)', 100, 'g', 92, 3.4, 0.6, 20, 2.7, true),
  ('Basmati rice (cooked)', 100, 'g', 121, 3.5, 0.4, 25, 0.4, true),
  ('Sourdough bread', 1, 'slice', 135, 5, 0.9, 26, 1.2, true),
  ('Whole wheat pita', 1, 'piece', 170, 6.3, 1.7, 35, 4.7, true),
  ('Whole wheat tortilla', 1, 'piece', 130, 4, 3.5, 21, 3, true),
  ('Corn tortilla', 1, 'piece', 57, 1.5, 0.7, 12, 1.6, true),
  ('Bagel, plain', 1, 'piece', 260, 10, 1.5, 51, 2, true),
  ('Rice cakes', 1, 'piece', 35, 0.7, 0.3, 7.3, 0.4, true),
  ('Granola', 40, 'g', 180, 4, 7, 26, 3, true),
  ('Porridge oats with milk', 1, 'bowl', 250, 10, 6, 38, 4, true),
  ('Overnight oats with yogurt and berries', 1, 'jar', 300, 15, 7, 45, 6, true),
  ('Scrambled eggs on toast', 1, 'serving', 330, 18, 17, 25, 2, false),
  ('Avocado toast', 1, 'slice', 230, 6, 12, 25, 6, true),
  ('Chia pudding with milk', 1, 'cup', 220, 8, 11, 22, 10, true),
  ('Banana oat smoothie with milk', 1, 'glass', 320, 12, 7, 54, 5, true),
  ('Fried eggs (2)', 1, 'serving', 180, 12, 14, 1, 0, false),
  ('Hummus', 30, 'g', 50, 2.4, 3, 4, 1.8, true),
  ('Falafel (3 pieces)', 3, 'piece', 170, 6.8, 9, 16, 4.9, true),
  ('Lentil soup', 1, 'cup', 180, 12, 3, 26, 8, true),
  ('Black beans (boiled)', 100, 'g', 132, 8.9, 0.5, 23.7, 8.7, true),
  ('Edamame', 100, 'g', 121, 11.9, 5.2, 8.9, 5.2, true),
  ('Tempeh', 100, 'g', 192, 20.3, 10.8, 7.6, 0, true),
  ('Cottage cheese, low-fat', 100, 'g', 72, 12.4, 1, 2.7, 0, true),
  ('Greek yogurt, plain (full-fat)', 100, 'g', 97, 9, 5, 4, 0, true),
  ('Feta cheese', 30, 'g', 79, 4.3, 6.4, 1.2, 0, true),
  ('Cheddar cheese', 30, 'g', 120, 7, 10, 0.4, 0, true),
  ('Olive oil', 1, 'tbsp', 119, 0, 13.5, 0, 0, true),
  ('Olives', 30, 'g', 35, 0.2, 3.2, 1.8, 1, true),
  ('Coconut milk', 100, 'ml', 230, 2.3, 24, 6, 2, true),
  ('Almond butter', 1, 'tbsp', 98, 3.4, 8.9, 3, 1.6, true),
  ('Turkey breast (cooked)', 100, 'g', 135, 30, 1, 0, 0, false),
  ('Lean beef (cooked)', 100, 'g', 217, 26, 12, 0, 0, false),
  ('Pork loin (cooked)', 100, 'g', 242, 27, 14, 0, 0, false),
  ('Lamb (cooked)', 100, 'g', 258, 25.6, 16.5, 0, 0, false),
  ('Sardines, canned', 100, 'g', 208, 24.6, 11.5, 0, 0, false),
  ('Mackerel / bangda (cooked)', 100, 'g', 262, 23.9, 17.8, 0, 0, false),
  ('Grilled chicken salad', 1, 'bowl', 300, 30, 14, 12, 4, false),
  ('Chicken wrap', 1, 'piece', 400, 26, 14, 40, 3, false),
  ('Salmon sushi roll (8 pieces)', 1, 'serving', 300, 12, 6, 50, 2, false),
  ('Miso soup', 1, 'cup', 40, 3, 1, 5, 1, true),
  ('Tofu stir-fry with vegetables', 1, 'cup', 220, 15, 13, 12, 4, true),
  ('Clear vegetable soup', 1, 'bowl', 70, 2, 2, 11, 3, true),
  ('Green salad with olive oil', 1, 'bowl', 120, 3, 9, 8, 4, true),
  ('Blueberries', 100, 'g', 57, 0.7, 0.3, 14.5, 2.4, true),
  ('Mixed berries', 100, 'g', 50, 1, 0.3, 12, 4, true),
  ('Peach', 1, 'piece', 59, 1.4, 0.4, 14, 2.3, true),
  ('Plum', 1, 'piece', 30, 0.5, 0.2, 7.5, 0.9, true),
  ('Zucchini', 100, 'g', 17, 1.2, 0.3, 3.1, 1, true),
  ('Lettuce', 100, 'g', 15, 1.4, 0.2, 2.9, 1.3, true),
  ('Kale', 100, 'g', 49, 4.3, 0.9, 8.8, 3.6, true),
  ('Plant protein powder (check your brand)', 1, 'scoop', 120, 22, 2, 4, 1, true)
) as x(name, q, u, kcal, p, f, c, fi, veg)
on conflict do nothing;

update public.foods f set category = x.cat, meals = x.meals, cuisine = x.cuisine, tags = x.tags
from (values
  ('Almond butter', 'nuts', 'bs', 'global', array['nuts']::text[]),
  ('Almond milk, unsweetened', 'dairy', 'bs', 'any', array['nuts']::text[]),
  ('Almonds', 'nuts', 'bs', 'any', array['nuts']::text[]),
  ('Aloo fry', 'curry', 'ld', 'south', array['root']::text[]),
  ('Aloo gobi', 'curry', 'ld', 'north', array['root']::text[]),
  ('Aloo paratha', 'bread', 'bld', 'north', array['dairy', 'gluten', 'root']::text[]),
  ('Andhra chicken fry', 'protein', 'ld', 'south', array['meat']::text[]),
  ('Apple', 'fruit', 'bs', 'any', array[]::text[]),
  ('Ariselu', 'sweet', '', 'south', array['fried', 'highgi', 'sugar']::text[]),
  ('Avakaya (mango pickle)', 'condiment', 'bld', 'south', array['root']::text[]),
  ('Avocado', 'fruit', 'bs', 'global', array[]::text[]),
  ('Avocado toast', 'tiffin', 'b', 'global', array['gluten', 'root']::text[]),
  ('Badam milk', 'drink', 'bs', 'any', array['dairy', 'highgi', 'nuts', 'sugar']::text[]),
  ('Bagara rice', 'grain', 'ld', 'south', array['highgi', 'root']::text[]),
  ('Bagel, plain', 'bread', 'b', 'global', array['gluten', 'highgi']::text[]),
  ('Bajra roti', 'bread', 'bld', 'north', array[]::text[]),
  ('Banana', 'fruit', 'bs', 'any', array[]::text[]),
  ('Banana chips', 'snack', 's', 'south', array['fried']::text[]),
  ('Banana oat smoothie with milk', 'drink', 'bs', 'global', array['dairy', 'gluten']::text[]),
  ('Basmati rice (cooked)', 'grain', 'ld', 'global', array['highgi']::text[]),
  ('Beer', 'drink', 'bs', 'global', array['alcohol', 'gluten']::text[]),
  ('Beetroot', 'veg', 'ld', 'any', array['root']::text[]),
  ('Bendakaya fry (okra)', 'curry', 'ld', 'south', array['root']::text[]),
  ('Besan laddu', 'sweet', '', 'north', array['dairy', 'highgi', 'sugar']::text[]),
  ('Bhel puri', 'snack', 's', 'north', array['gluten', 'peanut', 'root']::text[]),
  ('Bitter gourd', 'veg', 'ld', 'any', array[]::text[]),
  ('Black beans (boiled)', 'dal', 'ld', 'global', array[]::text[]),
  ('Black coffee', 'drink', 'bs', 'global', array[]::text[]),
  ('Blueberries', 'fruit', 'bs', 'global', array[]::text[]),
  ('Bobbatlu (puran poli)', 'sweet', '', 'south', array['dairy', 'gluten', 'highgi', 'sugar']::text[]),
  ('Bottle gourd / lauki', 'veg', 'ld', 'any', array[]::text[]),
  ('Brinjal', 'veg', 'ld', 'any', array[]::text[]),
  ('Broccoli', 'veg', 'ld', 'global', array[]::text[]),
  ('Brown bread', 'bread', 'b', 'global', array['gluten']::text[]),
  ('Buckwheat (cooked)', 'grain', 'ld', 'global', array[]::text[]),
  ('Bulgur wheat (cooked)', 'grain', 'ld', 'global', array['gluten']::text[]),
  ('Butter', 'fat', 'bld', 'any', array['dairy']::text[]),
  ('Butter naan', 'bread', 'ld', 'north', array['dairy', 'gluten', 'highgi']::text[]),
  ('Buttermilk / chaas', 'dairy', 'bls', 'any', array['dairy']::text[]),
  ('Cabbage', 'veg', 'ld', 'any', array[]::text[]),
  ('Cabbage poriyal', 'curry', 'ld', 'south', array['root']::text[]),
  ('Capsicum', 'veg', 'ld', 'any', array[]::text[]),
  ('Carrot', 'veg', 'lds', 'any', array['root']::text[]),
  ('Cashews', 'nuts', 'bs', 'any', array['nuts']::text[]),
  ('Cauliflower', 'veg', 'ld', 'any', array[]::text[]),
  ('Chana masala', 'dal', 'ld', 'north', array['root']::text[]),
  ('Chapati (with oil)', 'bread', 'bld', 'any', array['gluten']::text[]),
  ('Cheddar cheese', 'dairy', 'bs', 'global', array['dairy']::text[]),
  ('Cheese slice', 'dairy', 'bs', 'global', array['dairy']::text[]),
  ('Chia pudding with milk', 'tiffin', 'bs', 'global', array['dairy']::text[]),
  ('Chia seeds', 'nuts', 'bs', 'any', array[]::text[]),
  ('Chicken 65', 'protein', 'ld', 'south', array['fried', 'meat']::text[]),
  ('Chicken biryani', 'meal', 'ld', 'any', array['highgi', 'meat']::text[]),
  ('Chicken breast (cooked)', 'protein', 'ld', 'any', array['meat']::text[]),
  ('Chicken burger', 'meal', 'ld', 'global', array['dairy', 'gluten', 'meat']::text[]),
  ('Chicken curry', 'protein', 'ld', 'any', array['meat']::text[]),
  ('Chicken fried rice', 'meal', 'ld', 'global', array['highgi', 'meat']::text[]),
  ('Chicken liver (cooked)', 'protein', 'ld', 'any', array['meat']::text[]),
  ('Chicken momos (6 pieces)', 'meal', 'ld', 'global', array['gluten', 'meat']::text[]),
  ('Chicken shawarma', 'meal', 'ld', 'global', array['gluten', 'meat']::text[]),
  ('Chicken thigh (cooked)', 'protein', 'ld', 'any', array['meat']::text[]),
  ('Chicken wrap', 'meal', 'ld', 'global', array['dairy', 'gluten', 'meat']::text[]),
  ('Chickpeas / chana (boiled)', 'dal', 'ld', 'north', array['root']::text[]),
  ('Clear vegetable soup', 'curry', 'lds', 'global', array['root']::text[]),
  ('Coconut chutney', 'condiment', 'bld', 'south', array[]::text[]),
  ('Coconut milk', 'fat', 'bld', 'global', array[]::text[]),
  ('Coconut water', 'drink', 'bs', 'any', array[]::text[]),
  ('Coconut, fresh', 'nuts', 'bs', 'any', array[]::text[]),
  ('Cola / soft drink', 'drink', 'bs', 'global', array['highgi', 'sugar']::text[]),
  ('Condensed milk', 'sweet', '', 'any', array['dairy', 'highgi', 'sugar']::text[]),
  ('Cooking oil', 'fat', 'bld', 'any', array[]::text[]),
  ('Corn tortilla', 'bread', 'bld', 'global', array[]::text[]),
  ('Cornflakes', 'tiffin', 'b', 'global', array['gluten', 'highgi', 'sugar']::text[]),
  ('Cottage cheese, low-fat', 'protein', 'blds', 'global', array['dairy']::text[]),
  ('Couscous (cooked)', 'grain', 'ld', 'global', array['gluten']::text[]),
  ('Crab curry', 'protein', 'ld', 'south', array['shellfish']::text[]),
  ('Cucumber', 'veg', 'lds', 'any', array[]::text[]),
  ('Curd / dahi', 'dairy', 'blds', 'any', array['dairy']::text[]),
  ('Curd rice', 'grain', 'ld', 'south', array['dairy', 'highgi']::text[]),
  ('Custard apple', 'fruit', 'bs', 'any', array['highgi']::text[]),
  ('Dal makhani', 'dal', 'ld', 'north', array['dairy', 'root']::text[]),
  ('Dark chocolate 70%', 'sweet', '', 'any', array['highgi', 'sugar']::text[]),
  ('Dates', 'fruit', 'bs', 'any', array['highgi', 'sugar']::text[]),
  ('Dhokla (2 pieces)', 'tiffin', 'b', 'north', array[]::text[]),
  ('Digestive biscuit', 'snack', 's', 'any', array['gluten']::text[]),
  ('Dondakaya fry (ivy gourd)', 'curry', 'ld', 'south', array['root']::text[]),
  ('Dried figs (anjeer)', 'fruit', 'bs', 'any', array[]::text[]),
  ('Drumstick (moringa pods)', 'veg', 'ld', 'any', array[]::text[]),
  ('Edamame', 'protein', 'lds', 'global', array['soy']::text[]),
  ('Egg bhurji (2 eggs)', 'protein', 'bld', 'any', array['egg']::text[]),
  ('Egg biryani', 'meal', 'ld', 'any', array['egg', 'highgi']::text[]),
  ('Egg curry (2 eggs)', 'protein', 'ld', 'any', array['egg']::text[]),
  ('Egg white', 'protein', 'blds', 'any', array['egg']::text[]),
  ('Egg white omelette (4 whites)', 'protein', 'bld', 'any', array['egg']::text[]),
  ('Egg, whole', 'protein', 'blds', 'any', array['egg']::text[]),
  ('Falafel (3 pieces)', 'snack', 's', 'global', array['fried', 'root']::text[]),
  ('Feta cheese', 'dairy', 'bs', 'global', array['dairy']::text[]),
  ('Filter coffee with milk and sugar', 'drink', 'bs', 'south', array['dairy', 'highgi', 'sugar']::text[]),
  ('Fish curry (Andhra style)', 'protein', 'ld', 'south', array['fish']::text[]),
  ('Fish fillet, lean (cooked)', 'protein', 'ld', 'any', array['fish']::text[]),
  ('Fish fry', 'protein', 'ld', 'any', array['fish', 'fried']::text[]),
  ('Flax seeds', 'nuts', 'bs', 'any', array[]::text[]),
  ('Foxtail millet (cooked)', 'grain', 'ld', 'south', array[]::text[]),
  ('French fries (medium)', 'snack', 's', 'global', array['fried', 'root']::text[]),
  ('Fried eggs (2)', 'protein', 'bld', 'global', array['egg']::text[]),
  ('Ghee', 'fat', 'bld', 'any', array['dairy']::text[]),
  ('Gongura pachadi', 'condiment', 'bld', 'south', array['root']::text[]),
  ('Granola', 'tiffin', 'b', 'global', array['gluten', 'highgi', 'nuts', 'sugar']::text[]),
  ('Grapes', 'fruit', 'bs', 'any', array['highgi']::text[]),
  ('Greek yogurt, plain (full-fat)', 'protein', 'blds', 'global', array['dairy']::text[]),
  ('Greek yogurt, plain (non-fat)', 'protein', 'blds', 'global', array['dairy']::text[]),
  ('Green beans', 'veg', 'ld', 'any', array[]::text[]),
  ('Green peas (boiled)', 'veg', 'ld', 'any', array[]::text[]),
  ('Green salad with olive oil', 'veg', 'ld', 'global', array['root']::text[]),
  ('Green tea', 'drink', 'bs', 'global', array[]::text[]),
  ('Grilled chicken salad', 'meal', 'ld', 'global', array['meat']::text[]),
  ('Guava', 'fruit', 'bs', 'any', array[]::text[]),
  ('Gulab jamun', 'sweet', '', 'north', array['dairy', 'fried', 'gluten', 'highgi', 'sugar']::text[]),
  ('Gutti vankaya curry', 'curry', 'ld', 'south', array['root']::text[]),
  ('Honey', 'sweet', '', 'any', array['highgi', 'honey', 'sugar']::text[]),
  ('Hummus', 'condiment', 'blds', 'global', array['root']::text[]),
  ('Hung curd', 'protein', 'blds', 'any', array['dairy']::text[]),
  ('Ice cream, vanilla', 'sweet', '', 'global', array['dairy', 'highgi', 'sugar']::text[]),
  ('Idli', 'tiffin', 'b', 'south', array[]::text[]),
  ('Instant noodles', 'snack', 's', 'global', array['gluten', 'highgi', 'root']::text[]),
  ('Jackfruit', 'fruit', 'bs', 'any', array['highgi']::text[]),
  ('Jaggery', 'ingredient', '', 'any', array[]::text[]),
  ('Jalebi', 'sweet', '', 'north', array['fried', 'gluten', 'highgi', 'sugar']::text[]),
  ('Jeera rice', 'grain', 'ld', 'north', array['highgi']::text[]),
  ('Jowar roti', 'bread', 'bld', 'north', array[]::text[]),
  ('Kadai paneer', 'protein', 'ld', 'north', array['dairy', 'root']::text[]),
  ('Kaju katli', 'sweet', '', 'north', array['dairy', 'highgi', 'nuts', 'sugar']::text[]),
  ('Kale', 'veg', 'ld', 'global', array[]::text[]),
  ('Keema', 'protein', 'ld', 'north', array['meat']::text[]),
  ('Khoya', 'ingredient', '', 'any', array['dairy']::text[]),
  ('Kiwi', 'fruit', 'bs', 'global', array[]::text[]),
  ('Lamb (cooked)', 'protein', 'ld', 'global', array['meat']::text[]),
  ('Lean beef (cooked)', 'protein', 'ld', 'global', array['beef', 'meat']::text[]),
  ('Lemon rice', 'grain', 'ld', 'south', array['highgi']::text[]),
  ('Lemon water with sugar', 'drink', 'bs', 'any', array['highgi', 'sugar']::text[]),
  ('Lentil soup', 'dal', 'ld', 'global', array['root']::text[]),
  ('Lettuce', 'veg', 'ld', 'global', array[]::text[]),
  ('Mackerel / bangda (cooked)', 'protein', 'ld', 'south', array['fish']::text[]),
  ('Majjiga pulusu', 'curry', 'ld', 'south', array['dairy', 'root']::text[]),
  ('Makhana, roasted', 'nuts', 'bs', 'any', array[]::text[]),
  ('Mango', 'fruit', 'bs', 'any', array['highgi']::text[]),
  ('Marie biscuit', 'snack', 's', 'any', array['gluten']::text[]),
  ('Masala dosa', 'tiffin', 'b', 'south', array['root']::text[]),
  ('Masoor dal (cooked)', 'dal', 'ld', 'any', array[]::text[]),
  ('Mayonnaise', 'fat', 'bld', 'global', array['egg']::text[]),
  ('Medu vada', 'tiffin', 'b', 'south', array['fried', 'root']::text[]),
  ('Milk chocolate', 'sweet', '', 'any', array['dairy', 'highgi', 'sugar']::text[]),
  ('Milk, toned', 'dairy', 'bs', 'any', array['dairy']::text[]),
  ('Milk, whole (cow)', 'dairy', 'bs', 'any', array['dairy']::text[]),
  ('Mirchi bajji', 'snack', 's', 'south', array['fried']::text[]),
  ('Miso soup', 'curry', 'ld', 'global', array['gluten', 'soy']::text[]),
  ('Mixed berries', 'fruit', 'bs', 'global', array[]::text[]),
  ('Mixed salad', 'veg', 'ld', 'any', array['root']::text[]),
  ('Mixed vegetable curry', 'curry', 'ld', 'any', array['root']::text[]),
  ('Moong dal (cooked)', 'dal', 'ld', 'any', array[]::text[]),
  ('Moong sprouts', 'protein', 'bls', 'any', array[]::text[]),
  ('Mozzarella', 'dairy', 'bs', 'global', array['dairy']::text[]),
  ('Muesli', 'tiffin', 'b', 'global', array['gluten', 'nuts']::text[]),
  ('Multigrain bread', 'bread', 'b', 'global', array['gluten']::text[]),
  ('Murukku', 'snack', 's', 'south', array['fried']::text[]),
  ('Mushroom', 'veg', 'ld', 'global', array[]::text[]),
  ('Muskmelon', 'fruit', 'bs', 'any', array[]::text[]),
  ('Mutton / goat (cooked)', 'protein', 'ld', 'any', array['meat']::text[]),
  ('Mutton biryani', 'meal', 'ld', 'any', array['highgi', 'meat']::text[]),
  ('Mutton curry', 'protein', 'ld', 'north', array['meat']::text[]),
  ('Mysore bonda', 'snack', 's', 'south', array['fried', 'root']::text[]),
  ('Mysore pak', 'sweet', '', 'south', array['dairy', 'highgi', 'sugar']::text[]),
  ('Naan', 'bread', 'ld', 'north', array['gluten', 'highgi']::text[]),
  ('Oats (dry)', 'tiffin', 'b', 'global', array['gluten']::text[]),
  ('Okra / bhindi', 'veg', 'ld', 'any', array[]::text[]),
  ('Olive oil', 'fat', 'bld', 'global', array[]::text[]),
  ('Olives', 'fat', 'bld', 'global', array[]::text[]),
  ('Omelette (2 eggs)', 'protein', 'bld', 'any', array['egg']::text[]),
  ('Onion', 'ingredient', '', 'any', array['root']::text[]),
  ('Onion pakoda', 'snack', 's', 'any', array['fried', 'root']::text[]),
  ('Onion uttapam', 'tiffin', 'b', 'south', array['root']::text[]),
  ('Orange', 'fruit', 'bs', 'any', array[]::text[]),
  ('Orange juice, fresh', 'drink', 'bs', 'any', array['highgi', 'sugar']::text[]),
  ('Overnight oats with yogurt and berries', 'tiffin', 'b', 'global', array['dairy', 'gluten']::text[]),
  ('Palak paneer', 'protein', 'ld', 'north', array['dairy', 'root']::text[]),
  ('Palakura pappu (spinach dal)', 'dal', 'ld', 'south', array['root']::text[]),
  ('Paneer', 'protein', 'lds', 'any', array['dairy']::text[]),
  ('Paneer bhurji', 'protein', 'bld', 'north', array['dairy', 'root']::text[]),
  ('Paneer butter masala', 'protein', 'ld', 'north', array['dairy', 'root']::text[]),
  ('Pani puri (6 pieces)', 'snack', 's', 'north', array['gluten', 'root']::text[]),
  ('Papaya', 'fruit', 'bs', 'any', array[]::text[]),
  ('Pappu (dal tadka)', 'dal', 'ld', 'south', array['root']::text[]),
  ('Paratha, plain', 'bread', 'bld', 'north', array['dairy', 'gluten']::text[]),
  ('Pasta, white (cooked)', 'grain', 'ld', 'global', array['gluten', 'highgi']::text[]),
  ('Pav', 'bread', 'b', 'north', array['gluten', 'highgi']::text[]),
  ('Pav bhaji', 'meal', 'ld', 'north', array['dairy', 'gluten', 'root']::text[]),
  ('Payasam / kheer', 'sweet', '', 'any', array['dairy', 'highgi', 'nuts', 'sugar']::text[]),
  ('Peach', 'fruit', 'bs', 'global', array[]::text[]),
  ('Peanut butter', 'nuts', 'bs', 'global', array['peanut']::text[]),
  ('Peanut chikki', 'sweet', '', 'any', array['highgi', 'peanut', 'sugar']::text[]),
  ('Peanut chutney', 'condiment', 'bld', 'south', array['peanut']::text[]),
  ('Peanuts (raw)', 'nuts', 'bs', 'any', array['peanut']::text[]),
  ('Pear', 'fruit', 'bs', 'any', array[]::text[]),
  ('Pesarattu', 'tiffin', 'b', 'south', array['root']::text[]),
  ('Phulka / roti (no oil)', 'bread', 'bld', 'any', array['gluten']::text[]),
  ('Pineapple', 'fruit', 'bs', 'any', array['highgi']::text[]),
  ('Pistachios', 'nuts', 'bs', 'any', array['nuts']::text[]),
  ('Pizza, cheese', 'meal', 'ld', 'global', array['dairy', 'gluten']::text[]),
  ('Plain dosa', 'tiffin', 'b', 'south', array[]::text[]),
  ('Plant protein powder (check your brand)', 'protein', 'bs', 'global', array['soy']::text[]),
  ('Plum', 'fruit', 'bs', 'global', array[]::text[]),
  ('Poha (cooked)', 'tiffin', 'b', 'north', array['highgi', 'peanut', 'root']::text[]),
  ('Pomegranate', 'fruit', 'bs', 'any', array[]::text[]),
  ('Pootharekulu', 'sweet', '', 'south', array['dairy', 'gluten', 'highgi', 'sugar']::text[]),
  ('Popcorn, plain', 'snack', 's', 'any', array[]::text[]),
  ('Pork loin (cooked)', 'protein', 'ld', 'global', array['meat', 'pork']::text[]),
  ('Porridge oats with milk', 'tiffin', 'b', 'global', array['dairy', 'gluten']::text[]),
  ('Potato (boiled)', 'veg', 'ld', 'any', array['highgi', 'root']::text[]),
  ('Prawn curry', 'protein', 'ld', 'south', array['shellfish']::text[]),
  ('Prawns (cooked)', 'protein', 'ld', 'any', array['shellfish']::text[]),
  ('Protein bar (check your brand)', 'snack', 's', 'any', array['gluten', 'soy']::text[]),
  ('Protein shake with toned milk', 'drink', 'bs', 'any', array['dairy']::text[]),
  ('Pulihora (tamarind rice)', 'grain', 'ld', 'south', array['highgi', 'peanut']::text[]),
  ('Pumpkin seeds', 'nuts', 'bs', 'any', array[]::text[]),
  ('Punugulu (5 pieces)', 'snack', 's', 'south', array['fried', 'root']::text[]),
  ('Puri', 'bread', 'bld', 'north', array['fried', 'gluten', 'highgi']::text[]),
  ('Quinoa (cooked)', 'grain', 'ld', 'global', array[]::text[]),
  ('Ragi dosa', 'tiffin', 'b', 'south', array[]::text[]),
  ('Ragi flour', 'ingredient', '', 'any', array[]::text[]),
  ('Ragi mudde (ragi ball)', 'grain', 'ld', 'south', array['highgi']::text[]),
  ('Raisins', 'fruit', 'bs', 'any', array['highgi', 'sugar']::text[]),
  ('Rajma (boiled)', 'dal', 'ld', 'north', array[]::text[]),
  ('Rajma masala', 'dal', 'ld', 'north', array['root']::text[]),
  ('Rasam', 'curry', 'ld', 'south', array['root']::text[]),
  ('Rasgulla', 'sweet', '', 'north', array['dairy', 'highgi', 'sugar']::text[]),
  ('Rava dosa', 'tiffin', 'b', 'south', array['gluten', 'highgi']::text[]),
  ('Rava idli', 'tiffin', 'b', 'south', array['gluten', 'highgi']::text[]),
  ('Rice cakes', 'snack', 's', 'global', array['highgi']::text[]),
  ('Rice, brown (cooked)', 'grain', 'ld', 'any', array[]::text[]),
  ('Rice, white (cooked)', 'grain', 'ld', 'any', array['highgi']::text[]),
  ('Ridge gourd', 'veg', 'ld', 'any', array[]::text[]),
  ('Roasted chana', 'nuts', 'bs', 'any', array[]::text[]),
  ('Rohu fish (cooked)', 'protein', 'ld', 'any', array['fish']::text[]),
  ('Salmon (cooked)', 'protein', 'ld', 'global', array['fish']::text[]),
  ('Salmon sushi roll (8 pieces)', 'meal', 'ld', 'global', array['fish']::text[]),
  ('Sambar', 'dal', 'ld', 'south', array['root']::text[]),
  ('Samosa', 'snack', 's', 'north', array['fried', 'gluten', 'root']::text[]),
  ('Sapota (chikoo)', 'fruit', 'bs', 'any', array['highgi']::text[]),
  ('Sardines, canned', 'protein', 'ld', 'global', array['fish']::text[]),
  ('Scrambled eggs on toast', 'tiffin', 'b', 'global', array['dairy', 'egg', 'gluten']::text[]),
  ('Semiya upma', 'tiffin', 'b', 'south', array['gluten', 'highgi', 'root']::text[]),
  ('Sesame seeds', 'nuts', 'bs', 'any', array[]::text[]),
  ('Set dosa', 'tiffin', 'b', 'south', array[]::text[]),
  ('Skimmed milk', 'dairy', 'bs', 'any', array['dairy']::text[]),
  ('Sourdough bread', 'bread', 'b', 'global', array['gluten']::text[]),
  ('Soy milk, unsweetened', 'dairy', 'bs', 'any', array['soy']::text[]),
  ('Soya chunks (dry)', 'protein', 'ld', 'any', array['soy']::text[]),
  ('Soya chunks curry', 'protein', 'ld', 'any', array['root', 'soy']::text[]),
  ('Spinach', 'veg', 'ld', 'any', array[]::text[]),
  ('Sprouts salad', 'protein', 'bls', 'any', array['root']::text[]),
  ('Strawberries', 'fruit', 'bs', 'global', array[]::text[]),
  ('Sugar', 'sweet', '', 'any', array['highgi', 'sugar']::text[]),
  ('Sugarcane juice', 'drink', 'bs', 'any', array['highgi', 'sugar']::text[]),
  ('Suji halwa', 'sweet', '', 'north', array['dairy', 'gluten', 'highgi', 'sugar']::text[]),
  ('Sunflower seeds', 'nuts', 'bs', 'any', array[]::text[]),
  ('Sweet corn (boiled)', 'veg', 'ld', 'any', array['highgi']::text[]),
  ('Sweet lassi', 'drink', 'bs', 'north', array['dairy', 'highgi', 'sugar']::text[]),
  ('Sweet potato (boiled)', 'veg', 'lds', 'any', array['root']::text[]),
  ('Tandoori chicken (leg piece)', 'protein', 'ld', 'north', array['meat']::text[]),
  ('Tea with milk and 1 tsp sugar', 'drink', 'bs', 'any', array['dairy', 'highgi', 'sugar']::text[]),
  ('Tempeh', 'protein', 'ld', 'global', array['soy']::text[]),
  ('Tofu', 'protein', 'bld', 'any', array['soy']::text[]),
  ('Tofu stir-fry with vegetables', 'protein', 'ld', 'global', array['root', 'soy']::text[]),
  ('Tomato', 'veg', 'ld', 'any', array[]::text[]),
  ('Tomato chutney', 'condiment', 'bld', 'south', array['root']::text[]),
  ('Tomato ketchup', 'condiment', 'bld', 'global', array[]::text[]),
  ('Tomato pappu', 'dal', 'ld', 'south', array['root']::text[]),
  ('Toor dal (cooked)', 'dal', 'ld', 'any', array[]::text[]),
  ('Tuna, canned in water', 'protein', 'ld', 'global', array['fish']::text[]),
  ('Turkey breast (cooked)', 'protein', 'ld', 'global', array['meat']::text[]),
  ('Upma', 'tiffin', 'b', 'south', array['gluten', 'highgi', 'root']::text[]),
  ('Vada pav', 'snack', 's', 'north', array['fried', 'gluten', 'root']::text[]),
  ('Veg biryani', 'meal', 'ld', 'any', array['highgi', 'root']::text[]),
  ('Veg burger', 'meal', 'ld', 'global', array['dairy', 'gluten', 'root']::text[]),
  ('Veg fried rice', 'meal', 'ld', 'global', array['highgi', 'root']::text[]),
  ('Veg grilled sandwich', 'meal', 'ld', 'global', array['dairy', 'gluten', 'root']::text[]),
  ('Veg hakka noodles', 'meal', 'ld', 'global', array['gluten', 'highgi', 'root']::text[]),
  ('Veg momos (6 pieces)', 'meal', 'ld', 'global', array['gluten', 'root']::text[]),
  ('Veg pulao', 'grain', 'ld', 'any', array['highgi', 'root']::text[]),
  ('Ven pongal', 'tiffin', 'b', 'south', array['dairy', 'root']::text[]),
  ('Walnuts', 'nuts', 'bs', 'any', array['nuts']::text[]),
  ('Watermelon', 'fruit', 'bs', 'any', array['highgi']::text[]),
  ('Whey protein (check your brand)', 'protein', 'bs', 'any', array['dairy']::text[]),
  ('White bread', 'bread', 'b', 'global', array['gluten', 'highgi']::text[]),
  ('Whole wheat pasta (cooked)', 'grain', 'ld', 'global', array['gluten']::text[]),
  ('Whole wheat pita', 'bread', 'ld', 'global', array['gluten']::text[]),
  ('Whole wheat tortilla', 'bread', 'bld', 'global', array['gluten']::text[]),
  ('Zucchini', 'veg', 'ld', 'global', array[]::text[])
) as x(name, cat, meals, cuisine, tags)
where f.studio_id is null and f.name = x.name;
$u20261209000048$;
  insert into app.schema_migrations (version) values ('20261209000048_diet_foods');
end $bu20261209000048$;

-- ===== 20261209000049_diet_profiles =====
do $bu20261209000049$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000049_diet_profiles') then raise notice 'already has 20261209000049_diet_profiles'; return; end if;
  execute $u20261209000049$
-- Shaan Fitness · part 35: a diet made from you. The client's details (age, sex, height, weight, activity, goal and pace,
-- how they eat, diet style, foods to avoid, cuisines, meals a day, fasting) give daily targets (calories, protein, carbs,
-- fat, fibre, water) and a diet the app builds from the food list; the targets are also what Track measures against.
-- Diet plans can have a different menu for each day of the week.

alter table public.member_goals add column if not exists protein_g int check (protein_g is null or protein_g between 10 and 500);
alter table public.member_goals add column if not exists carbs_g int check (carbs_g is null or carbs_g between 0 and 1000);
alter table public.member_goals add column if not exists fats_g int check (fats_g is null or fats_g between 5 and 400);
alter table public.member_goals add column if not exists fibre_g int check (fibre_g is null or fibre_g between 5 and 100);

create table if not exists public.member_diet_profiles (
  member_id uuid primary key references public.members(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  age int check (age between 10 and 100),
  activity text not null default 'light' check (activity in ('sedentary', 'light', 'moderate', 'active', 'athlete')),
  goal text not null default 'maintain' check (goal in ('lose', 'maintain', 'muscle', 'gain')),
  pace text not null default 'steady' check (pace in ('slow', 'steady', 'fast')),
  eats text not null default 'anything' check (eats in ('anything', 'nonveg', 'pescatarian', 'egg', 'veg', 'vegan', 'jain', 'halal')),
  style text not null default 'balanced' check (style in ('balanced', 'highprotein', 'lowcarb', 'keto', 'mediterranean', 'lowgi', 'paleo')),
  avoid text[] not null default '{}',
  cuisines text[] not null default '{}',
  meals int not null default 4 check (meals between 3 and 6),
  fasting boolean not null default false,
  special text not null default 'none' check (special in ('none', 'pregnant', 'breastfeeding')),
  target_kg numeric(5,1) check (target_kg is null or target_kg between 25 and 300),
  updated_at timestamptz not null default now()
);
alter table public.member_diet_profiles enable row level security;
drop policy if exists member_diet_profiles_read on public.member_diet_profiles;
create policy member_diet_profiles_read on public.member_diet_profiles for select to authenticated using (app.sees_member(member_id) or app.is_self(member_id));
grant select on public.member_diet_profiles to authenticated;

-- What the diet maker starts from: their details as the gym has them, their diet profile and their targets.
create or replace function public.my_diet_profile()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row();
begin
  if m.id is null then return null; end if;
  return jsonb_build_object(
    'dob', m.date_of_birth, 'gender', m.gender,
    'weight', (select x.weight_kg from public.measurements x where x.member_id = m.id and x.weight_kg is not null order by x.measured_on desc, x.created_at desc limit 1),
    'height', (select x.height_cm from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc, x.created_at desc limit 1),
    'profile', (select to_jsonb(p) - 'member_id' - 'studio_id' from public.member_diet_profiles p where p.member_id = m.id),
    'goals', (select to_jsonb(g) - 'member_id' - 'studio_id' from public.member_goals g where g.member_id = m.id));
end $$;
revoke all on function public.my_diet_profile() from public, anon;
grant execute on function public.my_diet_profile() to authenticated;

-- Save their details and targets: {age, gender, height, weight, activity, goal, pace, eats, style, avoid, cuisines, meals,
-- fasting, special, target_kg, targets: {calories, protein, carbs, fats, fibre, water_ml}}. A new height or weight is
-- recorded as today's measurement (it shows in Progress).
create or replace function public.my_diet_profile_save(p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare
  m public.members := app.my_member_row(); v_today date; v_w numeric := nullif(p->>'weight', '')::numeric; v_h numeric := nullif(p->>'height', '')::numeric;
  v_lw numeric; v_lh numeric; t jsonb := coalesce(p->'targets', '{}'::jsonb);
begin
  if m.id is null then raise exception 'Sign in as a member to save your details'; end if;
  if v_w is not null and (v_w < 25 or v_w > 300) then raise exception 'Weight should be between 25 and 300 kg'; end if;
  if v_h is not null and (v_h < 100 or v_h > 250) then raise exception 'Height should be between 100 and 250 cm'; end if;
  v_today := app.today(m.studio_id);
  if p->>'gender' in ('male', 'female', 'other') and m.gender is distinct from p->>'gender' then
    update public.members set gender = p->>'gender' where id = m.id;
  end if;
  select x.weight_kg into v_lw from public.measurements x where x.member_id = m.id and x.weight_kg is not null order by x.measured_on desc, x.created_at desc limit 1;
  select x.height_cm into v_lh from public.measurements x where x.member_id = m.id and x.height_cm is not null order by x.measured_on desc, x.created_at desc limit 1;
  if (v_w is not null and v_w is distinct from v_lw) or (v_h is not null and v_h is distinct from v_lh) then
    if exists (select 1 from public.measurements x where x.member_id = m.id and x.measured_on = v_today) then
      update public.measurements set weight_kg = coalesce(v_w, weight_kg), height_cm = coalesce(v_h, height_cm) where member_id = m.id and measured_on = v_today;
    else
      insert into public.measurements (studio_id, member_id, measured_on, weight_kg, height_cm, note) values (m.studio_id, m.id, v_today, v_w, v_h, 'From the diet maker');
    end if;
  end if;
  insert into public.member_diet_profiles as d (member_id, studio_id, age, activity, goal, pace, eats, style, avoid, cuisines, meals, fasting, special, target_kg, updated_at)
  values (m.id, m.studio_id, nullif(p->>'age', '')::int, coalesce(p->>'activity', 'light'), coalesce(p->>'goal', 'maintain'), coalesce(p->>'pace', 'steady'),
    coalesce(p->>'eats', 'anything'), coalesce(p->>'style', 'balanced'),
    coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(p->'avoid', '[]')) x where x in ('gluten', 'dairy', 'nuts', 'peanut', 'soy', 'egg', 'fish', 'shellfish')), '{}'),
    coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(p->'cuisines', '[]')) x where x in ('south', 'north', 'global')), '{}'),
    coalesce(nullif(p->>'meals', '')::int, 4), coalesce((p->>'fasting')::boolean, false), coalesce(p->>'special', 'none'), nullif(p->>'target_kg', '')::numeric, now())
  on conflict (member_id) do update set age = excluded.age, activity = excluded.activity, goal = excluded.goal, pace = excluded.pace, eats = excluded.eats,
    style = excluded.style, avoid = excluded.avoid, cuisines = excluded.cuisines, meals = excluded.meals, fasting = excluded.fasting, special = excluded.special,
    target_kg = excluded.target_kg, updated_at = now();
  if nullif(t->>'calories', '') is not null then
    insert into public.member_goals as g (member_id, studio_id, calories, protein_g, carbs_g, fats_g, fibre_g, water_ml, updated_at)
    values (m.id, m.studio_id, app.clamp_num((t->>'calories')::numeric, 800, 6000)::int, app.clamp_num(nullif(t->>'protein', '')::numeric, 10, 500)::int,
      app.clamp_num(nullif(t->>'carbs', '')::numeric, 0, 1000)::int, app.clamp_num(nullif(t->>'fats', '')::numeric, 5, 400)::int,
      app.clamp_num(nullif(t->>'fibre', '')::numeric, 5, 100)::int, coalesce(app.clamp_num(nullif(t->>'water_ml', '')::numeric, 500, 10000)::int, 3000), now())
    on conflict (member_id) do update set calories = excluded.calories, protein_g = excluded.protein_g, carbs_g = excluded.carbs_g, fats_g = excluded.fats_g,
      fibre_g = excluded.fibre_g, water_ml = coalesce(app.clamp_num(nullif(t->>'water_ml', '')::numeric, 500, 10000)::int, g.water_ml), updated_at = now();
  end if;
end $$;
revoke all on function public.my_diet_profile_save(jsonb) from public, anon;
grant execute on function public.my_diet_profile_save(jsonb) to authenticated;

-- Their own diet plan, now with a menu for each day of the week if they want one (weekday 1-7; 0 = every day).
create or replace function public.my_diet_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_id uuid := nullif(p->>'id', '')::uuid; i jsonb; v_n int := 0;
begin
  if m.id is null then raise exception 'Sign in as a member to make your plan'; end if;
  if nullif(trim(coalesce(p->>'name', '')), '') is null then raise exception 'Give your plan a name'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'Add at least one food'; end if;
  if jsonb_array_length(p->'items') > 400 then raise exception 'At most 400 foods in a plan'; end if;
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
    values (m.studio_id, v_id, case when i->>'weekday' ~ '^[0-7]$' then (i->>'weekday')::smallint else 0 end, left(coalesce(nullif(trim(i->>'meal'), ''), 'Meal'), 40), nullif(i->>'meal_time', '')::time, v_n,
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
$u20261209000049$;
  insert into app.schema_migrations (version) values ('20261209000049_diet_profiles');
end $bu20261209000049$;

-- ===== 20261209000050_whatsapp_down =====
do $bu20261209000050$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000050_whatsapp_down') then raise notice 'already has 20261209000050_whatsapp_down'; return; end if;
  execute $u20261209000050$
-- Shaan Fitness · part 36: when the gym's WhatsApp can't send (Green API's free plan used up, a wrong token, the
-- service down), clients aren't stopped. A code that can't go out on WhatsApp answers "not sent" instead of an error: a
-- password reset then tries their email, and online booking stops asking for the WhatsApp code until WhatsApp works again
-- (3 hours after the last failure, or at once when a code goes out). The owner sees why on the WhatsApp page.

create table if not exists app.channel_faults (
  studio_id uuid not null references public.studios(id) on delete cascade,
  channel text not null check (channel in ('whatsapp', 'email')),
  since timestamptz not null default now(),
  last_at timestamptz not null default now(),
  error text,
  primary key (studio_id, channel)
);
alter table app.channel_faults enable row level security;
revoke all on app.channel_faults from public, anon, authenticated;

-- A failure on the gym's side, not the recipient's: the plan's quota (Green API 466), the token, the service, no answer.
create or replace function app.provider_fault(p_error text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_error, '') = ''
      or p_error ~* '(\m466\M|quota|\m401\M|\m403\M|unauthori|not ?authori|forbidden|timed? ?out|no answer|\m50[0-9]\M|not connected|not set|http extension)';
$$;

create or replace function app.channel_fault_note(p_studio uuid, p_channel text, p_ok boolean, p_error text)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_ok then
    delete from app.channel_faults where studio_id = p_studio and channel = p_channel;
  elsif app.provider_fault(p_error) then
    insert into app.channel_faults (studio_id, channel, error) values (p_studio, p_channel, left(coalesce(p_error, 'no answer'), 500))
    on conflict (studio_id, channel) do update set last_at = now(), error = excluded.error;
  end if;
end $$;
revoke all on function app.channel_fault_note(uuid, text, boolean, text) from public, anon, authenticated;

create or replace function app.channel_down(p_studio uuid, p_channel text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app.channel_faults f where f.studio_id = p_studio and f.channel = p_channel and f.last_at > now() - interval '3 hours');
$$;
revoke all on function app.channel_down(uuid, text) from public, anon, authenticated;

-- Makes a code and sends it now. Returns {sent, token, channel, to}, or {sent: false, reason} when the channel is off or down.
create or replace function app.otp_issue(p_studio uuid, p_purpose text, p_channel text, p_address text, p_user uuid default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid(); v_code text; x public.messages; r jsonb; v_name text;
begin
  if not app.channel_ready(p_studio, p_channel) or not app.http_ready() then
    return jsonb_build_object('sent', false, 'reason', p_channel || '_off');
  end if;
  if (select count(*) from app.otp_codes where address = p_address and created_at > now() - interval '10 minutes') >= 3
     or (select count(*) from app.otp_codes where address = p_address and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Too many codes asked for. Please wait a few minutes and try again.';
  end if;
  if (select count(*) from app.otp_codes where studio_id = p_studio and created_at > now() - interval '1 hour') >= 300 then
    raise exception 'Codes are paused for a few minutes. Please try again soon, or call us.';
  end if;
  v_code := lpad((('x' || substr(md5(gen_random_uuid()::text), 1, 8))::bit(32)::bigint % 1000000)::text, 6, '0');
  select name into v_name from public.studios where id = p_studio;
  insert into app.otp_codes (id, studio_id, purpose, channel, address, user_id, code_hash, expires_at)
  values (v_id, p_studio, p_purpose, p_channel, p_address, p_user, app.otp_hash(v_id, v_code), now() + interval '10 minutes');
  x.id := gen_random_uuid(); x.studio_id := p_studio; x.channel := p_channel; x.to_address := p_address; x.to_name := null;
  x.subject := coalesce(v_name, 'Shaan Fitness') || ' code ' || v_code;
  x.body := v_code || ' is your ' || coalesce(v_name, 'Shaan Fitness') || ' code. It works for 10 minutes. Don''t share it with anyone.';
  x.html := case when p_channel = 'email' then app.email_html(p_studio, 'Your code: ' || v_code,
    '<p style="margin:0;font-size:15px;line-height:1.7">Enter <b style="font-size:22px;letter-spacing:4px">' || v_code
    || '</b> to confirm. It works for 10 minutes. If you didn''t ask for it, ignore this email.</p>') end;
  begin
    r := case p_channel when 'whatsapp' then app.deliver_whatsapp(x) else app.deliver_email(x) end;
  exception when others then r := jsonb_build_object('ok', false, 'error', sqlerrm);
  end;
  perform app.channel_fault_note(p_studio, p_channel, coalesce((r->>'ok')::boolean, false), r->>'error');
  if not coalesce((r->>'ok')::boolean, false) then
    delete from app.otp_codes where id = v_id;
    -- The gym's side can't send (plan used up, a wrong token, the service down): say so plainly, without the details.
    if app.provider_fault(r->>'error') then return jsonb_build_object('sent', false, 'reason', p_channel || '_down'); end if;
    raise exception 'The code couldn''t be sent on % to %. Check it and try again.', case p_channel when 'whatsapp' then 'WhatsApp' else 'email' end,
      case p_channel when 'whatsapp' then 'this number' else 'this email' end;
  end if;
  return jsonb_build_object('sent', true, 'token', v_id, 'channel', p_channel, 'to', app.mask_address(p_address));
end $$;
revoke all on function app.otp_issue(uuid, text, text, text, uuid) from public, anon, authenticated;

-- Whether bookings need the mobile number confirmed: WhatsApp connected and working, and not turned off (booking setting mobile_otp).
create or replace function app.otp_required(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.channel_ready(p_studio, 'whatsapp') and coalesce((app.booking_settings(p_studio)->>'mobile_otp')::boolean, true)
     and not app.channel_down(p_studio, 'whatsapp');
$$;

-- For the owner and staff: is the gym's WhatsApp failing, since when, and why.
create or replace function public.whatsapp_fault(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Not allowed'; end if;
  return (select jsonb_build_object('since', f.since, 'last_at', f.last_at, 'error', f.error, 'down', f.last_at > now() - interval '3 hours')
            from app.channel_faults f where f.studio_id = p_studio and f.channel = 'whatsapp');
end $$;
revoke all on function public.whatsapp_fault(uuid) from public, anon;
grant execute on function public.whatsapp_fault(uuid) to authenticated;
$u20261209000050$;
  insert into app.schema_migrations (version) values ('20261209000050_whatsapp_down');
end $bu20261209000050$;

-- ===== 20261209000051_entry_times =====
do $bu20261209000051$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000051_entry_times') then raise notice 'already has 20261209000051_entry_times'; return; end if;
  execute $u20261209000051$
-- Shaan Fitness · part 37: fingerprint entry by time.
--
-- * Biometric settings › Entry times: "All day" (as before: blocked only when the plan ends) or "Only around each
--   client's start time". Each client can follow the gym's setting or have their own (client profile).
-- * Timed clients are opened on the device for the same window as the door QR (15 minutes before their start time to 15
--   minutes after, or a coach's window; settings in Biometric Manager › Door QR), and 5 minutes earlier still so the device
--   has the change in time; while a session they started is on, they stay open. Outside it they are blocked. A check every
--   minute does this, the same way the desk's Block and Unblock do it (the person is taken off the device and put back with
--   their fingerprints and card).
-- * A client the desk blocked by hand stays blocked until the desk unblocks them; a client the desk unblocked by hand is
--   left open for 3 hours.
-- * When a timed client comes in outside their time (the device hadn't the change yet), the front desk gets a notice. A
--   client refused by the device scans the door QR in the app: the desk sees them waiting and can let them in (part 29).

alter table public.members add column if not exists entry_times text check (entry_times in ('timed', 'all_day'));
alter table public.device_commands add column if not exists reason text check (reason in ('time', 'expiry', 'renewal'));
create index if not exists device_commands_member_idx on public.device_commands (device_id, member_id, created_at desc);

-- The setting, next to the other biometric rules.
create or replace function app.default_biometric_settings()
returns jsonb language sql immutable as $$ select '{
  "block_users_expired": true, "checkout_mode": "alternate", "block_users_balance": false, "block_users_freeze": false,
  "record_customer_checkout": false, "single_staff_checkin": false, "single_trainer_checkin": false,
  "allow_pt_access": true, "checkout_minutes": 90, "alert_email": "shaanfitnessgym@gmail.com", "entry_times": "all_day"
}'::jsonb $$;

-- Does this client's fingerprint work only around their start time?
create or replace function app.entry_timed(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(m.entry_times, nullif(s.settings->'biometric'->>'entry_times', ''), 'all_day') = 'timed'
  from public.members m join public.studios s on s.id = m.studio_id where m.id = p_member;
$$;

-- Is it their time now? The door QR's window (early and late minutes), opened p_lead minutes earlier; any time while a
-- session they started today is on; any time when their plan has no start time.
create or replace function app.entry_window_now(p_member uuid, p_studio uuid, p_lead int default 0)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  cfg jsonb := app.door_settings(p_studio); v_tz text; v_today date; v_now int; v_dow smallint; r record; v_any boolean := false;
  v_early int; v_late int; v_s int; v_to int;
begin
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = p_studio;
  v_today := app.today(p_studio);
  v_now := app.minute_of((now() at time zone v_tz)::time);
  v_dow := extract(isodow from v_today)::smallint;
  v_early := coalesce((cfg->>'early_minutes')::int, 15) + greatest(coalesce(p_lead, 0), 0);
  v_late := coalesce((cfg->>'late_minutes')::int, 15);
  if exists (select 1 from public.attendance a where a.member_id = p_member and a.date = v_today and a.status = 'present' and app.session_end(a) > now()) then
    return true;
  end if;
  for r in select b.id as batch_id, b.start_time, b.end_time, b.days from public.subscriptions s join public.batches b on b.id = s.batch_id
           where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and app.subscription_state(s) = 'active' loop
    v_any := true;
    v_s := app.minute_of(r.start_time);
    v_to := case when app.batch_is_window(r.batch_id) then greatest(app.minute_of(r.end_time) - 30, v_s + v_late) else v_s + v_late end;
    if v_dow = any (r.days) and v_now between v_s - v_early and v_to then return true; end if;
  end loop;
  return not v_any;
end $$;

-- How the device last blocked them: 'time', 'expiry' (the morning check), 'desk' (Block User), 'system' (older), or null.
create or replace function app.device_block_kind(p_device uuid, p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce(c.reason, case when c.created_by is not null then 'desk' else 'system' end)
  from public.device_commands c
  where c.device_id = p_device and c.member_id = p_member and c.command = 'block' and c.status = 'done'
  order by c.done_at desc nulls last, c.created_at desc limit 1;
$$;

-- Every minute: open timed clients for their window and block them outside it. p_member: just this client, now.
create or replace function app.device_entry_tick(p_studio uuid default null, p_member uuid default null)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare d public.biometric_devices; r record; c record; v_n int := 0; v_gym text; v_open boolean;
begin
  for d in select * from public.biometric_devices where active and last_seen_at is not null and (p_studio is null or studio_id = p_studio) loop
    v_gym := coalesce((select nullif(settings->'biometric'->>'entry_times', '') from public.studios where id = d.studio_id), 'all_day');
    -- A change not yet sent that isn't wanted any more (the device was away, or their time changed) isn't sent.
    for c in select q.id, q.command, q.member_id from public.device_commands q
             where q.device_id = d.id and q.status = 'queued' and q.reason = 'time' and (p_member is null or q.member_id = p_member) loop
      v_open := not app.entry_timed(c.member_id) or app.entry_window_now(c.member_id, d.studio_id, 5);
      if (c.command = 'block') = v_open or not app.member_has_access(c.member_id) then
        update public.device_commands set status = 'failed', done_at = now(), result = 'Not sent: no longer needed' where id = c.id;
      end if;
    end loop;
    for r in
      select m.id, coalesce(m.entry_times, v_gym) = 'timed' as timed, u.pin, u.blocked, u.on_device,
             (u.fingers <> '{}' or app.card_no(coalesce(m.rfid, u.card)) is not null) as can_return
      from public.device_users u
      join public.members m on m.studio_id = d.studio_id and m.deleted_at is null and app.device_pin(m) = u.pin
      where u.device_id = d.id and (p_member is null or m.id = p_member)
        and (coalesce(m.entry_times, v_gym) = 'timed' or u.blocked)
        and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'))
        -- what the desk did by hand in the last 3 hours stands
        and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.reason is null
                          and q.created_by is not null and q.created_at > now() - interval '3 hours')
    loop
      continue when not app.member_has_access(r.id);   -- an ended plan is the morning check's
      v_open := not r.timed or app.entry_window_now(r.id, d.studio_id, 5);
      if v_open and r.blocked and coalesce(app.device_block_kind(d.id, r.id), '') <> 'desk' then
        insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason, result)
        values (d.studio_id, d.id, r.id, 'unblock', r.pin, 'time', 'Their time');
        v_n := v_n + 1;
      elsif not v_open and not r.blocked and r.on_device and r.can_return then
        insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason, result)
        values (d.studio_id, d.id, r.id, 'block', r.pin, 'time', 'Outside their time');
        v_n := v_n + 1;
      end if;
    end loop;
  end loop;
  return v_n;
end $$;

-- The morning check: as before (part 25 and the cards of part 33), and it doesn't open a timed client outside their time
-- or undo the desk's Block User.
create or replace function app.device_access_check(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare d public.biometric_devices; v_n int := 0; v_k int; v_month date := date_trunc('month', app.today(p_studio))::date;
begin
  for d in select * from public.biometric_devices where studio_id = p_studio and active and expiry_rule and last_seen_at is not null loop
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason)
    select p_studio, d.id, m.id, 'block', u.pin, 'expiry'
    from public.device_users u join public.members m on m.studio_id = p_studio and m.deleted_at is null and app.device_pin(m) = u.pin
    where u.device_id = d.id and u.on_device and not u.blocked and (u.fingers <> '{}' or app.card_no(coalesce(m.rfid, u.card)) is not null)
      and exists (select 1 from public.attendance a where a.member_id = m.id and a.date >= v_month)
      and not app.member_has_access(m.id)
      and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'));
    get diagnostics v_k = row_count; v_n := v_n + v_k;
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason)
    select p_studio, d.id, m.id, 'unblock', u.pin, 'expiry'
    from public.device_users u join public.members m on m.studio_id = p_studio and m.deleted_at is null and app.device_pin(m) = u.pin
    where u.device_id = d.id and u.blocked and app.member_has_access(m.id)
      and coalesce(app.device_block_kind(d.id, m.id), '') <> 'desk'
      and (not app.entry_timed(m.id) or app.entry_window_now(m.id, p_studio, 5))
      and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'));
    get diagnostics v_k = row_count; v_n := v_n + v_k;
  end loop;
  return v_n;
end $$;

-- Renewing at the desk lets a blocked member in straight away, as before; a timed client only during their time (the
-- minute check opens them when it comes).
create or replace function app.device_unblock_on_renewal()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'live' and new.deleted_at is null and new.cancelled_at is null then
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason)
    select new.studio_id, u.device_id, m.id, 'unblock', u.pin, 'renewal'
    from public.members m join public.device_users u on u.studio_id = m.studio_id and u.pin = app.device_pin(m) and u.blocked
    where m.id = new.member_id and app.member_has_access(m.id)
      and (not app.entry_timed(m.id) or app.entry_window_now(m.id, m.studio_id, 5))
      and not exists (select 1 from public.device_commands q where q.device_id = u.device_id and q.member_id = m.id and q.status in ('queued', 'sent'));
  end if;
  return null;
end $$;

-- A timed client who got in outside their time (the device hadn't the change yet): the front desk is told.
create or replace function app.device_punch_time_alert()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m public.members; v_time jsonb; v_tz text;
begin
  if new.member_id is null or new.result <> 'check_in' or new.punched_at < now() - interval '30 minutes' then return null; end if;
  if not app.entry_timed(new.member_id) or app.entry_window_now(new.member_id, new.studio_id, 5) then return null; end if;
  select * into m from public.members where id = new.member_id;
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = new.studio_id;
  v_time := app.door_time(new.member_id, new.studio_id);
  perform app.add_alert(new.studio_id, 'door', m.id, m.full_name || ' came in outside their time',
    'By fingerprint at ' || app.clock_text((new.punched_at at time zone v_tz)::time) || '. '
    || case when v_time->>'start' is not null
         then case when (v_time->>'today')::boolean then 'Their start time is ' || (v_time->>'start') || ' (the device opens for them ' || (v_time->>'from') || ' to ' || (v_time->>'to') || ').'
                   else 'They have no session today (their start time is ' || (v_time->>'start') || ').' end
         else '' end
    || ' The device hadn''t been told to block them yet.', '/centers/biometric', null);
  return null;
end $$;
drop trigger if exists device_punches_time_alert on public.device_punches;
create trigger device_punches_time_alert after insert on public.device_punches for each row execute function app.device_punch_time_alert();

-- For the client's profile: their entry rule, today's window, and where they are on each device.
create or replace function public.entry_status(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_gym text; cfg jsonb; r record; v_window jsonb; v_early int; v_late int; v_s int; v_to int;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Not allowed'; end if;
  v_gym := coalesce((select nullif(settings->'biometric'->>'entry_times', '') from public.studios where id = m.studio_id), 'all_day');
  cfg := app.door_settings(m.studio_id);
  v_early := coalesce((cfg->>'early_minutes')::int, 15);
  v_late := coalesce((cfg->>'late_minutes')::int, 15);
  select b.id as batch_id, b.start_time, b.end_time, b.days into r from public.subscriptions s join public.batches b on b.id = s.batch_id
  where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and app.subscription_state(s) = 'active'
  order by b.start_time limit 1;
  if r.batch_id is not null then
    v_s := app.minute_of(r.start_time);
    v_to := case when app.batch_is_window(r.batch_id) then greatest(app.minute_of(r.end_time) - 30, v_s + v_late) else v_s + v_late end;
    v_window := jsonb_build_object('start', app.clock_text(r.start_time), 'from', app.minute_text(v_s - v_early - 5), 'to', app.minute_text(v_to),
                                   'days', to_jsonb(r.days), 'today', extract(isodow from app.today(m.studio_id))::smallint = any (r.days));
  end if;
  return jsonb_build_object(
    'rule', m.entry_times, 'gym', v_gym, 'timed', coalesce(m.entry_times, v_gym) = 'timed', 'window', v_window,
    'access', app.member_has_access(m.id), 'open_now', app.entry_window_now(m.id, m.studio_id, 5),
    'devices', coalesce((select jsonb_agg(jsonb_build_object('name', d.name, 'blocked', u.blocked, 'on_device', u.on_device,
                 'can_return', u.fingers <> '{}' or app.card_no(coalesce(m.rfid, u.card)) is not null, 'kind', app.device_block_kind(d.id, m.id),
                 'pending', (select q.command from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent')
                             order by q.created_at desc limit 1)) order by d.created_at)
               from public.device_users u join public.biometric_devices d on d.id = u.device_id and d.active
               where u.studio_id = m.studio_id and u.pin = app.device_pin(m)), '[]'::jsonb));
end $$;
revoke all on function public.entry_status(uuid) from public, anon;
grant execute on function public.entry_status(uuid) to authenticated;

-- The desk sets a client's rule: 'gym' (the gym's setting), 'timed' or 'all_day'. The device follows at once.
create or replace function public.set_entry_times(p_member uuid, p_rule text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null then raise exception 'Client not found'; end if;
  perform app.require(m.studio_id, 'biometric', 'on', 'change a client''s entry times');
  if p_rule not in ('gym', 'timed', 'all_day') then raise exception 'Choose the gym''s setting, their start time, or all day'; end if;
  update public.members set entry_times = nullif(p_rule, 'gym') where id = m.id;
  perform app.device_entry_tick(m.studio_id, m.id);
  return public.entry_status(m.id);
end $$;
revoke all on function public.set_entry_times(uuid, text) from public, anon;
grant execute on function public.set_entry_times(uuid, text) to authenticated;

revoke all on function app.entry_timed(uuid), app.entry_window_now(uuid, uuid, int), app.device_block_kind(uuid, uuid),
  app.device_entry_tick(uuid, uuid) from public, anon, authenticated;

-- Every minute (Supabase has pg_cron; plain Postgres for tests doesn't).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-entry-times';
      perform cron.schedule('shaan-entry-times', '* * * * *', 'select app.device_entry_tick()');
    exception when others then
      raise notice 'Entry times not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;
$u20261209000051$;
  insert into app.schema_migrations (version) values ('20261209000051_entry_times');
end $bu20261209000051$;

-- ===== 20261209000052_door_screen =====
do $bu20261209000052$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000052_door_screen') then raise notice 'already has 20261209000052_door_screen'; return; end if;
  execute $u20261209000052$
-- Shaan Fitness · part 38: the device answers the door QR.
--
-- * Scanning the door QR outside their time: besides the app's message and the front desk's notice, the device's screen
--   tells the client their start time and that the desk has been told. With an ended plan: to see the front desk.
-- * Let in (by the QR, or by the desk from Biometric Manager › Door QR): the door opens and the screen says "Welcome".
--   (A short public message on the device, ZKTeco's "DATA UPDATE SMS": it replaces the last one and shows for 2 minutes.)
-- * The door QR follows the client's own entry rule (part 37): "All day" clients come in any time; "Only around their
--   start time" clients only then, even when the door's window setting is off. Others follow the door's setting.

alter table public.device_operations drop constraint if exists device_operations_operation_check;
alter table public.device_operations add constraint device_operations_operation_check
  check (operation in ('clear_logs', 'restart', 'reset_op_stamp', 'unblock_active', 'open_door', 'message'));

-- A message on the door device's screen: plain letters, one line, at most 100 characters, for 2 minutes. The same number
-- each time, so it replaces the last one instead of filling the device. Not the same text twice in 20 seconds.
create or replace function app.door_screen(p_studio uuid, p_text text, p_device uuid default null)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare cfg jsonb := app.door_settings(p_studio); v_device uuid := p_device; v_text text; v_tz text; v_id uuid;
begin
  v_text := replace(replace(replace(replace(replace(replace(coalesce(p_text, ''), '’', ''''), '‘', ''''), '“', '"'), '”', '"'), '–', '-'), '—', '-');
  v_text := left(trim(regexp_replace(replace(v_text, '…', '...'), '[^ -~]', '', 'g')), 100);
  if v_text = '' then return null; end if;
  if v_device is null then
    select d.id into v_device from public.biometric_devices d
    where d.studio_id = p_studio and d.active and (cfg->>'device_id' is null or d.id::text = cfg->>'device_id')
    order by d.last_seen_at desc nulls last limit 1;
  end if;
  if v_device is null then return null; end if;
  if exists (select 1 from public.device_operations o where o.device_id = v_device and o.operation = 'message' and o.payload->>'text' = v_text
               and o.created_at > now() - interval '20 seconds') then
    return null;
  end if;
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = p_studio;
  insert into public.device_operations (studio_id, device_id, operation, status, payload)
  values (p_studio, v_device, 'message', 'queued', jsonb_build_object('text', v_text,
    'line', format(E'DATA UPDATE SMS MSG=%s\tTAG=253\tUID=9001\tMIN=2\tStartTime=%s', v_text,
                   to_char((now() - interval '1 minute') at time zone v_tz, 'YYYY-MM-DD HH24:MI:SS'))))
  returning id into v_id;
  return v_id;
end $$;
revoke all on function app.door_screen(uuid, text, uuid) from public, anon, authenticated;

create or replace function public.device_poll(p_serial text, p_query jsonb default '{}')
returns text language plpgsql security definer set search_path = '' as $$
declare
  d public.biometric_devices := app.device_by_serial(p_serial);
  v_out text[] := '{}'; c public.device_commands; o public.device_operations; v_lines text[]; v_i int; v_count int := 0;
begin
  if d.id is null then perform public.device_hello(p_serial); return 'OK'; end if;
  update public.biometric_devices set last_seen_at = now(), connected_at = coalesce(connected_at, now()),
    info = info || jsonb_strip_nulls(jsonb_build_object('info', nullif(p_query->>'INFO', '')))
  where id = d.id;
  -- A door that nobody is waiting at any more stays shut.
  update public.device_operations set status = 'failed', done_at = now(), result = 'Not sent: the device didn''t ask within a minute'
  where device_id = d.id and status = 'queued' and operation in ('open_door', 'message') and created_at < now() - interval '60 seconds';
  -- Device-wide operations first (opening the door, restart, clear logs, …)
  for o in select * from public.device_operations where device_id = d.id and status = 'queued'
           order by (operation = 'open_door') desc, (operation = 'message') desc, created_at limit 5 loop
    if o.operation = 'unblock_active' then
      -- every member with a running membership who the app had blocked gets an unblock command
      insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code)
      select d.studio_id, d.id, m.id, 'unblock', app.device_pin(m)
      from public.device_users u join public.members m on m.studio_id = d.studio_id and m.deleted_at is null and app.device_pin(m) = u.pin
      where u.device_id = d.id and u.blocked and app.member_has_access(m.id);
      update public.device_operations set status = 'done', sent_at = now(), done_at = now(), result = 'Unblock commands queued' where id = o.id;
    elsif o.operation = 'reset_op_stamp' then
      update public.biometric_devices set op_stamp = '0', att_stamp = coalesce(att_stamp, '0') where id = d.id;
      v_out := v_out || ('C:' || o.cmd_no || ':CHECK');
      update public.device_operations set status = 'sent', sent_at = now() where id = o.id;
    else
      v_out := v_out || ('C:' || o.cmd_no || ':' || case o.operation when 'restart' then 'REBOOT' when 'clear_logs' then 'CLEAR LOG'
        when 'open_door' then coalesce(nullif(o.payload->>'command', ''), 'CONTROL DEVICE 01010105') when 'message' then o.payload->>'line' end);
      update public.device_operations set status = 'sent', sent_at = now() where id = o.id;
    end if;
  end loop;
  -- Then member and staff commands, a few at a time (each may be several lines: the user, then each finger)
  for c in select * from public.device_commands where device_id = d.id and status = 'queued' order by created_at limit 10 loop
    v_lines := app.device_command_lines(d, c);
    if coalesce(array_length(v_lines, 1), 0) = 0 then
      update public.device_commands set status = 'failed', done_at = now(),
        result = case when c.biometric_code is null then 'No biometric code or mobile number for this person' else 'Nothing to send' end
      where id = c.id;
      continue;
    end if;
    -- Blocking removes the person from the device: only when their fingerprints or card are kept here, so they can come back.
    if c.command = 'block' and not exists (select 1 from public.device_users u where u.device_id = d.id and u.pin = c.biometric_code and (u.fingers <> '{}' or app.card_no(u.card) is not null))
       and app.card_no((select m.rfid from public.members m where m.id = c.member_id)) is null then
      update public.device_commands set status = 'failed', done_at = now(),
        result = 'Not blocked: the device hasn''t sent this person''s fingerprints or card yet, so they couldn''t be put back later'
      where id = c.id;
      continue;
    end if;
    for v_i in 1 .. array_length(v_lines, 1) loop
      -- each line gets its own number: the command's number, then .1, .2 … for the fingers
      v_out := v_out || ('C:' || c.cmd_no || case when v_i > 1 then '.' || (v_i - 1) else '' end || ':' || v_lines[v_i]);
    end loop;
    update public.device_commands set status = 'sent', sent_at = now(), line = left(array_to_string(v_lines, E'\n'), 2000) where id = c.id;
    v_count := v_count + 1;
    exit when array_length(v_out, 1) >= 12;
  end loop;
  if coalesce(array_length(v_out, 1), 0) = 0 then return 'OK'; end if;
  return array_to_string(v_out, E'\n') || E'\n';
end $$;

create or replace function app.door_open(p_studio uuid, p_name text, p_kind text, p_user uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare cfg jsonb := app.door_settings(p_studio); v_device uuid; v_id uuid; v_secs int;
begin
  -- One opening at a time for each person.
  select o.id into v_id from public.device_operations o
  where o.studio_id = p_studio and o.operation = 'open_door' and o.payload->>'user' = p_user::text and o.created_at > now() - interval '15 seconds'
  order by o.created_at desc limit 1;
  if v_id is not null then return v_id; end if;
  select d.id into v_device from public.biometric_devices d
  where d.studio_id = p_studio and d.active and (cfg->>'device_id' is null or d.id::text = cfg->>'device_id')
  order by d.last_seen_at desc nulls last limit 1;
  if v_device is null then return null; end if;
  v_secs := least(greatest(coalesce((cfg->>'open_seconds')::int, 5), 1), 30);
  insert into public.device_operations (studio_id, device_id, operation, status, payload)
  values (p_studio, v_device, 'open_door', 'queued', jsonb_build_object('user', p_user, 'name', p_name, 'kind', p_kind,
    'command', coalesce(nullif(cfg->>'command', ''), 'CONTROL DEVICE 010101' || lpad(v_secs::text, 2, '0'))))
  returning id into v_id;
  perform app.door_screen(p_studio, 'Welcome, ' || split_part(trim(coalesce(p_name, '')), ' ', 1) || '!', v_device);
  return v_id;
end $$;
revoke all on function app.door_open(uuid, text, text, uuid) from public, anon, authenticated;

create or replace function app.door_time(p_member uuid, p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  cfg jsonb := app.door_settings(p_studio); v_tz text; v_today date; v_now int; v_dow smallint; r record; v_any boolean := false;
  v_rule text := (select entry_times from public.members where id = p_member);
  v_early int; v_late int; v_gap int; v_best_gap int; v_s int; v_to int; v_pick time; v_pick_to int; v_pick_today boolean := false;
begin
  -- The client's own rule (client profile › entry times) comes first; otherwise the door's setting.
  if v_rule = 'all_day' then return '{"ok": true}'::jsonb; end if;
  if v_rule is distinct from 'timed' and not coalesce((cfg->>'window')::boolean, true) then return '{"ok": true}'::jsonb; end if;
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = p_studio;
  v_today := app.today(p_studio);
  v_now := app.minute_of((now() at time zone v_tz)::time);
  v_dow := extract(isodow from v_today)::smallint;
  v_early := coalesce((cfg->>'early_minutes')::int, 15);
  v_late := coalesce((cfg->>'late_minutes')::int, 15);
  -- Back in during a session they already started today.
  if exists (select 1 from public.attendance a where a.member_id = p_member and a.date = v_today and a.status = 'present' and app.session_end(a) > now()) then
    return '{"ok": true, "again": true}'::jsonb;
  end if;
  for r in select s.id, b.id as batch_id, b.start_time, b.end_time, b.days from public.subscriptions s join public.batches b on b.id = s.batch_id
           where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
             and app.subscription_state(s) = 'active'
           order by b.start_time loop
    v_any := true;
    v_s := app.minute_of(r.start_time);
    v_to := case when app.batch_is_window(r.batch_id) then greatest(app.minute_of(r.end_time) - 30, v_s + v_late) else v_s + v_late end;
    if v_dow = any (r.days) then
      if v_now between v_s - v_early and v_to then
        return jsonb_build_object('ok', true, 'sub', r.id);
      end if;
      v_gap := least(abs(v_now - v_s), abs(v_now - v_to));
      if not v_pick_today or v_gap < v_best_gap then v_pick := r.start_time; v_pick_to := v_to; v_best_gap := v_gap; v_pick_today := true; end if;
    elsif v_pick is null then
      v_pick := r.start_time; v_pick_to := v_to;
    end if;
  end loop;
  if not v_any then return '{"ok": true}'::jsonb; end if;   -- no start time on their plan: any time
  return jsonb_build_object('ok', false, 'today', v_pick_today, 'start', app.clock_text(v_pick),
    'from', app.minute_text(app.minute_of(v_pick) - v_early), 'to', app.minute_text(v_pick_to));
end $$;
revoke all on function app.door_time(uuid, uuid) from public, anon, authenticated;

create or replace function public.door_check_in(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.door_studio(p->>'code'); cfg jsonb; v_staff uuid; st public.staff; m public.members; v_today date;
  v_att uuid; v_at timestamptz; v_op uuid; v_dist numeric; v_missing text[]; v_name text; v_kind text; v_time jsonb; v_req uuid; v_detail text;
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
    select a.id, a.check_in into v_att, v_at from public.staff_attendance a
    where a.staff_id = st.id and a.date = v_today and a.check_out is null order by a.check_in desc limit 1;
    if v_att is null then
      insert into public.staff_attendance (studio_id, staff_id, date, check_in, source, marked_by)
      values (v_studio, st.id, v_today, now(), 'app', st.id) returning id, check_in into v_att, v_at;
    end if;
  else
    select * into m from public.members where user_id = (select auth.uid()) and studio_id = v_studio and deleted_at is null order by created_at limit 1;
    if m.id is null then
      return jsonb_build_object('ok', false, 'reason', 'unknown', 'message', 'This account isn''t a member here. Ask the front desk.');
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
  return jsonb_build_object('ok', true, 'name', v_name, 'kind', v_kind, 'checked_in_at', v_at, 'op', v_op, 'door', v_op is not null);
end $$;
revoke all on function public.door_check_in(jsonb) from public, anon;
grant execute on function public.door_check_in(jsonb) to authenticated;
$u20261209000052$;
  insert into app.schema_migrations (version) values ('20261209000052_door_screen');
end $bu20261209000052$;

-- ===== 20261209000053_device_time_periods =====
do $bu20261209000053$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000053_device_time_periods') then raise notice 'already has 20261209000053_device_time_periods'; return; end if;
  execute $u20261209000053$
-- Shaan Fitness · part 39: entry times by the device's own time periods.
--
-- * The device keeps timed clients and refuses them by itself outside their time ("Error! Invalid time period · Failed to
--   verify", as it did for YDL), instead of the app taking them off the device (part 37's way, retired here: anyone it had
--   blocked for their time is let back in).
-- * Each start time uses one of the device's time periods. The app learns which from the device (the time period YDL gave
--   the clients of that start time) and the owner can set it in Biometric Manager › Time periods. Each timed client gets
--   their start time's period; "All day" clients get the group's (all day). Changes go to the device as a user update, which
--   keeps fingerprints and cards.
-- * The app now keeps each person's group and time period as the device reports them, and sends them back unchanged with
--   Add, Re-Add and Unblock (before, it sent "no time period" and wiped what YDL had set).
-- * The gym's default is "Only around each client's start time"; the desk changes a client by hand (client profile).
-- * No messages on the device's screen for the door QR (part 38's are turned off): a refused QR keeps the door shut and the
--   app says why.
-- * The device is asked to send its users again (Reset OP Stamp) so the app learns their time periods.

alter table public.device_users add column if not exists grp int, add column if not exists tz text,
  add column if not exists tz_device text;   -- as the device itself reported it (what the app sends doesn't count)
alter table public.device_commands add column if not exists tz text check (tz ~ '^[0-9A-F]{16}$');

-- The owner's choice of time period for a start time (else the one learned from the device).
create table if not exists public.device_time_periods (
  studio_id uuid not null references public.studios(id) on delete cascade,
  batch_id uuid not null references public.batches(id) on delete cascade,
  tz text not null check (tz ~ '^[0-9A-F]{16}$'),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.staff(id) on delete set null,
  source text not null default 'owner' check (source in ('owner', 'device')),   -- set in Time periods, or learned from the device
  primary key (studio_id, batch_id)
);
alter table public.device_time_periods enable row level security;
drop policy if exists device_time_periods_read on public.device_time_periods;
create policy device_time_periods_read on public.device_time_periods for select to authenticated using (app.is_desk(studio_id));
revoke all on public.device_time_periods from anon, authenticated;
grant select on public.device_time_periods to authenticated;

-- The default: only around each client's start time (and the gym's saved setting moves to it once).
create or replace function app.default_biometric_settings()
returns jsonb language sql immutable as $$ select '{
  "block_users_expired": true, "checkout_mode": "alternate", "block_users_balance": false, "block_users_freeze": false,
  "record_customer_checkout": false, "single_staff_checkin": false, "single_trainer_checkin": false,
  "allow_pt_access": true, "checkout_minutes": 90, "alert_email": "shaanfitnessgym@gmail.com", "entry_times": "timed"
}'::jsonb $$;
do $$ begin
  if not exists (select 1 from app.schema_migrations where version = '20261209000053_device_time_periods') then
    update public.studios set settings = jsonb_set(settings, '{biometric}', coalesce(settings->'biometric', '{}') || '{"entry_times": "timed"}');
  end if;
exception when undefined_table then
  update public.studios set settings = jsonb_set(settings, '{biometric}', coalesce(settings->'biometric', '{}') || '{"entry_times": "timed"}');
end $$;
create or replace function app.entry_timed(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(m.entry_times, nullif(s.settings->'biometric'->>'entry_times', ''), 'timed') = 'timed'
  from public.members m join public.studios s on s.id = m.studio_id where m.id = p_member;
$$;

-- No messages on the device's screen.
create or replace function app.door_screen(p_studio uuid, p_text text, p_device uuid default null)
returns uuid language sql stable as $$ select null::uuid $$;
update public.device_operations set status = 'failed', done_at = now(), result = 'Not sent: messages on the screen are off' where operation = 'message' and status = 'queued';

-- A time period as the device writes it: "0001" (their own periods, not the group's), then up to three period numbers,
-- four hex digits each. Group (all day): starts "0000".
create or replace function app.device_tz_text(p_no int)
returns text language sql immutable as $$
  select case when p_no is null or p_no < 1 then '0000000000000000' else '0001' || lpad(upper(to_hex(p_no)), 4, '0') || '00000000' end $$;
create or replace function app.device_tz_no(p_tz text)
returns int language sql immutable as $$
  select case when p_tz ~ '^0001[0-9A-Fa-f]{4}' then nullif(('x' || substr(p_tz, 5, 4))::bit(16)::int, 0) end $$;

-- The client's start time (their live plan's batch).
create or replace function app.member_batch(p_member uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.batch_id from public.subscriptions s
  where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.batch_id is not null
    and app.subscription_state(s) in ('active', 'frozen')
  order by (app.subscription_state(s) = 'active') desc, s.start_date desc limit 1;
$$;

-- The time period the device itself reported for most of a start time's clients (what YDL set up): at least two of them
-- agreeing, so one client who moved from another start time can't decide it.
create or replace function app.device_tz_learned(p_studio uuid, p_batch uuid)
returns text language sql stable security definer set search_path = '' as $$
  select u.tz_device from public.subscriptions s
  join public.members m on m.id = s.member_id and m.deleted_at is null
  join public.device_users u on u.studio_id = p_studio and u.pin = app.device_pin(m) and u.tz_device like '0001%'
  where s.studio_id = p_studio and s.batch_id = p_batch and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
  group by u.tz_device having count(distinct m.id) >= 2 order by count(distinct m.id) desc, u.tz_device limit 1;
$$;

-- What the device should have for this client: their start time's period when timed, the group's (all day) when not,
-- null when it isn't known (a timed client whose start time has no period yet: whatever the device has stays).
create or replace function app.device_tz_for(p_member uuid, p_studio uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v_batch uuid;
begin
  if not app.entry_timed(p_member) then return '0000000000000000'; end if;
  v_batch := app.member_batch(p_member);
  if v_batch is null then return null; end if;            -- no start time in the app: what the device has stays
  return coalesce((select tz from public.device_time_periods where studio_id = p_studio and batch_id = v_batch), app.device_tz_learned(p_studio, v_batch));
end $$;

-- The device reported a change done: it has that time period now.
create or replace function app.device_command_done_tz()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'done' and old.status is distinct from 'done' and new.command in ('add', 're_add', 'unblock', 'sync') then
    update public.device_users u set tz = coalesce(new.tz, app.device_tz_for(new.member_id, new.studio_id), u.tz, '0000000000000000'), grp = coalesce(u.grp, 1)
    where u.device_id = new.device_id and u.pin = new.biometric_code;
  end if;
  return null;
end $$;
drop trigger if exists device_commands_done_tz on public.device_commands;
create trigger device_commands_done_tz after update of status on public.device_commands for each row execute function app.device_command_done_tz();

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
      end if;   -- OPLOG lines (menu use, enrolments) need nothing
    end loop;
    if p_stamp is not null then update public.biometric_devices set op_stamp = left(p_stamp, 40) where id = d.id; end if;
  end if;      -- photos and other tables: accepted, not kept
  return 'OK: ' || v_n;
end $$;

create or replace function app.device_command_lines(d public.biometric_devices, c public.device_commands)
returns text[] language plpgsql stable security definer set search_path = '' as $$
declare
  v_pin text := nullif(trim(c.biometric_code), '');
  v_name text; v_card text; v_mcard text; u public.device_users; v_lines text[] := '{}'; f record; v_legacy boolean := d.command_style = 'legacy';
  v_user text; v_grp int; v_tz text;
begin
  if v_pin is null then return '{}'; end if;
  select app.device_name(coalesce(m.full_name, m.first_name)), m.rfid into v_name, v_mcard from public.members m where m.id = c.member_id;
  if v_name is null then select app.device_name(s.first_name || ' ' || coalesce(s.last_name, '')) into v_name from public.staff s where s.id = c.staff_id; end if;
  select * into u from public.device_users where device_id = d.id and pin = v_pin;
  -- The card: the one given with this command, else the client's card (none if the desk took it off), else (team) the device's.
  v_card := coalesce(app.card_no(c.rfid), app.card_no(v_mcard), case when c.member_id is null then app.card_no(u.card) end, '');
  -- Their group and time period: the one this command sets, else the one they should have (their start time), else what the
  -- device has for them, else the group's (all day). Sending them back never wipes a time period off the device.
  v_grp := coalesce(u.grp, 1);
  v_tz := coalesce(c.tz, case when c.member_id is not null then app.device_tz_for(c.member_id, d.studio_id) end, u.tz, '0000000000000000');
  v_user := case when v_legacy
    then format(E'DATA USER PIN=%s\tName=%s\tPri=0\tPasswd=\tCard=%s\tGrp=%s\tTZ=%s', v_pin, coalesce(v_name, ''), v_card, v_grp, v_tz)
    else format(E'DATA UPDATE USERINFO PIN=%s\tName=%s\tPri=0\tPasswd=\tCard=%s\tGrp=%s\tTZ=%s\tVerify=0\tViceCard=', v_pin, coalesce(v_name, ''), v_card, v_grp, v_tz) end;
  if c.command in ('add', 'sync', 'update_expiry') then
    v_lines := array[v_user];
  elsif c.command in ('re_add', 'unblock', 'fingers') then
    if c.command <> 'fingers' then v_lines := array[v_user]; end if;
    for f in select key as fid, value as fp from jsonb_each(coalesce(u.fingers, '{}')) loop
      v_lines := v_lines || case when v_legacy
        then format(E'DATA FP PIN=%s\tFID=%s\tSize=%s\tValid=%s\tTMP=%s', v_pin, f.fid, f.fp->>'size', coalesce(f.fp->>'valid', '1'), f.fp->>'tmp')
        else format(E'DATA UPDATE FINGERTMP PIN=%s\tFID=%s\tSize=%s\tValid=%s\tTMP=%s', v_pin, f.fid, f.fp->>'size', coalesce(f.fp->>'valid', '1'), f.fp->>'tmp') end;
    end loop;
  elsif c.command in ('block', 'delete') then
    v_lines := array[case when v_legacy then 'DATA DEL_USER PIN=' || v_pin else 'DATA DELETE USERINFO PIN=' || v_pin end];
  end if;
  return v_lines;
end $$;


-- Every minute: anyone part 37 took off the device for their time comes back; each client whose time period on the device
-- isn't the one they should have gets a user update (only when the device has told the app what it has).
create or replace function app.device_entry_tick(p_studio uuid default null, p_member uuid default null)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare d public.biometric_devices; r record; v_n int := 0; v_want text;
begin
  for d in select * from public.biometric_devices where active and last_seen_at is not null and (p_studio is null or studio_id = p_studio) loop
    -- A start time's period, learned from the device the first time it's seen, is kept (so moving clients doesn't lose it).
    insert into public.device_time_periods (studio_id, batch_id, tz, source)
    select d.studio_id, b.id, app.device_tz_learned(d.studio_id, b.id), 'device' from public.batches b
    where b.studio_id = d.studio_id and app.device_tz_learned(d.studio_id, b.id) is not null
    on conflict (studio_id, batch_id) do nothing;
    for r in
      select m.id, u.pin, u.blocked, u.on_device, u.tz
      from public.device_users u
      join public.members m on m.studio_id = d.studio_id and m.deleted_at is null and app.device_pin(m) = u.pin
      where u.device_id = d.id and (p_member is null or m.id = p_member)
        and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'))
        -- the desk's own Block or Unblock in the last 3 hours stands
        and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.reason is null
                          and q.command in ('block', 'unblock') and q.created_by is not null and q.created_at > now() - interval '3 hours')
    loop
      if r.blocked then
        if app.device_block_kind(d.id, r.id) = 'time' and app.member_has_access(r.id) then
          insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason, tz)
          values (d.studio_id, d.id, r.id, 'unblock', r.pin, 'time', app.device_tz_for(r.id, d.studio_id));
          v_n := v_n + 1;
        end if;
        continue;
      end if;
      continue when not r.on_device or r.tz is null;
      v_want := app.device_tz_for(r.id, d.studio_id);
      continue when v_want is null or v_want = r.tz or (v_want like '0000%' and r.tz like '0000%');
      insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason, tz, result)
      values (d.studio_id, d.id, r.id, 'sync', r.pin, 'time', v_want,
              case when v_want like '0000%' then 'All day' else 'Time period ' || app.device_tz_no(v_want) end);
      v_n := v_n + 1;
    end loop;
  end loop;
  return v_n;
end $$;

-- The morning check and renewals: as before part 37 (the device handles the time now), keeping the desk's Block User.
create or replace function app.device_access_check(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare d public.biometric_devices; v_n int := 0; v_k int; v_month date := date_trunc('month', app.today(p_studio))::date;
begin
  for d in select * from public.biometric_devices where studio_id = p_studio and active and expiry_rule and last_seen_at is not null loop
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason)
    select p_studio, d.id, m.id, 'block', u.pin, 'expiry'
    from public.device_users u join public.members m on m.studio_id = p_studio and m.deleted_at is null and app.device_pin(m) = u.pin
    where u.device_id = d.id and u.on_device and not u.blocked and (u.fingers <> '{}' or app.card_no(coalesce(m.rfid, u.card)) is not null)
      and exists (select 1 from public.attendance a where a.member_id = m.id and a.date >= v_month)
      and not app.member_has_access(m.id)
      and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'));
    get diagnostics v_k = row_count; v_n := v_n + v_k;
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason)
    select p_studio, d.id, m.id, 'unblock', u.pin, 'expiry'
    from public.device_users u join public.members m on m.studio_id = p_studio and m.deleted_at is null and app.device_pin(m) = u.pin
    where u.device_id = d.id and u.blocked and app.member_has_access(m.id)
      and coalesce(app.device_block_kind(d.id, m.id), '') <> 'desk'
      and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'));
    get diagnostics v_k = row_count; v_n := v_n + v_k;
  end loop;
  return v_n;
end $$;

create or replace function app.device_unblock_on_renewal()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'live' and new.deleted_at is null and new.cancelled_at is null then
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code, reason)
    select new.studio_id, u.device_id, m.id, 'unblock', u.pin, 'renewal'
    from public.members m join public.device_users u on u.studio_id = m.studio_id and u.pin = app.device_pin(m) and u.blocked
    where m.id = new.member_id and app.member_has_access(m.id)
      and not exists (select 1 from public.device_commands q where q.device_id = u.device_id and q.member_id = m.id and q.status in ('queued', 'sent'));
  end if;
  return null;
end $$;

-- A timed client let in outside their time means their start time has no period on the device yet.
create or replace function app.device_punch_time_alert()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m public.members; v_time jsonb; v_tz text;
begin
  if new.member_id is null or new.result <> 'check_in' or new.punched_at < now() - interval '30 minutes' then return null; end if;
  if not app.entry_timed(new.member_id) or app.entry_window_now(new.member_id, new.studio_id, 5) then return null; end if;
  select * into m from public.members where id = new.member_id;
  select coalesce(timezone, 'Asia/Kolkata') into v_tz from public.studios where id = new.studio_id;
  v_time := app.door_time(new.member_id, new.studio_id);
  perform app.add_alert(new.studio_id, 'door', m.id, m.full_name || ' came in outside their time',
    'By fingerprint or card at ' || app.clock_text((new.punched_at at time zone v_tz)::time) || '. '
    || case when v_time->>'start' is not null then 'Their start time is ' || (v_time->>'start') || '. ' else '' end
    || 'Check their start time''s time period in Biometric Manager › Time periods.', '/centers/biometric', null);
  return null;
end $$;

-- Biometric Manager › Time periods: each start time, its entry window, its clients, and the device's time period for it.
create or replace function public.device_time_periods_list(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; v_early int; v_late int;
begin
  if not app.is_desk(p_studio) then raise exception 'Not allowed'; end if;
  cfg := app.door_settings(p_studio);
  v_early := coalesce((cfg->>'early_minutes')::int, 15);
  v_late := coalesce((cfg->>'late_minutes')::int, 15);
  return coalesce((select jsonb_agg(x order by x->>'sort') from (
    select jsonb_build_object(
      'batch_id', b.id, 'name', b.name, 'sort', to_char(b.start_time, 'HH24MI'), 'start', app.clock_text(b.start_time),
      'from', app.minute_text(app.minute_of(b.start_time) - v_early),
      'to', app.minute_text(case when app.batch_is_window(b.id) then greatest(app.minute_of(b.end_time) - 30, app.minute_of(b.start_time) + v_late)
                                 else app.minute_of(b.start_time) + v_late end),
      'days', to_jsonb(b.days),
      'clients', (select count(distinct s.member_id) from public.subscriptions s where s.batch_id = b.id and s.deleted_at is null and s.cancelled_at is null
                    and s.status = 'live' and app.subscription_state(s) in ('active', 'frozen')),
      'set_no', app.device_tz_no(p.tz), 'source', p.source, 'learned_no', app.device_tz_no(app.device_tz_learned(p_studio, b.id)),
      'learned_count', (select count(*) from public.subscriptions s join public.members m on m.id = s.member_id
                          join public.device_users u on u.studio_id = p_studio and u.pin = app.device_pin(m) and u.tz_device = app.device_tz_learned(p_studio, b.id)
                        where s.batch_id = b.id and s.deleted_at is null and s.cancelled_at is null)) x
    from public.batches b left join public.device_time_periods p on p.studio_id = p_studio and p.batch_id = b.id
    where b.studio_id = p_studio and (b.active is not false)
      and exists (select 1 from public.subscriptions s where s.batch_id = b.id and s.deleted_at is null and s.cancelled_at is null
                    and s.status = 'live' and app.subscription_state(s) in ('active', 'frozen', 'pending'))) q), '[]'::jsonb);
end $$;
revoke all on function public.device_time_periods_list(uuid) from public, anon;
grant execute on function public.device_time_periods_list(uuid) to authenticated;

-- Set (1–50) or clear (null: use what the device has) a start time's time period; its timed clients follow within a minute.
create or replace function public.save_device_time_period(p_studio uuid, p_batch uuid, p_no int)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app.require(p_studio, 'biometric', 'on', 'change the device''s time periods');
  if not exists (select 1 from public.batches where id = p_batch and studio_id = p_studio) then raise exception 'Start time not found'; end if;
  if p_no is null then
    delete from public.device_time_periods where studio_id = p_studio and batch_id = p_batch;
  else
    if p_no not between 1 and 50 then raise exception 'A time period on the device is 1 to 50'; end if;
    insert into public.device_time_periods (studio_id, batch_id, tz, updated_by, source) values (p_studio, p_batch, app.device_tz_text(p_no), app.my_staff_id(p_studio), 'owner')
    on conflict (studio_id, batch_id) do update set tz = excluded.tz, updated_at = now(), updated_by = excluded.updated_by, source = 'owner';
  end if;
  perform app.device_entry_tick(p_studio);
  return public.device_time_periods_list(p_studio);
end $$;
revoke all on function public.save_device_time_period(uuid, uuid, int) from public, anon;
grant execute on function public.save_device_time_period(uuid, uuid, int) to authenticated;

-- The client's profile: their rule, their start time's window and time period, and where they are on each device.
create or replace function public.entry_status(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_gym text; cfg jsonb; r record; v_window jsonb; v_early int; v_late int; v_s int; v_to int; v_want text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Not allowed'; end if;
  v_gym := coalesce((select nullif(settings->'biometric'->>'entry_times', '') from public.studios where id = m.studio_id), 'timed');
  cfg := app.door_settings(m.studio_id);
  v_early := coalesce((cfg->>'early_minutes')::int, 15);
  v_late := coalesce((cfg->>'late_minutes')::int, 15);
  select b.id as batch_id, b.start_time, b.end_time, b.days into r from public.batches b where b.id = app.member_batch(m.id);
  if r.batch_id is not null then
    v_s := app.minute_of(r.start_time);
    v_to := case when app.batch_is_window(r.batch_id) then greatest(app.minute_of(r.end_time) - 30, v_s + v_late) else v_s + v_late end;
    v_window := jsonb_build_object('start', app.clock_text(r.start_time), 'from', app.minute_text(v_s - v_early), 'to', app.minute_text(v_to),
                                   'days', to_jsonb(r.days), 'today', extract(isodow from app.today(m.studio_id))::smallint = any (r.days));
  end if;
  v_want := app.device_tz_for(m.id, m.studio_id);
  return jsonb_build_object(
    'rule', m.entry_times, 'gym', v_gym, 'timed', coalesce(m.entry_times, v_gym) = 'timed', 'window', v_window,
    'access', app.member_has_access(m.id), 'period', app.device_tz_no(v_want), 'period_missing', v_want is null,
    'devices', coalesce((select jsonb_agg(jsonb_build_object('name', d.name, 'blocked', u.blocked, 'on_device', u.on_device,
                 'can_return', u.fingers <> '{}' or app.card_no(coalesce(m.rfid, u.card)) is not null, 'kind', app.device_block_kind(d.id, m.id),
                 'period', app.device_tz_no(u.tz), 'all_day', u.tz like '0000%', 'known', u.tz is not null,
                 'pending', (select q.command from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent')
                             order by q.created_at desc limit 1)) order by d.created_at)
               from public.device_users u join public.biometric_devices d on d.id = u.device_id and d.active
               where u.studio_id = m.studio_id and u.pin = app.device_pin(m)), '[]'::jsonb));
end $$;

revoke all on function app.device_tz_for(uuid, uuid), app.device_tz_learned(uuid, uuid), app.member_batch(uuid) from public, anon, authenticated;

-- The device sends its users again, so the app learns the time periods it has.
insert into public.device_operations (studio_id, device_id, operation, status)
select d.studio_id, d.id, 'reset_op_stamp', 'queued' from public.biometric_devices d
where d.active and d.last_seen_at is not null
  and not exists (select 1 from public.device_operations o where o.device_id = d.id and o.operation = 'reset_op_stamp' and o.status = 'queued');
$u20261209000053$;
  insert into app.schema_migrations (version) values ('20261209000053_device_time_periods');
end $bu20261209000053$;

-- ===== 20261209000054_justdial =====
do $bu20261209000054$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000054_justdial') then raise notice 'already has 20261209000054_justdial'; return; end if;
  execute $u20261209000054$
-- Shaan Fitness · part 40: Justdial leads come into the CRM by themselves.
--
-- * Dashboard › Online booking › Justdial (owner): the gym's own lead link, to give to Justdial (their account manager sets
--   it up), on or off, a new link (the old one stops working), a test lead, and the latest leads.
-- * Justdial calls the link for each new lead (https://www.shaanfitness.com/justdial/lead?key=…, its usual fields: leadid,
--   prefix, name, mobile, phone, email, category, area, city, date, time…). Each becomes an enquiry with source "Just Dial"
--   (or, for someone the gym already has, a follow-up on their record), a follow-up to call now, and a notification for the
--   front desk. The same lead sent twice is taken once.

create table if not exists public.justdial_leads (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  lead_id text not null,
  member_id uuid references public.members(id) on delete set null,
  name text, phone text, email text, category text, area text, city text,
  result text not null check (result in ('new', 'known', 'test', 'no_mobile')),
  raw jsonb not null default '{}',
  created_at timestamptz not null default now(),
  unique (studio_id, lead_id)
);
create index if not exists justdial_leads_recent_idx on public.justdial_leads (studio_id, created_at desc);
alter table public.justdial_leads enable row level security;
revoke all on public.justdial_leads from anon, authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time', 'lead'));

-- The front desk's notification (as in part 10, and Justdial leads).
create or replace function app.alert_follow_up()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text; v_kind text; v_title text;
begin
  select m.full_name into v_name from public.members m where m.id = new.member_id;
  if new.notes like 'Joined on the website%' then v_kind := 'signup'; v_title := v_name || ' signed up on the website';
  elsif new.notes like 'Asked for a free trial on the website%' then v_kind := 'trial'; v_title := v_name || ' asked for a free trial on the website';
  elsif new.notes like 'Asked for a free trial in the app%' then v_kind := 'trial'; v_title := v_name || ' asked for a free trial';
  elsif new.notes like 'Asked for a call back in the app%' then v_kind := 'callback'; v_title := v_name || ' asked for a call back';
  elsif new.notes like 'Wants to join%' then v_kind := 'plan'; v_title := v_name || ' wants to join';
  elsif new.notes like 'Referred by % in the app%' then v_kind := 'referral'; v_title := 'New referral: ' || v_name;
  elsif new.notes like 'New Justdial lead%' then v_kind := 'lead'; v_title := 'New Justdial lead: ' || v_name;
  else return null;
  end if;
  perform app.add_alert(new.studio_id, v_kind, new.member_id, v_title, new.notes, '/clients/' || new.member_id || '/follow-ups', new.id);
  return null;
end $$;

-- A 10-digit Indian mobile number from what Justdial sends ("919876543210", "09876543210", "9876543210,9123456789").
-- p_landline: the field may hold a landline with its STD code (0884-2345678), so a leading 0 isn't taken as a mobile's.
drop function if exists app.india_mobile(text);
create or replace function app.india_mobile(p text, p_landline boolean default false)
returns text language sql immutable as $$
  select m from (
    select case when length(d) = 10 and not (p_landline and part ~ '^\s*0') then d when length(d) = 12 and left(d, 2) = '91' then right(d, 10)
                when length(d) = 11 and left(d, 1) = '0' and not p_landline then right(d, 10) end as m, n
    from unnest(regexp_split_to_array(coalesce(p, ''), '[,;/]+')) with ordinality as x(part, n), lateral (select regexp_replace(part, '\D', '', 'g') as d) y
  ) z where m ~ '^[6-9][0-9]{9}$' order by n limit 1;
$$;

-- Justdial calls this (through the website's /justdial/lead) for each lead. Answers RECEIVED, or why not.
create or replace function public.justdial_lead(p_key text, p jsonb)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid; v_lead text; v_name text; v_phone text; v_email text; v_cat text; v_area text; v_city text; v_when text;
  v_member uuid; v_known text; v_first text; v_last text; v_id uuid; v_today date;
begin
  if coalesce(length(p_key), 0) < 32 then return 'INVALID KEY'; end if;
  select id into v_studio from public.studios
  where settings->'justdial'->>'key' = p_key and coalesce((settings->'justdial'->>'active')::boolean, true) limit 1;
  if v_studio is null then return 'INVALID KEY'; end if;
  perform pg_advisory_xact_lock(hashtext('justdial:' || v_studio::text));
  if (select count(*) from public.justdial_leads where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 120 then
    return 'TOO MANY';
  end if;

  v_name := left(regexp_replace(trim(coalesce(nullif(trim(coalesce(p->>'prefix', '') || ' ' || coalesce(p->>'name', '')), ''), p->>'company', '')), '\s+', ' ', 'g'), 80);
  v_name := nullif(regexp_replace(v_name, '^(Mr|Mrs|Ms|Miss|Dr)\.?\s+', '', 'i'), '');
  v_phone := coalesce(app.india_mobile(p->>'mobile'), app.india_mobile(p->>'phone', true));
  v_email := lower(nullif(trim(coalesce(p->>'email', '')), ''));
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := null; end if;
  v_cat := left(nullif(trim(coalesce(p->>'category', '')), ''), 120);
  v_area := left(nullif(trim(coalesce(p->>'area', p->>'brancharea', '')), ''), 120);
  v_city := left(nullif(trim(coalesce(p->>'city', '')), ''), 80);
  v_when := nullif(trim(coalesce(p->>'date', '') || ' ' || coalesce(p->>'time', '')), '');
  v_lead := left(nullif(trim(coalesce(p->>'leadid', p->>'lead_id', '')), ''), 64);
  if v_lead is null then v_lead := 'JD-' || coalesce(v_phone, 'x') || '-' || coalesce(v_when, to_char(now(), 'YYYYMMDDHH24MI')); end if;

  -- A test from the dashboard: kept in the list, nothing else.
  if coalesce(p->>'test', '') = '1' then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, area, city, result, raw)
    values (v_studio, v_lead, v_name, v_phone, v_email, v_cat, v_area, v_city, 'test', p) on conflict (studio_id, lead_id) do nothing;
    return 'RECEIVED';
  end if;
  -- The same lead again: taken once.
  if exists (select 1 from public.justdial_leads where studio_id = v_studio and lead_id = v_lead) then return 'RECEIVED'; end if;
  if v_phone is null then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, area, city, result, raw)
    values (v_studio, v_lead, v_name, nullif(app.digits(coalesce(p->>'mobile', p->>'phone')), ''), v_email, v_cat, v_area, v_city, 'no_mobile', p);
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
            'From Justdial' || coalesce(': ' || v_cat, '') || coalesce(', ' || v_area, '') || coalesce(', ' || v_city, ''))
    returning id into v_member;
    v_known := null;
  end if;

  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, v_member, 'Enquiry', now(), 'open', 'Phone',
          'New Justdial lead' || coalesce(': searched "' || v_cat || '"', '')
          || coalesce(' in ' || nullif(concat_ws(', ', v_area, v_city), ''), '')
          || coalesce(' on ' || v_when, '')
          || case when v_known is not null then '. Already with you as ' || trim(v_known) || coalesce(' (gave the name ' || v_name || ')', '') else '' end
          || '. Call them now: Justdial sends the same enquiry to other gyms nearby.',
          'system')
  returning id into v_id;

  insert into public.justdial_leads (studio_id, lead_id, member_id, name, phone, email, category, area, city, result, raw)
  values (v_studio, v_lead, v_member, v_name, v_phone, v_email, v_cat, v_area, v_city, case when v_known is null then 'new' else 'known' end, p);
  return 'RECEIVED';
end $$;
revoke all on function public.justdial_lead(text, jsonb) from public;
grant execute on function public.justdial_lead(text, jsonb) to anon, authenticated;

-- The owner's card: on or off, the key for the link, the latest leads.
create or replace function public.justdial_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  return jsonb_build_object(
    'active', coalesce((v->>'active')::boolean, true) and v->>'key' is not null, 'key', v->>'key', 'since', v->>'since',
    'today', (select count(*) from public.justdial_leads where studio_id = p_studio and result <> 'test' and created_at >= (app.today(p_studio)::timestamp at time zone 'Asia/Kolkata')),
    'total', (select count(*) from public.justdial_leads where studio_id = p_studio and result <> 'test'),
    'leads', coalesce((select jsonb_agg(jsonb_build_object('at', l.created_at, 'name', l.name, 'phone', l.phone, 'category', l.category,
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
  if p_new_key or v->>'key' is null then
    v := v || jsonb_build_object('key', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 'since', now());
  end if;
  v := v || jsonb_build_object('active', coalesce(p_active, true));
  update public.studios set settings = jsonb_set(settings, '{justdial}', v) where id = p_studio;
  return public.justdial_admin(p_studio);
end $$;
revoke all on function public.justdial_save(uuid, boolean, boolean) from public, anon;
grant execute on function public.justdial_save(uuid, boolean, boolean) to authenticated;
$u20261209000054$;
  insert into app.schema_migrations (version) values ('20261209000054_justdial');
end $bu20261209000054$;

commit;

select (select max(version) from app.schema_migrations) as latest,
       (select count(*) from public.plans where active) as active_plans,
       (select count(*) from public.batches where active) as active_batches,
       'Shaan Fitness database is up to date' as status;
