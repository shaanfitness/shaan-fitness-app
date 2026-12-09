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
