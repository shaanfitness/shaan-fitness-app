-- Shaan Fitness · part 25: the door QR, and "your session ends soon".
--
-- * One QR at the entrance (Fitness Center › Biometric Manager › Door QR). A client or a team member scans it with the
--   phone's camera or from the app; the app knows who they are from their login, records the check-in (attendance,
--   with the date and time) and asks the eSSL device to open the door. The device asks for work every 3 seconds while
--   the door QR is on (restart it once after turning the QR on), so the door opens a few seconds after the scan.
-- * Clients need an active membership and their details (photo, date of birth, address, emergency contact) on file.
--   A team member's scan is their own attendance.
-- * The QR can be changed at any time (the old one stops working), and limited to phones near the gym.
-- * Ten minutes (setting) before a client's session ends, they get a WhatsApp and a notice in the app.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Settings
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.door_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select '{"code": null, "open_seconds": 5, "command": null, "near_meters": null, "lat": null, "lng": null, "device_id": null,
           "session_reminder": true, "reminder_minutes": 10, "session_minutes": 90}'::jsonb || coalesce(s.settings->'door', '{}'::jsonb)
  from public.studios s where s.id = p_studio;
$$;

create or replace function app.door_on(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(length(app.door_settings(p_studio)->>'code') >= 12, false);
$$;

create or replace function app.door_studio(p_code text)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.studios s where s.active and length(coalesce(p_code, '')) >= 12 and s.settings->'door'->>'code' = p_code limit 1;
$$;

-- For the owner and front desk (Biometric Manager › Door QR).
create or replace function public.door_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.can(p_studio, 'biometric') then raise exception 'Only the owner and front desk can see the door QR'; end if;
  return app.door_settings(p_studio) || jsonb_build_object(
    'devices', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'serial', d.serial, 'last_seen_at', d.last_seen_at) order by d.last_seen_at desc nulls last)
                         from public.biometric_devices d where d.studio_id = p_studio), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(x order by x.at desc) from (
        select o.created_at as at, o.status, o.result, o.return_code, o.payload->>'name' as name, o.payload->>'kind' as kind
        from public.device_operations o where o.studio_id = p_studio and o.operation = 'open_door' order by o.created_at desc limit 12) x), '[]'::jsonb));
end $$;
revoke all on function public.door_admin(uuid) from public, anon;
grant execute on function public.door_admin(uuid) to authenticated;

