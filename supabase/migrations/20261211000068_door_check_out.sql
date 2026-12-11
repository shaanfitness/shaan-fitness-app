-- Part 54: the door QR at the exit too. The same QR, scanned on the way out, checks the client out.
-- * Inside today (checked in by the QR, a finger or the desk) and scanning again → checked out, and the door opens
--   (the exit button doesn't have to work). The device's screen says "See you, Ravi! 68 min today."
-- * A second scan within 10 minutes of coming in is the same entry; within 90 seconds of leaving, the same exit.
-- * When it can't be sure (inside longer than the auto check-out time, or already closed by it), the phone asks
--   "Coming in or leaving?".
-- * Back within 15 minutes of leaving (forgot something): the door opens and the visit carries on.
-- * Staff: the same; their working day ends when they scan out.

alter table public.attendance add column if not exists check_out_source text;   -- 'qr' | 'auto' (null: desk, finger, older)
alter table public.attendance add column if not exists door_in_at timestamptz;   -- back in after leaving (part 54)

-- The hourly auto check-out marks what it closed, so the door QR knows the client may still be inside.
create or replace function app.auto_checkout(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_min int := app.auto_checkout_minutes(p_studio); v_n int;
begin
  if v_min <= 0 then return 0; end if;
  update public.attendance a set check_out = a.check_in + make_interval(mins => v_min), check_out_source = 'auto'
  where a.studio_id = p_studio and a.status = 'present' and a.check_out is null
    and a.check_in < now() - make_interval(mins => v_min);
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function app.auto_checkout(uuid) from public, anon, authenticated;
grant execute on function app.auto_checkout(uuid) to service_role;

-- Opening the door, with the device's message ("Welcome", "See you", "Welcome back"). A new name, so the older
-- app.door_open(studio, name, kind, user) keeps its shape and simply calls it.
create or replace function app.door_open_say(p_studio uuid, p_name text, p_kind text, p_user uuid, p_text text, p_action text)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare cfg jsonb := app.door_settings(p_studio); v_device uuid; v_id uuid; v_secs int;
begin
  -- One opening at a time for each person.
  select o.id into v_id from public.device_operations o
  where o.studio_id = p_studio and o.operation = 'open_door' and o.payload->>'user' = p_user::text and o.created_at > now() - interval '15 seconds'
    and coalesce(o.payload->>'action', 'in') = coalesce(p_action, 'in')
  order by o.created_at desc limit 1;
  if v_id is not null then return v_id; end if;
  select d.id into v_device from public.biometric_devices d
  where d.studio_id = p_studio and d.active and (cfg->>'device_id' is null or d.id::text = cfg->>'device_id')
  order by d.last_seen_at desc nulls last limit 1;
  if v_device is null then return null; end if;
  v_secs := least(greatest(coalesce((cfg->>'open_seconds')::int, 5), 1), 30);
  insert into public.device_operations (studio_id, device_id, operation, status, payload)
  values (p_studio, v_device, 'open_door', 'queued', jsonb_build_object('user', p_user, 'name', p_name, 'kind', p_kind, 'action', coalesce(p_action, 'in'),
    'command', coalesce(nullif(cfg->>'command', ''), 'CONTROL DEVICE 010101' || lpad(v_secs::text, 2, '0'))))
  returning id into v_id;
  perform app.door_screen(p_studio, coalesce(p_text, 'Welcome, ' || split_part(trim(coalesce(p_name, '')), ' ', 1) || '!'), v_device);
  return v_id;
end $$;
revoke all on function app.door_open_say(uuid, text, text, uuid, text, text) from public, anon, authenticated;
create or replace function app.door_open(p_studio uuid, p_name text, p_kind text, p_user uuid)
returns uuid language sql volatile security definer set search_path = '' as $$
  select app.door_open_say(p_studio, p_name, p_kind, p_user, null, 'in');
$$;
revoke all on function app.door_open(uuid, text, text, uuid) from public, anon, authenticated;

-- Scanned at the door, signed in: check in and open, or (part 54) check out and open on the way out.
create or replace function public.door_check_in(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.door_studio(p->>'code'); cfg jsonb; v_staff uuid; st public.staff; m public.members; v_today date;
  v_att uuid; v_at timestamptz; v_op uuid; v_dist numeric; v_missing text[]; v_name text; v_kind text; v_time jsonb; v_req uuid; v_detail text;
  v_dir text := lower(coalesce(p->>'dir', '')); va public.attendance; v_auto int; v_since interval; v_mins int; v_first text;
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
    -- Leaving (part 54): the same QR at the exit checks them out and opens the door.
    if v_att is not null and v_at < now() - interval '10 minutes' and v_dir <> 'in' then
      update public.staff_attendance set check_out = now() where id = v_att;
      v_mins := greatest(1, round(extract(epoch from now() - v_at) / 60))::int;
      v_op := app.door_open_say(v_studio, st.full_name, 'staff', (select auth.uid()), 'See you, ' || split_part(trim(st.full_name), ' ', 1) || '!', 'out');
      return jsonb_build_object('ok', true, 'action', 'out', 'name', st.full_name, 'kind', 'staff', 'checked_in_at', v_at,
        'checked_out_at', now(), 'minutes', v_mins, 'op', v_op, 'door', v_op is not null);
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
    -- Leaving (part 54): the same QR is at the exit. Inside today (checked in by the QR, a finger or the desk) → check out
    -- and open the door. Leaving is never held up by the plan, the details or the start time: nobody is kept in.
    --   * a scan within 10 minutes of coming in is the same entry (the door was slow): it opens again below;
    --   * inside longer than the auto check-out time, or closed by it while still training: the phone asks
    --     "Coming in or leaving?" (dir = 'in' or 'out' is the answer).
    v_auto := app.auto_checkout_minutes(v_studio);
    select x.* into va from public.attendance x
    where x.member_id = m.id and x.date = v_today and x.status = 'present'
      and (x.check_out is null
           or (x.check_in > now() - interval '4 hours'
               and (x.check_out_source = 'auto'
                    or (x.check_out_source is null and v_auto > 0 and x.check_out = x.check_in + make_interval(mins => v_auto)))))
    order by x.check_in desc limit 1;
    if va.id is not null and v_dir <> 'in' then
      v_since := now() - coalesce(va.door_in_at, va.check_in);
      if v_since >= interval '10 minutes' or v_dir = 'out' then
        if v_dir <> 'out' and (va.check_out is not null or (v_auto > 0 and v_since >= make_interval(mins => v_auto)) or v_since >= interval '4 hours') then
          return jsonb_build_object('ok', false, 'reason', 'which', 'checked_in_at', va.check_in,
            'message', 'Coming in or leaving? You checked in at ' || to_char(va.check_in at time zone 'Asia/Kolkata', 'FMHH12:MI AM') || '.');
        end if;
        update public.attendance set check_out = now(), check_out_source = 'qr' where id = va.id;
        v_mins := greatest(1, round(extract(epoch from now() - va.check_in) / 60))::int;
        v_op := app.door_open_say(v_studio, m.full_name, 'member', (select auth.uid()), 'See you, ' || v_first || '! ' || v_mins || ' min today.', 'out');
        return jsonb_build_object('ok', true, 'action', 'out', 'name', m.full_name, 'kind', 'member', 'checked_in_at', va.check_in,
          'checked_out_at', now(), 'minutes', v_mins, 'op', v_op, 'door', v_op is not null);
      end if;
    end if;
    -- Just checked out by the QR: a second scan within 90 seconds is the same exit (the door was slow); back within
    -- 15 minutes (forgot something) the door opens and the visit carries on, whatever their start time.
    if v_dir <> 'in' then
      select x.* into va from public.attendance x
      where x.member_id = m.id and x.date = v_today and x.status = 'present' and x.check_out_source = 'qr' and x.check_out > now() - interval '15 minutes'
      order by x.check_out desc limit 1;
      if va.id is not null and (va.check_out > now() - interval '90 seconds' or v_dir = 'out') then
        v_op := app.door_open_say(v_studio, m.full_name, 'member', (select auth.uid()), 'See you, ' || v_first || '!', 'out');
        return jsonb_build_object('ok', true, 'action', 'out', 'name', m.full_name, 'kind', 'member', 'checked_in_at', va.check_in,
          'checked_out_at', va.check_out, 'minutes', greatest(1, round(extract(epoch from va.check_out - va.check_in) / 60))::int, 'op', v_op, 'door', v_op is not null);
      end if;
      if va.id is not null and app.member_has_access(m.id) then
        update public.attendance set check_out = null, check_out_source = null, door_in_at = now() where id = va.id;
        v_op := app.door_open_say(v_studio, m.full_name, 'member', (select auth.uid()), 'Welcome back, ' || v_first || '!', 'back');
        return jsonb_build_object('ok', true, 'action', 'back', 'name', m.full_name, 'kind', 'member', 'checked_in_at', va.check_in, 'op', v_op, 'door', v_op is not null);
      end if;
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
