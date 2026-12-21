-- Shaan Fitness · part 72: each client's whole YDL profile comes over (owner, 21 Dec 2026).
--
-- * Move from YDL › Members also takes the second address line, country, the emergency contact's last name, email and
--   relationship, employment status, who referred them from outside, YDL's reference number and the two tags. As
--   before, a client already here only has blanks filled; nothing typed in the app is changed.
-- * Not taken from YDL at all: Aadhaar, PAN and GST numbers.

create or replace function app.import_member_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_id uuid := app.import_find_member(p_studio, r); m public.members; v_name text := app.import_text(r, 'name');
  v_first text := app.import_text(r, 'first_name'); v_last text := app.import_text(r, 'last_name');
  v_code text := app.import_text(r, 'member_code'); v_enq text := app.import_text(r, 'enquiry_code');
  v_kind text; v_gender text := lower(coalesce(app.import_text(r, 'gender'), '')); v_phone text := app.import_phone(r->>'phone');
  v_bio text := regexp_replace(coalesce(r->>'biometric_code', ''), '\D', '', 'g'); v_active boolean;
  v_since date := coalesce(app.import_date(r, 'enquiry_date'), app.import_date(r, 'joined_on'));
begin
  if v_first is null and v_name is not null then
    v_name := regexp_replace(v_name, '\s+', ' ', 'g');
    v_first := split_part(v_name, ' ', 1);
    v_last := nullif(trim(substr(v_name, length(v_first) + 1)), '');
  end if;
  if v_first is null then raise exception 'The name is missing'; end if;
  v_kind := case when v_code is not null or lower(coalesce(r->>'kind', '')) in ('member', 'client') then 'member' else 'enquiry' end;
  v_gender := case when v_gender in ('male', 'm', 'man') then 'male' when v_gender in ('female', 'f', 'woman') then 'female' when v_gender in ('other', 'others') then 'other' end;
  v_active := case when lower(coalesce(r->>'active', '')) in ('false', 'no', 'inactive', 'deactivated', '0') then false else true end;
  if length(v_bio) > 9 then v_bio := ''; end if;      -- a phone number in the biometric column isn't a device code
  if v_id is null then
    if v_phone is null and app.import_phone(r->>'alt_phone') is null then raise exception 'The mobile number is missing'; end if;
    insert into public.members (studio_id, kind, member_code, enquiry_code, first_name, last_name, phone, alt_phone, email, gender, date_of_birth,
      enquiry_date, joined_on, source_promotion, source_enquiry, added_by, trainer_id, biometric_code, rfid, occupation, street1, city, state, pincode,
      emergency_first_name, emergency_phone, notes, active, lead_status, created_at,
      street2, country, emergency_last_name, emergency_email, emergency_relationship, employment_status, third_party_referral,
      ref_no, primary_tag, secondary_tag)
    values (p_studio, v_kind, v_code, v_enq, v_first, v_last, coalesce(v_phone, app.import_phone(r->>'alt_phone')), app.import_phone(r->>'alt_phone'),
      lower(app.import_text(r, 'email')), v_gender, app.import_date(r, 'date_of_birth'), coalesce(v_since, app.today(p_studio)),
      case when v_kind = 'member' then coalesce(app.import_date(r, 'joined_on'), app.import_date(r, 'enquiry_date')) end,
      app.import_text(r, 'source_promotion'), app.import_text(r, 'source_enquiry'), app.import_staff(p_studio, r->>'client_rep'),
      app.import_staff(p_studio, r->>'trainer'), nullif(v_bio, ''), app.import_text(r, 'rfid'), app.import_text(r, 'occupation'),
      app.import_text(r, 'street1'), app.import_text(r, 'city'), app.import_text(r, 'state'), app.import_text(r, 'pincode'),
      app.import_text(r, 'emergency_name'), app.import_phone(r->>'emergency_phone'), app.import_text(r, 'notes'), v_active,
      case when lower(coalesce(r->>'not_interested', '')) in ('true', 'yes', '1') then 'not_interested' else 'open' end,
      coalesce((v_since + time '12:00') at time zone 'Asia/Kolkata', now()),
      app.import_text(r, 'street2'), app.import_text(r, 'country'), app.import_text(r, 'emergency_last_name'),
      lower(app.import_text(r, 'emergency_email')), app.import_text(r, 'emergency_relationship'), app.import_text(r, 'employment_status'),
      app.import_text(r, 'referral'), app.import_text(r, 'ref_no'), app.import_text(r, 'primary_tag'), app.import_text(r, 'secondary_tag'));
    perform app.bump_counter(p_studio, 'member_code', v_code, null);
    perform app.bump_counter(p_studio, 'enquiry_code', v_enq, null);
    return 'added';
  end if;
  select * into m from public.members where id = v_id;
  update public.members set
    kind = case when v_kind = 'member' then 'member' else kind end,
    member_code = coalesce(member_code, v_code), enquiry_code = coalesce(enquiry_code, v_enq),
    last_name = coalesce(last_name, v_last), email = coalesce(email, lower(app.import_text(r, 'email'))), gender = coalesce(gender, v_gender),
    alt_phone = coalesce(alt_phone, app.import_phone(r->>'alt_phone')), date_of_birth = coalesce(date_of_birth, app.import_date(r, 'date_of_birth')),
    enquiry_date = coalesce(enquiry_date, app.import_date(r, 'enquiry_date')),
    joined_on = case when v_kind = 'member' and app.import_date(r, 'joined_on') is not null then least(coalesce(joined_on, app.import_date(r, 'joined_on')), app.import_date(r, 'joined_on')) else joined_on end,
    source_promotion = coalesce(source_promotion, app.import_text(r, 'source_promotion')), source_enquiry = coalesce(source_enquiry, app.import_text(r, 'source_enquiry')),
    trainer_id = coalesce(trainer_id, app.import_staff(p_studio, r->>'trainer')), biometric_code = coalesce(biometric_code, nullif(v_bio, '')),
    rfid = coalesce(rfid, app.import_text(r, 'rfid')), occupation = coalesce(occupation, app.import_text(r, 'occupation')),
    street1 = coalesce(street1, app.import_text(r, 'street1')), city = coalesce(city, app.import_text(r, 'city')), state = coalesce(state, app.import_text(r, 'state')),
    pincode = coalesce(pincode, app.import_text(r, 'pincode')), emergency_first_name = coalesce(emergency_first_name, app.import_text(r, 'emergency_name')),
    emergency_phone = coalesce(emergency_phone, app.import_phone(r->>'emergency_phone')), notes = coalesce(notes, app.import_text(r, 'notes')),
    active = case when r ? 'active' then v_active else active end,
    street2 = coalesce(street2, app.import_text(r, 'street2')), country = coalesce(country, app.import_text(r, 'country')),
    emergency_last_name = coalesce(emergency_last_name, app.import_text(r, 'emergency_last_name')),
    emergency_email = coalesce(emergency_email, lower(app.import_text(r, 'emergency_email'))),
    emergency_relationship = coalesce(emergency_relationship, app.import_text(r, 'emergency_relationship')),
    employment_status = coalesce(employment_status, app.import_text(r, 'employment_status')),
    third_party_referral = coalesce(third_party_referral, app.import_text(r, 'referral')), ref_no = coalesce(ref_no, app.import_text(r, 'ref_no')),
    primary_tag = coalesce(primary_tag, app.import_text(r, 'primary_tag')), secondary_tag = coalesce(secondary_tag, app.import_text(r, 'secondary_tag')),
    added_by = coalesce(added_by, app.import_staff(p_studio, r->>'client_rep'))
  where id = v_id;
  perform app.bump_counter(p_studio, 'member_code', v_code, null);
  perform app.bump_counter(p_studio, 'enquiry_code', v_enq, null);
  return 'updated';
end $$;
revoke all on function app.import_member_row(uuid, jsonb) from public, anon, authenticated;