-- Turn the door QR on, make a new one (the old stops working), or change its settings.
create or replace function public.save_door(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb := coalesce((select settings->'door' from public.studios where id = p_studio), '{}'::jsonb); k text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the door QR'; end if;
  for k in select jsonb_object_keys(p) loop
    if k not in ('new_code', 'off', 'open_seconds', 'command', 'near_meters', 'lat', 'lng', 'device_id', 'session_reminder', 'reminder_minutes', 'session_minutes') then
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
  update public.studios set settings = jsonb_set(settings, '{door}', v) where id = p_studio;
  return app.door_settings(p_studio);
end $$;
revoke all on function public.save_door(uuid, jsonb) from public, anon;
grant execute on function public.save_door(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Opening the door
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.device_operations add column if not exists payload jsonb not null default '{}';
alter table public.device_operations drop constraint if exists device_operations_operation_check;
alter table public.device_operations add constraint device_operations_operation_check
  check (operation in ('clear_logs', 'restart', 'reset_op_stamp', 'unblock_active', 'open_door'));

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
  return v_id;
end $$;
revoke all on function app.door_open(uuid, text, text, uuid) from public, anon, authenticated;

-- Distance between two points, in metres.
create or replace function app.metres(lat1 numeric, lng1 numeric, lat2 numeric, lng2 numeric)
returns numeric language sql immutable as $$
  select 6371000 * 2 * asin(sqrt(power(sin(radians(lat2 - lat1) / 2), 2) + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)));
$$;

-- The door page: which gym this QR belongs to.
create or replace function public.door_info(p_code text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('studio', s.name, 'near', (app.door_settings(s.id)->>'near_meters') is not null)
  from public.studios s where s.id = app.door_studio(p_code);
$$;
revoke all on function public.door_info(text) from public;
grant execute on function public.door_info(text) to anon, authenticated;

-- Scanned at the door, signed in: check in and open. Returns {ok, …} or {ok: false, reason, message}.
create or replace function public.door_check_in(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.door_studio(p->>'code'); cfg jsonb; v_staff uuid; st public.staff; m public.members; v_today date;
  v_att uuid; v_at timestamptz; v_op uuid; v_dist numeric; v_missing text[]; v_name text; v_kind text;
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
    v_name := m.full_name; v_kind := 'member';
    select a.id, a.check_in into v_att, v_at from public.attendance a
    where a.member_id = m.id and a.date = v_today and a.status = 'present' and a.check_out is null order by a.check_in desc limit 1;
    if v_att is null then
      insert into public.attendance (studio_id, member_id, subscription_id, batch_id, date, check_in, source, status)
      select v_studio, m.id, s.id, s.batch_id, v_today, now(), 'qr', 'present'
      from (select null::int) one
      left join lateral (select s.id, s.batch_id from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null
                           and s.status = 'live' and app.subscription_state(s) = 'active' order by s.end_date desc limit 1) s on true
      where not exists (select 1 from public.attendance a where a.member_id = m.id and a.date = v_today
                          and a.batch_id is not distinct from s.batch_id)
      returning id, check_in into v_att, v_at;
      if v_att is null then   -- already had a check-in for this batch today: entering again
        select a.id, a.check_in into v_att, v_at from public.attendance a where a.member_id = m.id and a.date = v_today order by a.check_in desc limit 1;
      end if;
    end if;
  end if;
  v_op := app.door_open(v_studio, v_name, v_kind, (select auth.uid()));
  return jsonb_build_object('ok', true, 'name', v_name, 'kind', v_kind, 'checked_in_at', v_at, 'op', v_op, 'door', v_op is not null);
end $$;
revoke all on function public.door_check_in(jsonb) from public, anon;
grant execute on function public.door_check_in(jsonb) to authenticated;

-- Whether the door opened (the device's answer).
create or replace function public.door_status(p_op uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('status', o.status, 'result', o.result, 'return_code', o.return_code)
  from public.device_operations o where o.id = p_op and o.operation = 'open_door' and o.payload->>'user' = (select auth.uid())::text;
$$;
revoke all on function public.door_status(uuid) from public, anon;
grant execute on function public.door_status(uuid) to authenticated;

-- The owner's test from the dashboard.
create or replace function public.door_test(p_studio uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not app.can(p_studio, 'biometric') then raise exception 'Only the owner and front desk can open the door from here'; end if;
  v_id := app.door_open(p_studio, 'Test from the dashboard', 'test', (select auth.uid()));
  if v_id is null then raise exception 'No eSSL device is connected to the app yet'; end if;
  return v_id;
end $$;
revoke all on function public.door_test(uuid) from public, anon;
grant execute on function public.door_test(uuid) to authenticated;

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
  where device_id = d.id and status = 'queued' and operation = 'open_door' and created_at < now() - interval '60 seconds';
  -- Device-wide operations first (opening the door, restart, clear logs, …)
  for o in select * from public.device_operations where device_id = d.id and status = 'queued'
           order by (operation = 'open_door') desc, created_at limit 5 loop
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
        when 'open_door' then coalesce(nullif(o.payload->>'command', ''), 'CONTROL DEVICE 01010105') end);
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
    -- Blocking removes the person from the device: only when their fingerprints are kept here, so they can come back.
    if c.command = 'block' and not exists (select 1 from public.device_users u where u.device_id = d.id and u.pin = c.biometric_code and u.fingers <> '{}') then
      update public.device_commands set status = 'failed', done_at = now(),
        result = 'Not blocked: the device hasn''t sent this person''s fingerprints yet, so they couldn''t be put back later'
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

create or replace function public.device_hello(p_serial text, p_query jsonb default '{}')
returns text language plpgsql security definer set search_path = '' as $$
declare d public.biometric_devices := app.device_by_serial(p_serial);
begin
  if d.id is null then
    -- Only what looks like a device serial is listed, and only the 30 latest (anyone can call this address).
    if trim(coalesce(p_serial, '')) ~ '^[A-Za-z0-9_-]{4,40}$' then
      insert into public.device_unknown (serial) values (trim(p_serial))
      on conflict (serial) do update set last_seen_at = now(), hits = public.device_unknown.hits + 1;
      delete from public.device_unknown where serial not in (select serial from public.device_unknown order by last_seen_at desc limit 30);
    end if;
    return null;
  end if;
  update public.biometric_devices set last_seen_at = now(), connected_at = coalesce(connected_at, now()),
    push_version = coalesce(nullif(p_query->>'pushver', ''), push_version),
    info = info || jsonb_strip_nulls(jsonb_build_object('language', p_query->>'language', 'options', p_query->>'options'))
  where id = d.id;
  return concat_ws(E'\n',
    'GET OPTION FROM: ' || trim(p_serial),
    'ATTLOGStamp=' || coalesce(d.att_stamp, '0'),
    'OPERLOGStamp=' || coalesce(d.op_stamp, '0'),
    'ATTPHOTOStamp=None',
    'ErrorDelay=30',
    'Delay=' || case when app.door_on(d.studio_id) then '3' else '10' end,
    'TransTimes=00:00;14:05',
    'TransInterval=1',
    'TransFlag=TransData AttLog OpLog EnrollUser ChgUser EnrollFP ChgFP',
    'Realtime=1',
    'Encrypt=None') || E'\n';
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. "Your session ends soon"
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.attendance add column if not exists end_reminded_at timestamptz;

-- When a check-in's session ends: the end of its batch's time today, else the check-in plus the usual session length.
create or replace function app.session_end(a public.attendance)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select ((a.date + b.end_time) at time zone coalesce(st.timezone, 'Asia/Kolkata'))
     from public.batches b join public.studios st on st.id = a.studio_id
     where b.id = coalesce(a.batch_id, (select s.batch_id from public.subscriptions s where s.id = a.subscription_id))
       and b.end_time > b.start_time
       and ((a.date + b.end_time) at time zone coalesce(st.timezone, 'Asia/Kolkata')) > a.check_in),
    a.check_in + make_interval(mins => coalesce((app.door_settings(a.studio_id)->>'session_minutes')::int, 90)));
$$;

-- The client's open check-in today, for the app's countdown.
create or replace function public.my_session()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member(null); a public.attendance;
begin
  if m.id is null then return null; end if;
  select * into a from public.attendance x where x.member_id = m.id and x.date = app.today(m.studio_id) and x.status = 'present' and x.check_out is null
  order by x.check_in desc limit 1;
  if a.id is null then return null; end if;
  return jsonb_build_object('checked_in_at', a.check_in, 'ends_at', app.session_end(a),
    'remind_minutes', coalesce((app.door_settings(m.studio_id)->>'reminder_minutes')::int, 10));
end $$;
revoke all on function public.my_session() from public, anon;
grant execute on function public.my_session() to authenticated;

-- Every minute: clients whose session ends within the reminder time get a WhatsApp and a notice in the app (once).
create or replace function app.run_session_reminders()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare a public.attendance; m public.members; cfg jsonb; v_end timestamptz; v_n int := 0; v_text text; v_mins int;
begin
  for a in select x.* from public.attendance x
           where x.status = 'present' and x.check_out is null and x.end_reminded_at is null
             and x.date between current_date - 1 and current_date + 1 and x.check_in > now() - interval '6 hours' loop
    cfg := app.door_settings(a.studio_id);
    continue when not coalesce((cfg->>'session_reminder')::boolean, true);
    v_mins := coalesce((cfg->>'reminder_minutes')::int, 10);
    v_end := app.session_end(a);
    continue when now() < v_end - make_interval(mins => v_mins) or now() > v_end + interval '30 minutes';
    if a.check_in > v_end - make_interval(mins => v_mins + 5) then
      update public.attendance set end_reminded_at = now() where id = a.id;   -- came in at the very end: no reminder
      continue;
    end if;
    select * into m from public.members where id = a.member_id;
    v_text := 'Hi ' || coalesce(m.first_name, m.full_name) || ', your session ends at '
      || to_char(v_end at time zone 'Asia/Kolkata', 'FMHH12:MI AM') || ' (in about '
      || greatest(1, ceil(extract(epoch from v_end - now()) / 60))::int || ' minutes). Time to finish your last sets and cool down. See you next time!';
    insert into public.notifications (studio_id, member_id, title, body) values (a.studio_id, m.id, 'Your session ends soon', v_text);
    perform app.queue_site_message(m, 'whatsapp', 'session', v_text, null, 'session:' || a.id);
    update public.attendance set end_reminded_at = now() where id = a.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function app.run_session_reminders() from public, anon, authenticated;

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-session-end';
      perform cron.schedule('shaan-session-end', '* * * * *', 'select app.run_session_reminders()');
    exception when others then
      raise notice 'Session reminders not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;
