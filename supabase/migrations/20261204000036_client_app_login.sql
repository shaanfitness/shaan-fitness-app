-- Shaan Fitness · part 23: the client's app login from online booking, and "Website Enrolled".
--
-- * A client who pays online gets an app login straight away: their name, mobile number and email are already on their
--   record, and the login is their mobile number (kept as <10 digits>@mobile.shaanfitness.com, which the sign-in page
--   fills in from the number). It reaches only their own record, never a team member's, even on a team member's number.
-- * The receipt then asks them to choose a password (for 30 days after paying, once). After that they sign in with
--   their mobile number and password, and stay signed in until they sign out.
-- * The front desk can make a set-password link for any client with a mobile number (new password, or first time for
--   members who joined at the desk or came from YDL). It works once, for 3 days.
-- * Online receipts that came through no team member's link are signed "Website Enrolled".
-- Logins are written to Supabase's own login tables the way Supabase writes them (bcrypt password, email identity).
-- If those tables can't be written here, paying still works; the receipt says the front desk will set up the login.

create table if not exists app.client_logins (
  user_id uuid primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  login_email text not null,
  made_by text not null default 'booking' check (made_by in ('booking', 'desk')),
  booking_id uuid references public.online_bookings(id) on delete set null,
  password_set_at timestamptz,
  link_hash text,
  link_until timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists client_logins_member on app.client_logins (member_id);
revoke all on app.client_logins from public, anon, authenticated;

-- The login for a mobile number: 10 digits starting 6-9.
create or replace function app.login_email(p_phone text)
returns text language sql immutable set search_path = '' as $$
  select case when right(app.digits(p_phone), 10) ~ '^[6-9][0-9]{9}$' then right(app.digits(p_phone), 10) || '@mobile.shaanfitness.com' end;
$$;

create or replace function app.auth_column(p_table text, p_col text)
returns boolean language sql stable set search_path = '' as $$
  select exists (select 1 from pg_catalog.pg_attribute a where a.attrelid = to_regclass('auth.' || p_table)
                 and a.attname = p_col and a.attnum > 0 and not a.attisdropped and a.attgenerated = '');
$$;

create or replace function app.hash_password(p text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare s text := app.ext_schema('pgcrypto'); v text;
begin
  if s is null then raise exception 'pgcrypto is not installed'; end if;
  execute format('select %I.crypt($1, %I.gen_salt(''bf'', 10))', s, s) into v using p;
  return v;
end $$;
revoke all on function app.hash_password(text) from public, anon, authenticated;

create or replace function app.check_password(p text)
returns void language plpgsql immutable set search_path = '' as $$
begin
  if p is null or length(p) < 8 then raise exception 'Use at least 8 characters for your password.'; end if;
  if length(p) > 72 then raise exception 'Use at most 72 characters for your password.'; end if;
end $$;

-- A Supabase login with a confirmed email and no password yet (an empty password never signs in).
create or replace function app.make_auth_user(p_email text, p_name text, p_phone text)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid(); cols text[] := '{}'; vals text[] := '{}'; c text;
  v_meta jsonb := jsonb_build_object('full_name', p_name, 'phone', p_phone, 'signup', 'booking', 'email_verified', true);
  v_ident jsonb;
begin
  for c in select unnest(array['id', 'instance_id', 'aud', 'role', 'email', 'encrypted_password', 'email_confirmed_at',
                               'raw_app_meta_data', 'raw_user_meta_data', 'created_at', 'updated_at', 'confirmation_token',
                               'recovery_token', 'email_change_token_new', 'email_change', 'email_change_token_current',
                               'phone_change', 'phone_change_token', 'reauthentication_token', 'phone_confirmed_at']) loop
    if app.auth_column('users', c) then
      cols := cols || c;
      vals := vals || case c
        when 'id' then '$1' when 'email' then '$2' when 'raw_user_meta_data' then '$3'
        when 'instance_id' then '''00000000-0000-0000-0000-000000000000''::uuid'
        when 'aud' then '''authenticated''' when 'role' then '''authenticated'''
        when 'email_confirmed_at' then 'now()' when 'created_at' then 'now()' when 'updated_at' then 'now()'
        when 'phone_confirmed_at' then 'null'
        when 'raw_app_meta_data' then '''{"provider": "email", "providers": ["email"]}''::jsonb'
        else '''''' end;
    end if;
  end loop;
  execute format('insert into auth.users (%s) values (%s)', array_to_string(array(select quote_ident(x) from unnest(cols) x), ', '),
                 array_to_string(vals, ', ')) using v_id, p_email, v_meta;

  if to_regclass('auth.identities') is not null then
    v_ident := jsonb_build_object('sub', v_id::text, 'email', p_email, 'email_verified', true, 'phone_verified', false);
    cols := '{}'; vals := '{}';
    for c in select unnest(array['id', 'provider_id', 'user_id', 'identity_data', 'provider', 'last_sign_in_at', 'created_at', 'updated_at']) loop
      if app.auth_column('identities', c) then
        cols := cols || c;
        vals := vals || case c
          when 'id' then case when (select a.atttypid from pg_catalog.pg_attribute a where a.attrelid = 'auth.identities'::regclass and a.attname = 'id')
                                = 'uuid'::regtype then 'gen_random_uuid()' else '$1::text' end
          when 'provider_id' then '$1::text' when 'user_id' then '$1' when 'identity_data' then '$2'
          when 'provider' then '''email''' else 'now()' end;
      end if;
    end loop;
    execute format('insert into auth.identities (%s) values (%s)', array_to_string(array(select quote_ident(x) from unnest(cols) x), ', '),
                   array_to_string(vals, ', ')) using v_id, v_ident;
  end if;
  return v_id;
end $$;
revoke all on function app.make_auth_user(text, text, text) from public, anon, authenticated;

create or replace function app.set_login_password(p_user uuid, p_password text)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app.check_password(p_password);
  update auth.users set encrypted_password = app.hash_password(p_password) where id = p_user;
  if app.auth_column('users', 'updated_at') then execute 'update auth.users set updated_at = now() where id = $1' using p_user; end if;
  update app.client_logins set password_set_at = now(), link_hash = null, link_until = null where user_id = p_user;
end $$;
revoke all on function app.set_login_password(uuid, text) from public, anon, authenticated;

-- The client's login, made if they have none: their mobile number. Returns the login, or null when there can't be one
-- (no 10-digit mobile number, or that login already belongs to another client of the studio).
create or replace function app.make_client_login(p_member uuid, p_by text, p_booking uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; v_email text; v_user uuid;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null then return null; end if;
  if m.user_id is not null then return m.user_id; end if;
  v_email := app.login_email(m.phone);
  if v_email is null then return null; end if;
  select id into v_user from auth.users where lower(email) = v_email limit 1;
  if v_user is null then
    v_user := app.make_auth_user(v_email, m.full_name, right(app.digits(m.phone), 10));
  end if;
  if exists (select 1 from public.members x where x.user_id = v_user and x.studio_id = m.studio_id and x.deleted_at is null and x.id <> m.id) then
    return null;
  end if;
  update public.members set user_id = v_user where id = m.id and user_id is null;
  insert into app.client_logins (user_id, studio_id, member_id, login_email, made_by, booking_id)
  values (v_user, m.studio_id, m.id, v_email, p_by, p_booking)
  on conflict (user_id) do update set member_id = excluded.member_id;
  return v_user;
end $$;
revoke all on function app.make_client_login(uuid, text, uuid) from public, anon, authenticated;

-- 'none' (no login), 'new' (made, no password yet), 'ready' (signs in); by 'mobile' or by their own 'email'.
create or replace function app.login_state(p_member uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case
    when m.user_id is null then jsonb_build_object('state', 'none', 'by', 'mobile')
    when cl.user_id is null then jsonb_build_object('state', 'ready', 'by', 'email')
    when cl.password_set_at is null then jsonb_build_object('state', 'new', 'by', 'mobile')
    else jsonb_build_object('state', 'ready', 'by', 'mobile') end
  from public.members m left join app.client_logins cl on cl.user_id = m.user_id
  where m.id = p_member;
$$;

create or replace function app.mobile_login(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.login_state(p_member)->>'by') = 'mobile', false);
$$;

-- Paid online: the login is made straight away (paying never fails because of it).
create or replace function app.booking_make_login()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'paid' and old.status is distinct from 'paid' and new.member_id is not null then
    begin
      perform app.make_client_login(new.member_id, 'booking', new.id);
    exception when others then
      raise warning 'Shaan Fitness: could not make the app login for booking %: %', new.id, sqlerrm;
    end;
  end if;
  return null;
end $$;
drop trigger if exists booking_make_login on public.online_bookings;
create trigger booking_make_login after update of status on public.online_bookings
  for each row execute function app.booking_make_login();

-- From the receipt: choose the password, once, within 30 days of paying. Returns the login to sign in with.
create or replace function public.booking_set_password(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; v_user uuid; cl app.client_logins;
begin
  select * into b from public.online_bookings where token = p->>'token' and length(coalesce(p->>'token', '')) >= 24;
  if b.id is null or b.status <> 'paid' or b.member_id is null then raise exception 'This receipt was not found.'; end if;
  if b.paid_at < now() - interval '30 days' then
    raise exception 'This receipt is more than 30 days old. Ask the front desk for a password link.';
  end if;
  perform app.check_password(p->>'password');
  begin
    v_user := app.make_client_login(b.member_id, 'booking', b.id);
  exception when others then
    raise warning 'Shaan Fitness: could not make the app login for booking %: %', b.id, sqlerrm;
    v_user := null;
  end;
  if v_user is null then raise exception 'We couldn''t set up your app login here. The front desk will send you a password link.'; end if;
  select * into cl from app.client_logins where user_id = v_user;
  if cl.user_id is null then raise exception 'You already have a login: sign in with your email.'; end if;
  if cl.password_set_at is not null then raise exception 'Your password is already set: sign in with your mobile number.'; end if;
  perform app.set_login_password(v_user, p->>'password');
  return jsonb_build_object('email', cl.login_email);
end $$;
revoke all on function public.booking_set_password(jsonb) from public;
grant execute on function public.booking_set_password(jsonb) to anon, authenticated;

-- Front desk: the client's app login, and a set-password link (works once, for 3 days).
create or replace function public.client_login(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members; cl app.client_logins;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the front desk can see app logins'; end if;
  select * into cl from app.client_logins where user_id = m.user_id;
  return app.login_state(m.id) || jsonb_build_object(
    'mobile', right(app.digits(m.phone), 10), 'can_link', app.login_email(m.phone) is not null or cl.user_id is not null,
    'password_set_at', cl.password_set_at, 'link_until', case when cl.link_until > now() then cl.link_until end);
end $$;
revoke all on function public.client_login(uuid) from public, anon;
grant execute on function public.client_login(uuid) to authenticated;

create or replace function public.client_login_link(p_member uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; v_user uuid; cl app.client_logins; v_token text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the front desk can make password links'; end if;
  if m.user_id is null and app.login_email(m.phone) is null then raise exception 'Add a 10-digit mobile number to this client first.'; end if;
  begin
    v_user := app.make_client_login(m.id, 'desk', null);
  exception when others then
    raise exception 'Couldn''t make the app login: %', sqlerrm;
  end;
  if v_user is null then raise exception 'Another client already uses this mobile number''s login.'; end if;
  select * into cl from app.client_logins where user_id = v_user;
  if cl.user_id is null then raise exception 'This client signs in with their own email. They can use "Forgot password" on the sign-in page.'; end if;
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  update app.client_logins set link_hash = encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), link_until = now() + interval '3 days'
  where user_id = v_user;
  return jsonb_build_object('token', v_token, 'mobile', right(app.digits(m.phone), 10), 'name', coalesce(m.first_name, m.full_name),
                            'password_set', cl.password_set_at is not null);
end $$;
revoke all on function public.client_login_link(uuid) from public, anon;
grant execute on function public.client_login_link(uuid) to authenticated;

-- The set-password page: who the link is for (first name, mobile in part), and choosing the password.
create or replace function public.login_link_check(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('name', coalesce(m.first_name, split_part(m.full_name, ' ', 1)),
                            'mobile', left(right(app.digits(m.phone), 10), 2) || repeat('•', 6) || right(app.digits(m.phone), 2))
  from app.client_logins cl join public.members m on m.id = cl.member_id
  where length(coalesce(p_token, '')) >= 48 and cl.link_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') and cl.link_until > now();
$$;
revoke all on function public.login_link_check(text) from public;
grant execute on function public.login_link_check(text) to anon, authenticated;

create or replace function public.login_link_set_password(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare cl app.client_logins;
begin
  select * into cl from app.client_logins
  where length(coalesce(p->>'token', '')) >= 48 and link_hash = encode(sha256(convert_to(p->>'token', 'UTF8')), 'hex') and link_until > now();
  if cl.user_id is null then raise exception 'This link has expired or was already used. Ask the front desk for a new one.'; end if;
  perform app.set_login_password(cl.user_id, p->>'password');
  return jsonb_build_object('email', cl.login_email);
end $$;
revoke all on function public.login_link_set_password(jsonb) from public;
grant execute on function public.login_link_set_password(jsonb) to anon, authenticated;

create or replace function public.booking_receipt(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'status', b.status, 'token', b.token, 'name', b.name,
    'phone', left(b.phone, 2) || repeat('•', 6) || right(b.phone, 2), 'email', b.email,
    'program', b.program, 'program_name', b.program_name, 'term', b.term, 'term_label', b.term_label, 'slot_text', b.slot_text, 'plan', b.plan,
    'start_date', b.start_date, 'end_date', b.end_date, 'amount', b.amount, 'general_price', b.general_price, 'founding', b.founding,
    'hold_until', b.hold_until, 'paid_at', b.paid_at, 'receipt_no', b.receipt_no, 'invoice_no', b.invoice_no,
    'member_code', (select m.member_code from public.members m where m.id = b.member_id),
    'payment_ref', b.rzp_payment_id, 'method', b.rzp_method, 'created_at', b.created_at,
    -- Who signs the receipt: the team member whose link or QR the client came through, else "Website Enrolled".
    'signed_by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website Enrolled'),
    -- Whether the receipt has gone out on WhatsApp and by email, and whether those are connected at all.
    'sent', jsonb_build_object(
      'whatsapp', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'whatsapp'
                     and m.dedupe_key = 'bill:' || b.subscription_id order by m.created_at desc limit 1),
      'email', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'email'
                  and m.dedupe_key = 'online:' || b.id order by m.created_at desc limit 1)),
    'channels', app.channel_state(b.studio_id),
    -- The client's app login: made when they paid; the receipt asks them to choose a password (for 30 days).
    'login', case when b.status = 'paid' and b.member_id is not null
      then app.login_state(b.member_id) || jsonb_build_object('can_set', b.paid_at > now() - interval '30 days') end,
    'studio', jsonb_build_object('name', st.name, 'branch', st.branch_name,
      'address', concat_ws(', ', nullif(st.street1, ''), nullif(st.street2, ''), nullif(st.locality, ''), nullif(st.city, ''), nullif(st.state, ''), nullif(st.pincode, '')),
      'phone', coalesce(nullif(st.settings->'website'->>'phone', ''), st.mobile), 'email', st.email, 'gstin', st.settings->'gst'->>'number'))
  from public.online_bookings b join public.studios st on st.id = b.studio_id
  where b.token = p_token and length(p_token) >= 24;
$$;

create or replace function app.receipt_email_html(p_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare b public.online_bookings; v_url text; v_rows text := ''; r text[];
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null then return null; end if;
  v_url := (app.app_links(b.studio_id)->>'site') || '/booking/receipt/' || b.token;
  foreach r slice 1 in array array[
      array['Receipt', coalesce(b.receipt_no, '-')],
      array['Paid', 'Rs. ' || to_char(round(b.amount), 'FM99,99,99,999') || coalesce(' by ' || nullif(upper(b.rzp_method), ''), ' online')],
      array['Plan', b.program_name || ' · ' || b.term_label],
      array['Time', b.slot_text],
      array['Starts', to_char(b.start_date, 'FMDy, FMDD Mon YYYY')],
      array['Ends', to_char(b.end_date, 'FMDD Mon YYYY')],
      array['Signed by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website Enrolled')]] loop
    v_rows := v_rows || '<tr><td style="padding:9px 12px 9px 0;color:#5A607A;font-size:14px;width:84px;vertical-align:top;border-bottom:1px solid #E3E6EF">'
      || app.html_escape(r[1]) || '</td><td style="padding:9px 0;font-size:15px;font-weight:bold;border-bottom:1px solid #E3E6EF">' || app.html_escape(r[2]) || '</td></tr>';
  end loop;
  return app.email_html(b.studio_id, 'Payment received. Welcome, ' || split_part(b.name, ' ', 1) || '!',
    '<p style="margin:0 0 18px;font-size:15px;line-height:1.6">Thank you for joining. Here is your receipt. We will call you to confirm your first session; please arrive 10 minutes early on your start date.</p>'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' || v_rows || '</table>'
    || case when app.mobile_login(b.member_id) then
         '<p style="margin:18px 0 0;font-size:15px;line-height:1.6">Your Shaan Fitness app account is ready. Open your receipt and '
         || 'create your password, then sign in with your mobile number to see your plan, receipts and purchase history.</p>' else '' end
    || app.app_links_html(b.studio_id),
    'View and download your receipt', v_url);
end $$;

-- Who signs a printed bill or receipt. The bill page reads names through the caller's own access, and a client can't
-- see the team's records, so it asks here: the client themself or the team.
create or replace function public.bill_signer(p_kind text, p_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v_member uuid; v_studio uuid; v_staff uuid; v_online boolean;
begin
  if p_kind = 'receipt' then
    select p.member_id, p.studio_id, p.added_by, (p.mode = 'RazorPay' or coalesce(p.note, '') ilike 'Paid online%')
      into v_member, v_studio, v_staff, v_online from public.payments p where p.id = p_id;
  else
    select s.member_id, s.studio_id, s.bill_rep_id, coalesce(s.note, '') ilike 'Booked online%'
      into v_member, v_studio, v_staff, v_online from public.subscriptions s where s.id = p_id;
  end if;
  if v_studio is null then return null; end if;
  if not (app.is_staff(v_studio) or exists (select 1 from public.members m where m.id = v_member and m.user_id = (select auth.uid()))) then
    return null;
  end if;
  return coalesce((select st.full_name from public.staff st where st.id = v_staff), case when v_online then 'Website Enrolled' end);
end $$;
revoke all on function public.bill_signer(text, uuid) from public, anon;
grant execute on function public.bill_signer(text, uuid) to authenticated;

-- Whether logins can be made on this database (owner's check after pasting this file).
do $$ begin
  if not has_table_privilege(current_user, 'auth.users', 'insert') or not has_table_privilege(current_user, 'auth.users', 'update') then
    raise warning 'Shaan Fitness: this database user can''t write logins (auth.users); clients'' app logins will need the front desk.';
  end if;
end $$;
