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
