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
