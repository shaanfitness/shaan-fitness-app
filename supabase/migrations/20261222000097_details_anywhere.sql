-- Shaan Fitness · part 81: a client who lives outside India can give their details.
-- The details asked before training wanted an Indian PIN code and an Indian mobile for the emergency contact, so a
-- client in the UK (or anywhere else) couldn't get past them. Now:
-- * the address has a country (members.country, "India" when not given); outside India any postcode is taken
--   (2 to 10 letters, digits, spaces or dashes, as "SW1A 1AA");
-- * the emergency contact's number can be from any country: kept as +<country code><number> (+447700900123), and an
--   Indian mobile as its 10 digits as before;
-- * app members (signed up from anywhere for the app) are never sent to the details screen: they have no gym door.

create or replace function app.in_india(p_country text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(nullif(lower(trim(p_country)), ''), 'india') in ('india', 'in', 'ind', 'bharat');
$$;

-- A phone from anywhere: an Indian mobile as 10 digits, any other number as +<country code><number> (8 to 15 digits).
-- p_cc is the country code the person chose (+44); a number typed with its own + code wins.
create or replace function app.any_phone(p text, p_cc text default '+91')
returns text language plpgsql immutable set search_path = '' as $$
declare v_raw text := trim(coalesce(p, '')); v_d text := coalesce(app.digits(p), ''); v_cc text := coalesce(app.digits(p_cc), '91');
begin
  if v_d = '' then return null; end if;
  if left(v_raw, 1) = '+' or left(v_raw, 2) = '00' then
    v_d := regexp_replace(v_d, '^00', '');
    if left(v_d, 2) = '91' then return app.mobile10(v_d); end if;
    return case when v_d ~ '^[1-9][0-9]{7,14}$' then '+' || v_d end;
  end if;
  if v_cc in ('', '91') then return app.mobile10(v_d); end if;
  v_d := regexp_replace(v_d, '^0+', '');          -- a UK number is often written 07700 900123
  if v_d ~ ('^' || v_cc) and length(v_d) > length(v_cc) + 5 then v_d := substr(v_d, length(v_cc) + 1); end if;
  return case when (v_cc || v_d) ~ '^[1-9][0-9]{7,14}$' and length(v_d) between 5 and 13 then '+' || v_cc || v_d end;
end $$;

create or replace function app.postcode_ok(p_code text, p_country text)
returns boolean language sql immutable set search_path = '' as $$
  select case when app.in_india(p_country) then coalesce(p_code, '') ~ '^[1-9][0-9]{5}$'
              else coalesce(trim(p_code), '') ~ '^[A-Za-z0-9][A-Za-z0-9 -]{1,9}$' end;
$$;

create or replace function app.details_missing(m public.members)
returns text[] language sql stable set search_path = '' as $$
  select array_remove(array[
    case when nullif(trim(coalesce(m.photo_url, '')), '') is null then 'photo' end,
    case when m.date_of_birth is null then 'date_of_birth' end,
    case when m.gender is null then 'gender' end,
    case when nullif(trim(coalesce(m.street1, '')), '') is null or nullif(trim(coalesce(m.city, '')), '') is null
              or not app.postcode_ok(m.pincode, m.country) then 'address' end,
    case when nullif(trim(coalesce(m.emergency_first_name, '')), '') is null
              or (app.mobile10(m.emergency_phone) is null and coalesce(m.emergency_phone, '') !~ '^\+[1-9][0-9]{7,14}$')
              or nullif(trim(coalesce(m.emergency_relationship, '')), '') is null then 'emergency' end], null);
$$;

create or replace function public.my_details(p_member uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member(p_member);
begin
  if m.id is null then return null; end if;
  return jsonb_build_object('member_id', m.id, 'studio_id', m.studio_id, 'first_name', m.first_name, 'last_name', m.last_name,
    'phone', m.phone, 'country_code', m.country_code, 'email', m.email, 'photo_url', m.photo_url, 'date_of_birth', m.date_of_birth, 'gender', m.gender,
    'street1', m.street1, 'street2', m.street2, 'city', m.city, 'state', m.state, 'country', m.country, 'pincode', m.pincode,
    'app_country', m.app_country, 'app_only', m.app_only,
    'emergency_first_name', m.emergency_first_name, 'emergency_last_name', m.emergency_last_name, 'emergency_phone', m.emergency_phone,
    'emergency_relationship', m.emergency_relationship, 'phone_verified', m.phone_verified_at is not null,
    -- App members have no gym door, so the app never stops them for these.
    'has_plan', not m.app_only and exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null),
    'missing', to_jsonb(app.details_missing(m)));
end $$;
revoke all on function public.my_details(uuid) from public, anon;
grant execute on function public.my_details(uuid) to authenticated;

create or replace function public.save_my_details(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member(nullif(p->>'member_id', '')::uuid); v_dob date; v_photo text; v_em text; v_country text;
begin
  if m.id is null then raise exception 'Sign in with your own account to add your details'; end if;
  begin v_dob := nullif(p->>'date_of_birth', '')::date; exception when others then v_dob := null; end;
  if v_dob is null or v_dob > current_date - interval '10 years' or v_dob < current_date - interval '100 years' then
    raise exception 'Enter your date of birth.';
  end if;
  if coalesce(p->>'gender', '') not in ('male', 'female', 'other') then raise exception 'Choose your gender.'; end if;
  v_country := left(coalesce(nullif(trim(coalesce(p->>'country', '')), ''), 'India'), 60);
  if app.in_india(v_country) then v_country := 'India'; end if;
  if length(trim(coalesce(p->>'street1', ''))) not between 3 and 200 then raise exception 'Enter your address.'; end if;
  if length(trim(coalesce(p->>'city', ''))) not between 2 and 80 then raise exception 'Enter your city or town.'; end if;
  if not app.postcode_ok(trim(coalesce(p->>'pincode', '')), v_country) then
    raise exception '%', case when v_country = 'India' then 'Enter your 6-digit PIN code.' else 'Enter your postcode.' end;
  end if;
  if length(trim(coalesce(p->>'emergency_first_name', ''))) not between 2 and 80 then raise exception 'Enter an emergency contact''s name.'; end if;
  v_em := app.any_phone(p->>'emergency_phone', coalesce(nullif(p->>'emergency_cc', ''), '+91'));
  if v_em is null then raise exception 'Enter your emergency contact''s mobile number, with the right country code.'; end if;
  if v_em = app.mobile10(m.phone) or v_em = app.any_phone(m.phone, m.country_code) then raise exception 'The emergency contact needs a different number from yours.'; end if;
  if length(trim(coalesce(p->>'emergency_relationship', ''))) not between 2 and 40 then raise exception 'Say how they are related to you.'; end if;
  v_photo := nullif(trim(coalesce(p->>'photo_url', '')), '');
  if v_photo is not null and v_photo is distinct from m.photo_url and v_photo !~ ('^' || m.studio_id || '/' || m.id || '/selfie-[0-9]+\.jpg$') then
    raise exception 'Take your photo again.';
  end if;
  if coalesce(v_photo, m.photo_url) is null then raise exception 'Add your photo, so the team knows you at the door.'; end if;
  update public.members set
    date_of_birth = v_dob, gender = p->>'gender', street1 = left(trim(p->>'street1'), 200), street2 = left(nullif(trim(coalesce(p->>'street2', '')), ''), 200),
    city = left(trim(p->>'city'), 80), state = left(nullif(trim(coalesce(p->>'state', '')), ''), 80), country = v_country,
    pincode = case when v_country = 'India' then trim(p->>'pincode') else upper(regexp_replace(trim(p->>'pincode'), '\s+', ' ', 'g')) end,
    emergency_first_name = left(trim(p->>'emergency_first_name'), 80), emergency_last_name = left(nullif(trim(coalesce(p->>'emergency_last_name', '')), ''), 80),
    emergency_phone = v_em, emergency_relationship = left(trim(p->>'emergency_relationship'), 40),
    photo_url = coalesce(v_photo, photo_url)
  where id = m.id
  returning * into m;
  return jsonb_build_object('missing', to_jsonb(app.details_missing(m)));
end $$;
revoke all on function public.save_my_details(jsonb) from public, anon;
grant execute on function public.save_my_details(jsonb) to authenticated;
