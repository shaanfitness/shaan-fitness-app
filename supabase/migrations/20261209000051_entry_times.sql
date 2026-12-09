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
