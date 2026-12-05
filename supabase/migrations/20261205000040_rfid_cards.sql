-- Shaan Fitness · part 27: RFID cards on the eSSL device (5 Dec 2026).
--
-- * A client's card number is kept on their profile (members.rfid): given at the desk with Add User / Re-Add User, or
--   swiped in at the device itself (User Mgt), which the device then reports. Numbers are kept as the device keeps them:
--   digits, no leading zeros. One card, one client.
-- * Taking the card off the profile takes it off the device at the next Re-Add / Unblock.
-- * A punch with the card checks the client in like a fingerprint (the device sends the same code); the punch list
--   says how they punched (finger, card, face, password).
-- * Members with only a card can be blocked when their plan ends: the card is kept, so they come back when they renew.

-- Card numbers: digits only, without leading zeros.
create or replace function app.card_no(p text)
returns text language sql immutable set search_path = '' as $$
  select nullif(ltrim(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '0'), '');
$$;
grant execute on function app.card_no(text) to authenticated, service_role;

-- One card, one client.
create or replace function app.member_card_check()
returns trigger language plpgsql set search_path = '' as $$
declare v_other text;
begin
  new.rfid := app.card_no(new.rfid);
  if new.rfid is not null and new.rfid is distinct from app.card_no(old.rfid) then
    if length(new.rfid) > 20 then raise exception 'A card number has at most 20 digits'; end if;
    select coalesce(m.full_name, m.first_name) into v_other from public.members m
    where m.studio_id = new.studio_id and m.id <> new.id and m.deleted_at is null and app.card_no(m.rfid) = new.rfid limit 1;
    if v_other is not null then raise exception 'Card % is already given to %. Take it off their profile first.', new.rfid, v_other; end if;
  end if;
  return new;
end $$;
drop trigger if exists members_card on public.members;
create trigger members_card before update of rfid on public.members for each row execute function app.member_card_check();

-- A card given with Add User / Re-Add User is kept on the client.
create or replace function app.device_command_card()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.rfid := app.card_no(new.rfid);
  if new.rfid is not null and new.member_id is not null then
    update public.members set rfid = new.rfid where id = new.member_id and studio_id = new.studio_id and app.card_no(rfid) is distinct from new.rfid;
  end if;
  return new;
end $$;
drop trigger if exists device_commands_card on public.device_commands;
create trigger device_commands_card before insert on public.device_commands for each row execute function app.device_command_card();

-- A card swiped in at the device comes to the client's profile by itself. The device is right about who holds a card.
create or replace function app.device_user_card()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_card text := app.card_no(new.card); v_member uuid;
begin
  if v_card is null then return null; end if;
  if tg_op = 'UPDATE' and v_card is not distinct from app.card_no(old.card) then return null; end if;
  select m.id into v_member from public.members m
  where m.studio_id = new.studio_id and m.deleted_at is null and app.device_pin(m) = new.pin order by m.created_at desc limit 1;
  if v_member is null then return null; end if;
  update public.members set rfid = null where studio_id = new.studio_id and id <> v_member and app.card_no(rfid) = v_card;
  update public.members set rfid = v_card where id = v_member and app.card_no(rfid) is distinct from v_card;
  return null;
exception when others then
  return null;   -- never stop the device's upload over a card
end $$;
drop trigger if exists device_users_card on public.device_users;
create trigger device_users_card after insert or update of card on public.device_users for each row execute function app.device_user_card();

-- Cards the device already reported, onto the clients who have none yet.
do $$
declare u record;
begin
  for u in select distinct on (m.id) m.id, app.card_no(du.card) as card from public.device_users du
           join public.members m on m.studio_id = du.studio_id and m.deleted_at is null and app.device_pin(m) = du.pin
           where app.card_no(du.card) is not null and app.card_no(m.rfid) is null order by m.id, du.updated_at desc loop
    begin
      update public.members set rfid = u.card where id = u.id;
    exception when others then null;
    end;
  end loop;
end $$;

create or replace function app.device_command_lines(d public.biometric_devices, c public.device_commands)
returns text[] language plpgsql stable security definer set search_path = '' as $$
declare
  v_pin text := nullif(trim(c.biometric_code), '');
  v_name text; v_card text; v_mcard text; u public.device_users; v_lines text[] := '{}'; f record; v_legacy boolean := d.command_style = 'legacy';
  v_user text;
