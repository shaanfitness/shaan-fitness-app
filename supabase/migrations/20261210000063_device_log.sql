-- Shaan Fitness · part 49: the device's own log.
--
-- * The device already reports what happens on it (ZKTeco/eSSL OPLOG lines): the exit button, the door sensor, alarms,
--   the menu being opened, settings changed, restored or reset, the time set, power on and off, enrolments. The app
--   threw these away; now it keeps them, so Biometric Manager can show whether the device sees the exit button at all
--   and whether anyone changed its settings, and when.
-- * Reset OP Stamp makes the device send its stored log again, so the history before this update comes in too.

create table if not exists public.device_events (
  id bigserial primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  device_id uuid not null references public.biometric_devices(id) on delete cascade,
  code int not null,
  admin text not null default '',              -- the device admin's code when an admin did it, else empty
  at timestamptz not null,
  objs text[] not null default '{}',
  created_at timestamptz not null default now(),
  unique (device_id, code, at, admin)
);
create index if not exists device_events_device_at on public.device_events (device_id, at desc);
alter table public.device_events enable row level security;
drop policy if exists device_events_read on public.device_events;
create policy device_events_read on public.device_events for select to authenticated using (app.is_desk(studio_id));
revoke all on public.device_events from anon, authenticated;
grant select on public.device_events to authenticated;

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
      elsif v_line like 'OPLOG %' then
        -- OPLOG code \t admin \t time \t obj1..obj4: the exit button, the door, the menu, settings and enrolments.
        v_f := string_to_array(regexp_replace(v_line, '^OPLOG ', ''), E'\t');
        continue when coalesce(array_length(v_f, 1), 0) < 3 or trim(v_f[1]) !~ '^\d{1,4}$';
        begin
          v_at := (trim(v_f[3]))::timestamp at time zone v_tz;
        exception when others then continue;
        end;
        continue when v_at > now() + interval '1 day' or v_at < now() - interval '2 years';
        insert into public.device_events (studio_id, device_id, code, admin, at, objs)
        values (d.studio_id, d.id, trim(v_f[1])::int, case when trim(coalesce(v_f[2], '')) in ('', '0') then '' else left(trim(v_f[2]), 24) end, v_at,
                array_remove(array[nullif(trim(coalesce(v_f[4], '')), ''), nullif(trim(coalesce(v_f[5], '')), ''),
                                   nullif(trim(coalesce(v_f[6], '')), ''), nullif(trim(coalesce(v_f[7], '')), '')], null))
        on conflict do nothing;
      end if;
    end loop;
    if p_stamp is not null then update public.biometric_devices set op_stamp = left(p_stamp, 40) where id = d.id; end if;
  end if;      -- photos and other tables: accepted, not kept
  return 'OK: ' || v_n;
end $$;

-- The log for Biometric Manager, newest first, with the admin's name when the device knows it.
create or replace function public.device_log(p_device uuid, p_limit int default 200)
returns table (id bigint, code int, admin text, admin_name text, at timestamptz, objs text[])
language sql stable security definer set search_path = '' as $$
  select e.id, e.code, nullif(e.admin, ''), u.name, e.at, e.objs
  from public.device_events e
  join public.biometric_devices d on d.id = e.device_id
  left join public.device_users u on u.device_id = e.device_id and e.admin <> '' and u.pin = e.admin
  where e.device_id = p_device and app.is_desk(d.studio_id)
  order by e.at desc, e.id desc
  limit least(greatest(coalesce(p_limit, 200), 1), 1000);
$$;
revoke all on function public.device_log(uuid, int) from public, anon;
grant execute on function public.device_log(uuid, int) to authenticated;

-- When the device last reported the exit button, and the menu or settings being changed.
create or replace function public.device_log_summary(p_device uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'events', count(*),
    'first', min(e.at),
    'exit_last', max(e.at) filter (where e.code = 53),
    'exit_7d', count(*) filter (where e.code = 53 and e.at > now() - interval '7 days'),
    'door_last', max(e.at) filter (where e.code in (54, 29)),
    'settings_last', max(e.at) filter (where e.code in (4, 5, 22, 25, 27, 28, 56, 108, 116)),
    'reset_last', max(e.at) filter (where e.code in (22, 56, 116)))
  from public.device_events e join public.biometric_devices d on d.id = e.device_id
  where e.device_id = p_device and app.is_desk(d.studio_id);
$$;
revoke all on function public.device_log_summary(uuid) from public, anon;
grant execute on function public.device_log_summary(uuid) to authenticated;
