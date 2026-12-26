-- Down script for part 87 (20261225000106_privacy_and_keys): puts back exactly what part 86/85 had.
-- EMERGENCY USE ONLY, after a backup, and only if part 87 itself causes a problem. It re-opens medical details to the
-- front desk and puts the Justdial key back where every client can read it. Tested in CI (scripts/ci/check_rollback.py).
begin;
-- The Justdial key goes back into the settings (the same key: the link keeps working).
update public.studios s set settings = jsonb_set(s.settings, '{justdial}', coalesce(s.settings->'justdial', '{}') || jsonb_build_object('key', x.value))
  from public.studio_secrets x where x.studio_id = s.id and x.key = 'justdial_key';
delete from public.studio_secrets where key = 'justdial_key';
update public.studios set settings = settings #- '{privacy}' where settings ? 'privacy';
CREATE OR REPLACE FUNCTION public.justdial_lead(p_key text, p jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$
;
CREATE OR REPLACE FUNCTION public.justdial_admin(p_studio uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$
;
CREATE OR REPLACE FUNCTION public.justdial_save(p_studio uuid, p_active boolean, p_new_key boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  if p_new_key or v->>'key' is null then
    v := v || jsonb_build_object('key', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 'since', now());
  end if;
  v := v || jsonb_build_object('active', coalesce(p_active, true));
  update public.studios set settings = jsonb_set(settings, '{justdial}', v) where id = p_studio;
  return public.justdial_admin(p_studio);
end $function$
;
CREATE OR REPLACE FUNCTION public.save_medical(p_member uuid, p_answers jsonb, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.members;
begin
  select * into m from public.members where id = p_member;
  if m.id is null then raise exception 'Client not found'; end if;
  if not (app.is_desk(m.studio_id) or app.in_care_team(m.id) or app.is_self(m.id)) then raise exception 'Not allowed'; end if;
  insert into public.member_medical (member_id, studio_id, answers, note, updated_by, updated_at)
  values (m.id, m.studio_id, coalesce(p_answers, '{}'::jsonb), nullif(trim(p_note), ''), app.my_staff_id(m.studio_id), now())
  on conflict (member_id) do update set answers = excluded.answers, note = excluded.note, updated_by = excluded.updated_by, updated_at = now();
end $function$
;
drop policy if exists documents_read on public.member_documents;
create policy documents_read on public.member_documents as PERMISSIVE for SELECT to authenticated using (((studio_id IN ( SELECT app.desk_studios() AS desk_studios)) OR (member_id IN ( SELECT app.my_care_members() AS my_care_members)) OR (member_id IN ( SELECT app.my_member_ids() AS my_member_ids))));
drop policy if exists medical_read on public.member_medical;
create policy medical_read on public.member_medical as PERMISSIVE for SELECT to authenticated using (((studio_id IN ( SELECT app.desk_studios() AS desk_studios)) OR (member_id IN ( SELECT app.my_care_members() AS my_care_members)) OR (member_id IN ( SELECT app.my_member_ids() AS my_member_ids))));
do $$ begin
  if to_regclass('storage.objects') is null then return; end if;
  execute 'drop policy if exists member_files_read on storage.objects';
  execute 'create policy member_files_read on storage.objects as PERMISSIVE for SELECT to authenticated using (((bucket_id = ''member-files''::text) AND (app.is_desk((split_part(name, ''/''::text, 1))::uuid) OR app.in_care_team((split_part(name, ''/''::text, 2))::uuid) OR app.is_self((split_part(name, ''/''::text, 2))::uuid))))';
end $$;
drop function if exists public.medical_access(uuid);
drop function if exists public.privacy_save(uuid, boolean, text);
drop function if exists app.sees_medical(uuid, uuid);
drop function if exists app.is_medical_document(text);
drop function if exists app.is_medical_doc_type(text);
drop function if exists app.desk_sees_medical(uuid);
drop function if exists app.justdial_key(uuid);
-- studio_secrets keeps accepting the name justdial_key (harmless).
delete from app.schema_migrations where version = '20261225000106_privacy_and_keys';
commit;
