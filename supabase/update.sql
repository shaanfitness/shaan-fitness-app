-- Shaan Fitness · database update (up to 20261225000106_privacy_and_keys)
-- Paste everything into Supabase → SQL Editor → New query, then click Run.
-- Safe to run more than once: parts the database already has are skipped.
begin;

do $guard$ begin
  if to_regclass('app.schema_migrations') is null then raise exception 'This database is not set up yet. Run setup-all.sql instead.'; end if;
  if not exists (select 1 from app.schema_migrations where version = '20261225000105_push') then
    raise exception 'This update needs % first. Ask Claude for the right update file.', '20261225000105_push'; end if;
end $guard$;

-- ===== 20261225000106_privacy_and_keys =====
do $bu20261225000106$ begin
  if exists (select 1 from app.schema_migrations where version = '20261225000106_privacy_and_keys') then raise notice 'already has 20261225000106_privacy_and_keys'; return; end if;
  execute $u20261225000106$
-- Part 87 (25 Dec 2026, Phase 0): keys out of reach, and medical details for those who care for the client.
--
-- 1. The Justdial link key moves from studios.settings (which every signed-in client of the gym can read, because the
--    app reads its settings) into studio_secrets, which no login can read. The link keeps working: the same key moves.
--    The owner's Justdial card still shows the link (owner only), and "Make a new link" now writes the new key there.
-- 2. Medical answers (member_medical) and medical documents (member_documents of a medical type, and their files in
--    the member-files bucket) are no longer readable by the front desk. They stay readable by the owner, the client's
--    coach and doctor (care team) and the client. The desk can still record a client's answers the first time (at
--    joining) but can't read them back or overwrite them. The owner can let the desk read them again only by giving a
--    written reason (Fitness Center Settings › Privacy), which is kept with the date and who decided.
-- Nothing else changes. Safe to run twice.

