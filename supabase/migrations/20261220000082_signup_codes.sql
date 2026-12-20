-- Shaan Fitness · part 66: joining on the website is confirmed with a code from the gym's own mailbox.
--
-- Joining used Supabase's confirm-email link: it came from "Supabase Auth", Supabase's own mail service reaches only the
-- project's team (so clients mostly never got it), and the link opened the old Netlify address. Now the website sends a
-- 6-digit code from the gym's mailbox (Email Manager, with the gym's name on it); the person types it on the page, and
-- the account is made with the email confirmed and signed in at once. A login left unconfirmed from before is confirmed
-- the same way from the sign-in page. With no mailbox connected yet, the website still uses Supabase's email.

alter table app.otp_codes drop constraint if exists otp_codes_purpose_check;
alter table app.otp_codes add constraint otp_codes_purpose_check check (purpose in ('booking', 'reset', 'signup', 'confirm'));

-- A Supabase login with a confirmed email, no password yet, and these details on it (part 23's helper, with details).
create or replace function app.make_auth_user_meta(p_email text, p_meta jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid(); cols text[] := '{}'; vals text[] := '{}'; c text;
  v_meta jsonb := coalesce(p_meta, '{}'::jsonb) || jsonb_build_object('email_verified', true);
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
revoke all on function app.make_auth_user_meta(text, jsonb) from public, anon, authenticated;

create or replace function app.make_auth_user(p_email text, p_name text, p_phone text)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
begin
  return app.make_auth_user_meta(p_email, jsonb_build_object('full_name', p_name, 'phone', p_phone, 'signup', 'booking'));
end $$;
revoke all on function app.make_auth_user(text, text, text) from public, anon, authenticated;

-- Whether joining on the website is open, and its studio.
create or replace function app.signup_studio(p_slug text)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v uuid := app.booking_studio(p_slug);
begin
  if v is null or not coalesce((select (s.settings->'app'->>'can_sign_up')::boolean from public.studios s where s.id = v), true) then
    raise exception 'Joining online is closed right now. Please call or WhatsApp us.';
  end if;
  return v;
end $$;
revoke all on function app.signup_studio(text) from public, anon, authenticated;

create or replace function app.signup_email(p text)
returns text language plpgsql immutable set search_path = '' as $$
declare v text := lower(trim(coalesce(p, '')));
begin
  if length(v) > 200 or v !~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' or v like '%@mobile.shaanfitness.com' then
    raise exception 'Enter a valid email address.';
  end if;
  return v;
end $$;

-- Join, step 1: the code goes to their email from the gym's mailbox. {sent: false} when no mailbox is connected
-- (the website then uses Supabase's email, as before).
create or replace function public.site_signup_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.signup_studio(p->>'studio'); v_email text := app.signup_email(p->>'email'); v_user uuid; v_conf timestamptz;
begin
  select u.id, u.email_confirmed_at into v_user, v_conf from auth.users u where lower(u.email) = v_email limit 1;
  if v_user is not null and v_conf is not null then
    raise exception 'This email already has an account. Sign in, or use Forgot password.';
  end if;
  if not app.channel_ready(v_studio, 'email') or not app.http_ready() then return jsonb_build_object('sent', false); end if;
  return app.otp_issue(v_studio, 'signup', 'email', v_email, v_user);
end $$;
revoke all on function public.site_signup_start(jsonb) from public;
grant execute on function public.site_signup_start(jsonb) to anon, authenticated;

-- Join, step 2: the right code makes the login (email confirmed, their password) with the details they gave; the
-- sign-up trigger then links it to their client record, or makes the website enquiry and the desk's follow-up.
create or replace function public.site_signup_finish(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  o app.otp_codes; v_email text := app.signup_email(p->>'email'); v_first text := left(trim(coalesce(p->>'first_name', '')), 60);
  v_last text := nullif(left(trim(coalesce(p->>'last_name', '')), 60), ''); v_phone text := app.mobile10(p->>'phone');
  v_meta jsonb; v_user uuid; v_conf timestamptz;
begin
  if v_first = '' then raise exception 'Enter your first name.'; end if;
  if v_phone is null then raise exception 'Enter a 10-digit mobile number.'; end if;
  perform app.check_password(p->>'password');
  o := app.otp_check(p->>'token', p->>'code');
  if o.purpose <> 'signup' or o.channel <> 'email' or o.address <> v_email then raise exception 'Ask for a new code.'; end if;
  v_meta := jsonb_build_object(
    'signup', 'website', 'studio', (select s.slug from public.studios s where s.id = o.studio_id),
    'first_name', v_first, 'last_name', v_last, 'full_name', trim(v_first || ' ' || coalesce(v_last, '')), 'phone', v_phone,
    'gender', case when p->>'gender' in ('male', 'female', 'other') then p->>'gender' end,
    'interest', nullif(left(trim(coalesce(p->>'interest', '')), 120), ''),
    'plan', case when coalesce(p->>'plan', '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p->>'plan' end,
    'privacy_version', nullif(left(coalesce(p->>'privacy_version', ''), 40), ''));
  select u.id, u.email_confirmed_at into v_user, v_conf from auth.users u where lower(u.email) = v_email limit 1 for update;
  if v_user is not null and v_conf is not null then
    raise exception 'This email already has an account. Sign in, or use Forgot password.';
  end if;
  if v_user is null then
    v_user := app.make_auth_user_meta(v_email, v_meta);
  else
    -- A login left unconfirmed by Supabase's old link: it is theirs now that the code proved the email.
    update auth.users set raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) || v_meta || '{"email_verified": true}'::jsonb,
                          email_confirmed_at = now()
    where id = v_user;
  end if;
  perform app.set_any_password(v_user, p->>'password');
  update app.otp_codes set used_at = now() where id = o.id;
  return jsonb_build_object('email', v_email);
end $$;
revoke all on function public.site_signup_finish(jsonb) from public;
grant execute on function public.site_signup_finish(jsonb) to anon, authenticated;

-- Sign-in for a login Supabase left unconfirmed: a code to that email confirms it.
create or replace function public.email_confirm_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); v_email text := app.signup_email(p->>'email'); v_user uuid;
begin
  select u.id into v_user from auth.users u where lower(u.email) = v_email and u.email_confirmed_at is null limit 1;
  if v_user is null then raise exception 'This email is already confirmed. Sign in, or use Forgot password.'; end if;
  if v_studio is null or not app.channel_ready(v_studio, 'email') or not app.http_ready() then return jsonb_build_object('sent', false); end if;
  return app.otp_issue(v_studio, 'confirm', 'email', v_email, v_user);
end $$;
revoke all on function public.email_confirm_start(jsonb) from public;
grant execute on function public.email_confirm_start(jsonb) to anon, authenticated;

create or replace function public.email_confirm_finish(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare o app.otp_codes; v_email text;
begin
  o := app.otp_check(p->>'token', p->>'code');
  if o.purpose <> 'confirm' or o.user_id is null then raise exception 'Ask for a new code.'; end if;
  update auth.users set email_confirmed_at = now() where id = o.user_id and email_confirmed_at is null returning email into v_email;
  update app.otp_codes set used_at = now() where id = o.id;
  return jsonb_build_object('email', coalesce(v_email, o.address));
end $$;
revoke all on function public.email_confirm_finish(jsonb) from public;
grant execute on function public.email_confirm_finish(jsonb) to anon, authenticated;