begin
  if v_pin is null then return '{}'; end if;
  select app.device_name(coalesce(m.full_name, m.first_name)), m.rfid into v_name, v_mcard from public.members m where m.id = c.member_id;
  if v_name is null then select app.device_name(s.first_name || ' ' || coalesce(s.last_name, '')) into v_name from public.staff s where s.id = c.staff_id; end if;
  select * into u from public.device_users where device_id = d.id and pin = v_pin;
  -- The card: the one given with this command, else the client's card (none if the desk took it off), else (team) the device's.
  v_card := coalesce(app.card_no(c.rfid), app.card_no(v_mcard), case when c.member_id is null then app.card_no(u.card) end, '');
  v_user := case when v_legacy
    then format(E'DATA USER PIN=%s\tName=%s\tPri=0\tPasswd=\tCard=%s\tGrp=1\tTZ=0000000000000000', v_pin, coalesce(v_name, ''), v_card)
    else format(E'DATA UPDATE USERINFO PIN=%s\tName=%s\tPri=0\tPasswd=\tCard=%s\tGrp=1\tTZ=0000000000000000\tVerify=0\tViceCard=', v_pin, coalesce(v_name, ''), v_card) end;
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

create or replace function app.device_access_check(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare d public.biometric_devices; v_n int := 0; v_k int; v_month date := date_trunc('month', app.today(p_studio))::date;
begin
  for d in select * from public.biometric_devices where studio_id = p_studio and active and expiry_rule and last_seen_at is not null loop
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code)
    select p_studio, d.id, m.id, 'block', u.pin
    from public.device_users u join public.members m on m.studio_id = p_studio and m.deleted_at is null and app.device_pin(m) = u.pin
    where u.device_id = d.id and u.on_device and not u.blocked and (u.fingers <> '{}' or app.card_no(coalesce(m.rfid, u.card)) is not null)
      and exists (select 1 from public.attendance a where a.member_id = m.id and a.date >= v_month)
      and not app.member_has_access(m.id)
      and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'));
    get diagnostics v_k = row_count; v_n := v_n + v_k;
    insert into public.device_commands (studio_id, device_id, member_id, command, biometric_code)
    select p_studio, d.id, m.id, 'unblock', u.pin
    from public.device_users u join public.members m on m.studio_id = p_studio and m.deleted_at is null and app.device_pin(m) = u.pin
    where u.device_id = d.id and u.blocked and app.member_has_access(m.id)
      and not exists (select 1 from public.device_commands q where q.device_id = d.id and q.member_id = m.id and q.status in ('queued', 'sent'));
    get diagnostics v_k = row_count; v_n := v_n + v_k;
  end loop;
  return v_n;
end $$;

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

create or replace function public.device_summary(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'device_id', d.id,
    'users', (select count(*) from public.device_users u where u.device_id = d.id and u.on_device),
    'with_fingers', (select count(*) from public.device_users u where u.device_id = d.id and u.fingers <> '{}'),
    'with_cards', (select count(*) from public.device_users u where u.device_id = d.id and u.on_device and app.card_no(u.card) is not null),
    'blocked', (select count(*) from public.device_users u where u.device_id = d.id and u.blocked),
    'punches_today', (select count(*) from public.device_punches p where p.device_id = d.id
                        and (p.punched_at at time zone coalesce((select st.timezone from public.studios st where st.id = d.studio_id), 'Asia/Kolkata'))::date = app.today(d.studio_id)),
    'waiting', (select count(*) from public.device_commands c where c.device_id = d.id and c.status in ('queued', 'sent'))
  )), '[]') from public.biometric_devices d where d.studio_id = p_studio;
$$;

-- How each punch was made (the device's verify type): 1 finger, 4 card, 15 face, 0 or 3 password, 25 palm.
create or replace view public.device_punch_list with (security_invoker = true) as
select p.id, p.studio_id, p.device_id, p.pin, p.punched_at, p.result, p.member_id, p.staff_id,
       m.full_name as member_name, coalesce(m.member_code, m.enquiry_code) as client_code, nullif(trim(st.first_name || ' ' || coalesce(st.last_name, '')), '') as staff_name,
       p.verify, case p.verify when 1 then 'finger' when 4 then 'card' when 15 then 'face' when 0 then 'password' when 3 then 'password' when 25 then 'palm' end as method
from public.device_punches p
left join public.members m on m.id = p.member_id
left join public.staff st on st.id = p.staff_id;
grant select on public.device_punch_list to authenticated, service_role;
