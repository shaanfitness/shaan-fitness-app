-- Shaan Fitness · database update (up to 20261205000042_meta_test_recorded)
-- Paste everything into Supabase → SQL Editor → New query, then click Run.
-- Safe to run more than once: parts the database already has are skipped.
begin;

do $guard$ begin
  if to_regclass('app.schema_migrations') is null then raise exception 'This database is not set up yet. Run setup-all.sql instead.'; end if;
  if not exists (select 1 from app.schema_migrations where version = '20261203000034_release_unpaid_seat') then
    raise exception 'This update needs % first. Ask Claude for the right update file.', '20261203000034_release_unpaid_seat'; end if;
end $guard$;

-- ===== 20261204000035_receipt_signature =====
do $bu20261204000035$ begin
  if exists (select 1 from app.schema_migrations where version = '20261204000035_receipt_signature') then raise notice 'already has 20261204000035_receipt_signature'; return; end if;
  execute $u20261204000035$
-- Online booking, part 22: who signs the receipt, team booking links, and whether the receipt went out.
--
-- Every receipt names who authorised it. Online, that is "Website", unless the client came through a team member's
-- own booking link or QR (www.shaanfitness.com/…?ref=<their code>): then it is that team member, who also becomes
-- the bill's sales rep and the receipt's "added by", as for a sale they make at the desk. Each team member has a
-- short code for their links (their first name, made unique), shown with a QR on their Settings page, and all of
-- them on Online booking for the owner and front desk. The receipt page also says whether the receipt has gone out
-- on WhatsApp and by email.

alter table public.staff add column if not exists ref_code text;
alter table public.online_bookings add column if not exists staff_id uuid references public.staff(id) on delete set null;

