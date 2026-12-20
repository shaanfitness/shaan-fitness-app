-- Shaan Fitness · part 65: Justdial leads, whatever Justdial calls its fields.
--
-- Justdial publishes no field list, and set-ups differ. The lead link now takes the usual other names too
-- (full_name / customer_name, mobile_no / contact_no, service, email_id …), with spaces, dashes and underscores ignored,
-- and keeps what the person wrote (requirement / message / comments / remarks) on the enquiry and the follow-up.
-- The same mobile sent again within a day under a new lead id is listed as "Sent again": no second follow-up or
-- notification, so a repeat or test push doesn't send the desk to call the same person twice.
-- A lead for someone who already has an open enquiry call today goes on that call (it used to stop with an error).

alter table public.justdial_leads add column if not exists requirement text;
alter table public.justdial_leads drop constraint if exists justdial_leads_result_check;
alter table public.justdial_leads add constraint justdial_leads_result_check check (result in ('new', 'known', 'repeat', 'test', 'no_mobile'));

-- The first field that has a value, by its names in order (names compared without case, spaces, dashes or underscores).
create or replace function app.jd_pick(p jsonb, variadic k text[])
returns text language sql immutable set search_path = '' as $$
  select v from (
    select nullif(trim(e.value #>> '{}'), '') as v, u.n
    from unnest(k) with ordinality as u(name, n)
    join jsonb_each(p) e on regexp_replace(lower(e.key), '[^a-z0-9]', '', 'g') = u.name
  ) x where v is not null order by n limit 1;
$$;

create or replace function public.justdial_lead(p_key text, p jsonb)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid; v_lead text; v_name text; v_phone text; v_email text; v_cat text; v_area text; v_city text; v_when text; v_req text;
  v_member uuid; v_known text; v_first text; v_last text; v_id uuid; v_today date; v_raw_phone text; v_note text;
begin
  if coalesce(length(p_key), 0) < 32 then return 'INVALID KEY'; end if;
  select id into v_studio from public.studios
  where settings->'justdial'->>'key' = p_key and coalesce((settings->'justdial'->>'active')::boolean, true) limit 1;
  if v_studio is null then return 'INVALID KEY'; end if;
  perform pg_advisory_xact_lock(hashtext('justdial:' || v_studio::text));
  if (select count(*) from public.justdial_leads where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 120 then
    return 'TOO MANY';
  end if;
  p := coalesce(p, '{}'::jsonb);

  v_name := trim(coalesce(app.jd_pick(p, 'prefix', 'salutation'), '') || ' '
                 || coalesce(app.jd_pick(p, 'name', 'fullname', 'customername', 'leadname', 'contactname', 'personname', 'username', 'company', 'companyname'), ''));
  v_name := left(regexp_replace(v_name, '\s+', ' ', 'g'), 80);
  v_name := nullif(regexp_replace(v_name, '^(Mr|Mrs|Ms|Miss|Dr)\.?\s+', '', 'i'), '');
  v_name := nullif(regexp_replace(v_name, '^(Mr|Mrs|Ms|Miss|Dr)\.?$', '', 'i'), '');
  v_phone := coalesce(app.india_mobile(app.jd_pick(p, 'mobile', 'mobileno', 'mobilenumber', 'customermobile', 'cellno', 'contactmobile')),
                      app.india_mobile(app.jd_pick(p, 'phone', 'phoneno', 'phonenumber', 'contact', 'contactno', 'contactnumber', 'landline'), true));
  v_raw_phone := app.jd_pick(p, 'mobile', 'mobileno', 'mobilenumber', 'customermobile', 'cellno', 'contactmobile', 'phone', 'phoneno', 'phonenumber', 'contact', 'contactno', 'contactnumber', 'landline');
  v_email := lower(app.jd_pick(p, 'email', 'emailid', 'emailaddress', 'customeremail', 'mail'));
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := null; end if;
  v_cat := left(app.jd_pick(p, 'category', 'categoryname', 'service', 'servicename', 'searchedfor', 'keyword'), 120);
  v_req := left(regexp_replace(app.jd_pick(p, 'requirement', 'requirements', 'message', 'comments', 'comment', 'remarks', 'remark', 'query', 'enquiry', 'description', 'notes'), '\s+', ' ', 'g'), 300);
  v_area := left(app.jd_pick(p, 'area', 'brancharea', 'locality', 'location'), 120);
  v_city := left(app.jd_pick(p, 'city', 'branchcity'), 80);
  v_when := coalesce(nullif(trim(coalesce(app.jd_pick(p, 'date', 'leaddate'), '') || ' ' || coalesce(app.jd_pick(p, 'time', 'leadtime'), '')), ''),
                     app.jd_pick(p, 'datetime', 'createdat', 'leaddatetime'));
  v_lead := left(app.jd_pick(p, 'leadid', 'enquiryid', 'id'), 64);
  if v_lead is null then v_lead := 'JD-' || coalesce(v_phone, 'x') || '-' || coalesce(v_when, to_char(now(), 'YYYYMMDDHH24MI')); end if;

  -- A test from the dashboard: kept in the list, nothing else.
  if coalesce(p->>'test', '') = '1' then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, 'test', p) on conflict (studio_id, lead_id) do nothing;
    return 'RECEIVED';
  end if;
  -- The same lead again: taken once.
  if exists (select 1 from public.justdial_leads where studio_id = v_studio and lead_id = v_lead) then return 'RECEIVED'; end if;
  if v_phone is null then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_name, nullif(app.digits(v_raw_phone), ''), v_email, v_cat, v_req, v_area, v_city, 'no_mobile', p);
    return 'RECEIVED';
  end if;
  -- The same mobile within a day under another lead id: listed, but the desk already has a call for them.
  select l.member_id into v_member from public.justdial_leads l
  where l.studio_id = v_studio and l.phone = v_phone and l.result in ('new', 'known', 'repeat') and l.created_at > now() - interval '24 hours'
  order by l.created_at desc limit 1;
  if found then
    insert into public.justdial_leads (studio_id, lead_id, member_id, name, phone, email, category, requirement, area, city, result, raw)
    values (v_studio, v_lead, v_member, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, 'repeat', p);
    return 'RECEIVED';
  end if;

  v_today := app.today(v_studio);
  select m.id, coalesce(m.member_code, m.enquiry_code, '') || ' ' || m.full_name into v_member, v_known
  from public.members m
  where m.studio_id = v_studio and m.deleted_at is null and app.same_phone(m.phone, v_phone)
  order by (m.kind = 'member') desc, m.created_at desc limit 1;
  if v_member is null then
    v_first := left(coalesce(split_part(v_name, ' ', 1), 'Justdial'), 60);
    v_last := left(coalesce(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), case when v_name is null then 'lead' end), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, v_email, 'Just Dial', v_today,
            'From Justdial' || coalesce(': ' || v_cat, '') || coalesce(', ' || v_area, '') || coalesce(', ' || v_city, '')
            || coalesce('. They wrote: "' || v_req || '"', ''))
    returning id into v_member;
    v_known := null;
  end if;

  v_note := 'New Justdial lead' || coalesce(': searched "' || v_cat || '"', '')
          || coalesce(' in ' || nullif(concat_ws(', ', v_area, v_city), ''), '')
          || coalesce(' on ' || v_when, '')
          || coalesce('. They wrote: "' || v_req || '"', '')
          || case when v_known is not null then '. Already with you as ' || trim(v_known) || coalesce(' (gave the name ' || v_name || ')', '') else '' end
          || '. Call them now: Justdial sends the same enquiry to other gyms nearby.';
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, v_member, 'Enquiry', now(), 'open', 'Phone', v_note, 'system')
  on conflict do nothing
  returning id into v_id;
  -- They already have an open enquiry call for today (one per client a day): the lead goes on it and the desk is told.
  -- (In part 40 this stopped the lead with an error, and Justdial would have sent it again.)
  if v_id is null then
    update public.follow_ups f set notes = left(coalesce(f.notes || E'\n', '') || v_note, 4000)
    where f.id = (select x.id from public.follow_ups x where x.member_id = v_member and x.type = 'Enquiry' and x.status = 'open'
                    and (x.due_at at time zone 'Asia/Kolkata')::date = (now() at time zone 'Asia/Kolkata')::date order by x.created_at desc limit 1)
    returning f.id into v_id;
    perform app.add_alert(v_studio, 'lead', v_member, 'New Justdial lead: ' || (select m.full_name from public.members m where m.id = v_member),
                          v_note, '/clients/' || v_member || '/follow-ups', v_id);
  end if;

  insert into public.justdial_leads (studio_id, lead_id, member_id, name, phone, email, category, requirement, area, city, result, raw)
  values (v_studio, v_lead, v_member, v_name, v_phone, v_email, v_cat, v_req, v_area, v_city, case when v_known is null then 'new' else 'known' end, p);
  return 'RECEIVED';