-- 1. Justdial key ---------------------------------------------------------------------------------------------------
-- studio_secrets only takes known key names. Part 86 rewrote the check as '{a,b}'::text[], so the names are read with
-- a pattern that fits both spellings (every name has an underscore; SQL words don't), plus any name already stored,
-- plus part 86's two notification keys (so the result never depends on which earlier step last rewrote the check).
do $do$
declare c record; v_keys text[];
begin
  for c in select conname, pg_get_constraintdef(oid) def from pg_constraint where conrelid = 'public.studio_secrets'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%key%' loop
    select array_agg(distinct m[1]) into v_keys from regexp_matches(c.def, '([a-z][a-z0-9]*_[a-z0-9_]+)', 'g') m;
    v_keys := coalesce(v_keys, '{}') || coalesce((select array_agg(distinct key) from public.studio_secrets), '{}');
    if not ('justdial_key' = any (v_keys)) then
      execute format('alter table public.studio_secrets drop constraint %I', c.conname);
      execute format('alter table public.studio_secrets add constraint %I check (key = any (%L::text[]))', c.conname,
        array(select distinct k from unnest(v_keys || array['justdial_key', 'push_vapid_public', 'push_vapid_private']) k order by 1));
    end if;
  end loop;
end $do$;

insert into public.studio_secrets (studio_id, key, value, updated_at)
select id, 'justdial_key', settings->'justdial'->>'key', coalesce((settings->'justdial'->>'since')::timestamptz, now())
from public.studios where nullif(settings->'justdial'->>'key', '') is not null
-- A key in the settings is the one in use (only the functions before part 87 write it there), so it wins.
on conflict (studio_id, key) do update set value = excluded.value, updated_at = excluded.updated_at;
update public.studios set settings = settings #- '{justdial,key}' where settings->'justdial' ? 'key';

create or replace function app.justdial_key(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select value from public.studio_secrets where studio_id = p_studio and key = 'justdial_key';
$$;
revoke all on function app.justdial_key(uuid) from public, anon, authenticated;

create or replace function public.justdial_lead(p_key text, p jsonb)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid; v_lead text; v_name text; v_phone text; v_email text; v_cat text; v_area text; v_city text; v_when text; v_req text;
  v_member uuid; v_known text; v_first text; v_last text; v_id uuid; v_today date; v_raw_phone text; v_note text;
begin
  if coalesce(length(p_key), 0) < 32 then return 'INVALID KEY'; end if;
  select s.studio_id into v_studio from public.studio_secrets s join public.studios st on st.id = s.studio_id
  where s.key = 'justdial_key' and s.value = p_key and coalesce((st.settings->'justdial'->>'active')::boolean, true) limit 1;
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

-- The owner's card: as in part 65, with the key from studio_secrets.
create or replace function public.justdial_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb; v_key text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  v_key := app.justdial_key(p_studio);
  return jsonb_build_object(
    'active', coalesce((v->>'active')::boolean, true) and v_key is not null, 'key', v_key, 'since', v->>'since',
    'today', (select count(*) from public.justdial_leads where studio_id = p_studio and result not in ('test', 'repeat') and created_at >= (app.today(p_studio)::timestamp at time zone 'Asia/Kolkata')),
    'total', (select count(*) from public.justdial_leads where studio_id = p_studio and result not in ('test', 'repeat')),
    'leads', coalesce((select jsonb_agg(jsonb_build_object('at', l.created_at, 'name', l.name, 'phone', l.phone, 'category', l.category, 'requirement', l.requirement,
               'area', nullif(concat_ws(', ', l.area, l.city), ''), 'result', l.result, 'member_id', l.member_id) order by l.created_at desc)
             from (select * from public.justdial_leads where studio_id = p_studio order by created_at desc limit 20) l), '[]'::jsonb));
end $$;
revoke all on function public.justdial_admin(uuid) from public, anon;
grant execute on function public.justdial_admin(uuid) to authenticated;

-- Turn it on or off, or make a new key (the old link stops working at once).
create or replace function public.justdial_save(p_studio uuid, p_active boolean, p_new_key boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  if p_new_key or app.justdial_key(p_studio) is null then
    insert into public.studio_secrets (studio_id, key, value, updated_at)
    values (p_studio, 'justdial_key', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), now())
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = excluded.updated_at;
    v := v || jsonb_build_object('since', now());
  end if;
  v := (v - 'key') || jsonb_build_object('active', coalesce(p_active, true));
  update public.studios set settings = jsonb_set(settings, '{justdial}', v) where id = p_studio;
  return public.justdial_admin(p_studio);
end $$;
revoke all on function public.justdial_save(uuid, boolean, boolean) from public, anon;
grant execute on function public.justdial_save(uuid, boolean, boolean) to authenticated;

-- 2. Medical details ---------------------------------------------------------------------------------------------------
-- The owner's decision, kept in settings.privacy: {desk_medical, reason, decided_at, decided_by}. Off unless decided.
create or replace function app.desk_sees_medical(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (settings->'privacy'->>'desk_medical')::boolean from public.studios where id = p_studio), false);
$$;
revoke all on function app.desk_sees_medical(uuid) from public, anon;
grant execute on function app.desk_sees_medical(uuid) to authenticated;

-- Document types that hold health information (the YDL list has "Medical History" and "CLIENT FITNESS DOCUMENTS").
create or replace function app.is_medical_doc_type(p_type text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_type, '') ~* '(medical|health|fitness|par-?q|doctor|prescription|report)';
$$;
grant execute on function app.is_medical_doc_type(text) to authenticated;

-- Whether a stored file is a medical document (reads member_documents whatever the caller may see).
create or replace function app.is_medical_document(p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.member_documents d where d.path = p_path and app.is_medical_doc_type(d.doc_type));
$$;
revoke all on function app.is_medical_document(text) from public, anon;
grant execute on function app.is_medical_document(text) to authenticated;

-- Who reads a client's medical details: the owner, the desk only if the owner decided so, the care team, the client.
create or replace function app.sees_medical(p_studio uuid, p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_owner(p_studio) or (app.is_desk(p_studio) and app.desk_sees_medical(p_studio))
      or app.in_care_team(p_member) or app.is_self(p_member);
$$;
revoke all on function app.sees_medical(uuid, uuid) from public, anon;
grant execute on function app.sees_medical(uuid, uuid) to authenticated;

drop policy if exists medical_read on public.member_medical;
create policy medical_read on public.member_medical for select to authenticated
  using (studio_id in (select app.owner_studios())
         or (studio_id in (select app.desk_studios()) and app.desk_sees_medical(studio_id))
         or member_id in (select app.my_care_members())
         or member_id in (select app.my_member_ids()));

drop policy if exists documents_read on public.member_documents;
create policy documents_read on public.member_documents for select to authenticated
  using (studio_id in (select app.owner_studios())
         or (studio_id in (select app.desk_studios()) and (not app.is_medical_doc_type(doc_type) or app.desk_sees_medical(studio_id)))
         or member_id in (select app.my_care_members())
         or member_id in (select app.my_member_ids()));

do $$
begin
  if to_regclass('storage.objects') is null then return; end if;
  execute $p$ drop policy if exists member_files_read on storage.objects $p$;
  execute $p$ create policy member_files_read on storage.objects for select to authenticated
    using (bucket_id = 'member-files' and (
             (app.is_desk((split_part(name, '/', 1))::uuid)
              and (app.is_owner((split_part(name, '/', 1))::uuid) or app.desk_sees_medical((split_part(name, '/', 1))::uuid)
                   or not app.is_medical_document(name)))
             or app.in_care_team((split_part(name, '/', 2))::uuid) or app.is_self((split_part(name, '/', 2))::uuid))) $p$;
end $$;

-- The desk records a client's answers the first time; changing recorded answers is for those who can read them.
create or replace function public.save_medical(p_member uuid, p_answers jsonb, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_member;
  if m.id is null then raise exception 'Client not found'; end if;
  if not (app.is_desk(m.studio_id) or app.in_care_team(m.id) or app.is_self(m.id)) then raise exception 'Not allowed'; end if;
  if not app.sees_medical(m.studio_id, m.id)
     and exists (select 1 from public.member_medical where member_id = m.id and (answers <> '{}'::jsonb or note is not null)) then
    raise exception 'This client''s medical answers are already recorded. The owner or the client''s coach can change them.';
  end if;
  insert into public.member_medical (member_id, studio_id, answers, note, updated_by, updated_at)
  values (m.id, m.studio_id, coalesce(p_answers, '{}'::jsonb), nullif(trim(p_note), ''), app.my_staff_id(m.studio_id), now())
  on conflict (member_id) do update set answers = excluded.answers, note = excluded.note, updated_by = excluded.updated_by, updated_at = now();
end $$;

-- What the client profile may show: 'full', or for the desk 'record' (nothing yet: may record) / 'recorded' (on file, hidden).
create or replace function public.medical_access(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_at timestamptz;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or not (app.is_staff(m.studio_id) or app.is_self(m.id)) then raise exception 'Client not found'; end if;
  if app.sees_medical(m.studio_id, m.id) then return jsonb_build_object('access', 'full'); end if;
  if not app.is_desk(m.studio_id) then return jsonb_build_object('access', 'none'); end if;
  select updated_at into v_at from public.member_medical where member_id = m.id and (answers <> '{}'::jsonb or note is not null);
  return jsonb_build_object('access', case when v_at is null then 'record' else 'recorded' end, 'recorded_at', v_at);
end $$;
revoke all on function public.medical_access(uuid) from public, anon;
grant execute on function public.medical_access(uuid) to authenticated;

-- The owner's decision. Turning desk access on needs a reason (a business or legal requirement), kept in the settings
-- and in the activity log.
create or replace function public.privacy_save(p_studio uuid, p_desk_medical boolean, p_reason text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change who sees medical details'; end if;
  if coalesce(p_desk_medical, false) and length(trim(coalesce(p_reason, ''))) < 15 then
    raise exception 'Write the business or legal reason the front desk needs medical details (at least 15 characters).';
  end if;
  v := jsonb_build_object('desk_medical', coalesce(p_desk_medical, false),
                          'reason', case when coalesce(p_desk_medical, false) then trim(p_reason) end,
                          'decided_at', now(), 'decided_by', auth.uid());
  update public.studios set settings = jsonb_set(settings, '{privacy}', v) where id = p_studio;
  insert into public.activity_log (studio_id, actor, table_name, row_id, action, changes)
  values (p_studio, auth.uid(), 'studios', p_studio, 'update', jsonb_build_object('privacy', v));
  return v;
end $$;
revoke all on function public.privacy_save(uuid, boolean, text) from public, anon;
grant execute on function public.privacy_save(uuid, boolean, text) to authenticated;
$u20261225000106$;
  insert into app.schema_migrations (version) values ('20261225000106_privacy_and_keys');
end $bu20261225000106$;

commit;

select (select max(version) from app.schema_migrations) as latest,
       (select count(*) from public.plans where active) as active_plans,
       (select count(*) from public.batches where active) as active_batches,
       'Shaan Fitness database is up to date' as status;
