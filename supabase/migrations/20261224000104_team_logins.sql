-- Part 85: team logins, staff times, and the door.
-- 1. The owner sets a staff member's or trainer's password: a confirmed login at once (no email link that never
--    arrives), the same login for their staff and trainer records, and their mobile number works for signing in.
-- 2. Signing in with a mobile number finds a login made with an email (staff, or clients who joined by email).
-- 3. Forgot password says when someone on file has no login yet, and who sets it up.
-- 4. A check-in time entered by hand corrects the time already there (one visit), instead of adding a second visit.

-- 1 ------------------------------------------------------------------------------------------------------------------
create or replace function public.staff_set_password(p_staff uuid, p_password text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare s public.staff; v_user uuid; v_email text; v_key text;
begin
  select * into s from public.staff where id = p_staff and deleted_at is null;
  if s.id is null then raise exception 'Staff not found'; end if;
  v_key := case when s.role = 'coach' then 'trainers' else 'staff_accounts' end;
  if not (app.is_owner(s.studio_id) or app.can(s.studio_id, v_key, 'edit') or app.can(s.studio_id, v_key, 'add')) then
    raise exception 'Only the owner (or someone allowed to edit the team) can set a password.';
  end if;
  perform app.check_password(p_password);
  v_user := s.user_id;
  -- Their other record (a trainer who is also on the staff) may have the login already.
  if v_user is null then
    select o.user_id into v_user from public.staff o
    where o.studio_id = s.studio_id and o.deleted_at is null and o.user_id is not null and o.id <> s.id
      and ((nullif(trim(s.email), '') is not null and lower(trim(o.email)) = lower(trim(s.email)))
           or (app.login_email(s.phone) is not null and app.same_phone(o.phone, s.phone)))
    order by o.created_at limit 1;
  end if;
  if v_user is null and nullif(trim(s.email), '') is not null then
    select u.id into v_user from auth.users u where lower(u.email) = lower(trim(s.email)) limit 1;
  end if;
  if v_user is null and app.login_email(s.phone) is not null then
    select u.id into v_user from auth.users u where lower(u.email) = app.login_email(s.phone) limit 1;
  end if;
  if v_user is null then
    v_email := coalesce(nullif(lower(trim(s.email)), ''), app.login_email(s.phone));
    if v_email is null then raise exception 'Add their email or 10-digit mobile number first: that is their login.'; end if;
    v_user := app.make_auth_user(v_email, trim(s.first_name || ' ' || coalesce(s.last_name, '')), s.phone);
  end if;
  if s.user_id is null and exists (select 1 from public.staff x where x.studio_id = s.studio_id and x.user_id = v_user and x.role = s.role and x.id <> s.id) then
    raise exception 'This login already belongs to another % here.', case when s.role = 'coach' then 'trainer' else 'staff account' end;
  end if;
  perform app.set_login_password(v_user, p_password);
  if app.auth_column('users', 'email_confirmed_at') then
    execute 'update auth.users set email_confirmed_at = coalesce(email_confirmed_at, now()) where id = $1' using v_user;
  end if;
  update public.staff set user_id = v_user where id = s.id and user_id is null;
  -- The same person's other records with no login (one per kind: staff, trainer).
  update public.staff o set user_id = v_user
  where o.studio_id = s.studio_id and o.deleted_at is null and o.user_id is null and o.id <> s.id
    and ((nullif(trim(s.email), '') is not null and lower(trim(o.email)) = lower(trim(s.email)))
         or (app.login_email(s.phone) is not null and app.same_phone(o.phone, s.phone)))
    and not exists (select 1 from public.staff x where x.studio_id = s.studio_id and x.user_id = v_user and x.role = o.role);
  select email into v_email from auth.users where id = v_user;
  return jsonb_build_object('login', v_email,
    'mobile', case when app.login_email(s.phone) is not null then right(app.digits(s.phone), 10) end);
end $$;
revoke all on function public.staff_set_password(uuid, text) from public, anon;
grant execute on function public.staff_set_password(uuid, text) to authenticated;

-- Logins the owner made for the team before this were left waiting for an email link (Supabase's mail reaches only
-- the project's own team): they work now.
do $$ begin
  if app.auth_column('users', 'email_confirmed_at') then
    execute 'update auth.users u set email_confirmed_at = now() where u.email_confirmed_at is null
             and exists (select 1 from public.staff s where s.user_id = u.id and s.deleted_at is null)';
  end if;
end $$;
-- And a person's second record (staff and trainer) shares the login the first has.
update public.staff o set user_id = f.user_id
from public.staff f
where o.user_id is null and o.deleted_at is null and f.user_id is not null and f.deleted_at is null and f.id <> o.id
  and f.studio_id = o.studio_id and f.role <> o.role
  and ((nullif(trim(o.email), '') is not null and lower(trim(f.email)) = lower(trim(o.email)))
       or (app.login_email(o.phone) is not null and app.same_phone(f.phone, o.phone)))
  and not exists (select 1 from public.staff x where x.studio_id = o.studio_id and x.user_id = f.user_id and x.role = o.role);

-- 2 ------------------------------------------------------------------------------------------------------------------
-- A mobile number whose login is an email: the password is checked here, and only then is the login's email given,
-- so a mobile number alone never tells anyone an email. Ten tries per number per 15 minutes.
create table if not exists app.login_tries (key text not null, at timestamptz not null default now());
create index if not exists login_tries_key_idx on app.login_tries (key, at);
revoke all on app.login_tries from public, anon, authenticated;

create or replace function public.login_for_mobile(p_login text, p_password text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare v_mobile text := app.mobile10(p_login); v_ext text := app.ext_schema('pgcrypto'); r record; v_ok boolean;
begin
  if v_mobile is null or coalesce(p_password, '') = '' or v_ext is null then return null; end if;
  delete from app.login_tries where at < now() - interval '1 day';
  if (select count(*) from app.login_tries where key = v_mobile and at > now() - interval '15 minutes') >= 10 then
    raise exception 'Too many tries with this mobile number. Wait 15 minutes, or use Forgot password.';
  end if;
  insert into app.login_tries (key) values (v_mobile);
  for r in
    select u.id, u.email, u.encrypted_password from auth.users u
    where u.id in (select st.user_id from public.staff st where st.user_id is not null and st.deleted_at is null and st.active and app.same_phone(st.phone, v_mobile)
                   union
                   select m.user_id from public.members m where m.user_id is not null and m.deleted_at is null and app.same_phone(m.phone, v_mobile))
      and lower(coalesce(u.email, '')) <> coalesce(app.login_email(v_mobile), '')
      and coalesce(u.encrypted_password, '') like '$2%'
  loop
    execute format('select %I.crypt($1, $2) = $2', v_ext) into v_ok using p_password, r.encrypted_password;
    if v_ok then
      delete from app.login_tries where key = v_mobile;
      return r.email;
    end if;
  end loop;
  return null;
end $$;
revoke all on function public.login_for_mobile(text, text) from public;
grant execute on function public.login_for_mobile(text, text) to anon, authenticated;

-- 3 ------------------------------------------------------------------------------------------------------------------
create or replace function public.password_reset_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_in text := trim(coalesce(p->>'login', '')); v_mobile text := app.mobile10(v_in); v_email text; v_user uuid; v_studio uuid;
  v_phone text; v_mail text; v_sent jsonb := '[]'::jsonb; v_token uuid; r jsonb;
begin
  if v_mobile is not null then
    select id into v_user from auth.users where lower(email) = app.login_email(v_mobile) limit 1;
    if v_user is null then
      select s.user_id into v_user from public.staff s where s.user_id is not null and s.active and app.same_phone(s.phone, v_mobile) limit 1;
    end if;
    if v_user is null then
      select m.user_id into v_user from public.members m where m.user_id is not null and m.deleted_at is null and app.same_phone(m.phone, v_mobile)
      order by m.created_at limit 1;
    end if;
    v_phone := v_mobile;
  else
    v_email := nullif(lower(v_in), '');
    if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Enter your mobile number or email.'; end if;
    select id into v_user from auth.users where lower(email) = v_email limit 1;
    v_mail := v_email;
  end if;
  if v_user is null then
    -- On file, but no login yet: say who sets it up.
    if exists (select 1 from public.staff s where s.deleted_at is null and s.active
               and ((v_mobile is not null and app.same_phone(s.phone, v_mobile)) or (v_email is not null and lower(s.email) = v_email))) then
      raise exception 'Your login isn''t set up yet. Ask the owner to set your password (Staff or Trainers › Edit › Password), then sign in with your mobile number or email.';
    end if;
    if exists (select 1 from public.members m where m.deleted_at is null
               and ((v_mobile is not null and app.same_phone(m.phone, v_mobile)) or (v_email is not null and lower(m.email) = v_email))) then
      raise exception 'This mobile number or email has no app login yet. Ask the front desk to send your login link.';
    end if;
    raise exception 'No account uses this mobile number or email. Check it, or ask the front desk.';
  end if;
  -- The studio, and the other way to reach them.
  select s.studio_id, coalesce(v_phone, app.mobile10(s.phone)), coalesce(v_mail, nullif(lower(s.email), ''))
    into v_studio, v_phone, v_mail from public.staff s where s.user_id = v_user and s.active limit 1;
  if v_studio is null then
    select m.studio_id, coalesce(v_phone, app.mobile10(m.phone)), coalesce(v_mail, nullif(lower(m.email), ''))
      into v_studio, v_phone, v_mail from public.members m where m.user_id = v_user and m.deleted_at is null order by m.created_at limit 1;
  end if;
  if v_studio is null then select id into v_studio from public.studios where active order by created_at limit 1; end if;
  if v_mail like '%@mobile.shaanfitness.com' then v_mail := null; end if;
  -- One code, on every way that works.
  if v_phone is not null and app.channel_ready(v_studio, 'whatsapp') then
    r := app.otp_issue(v_studio, 'reset', 'whatsapp', v_phone, v_user);
    if (r->>'sent')::boolean then v_token := (r->>'token')::uuid; v_sent := v_sent || jsonb_build_array('WhatsApp ' || (r->>'to')); end if;
  end if;
  if v_token is null and v_mail is not null and app.channel_ready(v_studio, 'email') then
    r := app.otp_issue(v_studio, 'reset', 'email', v_mail, v_user);
    if (r->>'sent')::boolean then v_token := (r->>'token')::uuid; v_sent := v_sent || jsonb_build_array('email ' || (r->>'to')); end if;
  end if;
  if v_token is null then
    -- Nothing connected yet: Supabase's own reset email for a real email address, else the front desk.
    return jsonb_build_object('sent', false, 'email_link', v_email is not null and v_email not like '%@mobile.shaanfitness.com');
  end if;
  return jsonb_build_object('sent', true, 'token', v_token, 'to', v_sent);
end $$;
revoke all on function public.password_reset_start(jsonb) from public;
grant execute on function public.password_reset_start(jsonb) to anon, authenticated;

-- 4 ------------------------------------------------------------------------------------------------------------------
-- A time entered by hand that overlaps a visit already there (the desk tapped Check In when she arrived later than
-- she came) corrects that visit: the earlier check-in, and the later check-out (or still in).
create or replace function public.staff_add_time(p_staff uuid, p_in timestamptz, p_out timestamptz)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.staff; v_id uuid; v_tz text; v_date date; a public.staff_attendance;
begin
  select * into s from public.staff where id = p_staff and deleted_at is null;
  if s.id is null then raise exception 'Staff not found'; end if;
  perform app.require(s.studio_id, case when s.role = 'coach' then 'trainers' else 'staff_accounts' end, 'view', 'mark attendance');
  if p_in is null then raise exception 'Enter the check in date and time'; end if;
  if p_out is not null and p_out < p_in then raise exception 'Check out is before check in'; end if;
  if p_in > now() + interval '5 minutes' then raise exception 'Check in can''t be in the future'; end if;
  select st.timezone into v_tz from public.studios st where st.id = s.studio_id;
  v_date := (p_in at time zone coalesce(v_tz, 'Asia/Kolkata'))::date;
  -- The visit this time overlaps, if any (a visit still open runs until now).
  select * into a from public.staff_attendance x
  where x.staff_id = s.id and x.date = v_date
    and x.check_in <= coalesce(p_out, greatest(now(), p_in)) and coalesce(x.check_out, greatest(now(), p_in)) >= p_in
  order by x.check_in limit 1;
  if a.id is not null then
    update public.staff_attendance set
      check_in = least(a.check_in, p_in),
      check_out = case when p_out is null then null when a.check_out is null then p_out else greatest(a.check_out, p_out) end,
      source = 'manual', marked_by = coalesce(app.my_staff_id(s.studio_id), marked_by)
    where id = a.id;
    -- Any other visit inside the corrected one is the same visit.
    delete from public.staff_attendance x where x.staff_id = s.id and x.date = v_date and x.id <> a.id
      and x.check_in >= least(a.check_in, p_in) and (p_out is null or coalesce(x.check_out, x.check_in) <= greatest(coalesce(a.check_out, p_out), p_out));
    return a.id;
  end if;
  insert into public.staff_attendance (studio_id, staff_id, date, check_in, check_out, source, marked_by)
  values (s.studio_id, s.id, v_date, p_in, p_out, 'manual', app.my_staff_id(s.studio_id))
  returning id into v_id;
  return v_id;
end $$;

-- Two visits open at once on the same day (a time entered by hand, then the desk's Check In, or the other way) are
-- one visit from the earlier time.
delete from public.staff_attendance x
using public.staff_attendance e
where x.staff_id = e.staff_id and x.date = e.date and x.id <> e.id
  and x.check_out is null and e.check_out is null and (e.check_in, e.id) < (x.check_in, x.id);

-- 5 ------------------------------------------------------------------------------------------------------------------
-- The door: this device opens only with AC_UNLOCK (tested 5 Dec; "CONTROL DEVICE 010101xx" gets an OK and the lock
-- stays shut), so that is the command when none is set, and a door still set to CONTROL DEVICE moves to it.
update public.studios s set settings = jsonb_set(s.settings, '{door,command}', '"AC_UNLOCK"')
where s.settings ? 'door' and (coalesce(trim(s.settings->'door'->>'command'), '') = '' or s.settings->'door'->>'command' ilike 'CONTROL DEVICE%');

do $do$
declare v_def text;
begin
  select pg_get_functiondef('app.door_open_say(uuid, text, text, uuid, text, text)'::regprocedure) into v_def;
  if v_def like '%''CONTROL DEVICE 010101'' || lpad(v_secs::text, 2, ''0'')%' then
    execute replace(v_def, '''CONTROL DEVICE 010101'' || lpad(v_secs::text, 2, ''0'')', '''AC_UNLOCK''');
  end if;
end $do$;

-- The phone asks how the door is doing every second or two. No answer from the device after 18 seconds (it's off,
-- without internet, or busy), or the device refused: the front desk's bell says so once, to open the door for them.
drop function if exists public.door_status(uuid);
create function public.door_status(p_op uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare o public.device_operations; d public.biometric_devices; v_member uuid; v_seen int; v_why text;
begin
  select * into o from public.device_operations x
  where x.id = p_op and x.operation = 'open_door' and x.payload->>'user' = (select auth.uid())::text;
  if o.id is null then return null; end if;
  select * into d from public.biometric_devices where id = o.device_id;
  v_seen := case when d.last_seen_at is null then null else greatest(0, extract(epoch from now() - d.last_seen_at))::int end;
  if not coalesce((o.payload->>'desk_told')::boolean, false)
     and ((o.status in ('queued', 'sent') and o.created_at < now() - interval '18 seconds') or (o.status = 'failed' and o.return_code is not null)) then
    update public.device_operations set payload = payload || '{"desk_told": true}'::jsonb where id = o.id;
    select m.id into v_member from public.members m
    where m.user_id = (o.payload->>'user')::uuid and m.studio_id = o.studio_id and m.deleted_at is null order by m.created_at limit 1;
    v_why := case
      when o.status = 'failed' then 'The door device refused the command (code ' || o.return_code || ').'
      when v_seen is null or v_seen > 60 then 'The door device hasn''t checked in since '
        || coalesce(to_char(d.last_seen_at at time zone 'Asia/Kolkata', 'FMHH12:MI AM, DD Mon'), 'it was added')
        || ': it''s off or without internet (check its power, network cable or Wi-Fi, and the router).'
      when o.status = 'sent' then 'The device collected the command but didn''t answer.'
      else 'The device is online but didn''t collect the command.' end;
    perform app.add_alert(o.studio_id, 'door', v_member,
      'Open the door for ' || coalesce(nullif(split_part(trim(coalesce(o.payload->>'name', '')), ' ', 1), ''), 'a client') || ': it didn''t open',
      v_why || ' Open it from Biometric Manager › Door QR, or at the door.', '/centers/biometric', o.id);
  end if;
  return jsonb_build_object('status', o.status, 'result', o.result, 'return_code', o.return_code, 'device_seen', v_seen);
end $$;
revoke all on function public.door_status(uuid) from public, anon;
grant execute on function public.door_status(uuid) to authenticated;