-- A team member's link code: their first name in small letters (letters and digits only), with a number when
-- another team member in the studio already has it.
create or replace function app.staff_ref_code(p_studio uuid, p_first text, p_except uuid default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v_base text := left(nullif(regexp_replace(lower(coalesce(p_first, '')), '[^a-z0-9]', '', 'g'), ''), 16); v_code text; n int := 1;
begin
  v_base := coalesce(v_base, 'team');
  v_code := v_base;
  while exists (select 1 from public.staff s where s.studio_id = p_studio and lower(s.ref_code) = v_code and s.id is distinct from p_except) loop
    n := n + 1;
    v_code := v_base || n;
  end loop;
  return v_code;
end $$;

create or replace function app.staff_fill_ref_code()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.ref_code is null or btrim(new.ref_code) = '' then
    new.ref_code := app.staff_ref_code(new.studio_id, new.first_name, new.id);
  else
    new.ref_code := lower(regexp_replace(new.ref_code, '[^A-Za-z0-9-]', '', 'g'));
  end if;
  return new;
end $$;
drop trigger if exists staff_fill_ref_code on public.staff;
create trigger staff_fill_ref_code before insert or update of ref_code on public.staff
  for each row execute function app.staff_fill_ref_code();

do $$
declare r record;
begin
  for r in select id, studio_id, first_name from public.staff where ref_code is null order by created_at loop
    update public.staff set ref_code = app.staff_ref_code(r.studio_id, r.first_name, r.id) where id = r.id;
  end loop;
end $$;
create unique index if not exists staff_ref_code_uq on public.staff (studio_id, lower(ref_code)) where ref_code is not null;

create or replace function app.clean_source(p jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(p) = 'object' then nullif(jsonb_strip_nulls(jsonb_build_object(
    'utm_source', left(nullif(regexp_replace(lower(trim(p->>'utm_source')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_medium', left(nullif(regexp_replace(lower(trim(p->>'utm_medium')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_campaign', left(nullif(regexp_replace(trim(p->>'utm_campaign'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_content', left(nullif(regexp_replace(trim(p->>'utm_content'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_term', left(nullif(regexp_replace(trim(p->>'utm_term'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'gclid', case when nullif(p->>'gclid', '') is not null then true end,
    'fbclid', case when nullif(p->>'fbclid', '') is not null then true end,
    'ref', left(nullif(regexp_replace(lower(trim(p->>'ref')), '[^a-z0-9.-]', '', 'g'), ''), 80),
    'staff', left(nullif(regexp_replace(lower(trim(p->>'staff')), '[^a-z0-9-]', '', 'g'), ''), 24),
    'landing', left(nullif(regexp_replace(trim(p->>'landing'), '[^A-Za-z0-9/._-]', '', 'g'), ''), 80))), '{}'::jsonb) end;
$$;

-- The team member a booking came through (their link's code, kept with the visitor's source).
create or replace function app.booking_take_staff()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.staff_id is null and nullif(new.source->>'staff', '') is not null then
    select s.id into new.staff_id from public.staff s
    where s.studio_id = new.studio_id and s.active and lower(s.ref_code) = lower(new.source->>'staff') limit 1;
  end if;
  return new;
end $$;
drop trigger if exists booking_take_staff on public.online_bookings;
create trigger booking_take_staff before insert on public.online_bookings
  for each row execute function app.booking_take_staff();

-- Paid through a team member's link: the sale is theirs, as at the desk (bill's sales rep, receipt's added by).
create or replace function app.booking_credit_staff()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'paid' and old.status is distinct from 'paid' and new.staff_id is not null then
    update public.subscriptions set bill_rep_id = new.staff_id, client_rep_id = coalesce(client_rep_id, new.staff_id)
    where id = new.subscription_id and bill_rep_id is null;
    update public.payments set added_by = new.staff_id, bill_rep_id = coalesce(bill_rep_id, new.staff_id)
    where id = new.payment_id and added_by is null;
  end if;
  return null;
end $$;
drop trigger if exists booking_credit_staff on public.online_bookings;
create trigger booking_credit_staff after update of status on public.online_bookings
  for each row execute function app.booking_credit_staff();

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
    -- Who signs the receipt: the team member whose link or QR the client came through, else the website.
    'signed_by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website'),
    -- Whether the receipt has gone out on WhatsApp and by email, and whether those are connected at all.
    'sent', jsonb_build_object(
      'whatsapp', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'whatsapp'
                     and m.dedupe_key = 'bill:' || b.subscription_id order by m.created_at desc limit 1),
      'email', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'email'
                  and m.dedupe_key = 'online:' || b.id order by m.created_at desc limit 1)),
    'channels', app.channel_state(b.studio_id),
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
      array['Signed by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website')]] loop
    v_rows := v_rows || '<tr><td style="padding:9px 12px 9px 0;color:#5A607A;font-size:14px;width:84px;vertical-align:top;border-bottom:1px solid #E3E6EF">'
      || app.html_escape(r[1]) || '</td><td style="padding:9px 0;font-size:15px;font-weight:bold;border-bottom:1px solid #E3E6EF">' || app.html_escape(r[2]) || '</td></tr>';
  end loop;
  return app.email_html(b.studio_id, 'Payment received. Welcome, ' || split_part(b.name, ' ', 1) || '!',
    '<p style="margin:0 0 18px;font-size:15px;line-height:1.6">Thank you for joining. Here is your receipt. We will call you to confirm your first session; please arrive 10 minutes early on your start date.</p>'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' || v_rows || '</table>'
    || app.app_links_html(b.studio_id),
    'View and download your receipt', v_url);
end $$;

-- Booking links: the signed-in team member's own, or (owner and front desk) every active team member's.
create or replace function public.staff_booking_links(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.my_staff_id(p_studio);
begin
  if v_me is null then raise exception 'Only the team can see booking links'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name, 'role', s.role, 'code', s.ref_code, 'me', s.id = v_me)
                     order by s.id = v_me desc, s.first_name)
    from public.staff s
    where s.studio_id = p_studio and s.active and s.ref_code is not null and (s.id = v_me or app.is_desk(p_studio))), '[]'::jsonb);
end $$;

revoke all on function public.staff_booking_links(uuid) from public, anon;
grant execute on function public.staff_booking_links(uuid) to authenticated;
$u20261204000035$;
  insert into app.schema_migrations (version) values ('20261204000035_receipt_signature');
end $bu20261204000035$;

-- ===== 20261204000036_client_app_login =====
do $bu20261204000036$ begin
  if exists (select 1 from app.schema_migrations where version = '20261204000036_client_app_login') then raise notice 'already has 20261204000036_client_app_login'; return; end if;
  execute $u20261204000036$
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
$u20261204000036$;
  insert into app.schema_migrations (version) values ('20261204000036_client_app_login');
end $bu20261204000036$;

-- ===== 20261204000037_client_access =====
do $bu20261204000037$ begin
  if exists (select 1 from app.schema_migrations where version = '20261204000037_client_access') then raise notice 'already has 20261204000037_client_access'; return; end if;
  execute $u20261204000037$
-- Shaan Fitness · part 24: the receipt in the app, the front desk sets passwords, the gym's WhatsApp linked by QR in the
-- dashboard, codes (OTP) for the mobile number and email, password reset by code, and the client's details.
--
-- * After choosing their password on the receipt, the app opens on that receipt (download, print, or go to the app).
-- * The front desk can set a client's app password (client profile › App login), as well as send a password link.
-- * WhatsApp: the owner links the gym's own WhatsApp number by scanning a QR shown in the dashboard (Green API), as with
--   YDL. Messages go through the website (which only forwards to the WhatsApp services), and straight to the service if
--   the website doesn't answer, as Razorpay's calls do.
-- * Codes: once WhatsApp is connected, a booking needs the mobile number confirmed with a 6-digit code on WhatsApp.
--   The email can be confirmed with a code by email (optional). Codes are never kept in Messages History.
-- * Forgot password: a code on WhatsApp (and by email, when connected), for clients and the team alike. Supabase's own
--   reset email only reaches the Supabase account's team (2 an hour) unless the project has its own mail server.
-- * Clients give their details (photo, date of birth, address, emergency contact) before using the gym (door check-in).

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Messages: the new kinds
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.messages drop constraint if exists messages_source_check;
alter table public.messages add constraint messages_source_check check (source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry',
  'after_expiry', 'irregular', 'enquiry', 'bill', 'paid_balance', 'bulk', 'test', 'single', 'account', 'session', 'door'));

-- A message the website's own features send (always goes, even while YDL sends the other automatic messages).
create or replace function app.queue_site_message(m public.members, p_channel text, p_source text, p_body text,
  p_subject text default null, p_dedupe text default null, p_html text default null, p_after timestamptz default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  v_id := app.queue_message(m, p_channel, p_source, p_body, p_subject, p_dedupe);
  if v_id is not null then
    update public.messages set scope = 'website', html = coalesce(p_html, html), send_after = coalesce(p_after, send_after) where id = v_id;
  end if;
  return v_id;
end $$;
revoke all on function app.queue_site_message(public.members, text, text, text, text, text, text, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. WhatsApp through the website, and the QR to link the gym's number
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.default_whatsapp_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "instance_id": null, "number": null, "send_scope": "website", "api_url": null,
  "birthday": true, "balance_due": true, "on_expiry": true, "before_expiry": true, "after_expiry": true, "irregular": true,
  "on_enquiry": true, "on_bill": true, "on_paid_balance": false,
  "auto_resend": true, "internationalization": true, "customized_bill": true,
  "salutation": "Dear", "before_expiry_days": 3, "after_expiry_days": 7, "irregular_days": 10,
  "birthday_template": "", "irregular_template": "", "enquiry_template": "", "customized_bill_template": "",
  "suffix_bill": "Feel free to contact us in case of any queries.",
  "suffix_before_expiry": "Renew Immediately to continue using the services.",
  "suffix_after_expiry": "Renew Immediately to continue using the services.",
  "suffix_on_expiry": "Renew Immediately to continue using the services.",
  "suffix_balance_due": "Renew Immediately to continue using the services.",
  "suffix_paid_balance": "Thank you for your payment."
}'::jsonb $$;

create or replace function public.save_message_settings(p_studio uuid, p_channel text, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_def jsonb; v_new jsonb; k text;
begin
  perform app.require(p_studio, 'broadcast', 'on', 'change the message settings');
  if p_channel = 'whatsapp' then v_def := app.default_whatsapp_settings();
  elsif p_channel = 'sms' then v_def := app.default_sms_settings();
  else raise exception 'Unknown channel'; end if;
  if ((p ? 'provider') or (p ? 'send_scope') or (p ? 'api_url')) and not app.is_owner(p_studio) then raise exception 'Only the owner can connect a message service'; end if;
  select coalesce(settings->p_channel, '{}'::jsonb) into v_new from public.studios where id = p_studio;
  for k in select jsonb_object_keys(p) loop
    if not (v_def ? k) then raise exception 'Unknown setting: %', k; end if;
    v_new := v_new || jsonb_build_object(k, p->k);
  end loop;
  if p_channel = 'whatsapp' then
    if coalesce(v_new->>'provider', 'none') not in ('none', 'ultramsg', 'greenapi', 'cloud_api') then raise exception 'Unknown WhatsApp service'; end if;
    if coalesce(v_new->>'send_scope', 'website') not in ('website', 'all') then raise exception 'Choose which messages this app sends'; end if;
    if nullif(trim(coalesce(v_new->>'api_url', '')), '') is not null
       and rtrim(trim(v_new->>'api_url'), '/') !~ '^https://([a-z0-9-]+\.)*(green-api|greenapi)\.com$' then
      raise exception 'The API URL is the one Green API shows for the instance, e.g. https://7103.api.greenapi.com';
    end if;
    if coalesce(v_new->>'salutation', 'Dear') not in ('Dear', 'Hello', 'Respected', 'Hi', 'Hey', 'Greetings') then raise exception 'Unknown salutation'; end if;
    if coalesce((v_new->>'before_expiry_days')::int, 3) not between 1 and 60 or coalesce((v_new->>'after_expiry_days')::int, 7) not between 1 and 60
       or coalesce((v_new->>'irregular_days')::int, 10) not between 3 and 90 then
      raise exception 'Days should be between 1 and 60 (irregular: 3 to 90)';
    end if;
  else
    if coalesce(v_new->>'provider', 'none') not in ('none', 'msg91', 'fast2sms', 'textlocal') then raise exception 'Unknown SMS service'; end if;
    if v_new->>'sender_id' is not null and v_new->>'sender_id' !~ '^[A-Za-z]{6}$' then raise exception 'The sender ID (header) is 6 letters, e.g. SHAANF'; end if;
    if jsonb_typeof(coalesce(v_new->'templates', '[]'::jsonb)) <> 'array' then raise exception 'Templates should be a list'; end if;
  end if;
  update public.studios set settings = jsonb_set(settings, array[p_channel], v_new) where id = p_studio;
end $$;

create or replace function app.greenapi_url(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce(nullif(rtrim(trim(coalesce(app.whatsapp_setting(p_studio, 'api_url') #>> '{}', '')), '/'), ''), 'https://api.green-api.com');
$$;

-- One call to a WhatsApp service: through the website (POST /wa/relay, which forwards only to UltraMsg, Green API and
-- Meta), and straight to the service if the website didn't answer. Returns {status, body}.
create or replace function app.wa_http(p_studio uuid, p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 15000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_site text := app.app_links(p_studio)->>'site'; r jsonb; j jsonb;
begin
  if v_site ~ '^https://[A-Za-z0-9.-]+$' then
    begin
      r := app.http_full('POST', v_site || '/wa/relay', '{}', 'application/json',
             jsonb_build_object('method', upper(p_method), 'url', p_url, 'headers', coalesce(p_headers, '{}'::jsonb), 'type', p_type, 'body', p_body)::text,
             least(p_timeout_ms, 15000));
      j := app.try_json(r->>'body');
      if (r->>'status')::int = 200 and j ? 'status' then
        return jsonb_build_object('status', (j->>'status')::int, 'body', left(coalesce(j->>'body', ''), 200000), 'via', 'website');
      end if;
    exception when others then null;
    end;
  end if;
  return app.http_call(p_method, p_url, p_headers, p_type, p_body, p_timeout_ms) || jsonb_build_object('via', 'direct');
end $$;
revoke all on function app.wa_http(uuid, text, text, jsonb, text, text, int) from public, anon, authenticated;

-- Whole answers (a QR picture is longer than the 4,000 characters kept before).
create or replace function app.http_call(p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 10000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare s text := app.ext_schema('http'); v_status int; v_content text;
begin
  if s is null then raise exception 'Sending needs the http extension (Supabase › Database › Extensions › http)'; end if;
  perform set_config('http.timeout_msec', p_timeout_ms::text, true);
  begin execute format('select %I.http_set_curlopt(''CURLOPT_TIMEOUT_MS'', %L)', s, p_timeout_ms::text); exception when others then null; end;
  execute format('select r.status, r.content from %1$I.http(($1::%1$I.http_method, $2, coalesce((select array_agg(%1$I.http_header(h.key, h.value)) '
                 || 'from jsonb_each_text($3) h), array[]::%1$I.http_header[]), $4, $5)::%1$I.http_request) r', s)
    into v_status, v_content
    using upper(p_method), p_url, coalesce(p_headers, '{}'::jsonb), p_type, p_body;
  return jsonb_build_object('status', v_status, 'body', left(coalesce(v_content, ''), 200000));
end $$;

create or replace function app.deliver_whatsapp(x public.messages)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare w jsonb; v_tok text; v_inst text; v_to text := regexp_replace(coalesce(x.to_address, ''), '\D', '', 'g'); r jsonb; j jsonb; v_ok boolean;
begin
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = x.studio_id;
  select value into v_tok from public.studio_secrets where studio_id = x.studio_id and key = 'whatsapp_token';
  v_inst := nullif(trim(coalesce(w->>'instance_id', '')), '');
  if v_tok is null or v_inst is null or coalesce(w->>'provider', 'none') = 'none' then return jsonb_build_object('ok', false, 'wait', true); end if;
  if length(v_to) = 10 then v_to := '91' || v_to; end if;
  if length(v_to) not between 11 and 15 then return jsonb_build_object('ok', false, 'error', 'Not a WhatsApp number: ' || x.to_address); end if;
  if w->>'provider' = 'ultramsg' then
    r := app.wa_http(x.studio_id, 'POST', 'https://api.ultramsg.com/' || v_inst || '/messages/chat', '{}', 'application/x-www-form-urlencoded',
           'token=' || app.urlencode(v_tok) || '&to=' || app.urlencode('+' || v_to) || '&body=' || app.urlencode(x.body), 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and coalesce(j->>'sent', '') = 'true';
    return jsonb_build_object('ok', v_ok, 'id', j->>'id', 'error', case when not v_ok then coalesce(j->>'error', j->>'message', 'UltraMsg ' || (r->>'status') || ': ' || left(r->>'body', 200)) end);
  elsif w->>'provider' = 'greenapi' then
    r := app.wa_http(x.studio_id, 'POST', app.greenapi_url(x.studio_id) || '/waInstance' || v_inst || '/sendMessage/' || v_tok, '{}', 'application/json',
           jsonb_build_object('chatId', v_to || '@c.us', 'message', x.body)::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j->>'idMessage' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j->>'idMessage', 'error', case when not v_ok then coalesce(j->>'message', 'Green API ' || (r->>'status') || ': ' || left(r->>'body', 200)) end);
  elsif w->>'provider' = 'cloud_api' then
    r := app.wa_http(x.studio_id, 'POST', 'https://graph.facebook.com/v21.0/' || v_inst || '/messages', jsonb_build_object('Authorization', 'Bearer ' || v_tok), 'application/json',
           jsonb_build_object('messaging_product', 'whatsapp', 'to', v_to, 'type', 'text', 'text', jsonb_build_object('preview_url', true, 'body', x.body))::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j#>>'{messages,0,id}' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j#>>'{messages,0,id}', 'error', case when not v_ok then coalesce(j#>>'{error,message}', 'Cloud API ' || (r->>'status')) end);
  end if;
  return jsonb_build_object('ok', false, 'wait', true);
end $$;

-- For the owner (QR Manager): is the gym's WhatsApp linked? If not, the QR to scan (Green API), refreshed every few seconds.
create or replace function public.whatsapp_link_status(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare w jsonb; v_tok text; v_inst text; v_base text; r jsonb; j jsonb; v_state text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can link the gym''s WhatsApp'; end if;
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = p_studio;
  select value into v_tok from public.studio_secrets where studio_id = p_studio and key = 'whatsapp_token';
  v_inst := nullif(trim(coalesce(w->>'instance_id', '')), '');
  if coalesce(w->>'provider', 'none') = 'none' or v_inst is null or v_tok is null then
    return jsonb_build_object('state', 'not_set', 'provider', w->>'provider');
  end if;
  if not app.http_ready() then return jsonb_build_object('state', 'error', 'note', 'The database''s http extension is off'); end if;
  if w->>'provider' = 'greenapi' then
    v_base := app.greenapi_url(p_studio) || '/waInstance' || v_inst;
    r := app.wa_http(p_studio, 'GET', v_base || '/getStateInstance/' || v_tok, '{}', null, null, 10000);
    j := app.try_json(r->>'body');
    v_state := j->>'stateInstance';
    if v_state = 'authorized' then return jsonb_build_object('state', 'connected', 'provider', 'greenapi'); end if;
    if v_state is null then
      return jsonb_build_object('state', 'error', 'provider', 'greenapi',
        'note', 'Green API answered ' || coalesce(r->>'status', '?') || '. Check the instance ID, token and API URL.');
    end if;
    if v_state <> 'notAuthorized' then
      return jsonb_build_object('state', 'waiting', 'provider', 'greenapi', 'note', 'Green API says: ' || v_state);
    end if;
    r := app.wa_http(p_studio, 'GET', v_base || '/qr/' || v_tok, '{}', null, null, 15000);
    j := app.try_json(r->>'body');
    if j->>'type' = 'qrCode' then return jsonb_build_object('state', 'qr', 'provider', 'greenapi', 'qr_png', j->>'message'); end if;
    if j->>'type' = 'alreadyLogged' then return jsonb_build_object('state', 'connected', 'provider', 'greenapi'); end if;
    return jsonb_build_object('state', 'waiting', 'provider', 'greenapi', 'note', coalesce(j->>'message', 'The QR is being prepared'));
  elsif w->>'provider' = 'ultramsg' then
    r := app.wa_http(p_studio, 'GET', 'https://api.ultramsg.com/' || v_inst || '/instance/status?token=' || app.urlencode(v_tok), '{}', null, null, 10000);
    j := app.try_json(r->>'body');
    v_state := coalesce(j#>>'{status,accountStatus,status}', j->>'status');
    if v_state in ('authenticated', 'ready', 'connected') then return jsonb_build_object('state', 'connected', 'provider', 'ultramsg'); end if;
    return jsonb_build_object('state', 'elsewhere', 'provider', 'ultramsg', 'note', coalesce('UltraMsg says: ' || v_state, 'UltraMsg answered ' || coalesce(r->>'status', '?')),
                              'url', 'https://user.ultramsg.com/');
  end if;
  return jsonb_build_object('state', 'official', 'provider', w->>'provider');
end $$;
revoke all on function public.whatsapp_link_status(uuid) from public, anon;
grant execute on function public.whatsapp_link_status(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Codes (OTP): 6 digits, 10 minutes, 5 tries; sent straight away and never kept in Messages History
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists app.otp_codes (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  purpose text not null check (purpose in ('booking', 'reset')),
  channel text not null check (channel in ('whatsapp', 'email')),
  address text not null,
  user_id uuid,
  code_hash text not null,
  attempts int not null default 0,
  expires_at timestamptz not null,
  verified_at timestamptz,
  used_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists otp_codes_address on app.otp_codes (address, created_at desc);
revoke all on app.otp_codes from public, anon, authenticated;

create or replace function app.otp_hash(p_id uuid, p_code text)
returns text language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(p_id::text || ':' || coalesce(p_code, ''), 'UTF8')), 'hex');
$$;

create or replace function app.mobile10(p text)
returns text language sql immutable set search_path = '' as $$
  select case when right(app.digits(p), 10) ~ '^[6-9][0-9]{9}$' and length(app.digits(p)) in (10, 11, 12) then right(app.digits(p), 10) end;
$$;

create or replace function app.mask_address(p text)
returns text language sql immutable set search_path = '' as $$
  select case when p ~ '^[0-9]{10}$' then left(p, 2) || repeat('•', 6) || right(p, 2)
              when position('@' in coalesce(p, '')) > 1 then left(p, 1) || repeat('•', greatest(position('@' in p) - 2, 1)) || substr(p, position('@' in p))
              else p end;
$$;

-- Makes a code and sends it now. Returns {sent, token, channel, to} or {sent: false, reason}.
create or replace function app.otp_issue(p_studio uuid, p_purpose text, p_channel text, p_address text, p_user uuid default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid(); v_code text; x public.messages; r jsonb; v_name text;
begin
  if not app.channel_ready(p_studio, p_channel) or not app.http_ready() then
    return jsonb_build_object('sent', false, 'reason', p_channel || '_off');
  end if;
  if (select count(*) from app.otp_codes where address = p_address and created_at > now() - interval '10 minutes') >= 3
     or (select count(*) from app.otp_codes where address = p_address and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Too many codes asked for. Please wait a few minutes and try again.';
  end if;
  if (select count(*) from app.otp_codes where studio_id = p_studio and created_at > now() - interval '1 hour') >= 300 then
    raise exception 'Codes are paused for a few minutes. Please try again soon, or call us.';
  end if;
  v_code := lpad((('x' || substr(md5(gen_random_uuid()::text), 1, 8))::bit(32)::bigint % 1000000)::text, 6, '0');
  select name into v_name from public.studios where id = p_studio;
  insert into app.otp_codes (id, studio_id, purpose, channel, address, user_id, code_hash, expires_at)
  values (v_id, p_studio, p_purpose, p_channel, p_address, p_user, app.otp_hash(v_id, v_code), now() + interval '10 minutes');
  x.id := gen_random_uuid(); x.studio_id := p_studio; x.channel := p_channel; x.to_address := p_address; x.to_name := null;
  x.subject := coalesce(v_name, 'Shaan Fitness') || ' code ' || v_code;
  x.body := v_code || ' is your ' || coalesce(v_name, 'Shaan Fitness') || ' code. It works for 10 minutes. Don''t share it with anyone.';
  x.html := case when p_channel = 'email' then app.email_html(p_studio, 'Your code: ' || v_code,
    '<p style="margin:0;font-size:15px;line-height:1.7">Enter <b style="font-size:22px;letter-spacing:4px">' || v_code
    || '</b> to confirm. It works for 10 minutes. If you didn''t ask for it, ignore this email.</p>') end;
  begin
    r := case p_channel when 'whatsapp' then app.deliver_whatsapp(x) else app.deliver_email(x) end;
  exception when others then r := jsonb_build_object('ok', false, 'error', sqlerrm);
  end;
  if not coalesce((r->>'ok')::boolean, false) then
    delete from app.otp_codes where id = v_id;
    raise exception 'The code couldn''t be sent on %: %', case p_channel when 'whatsapp' then 'WhatsApp' else 'email' end, left(coalesce(r->>'error', 'no answer'), 160);
  end if;
  return jsonb_build_object('sent', true, 'token', v_id, 'channel', p_channel, 'to', app.mask_address(p_address));
end $$;
revoke all on function app.otp_issue(uuid, text, text, text, uuid) from public, anon, authenticated;

-- Whether bookings need the mobile number confirmed: WhatsApp connected, and not turned off (booking setting mobile_otp).
create or replace function app.otp_required(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.channel_ready(p_studio, 'whatsapp') and coalesce((app.booking_settings(p_studio)->>'mobile_otp')::boolean, true);
$$;

create or replace function public.booking_otp_state(p_slug text default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('mobile', app.otp_required(app.booking_studio(p_slug)), 'email', app.channel_ready(app.booking_studio(p_slug), 'email'));
$$;
revoke all on function public.booking_otp_state(text) from public;
grant execute on function public.booking_otp_state(text) to anon, authenticated;

-- Booking: send a code to the mobile number (WhatsApp) or the email.
create or replace function public.otp_send(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); v_channel text := coalesce(p->>'channel', 'whatsapp'); v_to text;
begin
  if v_studio is null then raise exception 'Online booking is closed right now.'; end if;
  if v_channel = 'whatsapp' then
    v_to := app.mobile10(p->>'to');
    if v_to is null then raise exception 'Enter a 10-digit mobile number.'; end if;
  elsif v_channel = 'email' then
    v_to := nullif(lower(trim(coalesce(p->>'to', ''))), '');
    if v_to is null or length(v_to) > 120 or v_to !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Check your email address.'; end if;
  else raise exception 'Unknown channel';
  end if;
  return app.otp_issue(v_studio, 'booking', v_channel, v_to);
end $$;
revoke all on function public.otp_send(jsonb) from public;
grant execute on function public.otp_send(jsonb) to anon, authenticated;

create or replace function app.otp_check(p_token text, p_code text)
returns app.otp_codes language plpgsql volatile security definer set search_path = '' as $$
declare o app.otp_codes;
begin
  begin
    select * into o from app.otp_codes where id = nullif(p_token, '')::uuid for update;
  exception when others then o := null;
  end;
  if o.id is null then raise exception 'Ask for a new code.'; end if;
  if o.used_at is not null or o.expires_at < now() then raise exception 'That code has expired. Ask for a new one.'; end if;
  if o.attempts >= 5 then raise exception 'Too many wrong tries. Ask for a new code.'; end if;
  if app.otp_hash(o.id, trim(coalesce(p_code, ''))) <> o.code_hash then
    update app.otp_codes set attempts = attempts + 1 where id = o.id;
    raise exception 'That code is wrong. Check the latest message and try again.';
  end if;
  update app.otp_codes set verified_at = coalesce(verified_at, now()) where id = o.id returning * into o;
  return o;
end $$;
revoke all on function app.otp_check(text, text) from public, anon, authenticated;

create or replace function public.otp_verify(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare o app.otp_codes;
begin
  o := app.otp_check(p->>'token', p->>'code');
  if o.purpose <> 'booking' then raise exception 'Ask for a new code.'; end if;
  return jsonb_build_object('verified', true, 'token', o.id);
end $$;
revoke all on function public.otp_verify(jsonb) from public;
grant execute on function public.otp_verify(jsonb) to anon, authenticated;

-- Booking: the confirmed code must be for this mobile number, within the last 2 hours.
create or replace function app.otp_require(p_studio uuid, p_phone text, p_proof text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.otp_required(p_studio) then return; end if;
  if not exists (select 1 from app.otp_codes o where o.id::text = coalesce(p_proof, '') and o.purpose = 'booking' and o.channel = 'whatsapp'
                   and o.address = p_phone and o.verified_at > now() - interval '2 hours') then
    raise exception 'Confirm your mobile number with the code we send on WhatsApp.';
  end if;
end $$;
revoke all on function app.otp_require(uuid, text, text) from public, anon, authenticated;

alter table public.members add column if not exists phone_verified_at timestamptz;
alter table public.members add column if not exists email_verified_at timestamptz;

-- Paid or requested: the client's confirmed mobile number and email are marked on their record.
create or replace function app.booking_mark_verified()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.member_id is not null and (old.member_id is distinct from new.member_id or old.status is distinct from new.status) then
    update public.members m set
      phone_verified_at = coalesce(m.phone_verified_at, (select max(o.verified_at) from app.otp_codes o where o.channel = 'whatsapp'
                            and o.address = new.phone and o.verified_at > now() - interval '1 day')),
      email_verified_at = coalesce(m.email_verified_at, (select max(o.verified_at) from app.otp_codes o where o.channel = 'email'
                            and o.address = lower(coalesce(new.email, '')) and o.verified_at > now() - interval '1 day'))
    where m.id = new.member_id;
  end if;
  return null;
end $$;
drop trigger if exists booking_mark_verified on public.online_bookings;
create trigger booking_mark_verified after update of status, member_id on public.online_bookings
  for each row execute function app.booking_mark_verified();

create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text; v_err text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time); end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then
    raise exception '% opens for booking on %.', v_prog->>'name', to_char((v_prog->>'sale_from')::date, 'FMDD Month YYYY');
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  if v_start = app.today(v_studio) and sl.start_time <= app.now_time(v_studio) then
    raise exception 'Sorry, % has already started today. Pick a later time, or start tomorrow.', app.clock_text(sl.start_time);
  end if;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if not coalesce((p->>'agree')::boolean, false) then raise exception 'Please read and accept the membership rules.'; end if;
  -- The mobile number is confirmed with a code on WhatsApp (once WhatsApp is connected); the email only if they chose to.
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
  v_consult := case when jsonb_typeof(p->'consult') = 'object' then p->'consult' else '{}'::jsonb end;
  if length(v_consult::text) > 4000 then v_consult := jsonb_build_object('summary', left(v_consult->>'summary', 600)); end if;
  v_hold := least(greatest(coalesce((cfg->>'hold_minutes')::int, 15), 5), 60);
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  -- One at a time per start time, so two people can't take the last seat together.
  perform pg_advisory_xact_lock(hashtext('booking:' || sl.id::text));
  if (select count(*) from public.online_bookings where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many bookings right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'You have started several bookings in the last hour. Please call or WhatsApp us and we will help.';
  end if;

  -- Pressing Pay again for the same thing gets the same order, also after closing the payment window (which gave the
  -- seat back): the seat is held again if it is still free.
  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and term = v_term->>'code' and start_date = v_start
    and status = 'held' and rzp_order_id is not null and created_at > now() - interval '30 minutes'
  order by created_at desc limit 1;
  if b.id is not null then
    if b.hold_until <= now() + interval '2 minutes' and app.slot_taken(sl.id, v_start, v_end, b.id) >= sl.capacity then
      raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
    end if;
    update public.online_bookings set name = v_name, email = coalesce(v_email, email),
      consult = case when v_consult = '{}'::jsonb then consult else v_consult end,
      hold_until = greatest(hold_until, now() + make_interval(mins => v_hold)) where id = b.id returning * into b;
    return app.booking_pay_payload(b);
  end if;
  -- Their other unpaid holds give their seats back.
  update public.online_bookings set status = 'replaced', hold_until = now()
  where studio_id = v_studio and phone = v_phone and status = 'held';

  if app.slot_taken(sl.id, v_start, v_end) >= sl.capacity then
    raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  end if;
  v_found := app.booking_founding(v_studio, cfg);

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, case when app.slot_list_price(sl.list_prices, v_term) > v_price then app.slot_list_price(sl.list_prices, v_term) end,
    (v_found->>'active')::boolean and v_found->>'program' = v_prog->>'code',
    v_name, v_phone, v_email, v_consult, left(nullif(trim(coalesce(p->>'recommended', '')), ''), 20), left(nullif(trim(coalesce(p->>'page', '')), ''), 80),
    case when app.pay_ready(v_studio) then 'held' else 'requested' end, now() + make_interval(mins => v_hold),
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;

  perform app.track_event(v_studio, b.session, 'pay', b.program, b.amount, b.source);
  if b.status = 'requested' then
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;

  v_order := app.razorpay(v_studio, 'POST', '/orders', jsonb_build_object(
    'amount', round(v_price * 100)::bigint, 'currency', 'INR', 'receipt', 'SF-' || upper(left(replace(b.id::text, '-', ''), 12)),
    'notes', jsonb_build_object('booking', b.id, 'plan', b.program_name || ' ' || b.term_label, 'slot', v_slot_text, 'start', v_start::text)));
  if coalesce((v_order->>'status')::int, 0) not between 200 and 299 or nullif(v_order->'body'->>'id', '') is null then
    -- Payment couldn't start: the booking still comes in, as a request the team calls about.
    v_err := left('Payment did not start: ' || coalesce(v_order->'body'->'error'->>'description', v_order->>'error', 'Razorpay ' || coalesce(v_order->>'status', 'no answer')), 300);
    update public.online_bookings set status = 'requested', hold_until = null, last_error = v_err where id = b.id returning * into b;
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  update public.online_bookings set rzp_order_id = v_order->'body'->>'id' where id = b.id returning * into b;
  return app.booking_pay_payload(b);
end $$;

create or replace function public.booking_request(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_list numeric; v_name text; v_digits text; v_phone text; v_email text; v_why text; v_slot_text text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  elsif not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then v_why := 'presale';
  else raise exception 'This time can be booked and paid for right away.';
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;
  v_list := app.slot_list_price(sl.list_prices, v_term);

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and status = 'requested' and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many requests right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and status = 'requested' and created_at > now() - interval '7 days'
  order by created_at desc limit 1;
  if b.id is not null then
    update public.online_bookings set name = v_name, email = coalesce(v_email, email), term = v_term->>'code', term_label = v_term->>'label',
      start_date = v_start, end_date = v_end, amount = v_price, general_price = case when v_list > v_price then v_list end
    where id = b.id returning * into b;
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and status = 'requested' and created_at > now() - interval '1 day') >= 3 then
    raise exception 'We have your requests. Our team will call you, or WhatsApp us.';
  end if;

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label,
      'request', v_why),
    v_start, v_end, v_price, case when v_list > v_price then v_list end, false,
    v_name, v_phone, v_email, '{}'::jsonb, left(nullif(trim(coalesce(p->>'page', '')), ''), 80), 'requested', null,
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;
  perform app.track_event(v_studio, b.session, 'lead', b.program, b.amount, b.source);
  perform app.booking_lead(b.id, v_why);
  return jsonb_build_object('mode', 'request', 'token', b.token);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Passwords: forgot (a code on WhatsApp and by email), and set by the front desk
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.set_any_password(p_user uuid, p_password text)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app.check_password(p_password);
  update auth.users set encrypted_password = app.hash_password(p_password) where id = p_user;
  if app.auth_column('users', 'updated_at') then execute 'update auth.users set updated_at = now() where id = $1' using p_user; end if;
  update app.client_logins set password_set_at = now(), link_hash = null, link_until = null where user_id = p_user;
end $$;
revoke all on function app.set_any_password(uuid, text) from public, anon, authenticated;

-- Forgot password: whose login it is, and where a code can go (their mobile on WhatsApp, their email).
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
  if v_user is null then raise exception 'No account uses this mobile number or email. Check it, or ask the front desk.'; end if;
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

create or replace function public.password_reset_finish(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare o app.otp_codes; v_email text;
begin
  perform app.check_password(p->>'password');
  o := app.otp_check(p->>'token', p->>'code');
  if o.purpose <> 'reset' or o.user_id is null then raise exception 'Ask for a new code.'; end if;
  perform app.set_any_password(o.user_id, p->>'password');
  update app.otp_codes set used_at = now() where id = o.id;
  select email into v_email from auth.users where id = o.user_id;
  return jsonb_build_object('email', v_email);
end $$;
revoke all on function public.password_reset_finish(jsonb) from public;
grant execute on function public.password_reset_finish(jsonb) to anon, authenticated;

-- The front desk sets a client's app password (clients who sign in with their mobile number only).
create or replace function public.client_set_password(p_member uuid, p_password text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; v_user uuid; cl app.client_logins; v_site text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the front desk can set app passwords'; end if;
  perform app.check_password(p_password);
  if m.user_id is null and app.login_email(m.phone) is null then raise exception 'Add a 10-digit mobile number to this client first.'; end if;
  begin
    v_user := app.make_client_login(m.id, 'desk', null);
  exception when others then
    raise exception 'Couldn''t make the app login: %', sqlerrm;
  end;
  if v_user is null then raise exception 'Another client already uses this mobile number''s login.'; end if;
  select * into cl from app.client_logins where user_id = v_user;
  if cl.user_id is null then raise exception 'This client signs in with their own email. They can use "Forgot password" on the sign-in page.'; end if;
  perform app.set_any_password(v_user, p_password);
  select * into m from public.members where id = m.id;
  v_site := app.app_links(m.studio_id)->>'site';
  -- Tell them where to sign in (never the password itself).
  perform app.queue_site_message(m, 'whatsapp', 'account',
    'Hi ' || coalesce(m.first_name, m.full_name) || ', your Shaan Fitness app is ready.' || E'\n\n'
    || 'Sign in at ' || v_site || '/login with your mobile number and the password the front desk gave you.', null,
    'account:' || v_user || ':' || to_char(now(), 'YYYYMMDDHH24MI'));
  return jsonb_build_object('mobile', right(app.digits(m.phone), 10));
end $$;
revoke all on function public.client_set_password(uuid, text) from public, anon;
grant execute on function public.client_set_password(uuid, text) to authenticated;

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
  return jsonb_build_object('email', cl.login_email, 'payment_id', b.payment_id);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 5. The client's details: needed before using the gym (door check-in), for everyone's safety
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.details_missing(m public.members)
returns text[] language sql stable set search_path = '' as $$
  select array_remove(array[
    case when nullif(trim(coalesce(m.photo_url, '')), '') is null then 'photo' end,
    case when m.date_of_birth is null then 'date_of_birth' end,
    case when m.gender is null then 'gender' end,
    case when nullif(trim(coalesce(m.street1, '')), '') is null or nullif(trim(coalesce(m.city, '')), '') is null
              or coalesce(m.pincode, '') !~ '^[1-9][0-9]{5}$' then 'address' end,
    case when nullif(trim(coalesce(m.emergency_first_name, '')), '') is null or app.mobile10(m.emergency_phone) is null
              or nullif(trim(coalesce(m.emergency_relationship, '')), '') is null then 'emergency' end], null);
$$;

create or replace function app.my_member(p_member uuid default null)
returns public.members language sql stable security definer set search_path = '' as $$
  select m.* from public.members m
  where m.user_id = (select auth.uid()) and m.deleted_at is null and (p_member is null or m.id = p_member)
  order by m.created_at limit 1;
$$;

create or replace function public.my_details(p_member uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member(p_member);
begin
  if m.id is null then return null; end if;
  return jsonb_build_object('member_id', m.id, 'studio_id', m.studio_id, 'first_name', m.first_name, 'last_name', m.last_name,
    'phone', m.phone, 'email', m.email, 'photo_url', m.photo_url, 'date_of_birth', m.date_of_birth, 'gender', m.gender,
    'street1', m.street1, 'street2', m.street2, 'city', m.city, 'state', m.state, 'pincode', m.pincode,
    'emergency_first_name', m.emergency_first_name, 'emergency_last_name', m.emergency_last_name, 'emergency_phone', m.emergency_phone,
    'emergency_relationship', m.emergency_relationship, 'phone_verified', m.phone_verified_at is not null,
    'has_plan', exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null),
    'missing', to_jsonb(app.details_missing(m)));
end $$;
revoke all on function public.my_details(uuid) from public, anon;
grant execute on function public.my_details(uuid) to authenticated;

create or replace function public.save_my_details(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member(nullif(p->>'member_id', '')::uuid); v_dob date; v_photo text; v_em text;
begin
  if m.id is null then raise exception 'Sign in with your own account to add your details'; end if;
  begin v_dob := nullif(p->>'date_of_birth', '')::date; exception when others then v_dob := null; end;
  if v_dob is null or v_dob > current_date - interval '10 years' or v_dob < current_date - interval '100 years' then
    raise exception 'Enter your date of birth.';
  end if;
  if coalesce(p->>'gender', '') not in ('male', 'female', 'other') then raise exception 'Choose your gender.'; end if;
  if length(trim(coalesce(p->>'street1', ''))) not between 3 and 200 then raise exception 'Enter your address.'; end if;
  if length(trim(coalesce(p->>'city', ''))) not between 2 and 80 then raise exception 'Enter your city or town.'; end if;
  if coalesce(trim(p->>'pincode'), '') !~ '^[1-9][0-9]{5}$' then raise exception 'Enter your 6-digit PIN code.'; end if;
  if length(trim(coalesce(p->>'emergency_first_name', ''))) not between 2 and 80 then raise exception 'Enter an emergency contact''s name.'; end if;
  v_em := app.mobile10(p->>'emergency_phone');
  if v_em is null then raise exception 'Enter your emergency contact''s 10-digit mobile number.'; end if;
  if v_em = app.mobile10(m.phone) then raise exception 'The emergency contact needs a different number from yours.'; end if;
  if length(trim(coalesce(p->>'emergency_relationship', ''))) not between 2 and 40 then raise exception 'Say how they are related to you.'; end if;
  v_photo := nullif(trim(coalesce(p->>'photo_url', '')), '');
  if v_photo is not null and v_photo is distinct from m.photo_url and v_photo !~ ('^' || m.studio_id || '/' || m.id || '/selfie-[0-9]+\.jpg$') then
    raise exception 'Take your photo again.';
  end if;
  if coalesce(v_photo, m.photo_url) is null then raise exception 'Add your photo, so the team knows you at the door.'; end if;
  update public.members set
    date_of_birth = v_dob, gender = p->>'gender', street1 = left(trim(p->>'street1'), 200), street2 = left(nullif(trim(coalesce(p->>'street2', '')), ''), 200),
    city = left(trim(p->>'city'), 80), state = left(nullif(trim(coalesce(p->>'state', '')), ''), 80), pincode = trim(p->>'pincode'),
    emergency_first_name = left(trim(p->>'emergency_first_name'), 80), emergency_last_name = left(nullif(trim(coalesce(p->>'emergency_last_name', '')), ''), 80),
    emergency_phone = v_em, emergency_relationship = left(trim(p->>'emergency_relationship'), 40),
    photo_url = coalesce(v_photo, photo_url)
  where id = m.id
  returning * into m;
  return jsonb_build_object('missing', to_jsonb(app.details_missing(m)));
end $$;
revoke all on function public.save_my_details(jsonb) from public, anon;
grant execute on function public.save_my_details(jsonb) to authenticated;

-- The client's own photo: <studio>/<member>/selfie-<time>.jpg in the private member files.
do $$
begin
  if to_regclass('storage.buckets') is null then return; end if;
  execute $p$ drop policy if exists member_files_selfie on storage.objects $p$;
  execute $p$ create policy member_files_selfie on storage.objects for insert to authenticated
    with check (bucket_id = 'member-files' and app.is_self((split_part(name, '/', 2))::uuid) and split_part(name, '/', 3) ~ '^selfie-[0-9]+\.jpg$') $p$;
end $$;
$u20261204000037$;
  insert into app.schema_migrations (version) values ('20261204000037_client_access');
end $bu20261204000037$;

-- ===== 20261204000038_door_qr =====
do $bu20261204000038$ begin
  if exists (select 1 from app.schema_migrations where version = '20261204000038_door_qr') then raise notice 'already has 20261204000038_door_qr'; return; end if;
  execute $u20261204000038$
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
$u20261204000038$;
  insert into app.schema_migrations (version) values ('20261204000038_door_qr');
end $bu20261204000038$;

-- ===== 20261204000039_lengths_and_flexible_prices =====
do $bu20261204000039$ begin
  if exists (select 1 from app.schema_migrations where version = '20261204000039_lengths_and_flexible_prices') then raise notice 'already has 20261204000039_lengths_and_flexible_prices'; return; end if;
  execute $u20261204000039$
-- Shaan Fitness · part 26: plan lengths on sale, shown or hidden; a day pass, a week and flexible lengths, priced by
-- the system like a sales officer.
--
-- * Each plan length is on sale, shown but not sold ("Not available now"), or hidden. 6 and 12 months are shown, not
--   sold, for Day Club, 5AM Club and Evening (the owner, 4 Dec).
-- * Day Club, 5AM Club and Evening also sell a day pass (1 day), a week, and flexible lengths: the client chooses a
--   number of days or months, up to the longest length on sale.
-- * Prices the system sets, from each start time's own prices for the lengths on sale:
--     - a day pass is 22% of 1 month and a week 45% (each program can change both, and a start time can have its own);
--     - any other number of days sits on the line between the two lengths around it, rounded up: a longer plan never
--       costs less in total, never more than the next length up, and never less a day than the next length up (so
--       the standard lengths stay the best value);
--     - prices end in 9 (₹219, ₹949, ₹1,849).
--   The actual price (struck through) is worked out the same way from the actual prices.

create or replace function app.default_booking()
returns jsonb language sql immutable as $$
  select '{
 "enabled": true,
 "key_id": null,
 "hold_minutes": 15,
 "days_ahead": 60,
 "site_url": "https://www.shaanfitness.com",
 "founding": null,
 "programs": [
  {
   "code": "advanced",
   "name": "Advanced Training",
   "family": "coaching",
   "kind": "gym",
   "active": true,
   "format": "Group of about 8, one coach",
   "sale_from": null,
   "start_from": null,
   "summary": "Coached group training at a fixed time, six days a week.",
   "includes": [
    "Six coached sessions a week at your start time",
    "Strength, conditioning and mobility in planned blocks",
    "Your coach corrects every rep",
    "Monthly body-composition check",
    "The Shaan app"
   ],
   "terms": [
    {
     "code": "4w",
     "label": "4 weeks",
     "days": 28,
     "sessions": null,
     "extension_days": 7,
     "price": 4999,
     "general_price": null,
     "steam": "2 shared steam sessions",
     "sale": "on"
    },
    {
     "code": "12w",
     "label": "12 weeks",
     "days": 84,
     "sessions": null,
     "extension_days": 21,
     "price": 13999,
     "general_price": null,
     "steam": "6 shared steam sessions",
     "sale": "on"
    }
   ]
  },
  {
   "code": "elite",
   "name": "Elite Coaching",
   "family": "coaching",
   "kind": "pt",
   "active": true,
   "format": "One coach, two of you, side by side",
   "sale_from": null,
   "start_from": null,
   "summary": "Side-by-side personal training: your coach and a training partner.",
   "includes": [
    "12 sessions with your coach beside you",
    "Your own written plan",
    "A diet plan around the food you eat",
    "Weekly progress check",
    "The Shaan app"
   ],
   "terms": [
    {
     "code": "4w",
     "label": "4 weeks",
     "days": 28,
     "sessions": 12,
     "extension_days": 14,
     "price": 7999,
     "general_price": null,
     "steam": "4 shared steam sessions with your training partner",
     "sale": "on"
    },
    {
     "code": "12w",
     "label": "12 weeks",
     "days": 84,
     "sessions": 36,
     "extension_days": 42,
     "price": 21999,
     "general_price": null,
     "steam": "12 shared steam sessions with your training partner",
     "sale": "on"
    }
   ]
  },
  {
   "code": "vip",
   "name": "VIP Coaching",
   "family": "coaching",
   "kind": "pt",
   "active": true,
   "format": "One coach, only you",
   "sale_from": null,
   "start_from": null,
   "summary": "One-on-one personal training: the coach is yours for every session.",
   "includes": [
    "12 one-on-one sessions",
    "Fully personal programming and form correction",
    "A diet plan and weekly progress reviews",
    "Private steam sessions",
    "The Shaan app"
   ],
   "terms": [
    {
     "code": "4w",
     "label": "4 weeks",
     "days": 28,
     "sessions": 12,
     "extension_days": 14,
     "price": 14999,
     "general_price": null,
     "steam": "8 private steam sessions",
     "sale": "on"
    },
    {
     "code": "12w",
     "label": "12 weeks",
     "days": 84,
     "sessions": 36,
     "extension_days": 42,
     "price": 41999,
     "general_price": null,
     "steam": "24 private steam sessions",
     "sale": "on"
    }
   ]
  },
  {
   "code": "club5am",
   "name": "5AM Club",
   "family": "general",
   "kind": "gym",
   "active": true,
   "format": "45-minute session at 5:00 AM",
   "sale_from": null,
   "start_from": "2027-01-01",
   "summary": "Train before the day starts, with a trainer on the floor.",
   "includes": [
    "Full equipment, cardio, AC and showers",
    "A trainer on the floor",
    "Biometric entry at your start time",
    "Monthly body-composition check"
   ],
   "terms": [
    {
     "code": "1d",
     "label": "1 day",
     "days": 1,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1w",
     "label": "1 week",
     "days": 7,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1m",
     "label": "1 month",
     "days": 28,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 2999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "3m",
     "label": "3 months",
     "days": 84,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 7999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "6m",
     "label": "6 months",
     "days": 168,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 12999,
     "steam": "3 shared steam sessions",
     "sale": "shown"
    },
    {
     "code": "12m",
     "label": "12 months",
     "days": 336,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 20999,
     "steam": "12 shared steam sessions, one a month",
     "sale": "shown"
    }
   ],
   "flexible": true,
   "pricing": {
    "day": 0.22,
    "week": 0.45
   }
  },
  {
   "code": "dayclub",
   "name": "Day Club",
   "family": "general",
   "kind": "gym",
   "active": true,
   "format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM",
   "sale_from": null,
   "start_from": null,
   "summary": "Not a crowded gym. A coached studio, at a daytime price.",
   "includes": [
    "Full equipment, cardio, AC and showers",
    "A trainer on the floor",
    "Biometric entry at your start time",
    "Monthly progress check-in"
   ],
   "terms": [
    {
     "code": "1d",
     "label": "1 day",
     "days": 1,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1w",
     "label": "1 week",
     "days": 7,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1m",
     "label": "1 month",
     "days": 28,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 2999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "3m",
     "label": "3 months",
     "days": 84,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 7999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "6m",
     "label": "6 months",
     "days": 168,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 12999,
     "steam": "3 shared steam sessions",
     "sale": "shown"
    },
    {
     "code": "12m",
     "label": "12 months",
     "days": 336,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 20999,
     "steam": "12 shared steam sessions, one a month",
     "sale": "shown"
    }
   ],
   "flexible": true,
   "pricing": {
    "day": 0.22,
    "week": 0.45
   }
  },
  {
   "code": "evening",
   "name": "Evening",
   "family": "general",
   "kind": "gym",
   "active": false,
   "format": "90-minute sessions starting 5:00, 5:30 or 6:00 PM",
   "sale_from": null,
   "start_from": "2027-01-01",
   "summary": "After work, at a fixed start time, never crowded.",
   "includes": [
    "Full equipment, cardio, AC and showers",
    "A trainer on the floor",
    "Biometric entry at your start time",
    "Monthly body-composition check"
   ],
   "terms": [
    {
     "code": "1d",
     "label": "1 day",
     "days": 1,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1w",
     "label": "1 week",
     "days": 7,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1m",
     "label": "1 month",
     "days": 28,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 2999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "3m",
     "label": "3 months",
     "days": 84,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 7999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "6m",
     "label": "6 months",
     "days": 168,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 12999,
     "steam": "3 shared steam sessions",
     "sale": "shown"
    },
    {
     "code": "12m",
     "label": "12 months",
     "days": 336,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 20999,
     "steam": "12 shared steam sessions, one a month",
     "sale": "shown"
    }
   ],
   "flexible": true,
   "pricing": {
    "day": 0.22,
    "week": 0.45
   }
  }
 ]
}'::jsonb;
$$;

-- The stored settings: the same changes, once (a program the owner already changed keeps what they chose).
create or replace function app.lengths_upgrade(p jsonb)
returns jsonb language plpgsql immutable as $$
declare v_terms jsonb;
begin
  if p->>'family' <> 'general' or jsonb_typeof(p->'terms') <> 'array' or p ? 'flexible' then return p; end if;
  select jsonb_agg(case when t ? 'sale' then t when t->>'code' in ('6m', '12m') then t || '{"sale": "shown"}' else t || '{"sale": "on"}' end order by o)
    into v_terms from jsonb_array_elements(p->'terms') with ordinality x(t, o);
  if not exists (select 1 from jsonb_array_elements(v_terms) t where t->>'code' = '1w') then
    v_terms := '[{"code": "1w", "label": "1 week", "days": 7, "sessions": null, "extension_days": 0, "price": null, "general_price": null, "steam": null, "auto": true, "sale": "on"}]'::jsonb || v_terms;
  end if;
  if not exists (select 1 from jsonb_array_elements(v_terms) t where t->>'code' = '1d') then
    v_terms := '[{"code": "1d", "label": "1 day", "days": 1, "sessions": null, "extension_days": 0, "price": null, "general_price": null, "steam": null, "auto": true, "sale": "on"}]'::jsonb || v_terms;
  end if;
  return p || jsonb_build_object('terms', v_terms, 'flexible', true, 'pricing', '{"day": 0.22, "week": 0.45}'::jsonb);
end $$;

do $$ begin
  update public.studios s set settings = jsonb_set(s.settings, '{booking,programs}',
    (select jsonb_agg(app.lengths_upgrade(p) order by o) from jsonb_array_elements(s.settings->'booking'->'programs') with ordinality x(p, o)))
  where jsonb_typeof(s.settings->'booking'->'programs') = 'array';
end $$;

create or replace function app.clean_booking_programs(p jsonb)
returns jsonb language plpgsql immutable as $$
declare o jsonb; t jsonb; v_out jsonb := '[]'::jsonb; v_terms jsonb; v_codes text[] := '{}'; v_tcodes text[]; v_name text; v_code text; v_tcode text;
  v_days int; v_sessions int; v_ext int; v_price numeric; v_gp numeric; v_inc jsonb; v_sale text; v_auto boolean; v_day numeric; v_week numeric;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) = 0 then raise exception 'Add at least one program'; end if;
  if jsonb_array_length(p) > 10 then raise exception 'At most 10 programs'; end if;
  for o in select * from jsonb_array_elements(p) loop
    v_code := lower(trim(coalesce(o->>'code', '')));
    v_name := left(regexp_replace(trim(coalesce(o->>'name', '')), '\s+', ' ', 'g'), 60);
    if v_code !~ '^[a-z0-9_]{2,20}$' then raise exception 'A program code must be 2 to 20 letters or numbers (%)', coalesce(nullif(v_name, ''), v_code); end if;
    if v_code = any (v_codes) then raise exception 'Two programs have the code %', v_code; end if;
    v_codes := v_codes || v_code;
    if v_name = '' then raise exception 'Every program needs a name'; end if;
    if coalesce(o->>'family', '') not in ('coaching', 'general') then raise exception 'Choose coaching or general for %', v_name; end if;
    if coalesce(o->>'kind', '') not in ('gym', 'pt') then raise exception 'Choose gym or personal training for %', v_name; end if;
    if jsonb_typeof(o->'terms') <> 'array' or jsonb_array_length(o->'terms') = 0 then raise exception 'Add a plan length to %', v_name; end if;
    if jsonb_array_length(o->'terms') > 8 then raise exception '% has more than 8 plan lengths', v_name; end if;
    begin
      perform nullif(o->>'sale_from', '')::date, nullif(o->>'start_from', '')::date;
    exception when others then raise exception 'Check the dates of %', v_name;
    end;
    v_terms := '[]'::jsonb; v_tcodes := '{}';
    for t in select * from jsonb_array_elements(o->'terms') loop
      v_tcode := lower(trim(coalesce(t->>'code', '')));
      if v_tcode !~ '^[a-z0-9]{1,8}$' then raise exception 'A plan length code must be 1 to 8 letters or numbers (%)', v_name; end if;
      if v_tcode ~ '^[dm][0-9]+$' then raise exception 'Plan length codes like % are kept for flexible lengths (%)', v_tcode, v_name; end if;
      v_sale := coalesce(nullif(t->>'sale', ''), 'on');
      if v_sale not in ('on', 'shown', 'off') then raise exception 'Choose on sale, shown or hidden for each plan length (%)', v_name; end if;
      v_auto := coalesce((t->>'auto')::boolean, false) and o->>'family' = 'general';
      if v_tcode = any (v_tcodes) then raise exception '% has two plan lengths with the code %', v_name, v_tcode; end if;
      v_tcodes := v_tcodes || v_tcode;
      begin
        v_days := round(nullif(trim(t->>'days'), '')::numeric)::int;
        v_sessions := round(nullif(trim(t->>'sessions'), '')::numeric)::int;
        v_ext := coalesce(round(nullif(trim(t->>'extension_days'), '')::numeric)::int, 0);
        v_price := round(nullif(trim(t->>'price'), '')::numeric);
        v_gp := round(nullif(trim(t->>'general_price'), '')::numeric);
      exception when others then raise exception 'Days, sessions and prices must be numbers (%)', v_name;
      end;
      if v_days is null or v_days < 1 or v_days > 400 then raise exception 'Days must be between 1 and 400 (%)', v_name; end if;
      if v_sessions is not null and (v_sessions < 1 or v_sessions > 400) then raise exception 'Sessions must be between 1 and 400 (%)', v_name; end if;
      if v_ext < 0 or v_ext > 120 then raise exception 'Extension must be 0 to 120 days (%)', v_name; end if;
      if v_price is not null and (v_price < 1 or v_price > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
      if v_gp is not null and (v_gp < 1 or v_gp > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
      if o->>'family' = 'coaching' and v_price is null and v_sale <> 'off' then raise exception 'Give % a price for %', v_name, coalesce(nullif(trim(t->>'label'), ''), v_tcode); end if;
      v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', v_tcode,
        'label', coalesce(left(nullif(trim(t->>'label'), ''), 30), v_tcode), 'days', v_days, 'sessions', v_sessions, 'extension_days', v_ext,
        'price', v_price, 'general_price', v_gp, 'steam', left(nullif(trim(coalesce(t->>'steam', '')), ''), 120),
        'sale', v_sale, 'auto', v_auto));
    end loop;
    if not exists (select 1 from jsonb_array_elements(v_terms) x where x->>'sale' = 'on' and not (x->>'auto')::boolean) and coalesce((o->>'active')::boolean, true) then
      raise exception 'Keep at least one plan length of 1 month or more on sale for %, or stop selling it online', v_name;
    end if;
    begin
      v_day := coalesce(nullif(o->'pricing'->>'day', '')::numeric, 0.22); v_week := coalesce(nullif(o->'pricing'->>'week', '')::numeric, 0.45);
    exception when others then raise exception 'The day pass and week prices are a share of 1 month, like 0.22 (%)', v_name;
    end;
    if v_day not between 0.05 and 1 or v_week not between 0.1 and 1 or v_week <= v_day then
      raise exception 'A day pass costs 5%% to 100%% of a month, and a week more than a day (%)', v_name;
    end if;
    v_inc := coalesce((select jsonb_agg(left(trim(x), 120)) from jsonb_array_elements_text(case when jsonb_typeof(o->'includes') = 'array' then o->'includes' else '[]'::jsonb end) x
                       where trim(x) <> ''), '[]'::jsonb);
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', v_code, 'name', v_name, 'family', o->>'family', 'kind', o->>'kind',
      'active', coalesce((o->>'active')::boolean, true),
      'format', left(nullif(trim(coalesce(o->>'format', '')), ''), 120), 'summary', left(nullif(trim(coalesce(o->>'summary', '')), ''), 200),
      'sale_from', nullif(o->>'sale_from', ''), 'start_from', nullif(o->>'start_from', ''), 'includes', v_inc, 'terms', v_terms,
      'flexible', coalesce((o->>'flexible')::boolean, false) and o->>'family' = 'general',
      'pricing', jsonb_build_object('day', round(v_day, 3), 'week', round(v_week, 3))));
  end loop;
  return v_out;
end $$;

-- What the system's prices are made from: the program's day and week shares, and the lengths on sale that have prices
-- of their own (by days). Flexible lengths go up to the longest of them.
create or replace function app.term_pricing(prog jsonb)
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'day', coalesce(nullif(prog->'pricing'->>'day', '')::numeric, 0.22),
    'week', coalesce(nullif(prog->'pricing'->>'week', '')::numeric, 0.45),
    'anchors', coalesce((select jsonb_agg(jsonb_build_object('code', t->>'code', 'days', (t->>'days')::int, 'price', t->'price', 'general', t->'general_price') order by (t->>'days')::int)
                         from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
                         where coalesce(t->>'sale', 'on') = 'on' and not coalesce((t->>'auto')::boolean, false) and (t->>'days')::int >= 28), '[]'::jsonb),
    'max_days', (select max((t->>'days')::int) from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
                 where coalesce(t->>'sale', 'on') = 'on' and not coalesce((t->>'auto')::boolean, false) and (t->>'days')::int >= 28));
$$;

-- A length by its code: the program's own (booking_start and booking_request refuse lengths not on sale), or a flexible one: d<days> ("17 days") or m<months> ("2 months").
create or replace function app.booking_term(prog jsonb, p_code text)
returns jsonb language plpgsql immutable as $$
declare t jsonb; v_n int; v_days int; v_max int;
begin
  select x into t from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) x
  where x->>'code' = p_code limit 1;
  if t is not null then
    if coalesce((t->>'auto')::boolean, false) then return t || jsonb_build_object('pricing', app.term_pricing(prog)); end if;
    return t;
  end if;
  if not coalesce((prog->>'flexible')::boolean, false) or coalesce(p_code, '') !~ '^(d[0-9]{1,3}|m[0-9]{1,2})$' then return null; end if;
  v_n := substr(p_code, 2)::int;
  v_days := case when left(p_code, 1) = 'd' then v_n else v_n * 28 end;
  v_max := (app.term_pricing(prog)->>'max_days')::int;
  if v_n < 1 or v_days < 2 or v_max is null or v_days > v_max then return null; end if;
  return jsonb_build_object('code', p_code,
    'label', case when left(p_code, 1) = 'm' then v_n || case when v_n = 1 then ' month' else ' months' end else v_days || ' days' end,
    'days', v_days, 'sessions', null, 'extension_days', 0, 'price', null, 'general_price', null, 'steam', null,
    'sale', 'on', 'auto', true, 'flexible', true, 'pricing', app.term_pricing(prog));
end $$;

-- Prices end in 9, rounded up: ₹219, ₹949, ₹1,849 (₹50 steps from ₹5,000).
create or replace function app.charm_price(x numeric)
returns numeric language sql immutable as $$
  select case when x is null then null when x < 5000 then greatest(ceil(x / 10) * 10 - 1, 9) else ceil(x / 50) * 50 - 1 end;
$$;

-- The system's price for a length with no price of its own (see the top of this part).
--   p_prices: the start time's prices (or actual prices, p_list); term: from app.booking_term, with its pricing.
create or replace function app.auto_price(p_prices jsonb, term jsonb, p_list boolean default false)
returns numeric language plpgsql immutable as $$
declare
  pr jsonb := term->'pricing'; a jsonb; ds int[] := '{}'; ps numeric[] := '{}'; v_days int := (term->>'days')::int;
  v_month numeric; v_day numeric; v_week numeric; v_p numeric; i int; v_x numeric;
begin
  if pr is null or v_days is null then return null; end if;
  for a in select * from jsonb_array_elements(pr->'anchors') loop
    v_p := coalesce(nullif(p_prices->>(a->>'code'), '')::numeric, nullif(a->>(case when p_list then 'general' else 'price' end), '')::numeric);
    if v_p is not null then ds := ds || (a->>'days')::int; ps := ps || v_p; end if;
  end loop;
  if coalesce(array_length(ds, 1), 0) = 0 then return null; end if;
  v_month := ps[1] * 28.0 / ds[1];
  v_day := coalesce(nullif(p_prices->>'1d', '')::numeric, app.charm_price(v_month * (pr->>'day')::numeric));
  v_week := coalesce(nullif(p_prices->>'1w', '')::numeric, app.charm_price(v_month * (pr->>'week')::numeric));
  v_week := greatest(v_week, v_day);
  ds := array[1, 7] || ds; ps := array[v_day, v_week] || ps;
  if v_days > ds[array_length(ds, 1)] then return null; end if;
  for i in 1 .. array_length(ds, 1) loop
    if ds[i] = v_days then return ps[i]; end if;
    if i > 1 and ds[i - 1] < v_days and v_days < ds[i] then
      v_x := ps[i - 1] + (ps[i] - ps[i - 1]) * (v_days - ds[i - 1]) / (ds[i] - ds[i - 1]);
      return least(greatest(app.charm_price(v_x), ps[i - 1]), ps[i]);
    end if;
  end loop;
  return null;
end $$;

create or replace function app.slot_price(p_prices jsonb, term jsonb)
returns numeric language sql immutable as $$
  select coalesce(nullif(p_prices->>(term->>'code'), '')::numeric, nullif(term->>'price', '')::numeric,
                  case when term ? 'pricing' then app.auto_price(p_prices, term, false) end);
$$;

create or replace function app.slot_list_price(p_list jsonb, term jsonb)
returns numeric language sql immutable as $$
  select coalesce(nullif(p_list->>(term->>'code'), '')::numeric, nullif(term->>'general_price', '')::numeric,
                  case when term ? 'pricing' then app.auto_price(p_list, term, true) end);
$$;

-- A start time's prices with the system's day pass and week filled in (what the website and dashboard show).
create or replace function app.slot_prices_all(p_prices jsonb, prog jsonb, p_list boolean)
returns jsonb language sql immutable as $$
  select coalesce(p_prices, '{}'::jsonb) || coalesce((select jsonb_object_agg(t->>'code', v) from (
      select t, case when p_list then app.slot_list_price(p_prices, app.booking_term(prog, t->>'code')) else app.slot_price(p_prices, app.booking_term(prog, t->>'code')) end v
      from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
      where coalesce((t->>'auto')::boolean, false) and coalesce(t->>'sale', 'on') <> 'off' and not (coalesce(p_prices, '{}'::jsonb) ? (t->>'code'))) x
    where v is not null), '{}'::jsonb);
$$;

create or replace function public.booking_catalog(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return null; end if;
  cfg := app.booking_settings(v_studio);
  return jsonb_build_object(
    'enabled', coalesce((cfg->>'enabled')::boolean, true),
    'pay', app.pay_ready(v_studio),
    'mode', case when cfg->>'key_id' like 'rzp_live_%' then 'live' when cfg->>'key_id' like 'rzp_test_%' then 'test' end,
    'today', app.today(v_studio),
    'hold_minutes', coalesce((cfg->>'hold_minutes')::int, 15),
    'founding', app.booking_founding(v_studio, cfg),
    'booked_week', (select count(*) from public.online_bookings b where b.studio_id = v_studio and b.status = 'paid' and b.paid_at > now() - interval '7 days'),
    'programs', (select coalesce(jsonb_agg(p || jsonb_build_object('window', app.booking_window(v_studio, p, cfg),
                   'terms', (select coalesce(jsonb_agg(t order by o), '[]'::jsonb) from jsonb_array_elements(p->'terms') with ordinality x(t, o)
                             where coalesce(t->>'sale', 'on') <> 'off'),
                   'flexible', case when coalesce((p->>'flexible')::boolean, false) and app.term_pricing(p)->>'max_days' is not null
                     then jsonb_build_object('min_days', 2, 'max_days', (app.term_pricing(p)->>'max_days')::int) end) order by ord), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) with ordinality t(p, ord)
                 where coalesce((p->>'active')::boolean, true)),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
                       'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'),
                       'note', s.note, 'capacity', s.capacity, 'prices', app.slot_prices_all(s.prices, app.booking_program(cfg, s.program), false),
                       'list_prices', app.slot_prices_all(s.list_prices, app.booking_program(cfg, s.program), true), 'restricted', s.restricted)
                       order by s.program, s.start_time), '[]'::jsonb)
              from public.online_slots s where s.studio_id = v_studio and s.active));
end $$;

create or replace function public.booking_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; v_today date;
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  cfg := app.booking_settings(p_studio);
  v_today := app.today(p_studio);
  return jsonb_build_object(
    'settings', cfg, 'saved', (select s.settings ? 'booking' from public.studios s where s.id = p_studio),
    'http', app.http_ready(), 'pay', app.pay_ready(p_studio), 'channels', app.channel_state(p_studio),
    'secrets', (select coalesce(jsonb_object_agg(key, updated_at), '{}'::jsonb) from public.studio_secrets
                where studio_id = p_studio and key in ('razorpay_key_secret', 'razorpay_webhook_secret')),
    'founding', app.booking_founding(p_studio, cfg),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
        'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'), 'capacity', s.capacity, 'prices', s.prices,
        'note', s.note, 'batch_id', s.batch_id, 'batch_name', bt.name, 'active', s.active, 'restricted', s.restricted, 'list_prices', s.list_prices,
        'auto_prices', app.slot_prices_all(s.prices, app.booking_program(cfg, s.program), false) - array(select jsonb_object_keys(coalesce(s.prices, '{}'::jsonb))),
        'taken', app.slot_taken(s.id, greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today)),
                                      greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today))))
        order by s.program, s.start_time), '[]'::jsonb)
      from public.online_slots s left join public.batches bt on bt.id = s.batch_id where s.studio_id = p_studio),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', bt.id, 'name', bt.name, 'start', to_char(bt.start_time, 'HH24:MI'),
        'end', to_char(bt.end_time, 'HH24:MI')) order by bt.start_time, bt.name), '[]'::jsonb)
      from public.batches bt where bt.studio_id = p_studio and bt.active));
end $$;

create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text; v_err text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time); end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if coalesce(v_term->>'sale', 'on') <> 'on' then raise exception 'That plan length isn''t sold right now. Choose another.'; end if;
  if not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then
    raise exception '% opens for booking on %.', v_prog->>'name', to_char((v_prog->>'sale_from')::date, 'FMDD Month YYYY');
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  if v_start = app.today(v_studio) and sl.start_time <= app.now_time(v_studio) then
    raise exception 'Sorry, % has already started today. Pick a later time, or start tomorrow.', app.clock_text(sl.start_time);
  end if;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if not coalesce((p->>'agree')::boolean, false) then raise exception 'Please read and accept the membership rules.'; end if;
  -- The mobile number is confirmed with a code on WhatsApp (once WhatsApp is connected); the email only if they chose to.
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
  v_consult := case when jsonb_typeof(p->'consult') = 'object' then p->'consult' else '{}'::jsonb end;
  if length(v_consult::text) > 4000 then v_consult := jsonb_build_object('summary', left(v_consult->>'summary', 600)); end if;
  v_hold := least(greatest(coalesce((cfg->>'hold_minutes')::int, 15), 5), 60);
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  -- One at a time per start time, so two people can't take the last seat together.
  perform pg_advisory_xact_lock(hashtext('booking:' || sl.id::text));
  if (select count(*) from public.online_bookings where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many bookings right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'You have started several bookings in the last hour. Please call or WhatsApp us and we will help.';
  end if;

  -- Pressing Pay again for the same thing gets the same order, also after closing the payment window (which gave the
  -- seat back): the seat is held again if it is still free.
  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and term = v_term->>'code' and start_date = v_start
    and status = 'held' and rzp_order_id is not null and created_at > now() - interval '30 minutes'
  order by created_at desc limit 1;
  if b.id is not null then
    if b.hold_until <= now() + interval '2 minutes' and app.slot_taken(sl.id, v_start, v_end, b.id) >= sl.capacity then
      raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
    end if;
    update public.online_bookings set name = v_name, email = coalesce(v_email, email),
      consult = case when v_consult = '{}'::jsonb then consult else v_consult end,
      hold_until = greatest(hold_until, now() + make_interval(mins => v_hold)) where id = b.id returning * into b;
    return app.booking_pay_payload(b);
  end if;
  -- Their other unpaid holds give their seats back.
  update public.online_bookings set status = 'replaced', hold_until = now()
  where studio_id = v_studio and phone = v_phone and status = 'held';

  if app.slot_taken(sl.id, v_start, v_end) >= sl.capacity then
    raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  end if;
  v_found := app.booking_founding(v_studio, cfg);

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, case when app.slot_list_price(sl.list_prices, v_term) > v_price then app.slot_list_price(sl.list_prices, v_term) end,
    (v_found->>'active')::boolean and v_found->>'program' = v_prog->>'code',
    v_name, v_phone, v_email, v_consult, left(nullif(trim(coalesce(p->>'recommended', '')), ''), 20), left(nullif(trim(coalesce(p->>'page', '')), ''), 80),
    case when app.pay_ready(v_studio) then 'held' else 'requested' end, now() + make_interval(mins => v_hold),
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;

  perform app.track_event(v_studio, b.session, 'pay', b.program, b.amount, b.source);
  if b.status = 'requested' then
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;

  v_order := app.razorpay(v_studio, 'POST', '/orders', jsonb_build_object(
    'amount', round(v_price * 100)::bigint, 'currency', 'INR', 'receipt', 'SF-' || upper(left(replace(b.id::text, '-', ''), 12)),
    'notes', jsonb_build_object('booking', b.id, 'plan', b.program_name || ' ' || b.term_label, 'slot', v_slot_text, 'start', v_start::text)));
  if coalesce((v_order->>'status')::int, 0) not between 200 and 299 or nullif(v_order->'body'->>'id', '') is null then
    -- Payment couldn't start: the booking still comes in, as a request the team calls about.
    v_err := left('Payment did not start: ' || coalesce(v_order->'body'->'error'->>'description', v_order->>'error', 'Razorpay ' || coalesce(v_order->>'status', 'no answer')), 300);
    update public.online_bookings set status = 'requested', hold_until = null, last_error = v_err where id = b.id returning * into b;
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  update public.online_bookings set rzp_order_id = v_order->'body'->>'id' where id = b.id returning * into b;
  return app.booking_pay_payload(b);
end $$;

create or replace function public.booking_request(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_list numeric; v_name text; v_digits text; v_phone text; v_email text; v_why text; v_slot_text text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if coalesce(v_term->>'sale', 'on') <> 'on' then raise exception 'That plan length isn''t sold right now. Choose another.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  elsif not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then v_why := 'presale';
  else raise exception 'This time can be booked and paid for right away.';
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;
  v_list := app.slot_list_price(sl.list_prices, v_term);

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and status = 'requested' and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many requests right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and status = 'requested' and created_at > now() - interval '7 days'
  order by created_at desc limit 1;
  if b.id is not null then
    update public.online_bookings set name = v_name, email = coalesce(v_email, email), term = v_term->>'code', term_label = v_term->>'label',
      start_date = v_start, end_date = v_end, amount = v_price, general_price = case when v_list > v_price then v_list end
    where id = b.id returning * into b;
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and status = 'requested' and created_at > now() - interval '1 day') >= 3 then
    raise exception 'We have your requests. Our team will call you, or WhatsApp us.';
  end if;

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label,
      'request', v_why),
    v_start, v_end, v_price, case when v_list > v_price then v_list end, false,
    v_name, v_phone, v_email, '{}'::jsonb, left(nullif(trim(coalesce(p->>'page', '')), ''), 80), 'requested', null,
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;
  perform app.track_event(v_studio, b.session, 'lead', b.program, b.amount, b.source);
  perform app.booking_lead(b.id, v_why);
  return jsonb_build_object('mode', 'request', 'token', b.token);
end $$;

create or replace function app.online_plan(p_studio uuid, prog jsonb, term jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_code text := upper('WEB-' || (prog->>'code') || '-' || (term->>'code')); v_id uuid;
begin
  select id into v_id from public.plans where studio_id = p_studio and plan_code = v_code;
  if v_id is not null then return v_id; end if;
  insert into public.plans (studio_id, name, plan_code, kind, show_in_app, session_count, unlimited_sessions, tenure_value, tenure_unit,
    price, tier, includes_personal_coach, terms, active)
  values (p_studio, (prog->>'name') || ' · ' || (term->>'label')
      || case when (term->>'label') ~* 'day' then '' else ' (' || (term->>'days') || case when (term->>'days')::int = 1 then ' day)' else ' days)' end end, v_code,
    case when prog->>'kind' = 'pt' then 'pt' else 'gym' end, false,
    nullif(term->>'sessions', '')::int, nullif(term->>'sessions', '') is null, (term->>'days')::int, 'days',
    coalesce(nullif(term->>'general_price', '')::numeric, nullif(term->>'price', '')::numeric, 0),
    case prog->>'code' when 'advanced' then 'group' when 'elite' then 'semi_private' when 'vip' then 'elite' end,
    prog->>'code' in ('elite', 'vip'),
    'Sold online. ' || coalesce(nullif(term->>'extension_days', '')::int, 0) || ' days of extension allowed for absence. Non-refundable.',
    true)
  on conflict (studio_id, plan_code) do nothing
  returning id into v_id;
  if v_id is null then select id into v_id from public.plans where studio_id = p_studio and plan_code = v_code; end if;
  return v_id;
end $$;
$u20261204000039$;
  insert into app.schema_migrations (version) values ('20261204000039_lengths_and_flexible_prices');
end $bu20261204000039$;

-- ===== 20261205000040_rfid_cards =====
do $bu20261205000040$ begin
  if exists (select 1 from app.schema_migrations where version = '20261205000040_rfid_cards') then raise notice 'already has 20261205000040_rfid_cards'; return; end if;
  execute $u20261205000040$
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
$u20261205000040$;
  insert into app.schema_migrations (version) values ('20261205000040_rfid_cards');
end $bu20261205000040$;

-- ===== 20261205000041_meta_conversions =====
do $bu20261205000041$ begin
  if exists (select 1 from app.schema_migrations where version = '20261205000041_meta_conversions') then raise notice 'already has 20261205000041_meta_conversions'; return; end if;
  execute $u20261205000041$
-- Shaan Fitness · part 28: Meta ads measurement (5 Dec 2026): the Meta Pixel on the website and the Conversions API.
--
-- * The owner saves the dataset (pixel) ID and the Conversions API access token in Dashboard › Online booking › Meta ads.
--   The token is kept like the Razorpay secret: never shown again, never sent to the browser.
-- * The website pages carry the Meta Pixel (dataset 1841105727172656, in the page head as Meta asks): page views, and
--   "ViewContent" when someone looks at a program's times. The app (signed-in clients, the team) doesn't.
-- * The database sends the conversions itself, from what really happened (no duplicates with the pixel):
--     InitiateCheckout  a seat held while paying          (value: the amount)
--     Purchase          a booking paid                     (value: the amount paid)
--     Schedule          a start time asked for (request)
--     Lead              a website enquiry or call-back form
--   With each: the email and mobile (SHA-256, as Meta asks; never plain), first and last name (SHA-256), city and country
--   (SHA-256), the mobile as external ID (SHA-256), the visitor's IP and browser, and Meta's own browser and click IDs
--   (_fbp, _fbc) when the visitor has them.
-- * A sender runs every minute (pg_cron), through the website's relay to graph.facebook.com like WhatsApp's calls.
--   Events older than 7 days are not sent (Meta doesn't take them). The dashboard shows each event and Meta's answer.

-- Settings -------------------------------------------------------------------------------------------------------------
create or replace function app.meta_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select '{"dataset_id": null, "capi": false, "test_code": null, "version": "v25.0"}'::jsonb
         || coalesce((select s.settings->'meta' from public.studios s where s.id = p_studio), '{}'::jsonb);
$$;
revoke all on function app.meta_settings(uuid) from public, anon, authenticated;

alter table public.studio_secrets drop constraint if exists studio_secrets_key_check;
alter table public.studio_secrets add constraint studio_secrets_key_check
  check (key in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key', 'razorpay_key_secret',
                 'razorpay_webhook_secret', 'meta_capi_token'));

create or replace function public.set_studio_secret(p_studio uuid, p_key text, p_value text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change this'; end if;
  if p_key not in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key', 'razorpay_key_secret',
                   'razorpay_webhook_secret', 'meta_capi_token') then
    raise exception 'Unknown setting';
  end if;
  if p_key = 'razorpay_key_secret' and coalesce(p_value, '') <> '' and (length(trim(p_value)) < 16 or trim(p_value) ~ '\s') then
    raise exception 'That doesn''t look like a Razorpay Key Secret. Copy it again from Razorpay › Account & Settings › API Keys.';
  end if;
  if p_key = 'meta_capi_token' and coalesce(p_value, '') <> '' and (trim(p_value) !~ '^EA[A-Za-z0-9]{60,}$') then
    raise exception 'That doesn''t look like a Conversions API access token (it starts with EA). Generate it again in Events Manager › your dataset › Settings › Conversions API.';
  end if;
  if coalesce(trim(p_value), '') = '' then
    delete from public.studio_secrets where studio_id = p_studio and key = p_key;
  else
    insert into public.studio_secrets (studio_id, key, value) values (p_studio, p_key, trim(p_value))
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = now();
  end if;
end $$;
revoke all on function public.set_studio_secret(uuid, text, text) from public, anon;
grant execute on function public.set_studio_secret(uuid, text, text) to authenticated;

-- The events --------------------------------------------------------------------------------------------------------------
create table if not exists public.meta_events (
  id bigserial primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  event_name text not null,
  event_id text not null,
  booking_id uuid references public.online_bookings(id) on delete set null,
  payload jsonb not null,                       -- the event as sent: customer details already hashed
  status text not null default 'queued' check (status in ('queued', 'sent', 'failed', 'skipped')),
  tries int not null default 0,
  result text,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  unique (studio_id, event_id)
);
create index if not exists meta_events_queue_idx on public.meta_events (studio_id, status, id);
alter table public.meta_events enable row level security;
drop policy if exists meta_events_owner on public.meta_events;
create policy meta_events_owner on public.meta_events for select to authenticated using (app.is_owner(studio_id));
grant select on public.meta_events to authenticated;

create or replace function app.sha(p text)
returns text language sql immutable set search_path = '' as $$
  select case when nullif(trim(coalesce(p, '')), '') is null then null else encode(sha256(convert_to(p, 'UTF8')), 'hex') end;
$$;

-- The visitor's IP and browser, from the request that made the booking (Supabase passes them on).
create or replace function app.request_client()
returns jsonb language plpgsql stable set search_path = '' as $$
declare h jsonb; v_ip text;
begin
  begin h := nullif(current_setting('request.headers', true), '')::jsonb; exception when others then h := null; end;
  if h is null then return '{}'::jsonb; end if;
  v_ip := trim(split_part(coalesce(h->>'cf-connecting-ip', h->>'x-real-ip', h->>'x-forwarded-for', ''), ',', 1));
  return jsonb_strip_nulls(jsonb_build_object(
    'ip', case when v_ip ~ '^[0-9a-fA-F:.]{3,45}$' then v_ip end,
    'ua', left(nullif(h->>'user-agent', ''), 400)));
end $$;

-- Who the event is about, as Meta asks: hashed, except the IP, browser and Meta's own IDs.
create or replace function app.meta_user(p_studio uuid, p_name text, p_phone text, p_email text, p_source jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_phone text := right(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'), 10); v_words text[];
  v_city text;
begin
  v_words := regexp_split_to_array(lower(trim(regexp_replace(coalesce(p_name, ''), '[^[:alpha:] ]', '', 'g'))), '\s+');
  select lower(regexp_replace(coalesce(s.city, ''), '[^[:alpha:]]', '', 'g')) into v_city from public.studios s where s.id = p_studio;
  return jsonb_strip_nulls(jsonb_build_object(
    'em', case when coalesce(p_email, '') ~ '@' and p_email !~* '@mobile\.shaanfitness\.com$' then jsonb_build_array(app.sha(lower(trim(p_email)))) end,
    'ph', case when length(v_phone) = 10 then jsonb_build_array(app.sha('91' || v_phone)) end,
    'external_id', case when length(v_phone) = 10 then jsonb_build_array(app.sha(v_phone)) end,
    'fn', case when coalesce(v_words[1], '') <> '' then jsonb_build_array(app.sha(v_words[1])) end,
    'ln', case when array_length(v_words, 1) > 1 then jsonb_build_array(app.sha(v_words[array_length(v_words, 1)])) end,
    'ct', case when coalesce(v_city, '') <> '' then jsonb_build_array(app.sha(v_city)) end,
    'country', jsonb_build_array(app.sha('in')),
    'client_ip_address', nullif(p_source->>'ip', ''),
    'client_user_agent', nullif(p_source->>'ua', ''),
    'fbp', case when coalesce(p_source->>'fbp', '') ~ '^fb\.[0-9]\.[0-9]+\.[0-9]+$' then p_source->>'fbp' end,
    'fbc', case when coalesce(p_source->>'fbc', '') ~ '^fb\.[0-9]\.[0-9]+\.[A-Za-z0-9_-]+$' then p_source->>'fbc' end));
end $$;

-- Queue one event (only while the Conversions API is on; the same event never twice).
create or replace function app.meta_queue(p_studio uuid, p_name text, p_event_id text, p_time timestamptz, p_user jsonb,
                                          p_custom jsonb, p_url text, p_booking uuid default null)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m jsonb := app.meta_settings(p_studio);
begin
  if not coalesce((m->>'capi')::boolean, false) or nullif(m->>'dataset_id', '') is null then return; end if;
  insert into public.meta_events (studio_id, event_name, event_id, booking_id, payload)
  values (p_studio, p_name, p_event_id, p_booking, jsonb_strip_nulls(jsonb_build_object(
    'event_name', p_name, 'event_time', extract(epoch from coalesce(p_time, now()))::bigint, 'event_id', p_event_id,
    'action_source', 'website', 'event_source_url', p_url, 'user_data', p_user, 'custom_data', p_custom)))
  on conflict (studio_id, event_id) do nothing;
exception when others then
  raise warning 'Meta event % not queued: %', p_event_id, sqlerrm;   -- never stop a booking over ads measurement
end $$;

-- The booking's source keeps Meta's browser and click IDs from the website (no other change).
create or replace function app.clean_source(p jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(p) = 'object' then nullif(jsonb_strip_nulls(jsonb_build_object(
    'utm_source', left(nullif(regexp_replace(lower(trim(p->>'utm_source')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_medium', left(nullif(regexp_replace(lower(trim(p->>'utm_medium')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_campaign', left(nullif(regexp_replace(trim(p->>'utm_campaign'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_content', left(nullif(regexp_replace(trim(p->>'utm_content'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_term', left(nullif(regexp_replace(trim(p->>'utm_term'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'gclid', case when nullif(p->>'gclid', '') is not null then true end,
    'fbclid', case when nullif(p->>'fbclid', '') is not null then true end,
    'ref', left(nullif(regexp_replace(lower(trim(p->>'ref')), '[^a-z0-9.-]', '', 'g'), ''), 80),
    'staff', left(nullif(regexp_replace(lower(trim(p->>'staff')), '[^a-z0-9-]', '', 'g'), ''), 24),
    'landing', left(nullif(regexp_replace(trim(p->>'landing'), '[^A-Za-z0-9/._-]', '', 'g'), ''), 80),
    -- Meta's browser and click IDs, for the Conversions API (part 28).
    'fbp', case when coalesce(p->>'fbp', '') ~ '^fb\.[0-9]\.[0-9]{10,16}\.[0-9]{1,24}$' then p->>'fbp' end,
    'fbc', case when coalesce(p->>'fbc', '') ~ '^fb\.[0-9]\.[0-9]{10,16}\.[A-Za-z0-9_-]{10,255}$' then p->>'fbc' end)), '{}'::jsonb) end;
$$;

-- Bookings: the visitor's IP and browser kept with the booking's source; checkout, request and purchase events.
create or replace function app.booking_client()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.source := coalesce(new.source, '{}'::jsonb) || app.request_client();
  return new;
exception when others then return new;
end $$;
drop trigger if exists online_bookings_client on public.online_bookings;
create trigger online_bookings_client before insert on public.online_bookings for each row execute function app.booking_client();

create or replace function app.booking_meta()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_site text := app.app_links(new.studio_id)->>'site'; v_url text; v_custom jsonb; v_user jsonb;
begin
  v_url := v_site || case when coalesce(new.page, '') ~ '^/[A-Za-z0-9/_-]{0,80}$' then new.page else '/book' end;
  v_custom := jsonb_build_object('currency', 'INR', 'value', new.amount, 'content_name', new.program_name || ' · ' || new.term_label,
    'content_ids', jsonb_build_array(new.program || '-' || new.term), 'content_type', 'product', 'content_category', new.program, 'num_items', 1);
  v_user := app.meta_user(new.studio_id, new.name, new.phone, new.email, coalesce(new.source, '{}'::jsonb));
  if tg_op = 'INSERT' then
    if new.status = 'held' then
      perform app.meta_queue(new.studio_id, 'InitiateCheckout', 'checkout-' || new.id, new.created_at, v_user, v_custom, v_url, new.id);
    elsif new.status = 'requested' then
      perform app.meta_queue(new.studio_id, 'Schedule', 'schedule-' || new.id, new.created_at, v_user, v_custom - 'value' - 'currency', v_url, new.id);
    end if;
  elsif new.status = 'paid' and old.status is distinct from 'paid' then
    perform app.meta_queue(new.studio_id, 'Purchase', 'purchase-' || new.id, coalesce(new.paid_at, now()), v_user,
      v_custom || jsonb_strip_nulls(jsonb_build_object('order_id', coalesce(new.receipt_no, new.id::text))), v_url, new.id);
  end if;
  return null;
exception when others then
  return null;
end $$;
drop trigger if exists online_bookings_meta on public.online_bookings;
create trigger online_bookings_meta after insert or update of status on public.online_bookings for each row execute function app.booking_meta();

create or replace function app.site_lead_meta()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.meta_queue(new.studio_id, 'Lead', 'lead-' || new.id, new.created_at,
    app.meta_user(new.studio_id, new.name, new.phone, null, app.request_client()),
    jsonb_strip_nulls(jsonb_build_object('content_name', nullif(new.interest, ''), 'content_category', 'enquiry')),
    (app.app_links(new.studio_id)->>'site') || case when coalesce(new.page, '') ~ '^/[A-Za-z0-9/_-]{0,80}$' then new.page else '/' end);
  return null;
exception when others then
  return null;
end $$;
drop trigger if exists site_leads_meta on public.site_leads;
create trigger site_leads_meta after insert on public.site_leads for each row execute function app.site_lead_meta();

-- Sending ------------------------------------------------------------------------------------------------------------
create or replace function app.meta_post(p_studio uuid, p_data jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m jsonb := app.meta_settings(p_studio); v_token text; r jsonb; j jsonb;
begin
  select value into v_token from public.studio_secrets where studio_id = p_studio and key = 'meta_capi_token';
  if v_token is null or nullif(m->>'dataset_id', '') is null then
    return jsonb_build_object('ok', false, 'error', 'Save the dataset ID and the access token first');
  end if;
  r := app.wa_http(p_studio, 'POST', 'https://graph.facebook.com/' || (m->>'version') || '/' || (m->>'dataset_id') || '/events?access_token=' || v_token,
         '{}'::jsonb, 'application/json',
         jsonb_strip_nulls(jsonb_build_object('data', p_data, 'test_event_code', nullif(m->>'test_code', '')))::text, 15000);
  j := app.try_json(r->>'body');
  if (r->>'status')::int = 200 and j ? 'events_received' then
    return jsonb_build_object('ok', true, 'received', (j->>'events_received')::int, 'trace', j->>'fbtrace_id');
  end if;
  return jsonb_build_object('ok', false, 'status', (r->>'status')::int,
    'error', left(coalesce(j->'error'->>'error_user_msg', j->'error'->>'message', nullif(r->>'body', ''), 'No answer from Meta'), 300));
exception when others then
  return jsonb_build_object('ok', false, 'error', left(sqlerrm, 300));
end $$;
revoke all on function app.meta_post(uuid, jsonb) from public, anon, authenticated;

create or replace function app.run_meta_events()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare s record; v_ids bigint[]; v_data jsonb; r jsonb; v_sent int := 0;
begin
  -- Too old for Meta, and the record kept for 90 days.
  update public.meta_events set status = 'skipped', result = 'Older than 7 days: Meta no longer takes it'
  where status = 'queued' and created_at < now() - interval '7 days';
  delete from public.meta_events where created_at < now() - interval '90 days';
  for s in select distinct e.studio_id from public.meta_events e where e.status = 'queued' loop
    if not coalesce((app.meta_settings(s.studio_id)->>'capi')::boolean, false)
       or not exists (select 1 from public.studio_secrets where studio_id = s.studio_id and key = 'meta_capi_token') then
      continue;
    end if;
    select array_agg(id order by id), jsonb_agg(payload order by id) into v_ids, v_data
    from (select id, payload from public.meta_events where studio_id = s.studio_id and status = 'queued' order by id limit 200) x;
    r := app.meta_post(s.studio_id, v_data);
    if coalesce((r->>'ok')::boolean, false) then
      update public.meta_events set status = 'sent', sent_at = now(), tries = tries + 1, result = 'Received by Meta'
      where id = any (v_ids);
      v_sent := v_sent + coalesce(array_length(v_ids, 1), 0);
    else
      update public.meta_events set tries = tries + 1, result = r->>'error',
        status = case when tries + 1 >= 5 then 'failed' else 'queued' end
      where id = any (v_ids);
    end if;
  end loop;
  return v_sent;
end $$;
revoke all on function app.run_meta_events() from public, anon, authenticated;

-- The dashboard ---------------------------------------------------------------------------------------------------------
create or replace function public.meta_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see Meta ads settings'; end if;
  return jsonb_build_object(
    'settings', app.meta_settings(p_studio),
    'token_saved_at', (select updated_at from public.studio_secrets where studio_id = p_studio and key = 'meta_capi_token'),
    'counts', (select jsonb_build_object(
        'queued', count(*) filter (where status = 'queued'), 'sent', count(*) filter (where status = 'sent' and created_at > now() - interval '30 days'),
        'failed', count(*) filter (where status = 'failed' and created_at > now() - interval '30 days'))
      from public.meta_events where studio_id = p_studio),
    'recent', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'event', e.event_name, 'at', e.created_at, 'status', e.status,
        'result', e.result, 'value', e.payload->'custom_data'->'value', 'what', e.payload->'custom_data'->>'content_name') order by e.id desc), '[]'::jsonb)
      from (select * from public.meta_events where studio_id = p_studio order by id desc limit 15) e));
end $$;
revoke all on function public.meta_admin(uuid) from public, anon;
grant execute on function public.meta_admin(uuid) to authenticated;

create or replace function public.save_meta_settings(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_id text := nullif(regexp_replace(coalesce(p->>'dataset_id', ''), '\s', '', 'g'), '');
  v_code text := nullif(upper(trim(coalesce(p->>'test_code', ''))), ''); v_ver text := coalesce(nullif(trim(p->>'version'), ''), 'v25.0');
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change Meta ads settings'; end if;
  if v_id is not null and v_id !~ '^[0-9]{6,20}$' then raise exception 'The dataset ID is the number in Events Manager (Data sources › your dataset), like 1841105727172656'; end if;
  if v_code is not null and v_code !~ '^[A-Z0-9]{3,30}$' then raise exception 'The test event code is the code in Events Manager › Test events, like TEST12345'; end if;
  if v_ver !~ '^v[0-9]{2}\.0$' then raise exception 'The API version looks like v25.0'; end if;
  if coalesce((p->>'capi')::boolean, false) and v_id is null then
    raise exception 'Add the dataset ID first';
  end if;
  update public.studios set settings = coalesce(settings, '{}'::jsonb) || jsonb_build_object('meta', jsonb_build_object(
    'dataset_id', v_id, 'capi', coalesce((p->>'capi')::boolean, false),
    'test_code', v_code, 'version', v_ver))
  where id = p_studio;
end $$;
revoke all on function public.save_meta_settings(uuid, jsonb) from public, anon;
grant execute on function public.save_meta_settings(uuid, jsonb) to authenticated;

-- "Send a test event": one PageView now, with the test event code when one is saved (Events Manager › Test events).
create or replace function public.meta_test(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb := app.request_client();
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can test Meta ads'; end if;
  return app.meta_post(p_studio, jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
    'event_name', 'PageView', 'event_time', extract(epoch from now())::bigint, 'event_id', 'test-' || extract(epoch from now())::bigint,
    'action_source', 'website', 'event_source_url', app.app_links(p_studio)->>'site',
    'user_data', jsonb_strip_nulls(jsonb_build_object('client_ip_address', c->>'ip', 'client_user_agent', c->>'ua',
                                                      'external_id', jsonb_build_array(app.sha('dashboard-test'))))))))
    || jsonb_build_object('test_code', nullif(app.meta_settings(p_studio)->>'test_code', ''));
end $$;
revoke all on function public.meta_test(uuid) from public, anon;
grant execute on function public.meta_test(uuid) to authenticated;

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-meta-events';
      perform cron.schedule('shaan-meta-events', '* * * * *', 'select app.run_meta_events()');
    exception when others then
      raise notice 'Meta events not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;
$u20261205000041$;
  insert into app.schema_migrations (version) values ('20261205000041_meta_conversions');
end $bu20261205000041$;

-- ===== 20261205000042_meta_test_recorded =====
do $bu20261205000042$ begin
  if exists (select 1 from app.schema_migrations where version = '20261205000042_meta_test_recorded') then raise notice 'already has 20261205000042_meta_test_recorded'; return; end if;
  execute $u20261205000042$
-- Shaan Fitness · part 28b (5 Dec 2026): "Send a test event" is recorded like every other event, so the Meta ads card
-- shows it in its list and its counts, with Meta's answer (before, the test was sent but never shown there).

create or replace function public.meta_test(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb := app.request_client(); v_id text := 'test-' || extract(epoch from clock_timestamp())::bigint; e jsonb; r jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can test Meta ads'; end if;
  e := jsonb_strip_nulls(jsonb_build_object(
    'event_name', 'PageView', 'event_time', extract(epoch from now())::bigint, 'event_id', v_id,
    'action_source', 'website', 'event_source_url', app.app_links(p_studio)->>'site',
    'user_data', jsonb_strip_nulls(jsonb_build_object('client_ip_address', c->>'ip', 'client_user_agent', c->>'ua',
                                                      'external_id', jsonb_build_array(app.sha('dashboard-test')))),
    'custom_data', jsonb_build_object('content_name', 'Test from the dashboard')));
  r := app.meta_post(p_studio, jsonb_build_array(e));
  insert into public.meta_events (studio_id, event_name, event_id, payload, status, tries, result, sent_at)
  values (p_studio, 'PageView', v_id, e, case when coalesce((r->>'ok')::boolean, false) then 'sent' else 'failed' end, 1,
          case when coalesce((r->>'ok')::boolean, false) then 'Received by Meta (test)' else r->>'error' end,
          case when coalesce((r->>'ok')::boolean, false) then now() end)
  on conflict (studio_id, event_id) do nothing;
  return r || jsonb_build_object('test_code', nullif(app.meta_settings(p_studio)->>'test_code', ''));
end $$;
revoke all on function public.meta_test(uuid) from public, anon;
grant execute on function public.meta_test(uuid) to authenticated;
$u20261205000042$;
  insert into app.schema_migrations (version) values ('20261205000042_meta_test_recorded');
end $bu20261205000042$;

commit;

select (select max(version) from app.schema_migrations) as latest,
       (select count(*) from public.plans where active) as active_plans,
       (select count(*) from public.batches where active) as active_batches,
       'Shaan Fitness database is up to date' as status;