end $$;
revoke all on function public.justdial_lead(text, jsonb) from public;
grant execute on function public.justdial_lead(text, jsonb) to anon, authenticated;

-- The owner's card: as in part 40, with what each lead wrote.
create or replace function public.justdial_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  return jsonb_build_object(
    'active', coalesce((v->>'active')::boolean, true) and v->>'key' is not null, 'key', v->>'key', 'since', v->>'since',
    'today', (select count(*) from public.justdial_leads where studio_id = p_studio and result not in ('test', 'repeat') and created_at >= (app.today(p_studio)::timestamp at time zone 'Asia/Kolkata')),
    'total', (select count(*) from public.justdial_leads where studio_id = p_studio and result not in ('test', 'repeat')),
    'leads', coalesce((select jsonb_agg(jsonb_build_object('at', l.created_at, 'name', l.name, 'phone', l.phone, 'category', l.category, 'requirement', l.requirement,
               'area', nullif(concat_ws(', ', l.area, l.city), ''), 'result', l.result, 'member_id', l.member_id) order by l.created_at desc)
             from (select * from public.justdial_leads where studio_id = p_studio order by created_at desc limit 20) l), '[]'::jsonb));
end $$;
revoke all on function public.justdial_admin(uuid) from public, anon;
grant execute on function public.justdial_admin(uuid) to authenticated;
