-- Shaan Fitness · part 40: Justdial leads come into the CRM by themselves.
--
-- * Dashboard › Online booking › Justdial (owner): the gym's own lead link, to give to Justdial (their account manager sets
--   it up), on or off, a new link (the old one stops working), a test lead, and the latest leads.
-- * Justdial calls the link for each new lead (https://www.shaanfitness.com/justdial/lead?key=…, its usual fields: leadid,
--   prefix, name, mobile, phone, email, category, area, city, date, time…). Each becomes an enquiry with source "Just Dial"
--   (or, for someone the gym already has, a follow-up on their record), a follow-up to call now, and a notification for the
--   front desk. The same lead sent twice is taken once.

create table if not exists public.justdial_leads (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  lead_id text not null,
  member_id uuid references public.members(id) on delete set null,
  name text, phone text, email text, category text, area text, city text,
  result text not null check (result in ('new', 'known', 'test', 'no_mobile')),
  raw jsonb not null default '{}',
  created_at timestamptz not null default now(),
  unique (studio_id, lead_id)
);
create index if not exists justdial_leads_recent_idx on public.justdial_leads (studio_id, created_at desc);
alter table public.justdial_leads enable row level security;
revoke all on public.justdial_leads from anon, authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time', 'lead'));

-- The front desk's notification (as in part 10, and Justdial leads).
create or replace function app.alert_follow_up()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text; v_kind text; v_title text;
begin
  select m.full_name into v_name from public.members m where m.id = new.member_id;
  if new.notes like 'Joined on the website%' then v_kind := 'signup'; v_title := v_name || ' signed up on the website';
  elsif new.notes like 'Asked for a free trial on the website%' then v_kind := 'trial'; v_title := v_name || ' asked for a free trial on the website';
  elsif new.notes like 'Asked for a free trial in the app%' then v_kind := 'trial'; v_title := v_name || ' asked for a free trial';
  elsif new.notes like 'Asked for a call back in the app%' then v_kind := 'callback'; v_title := v_name || ' asked for a call back';
  elsif new.notes like 'Wants to join%' then v_kind := 'plan'; v_title := v_name || ' wants to join';
  elsif new.notes like 'Referred by % in the app%' then v_kind := 'referral'; v_title := 'New referral: ' || v_name;
  elsif new.notes like 'New Justdial lead%' then v_kind := 'lead'; v_title := 'New Justdial lead: ' || v_name;
  else return null;
  end if;
  perform app.add_alert(new.studio_id, v_kind, new.member_id, v_title, new.notes, '/clients/' || new.member_id || '/follow-ups', new.id);
  return null;
end $$;

-- A 10-digit Indian mobile number from what Justdial sends ("919876543210", "09876543210", "9876543210,9123456789").
-- p_landline: the field may hold a landline with its STD code (0884-2345678), so a leading 0 isn't taken as a mobile's.
drop function if exists app.india_mobile(text);
create or replace function app.india_mobile(p text, p_landline boolean default false)
returns text language sql immutable as $$
  select m from (
    select case when length(d) = 10 and not (p_landline and part ~ '^\s*0') then d when length(d) = 12 and left(d, 2) = '91' then right(d, 10)
                when length(d) = 11 and left(d, 1) = '0' and not p_landline then right(d, 10) end as m, n
    from unnest(regexp_split_to_array(coalesce(p, ''), '[,;/]+')) with ordinality as x(part, n), lateral (select regexp_replace(part, '\D', '', 'g') as d) y
  ) z where m ~ '^[6-9][0-9]{9}$' order by n limit 1;
$$;

-- Justdial calls this (through the website's /justdial/lead) for each lead. Answers RECEIVED, or why not.
create or replace function public.justdial_lead(p_key text, p jsonb)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid; v_lead text; v_name text; v_phone text; v_email text; v_cat text; v_area text; v_city text; v_when text;
  v_member uuid; v_known text; v_first text; v_last text; v_id uuid; v_today date;
begin
  if coalesce(length(p_key), 0) < 32 then return 'INVALID KEY'; end if;
  select id into v_studio from public.studios
  where settings->'justdial'->>'key' = p_key and coalesce((settings->'justdial'->>'active')::boolean, true) limit 1;
  if v_studio is null then return 'INVALID KEY'; end if;
  perform pg_advisory_xact_lock(hashtext('justdial:' || v_studio::text));
  if (select count(*) from public.justdial_leads where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 120 then
    return 'TOO MANY';
  end if;

  v_name := left(regexp_replace(trim(coalesce(nullif(trim(coalesce(p->>'prefix', '') || ' ' || coalesce(p->>'name', '')), ''), p->>'company', '')), '\s+', ' ', 'g'), 80);
  v_name := nullif(regexp_replace(v_name, '^(Mr|Mrs|Ms|Miss|Dr)\.?\s+', '', 'i'), '');
  v_phone := coalesce(app.india_mobile(p->>'mobile'), app.india_mobile(p->>'phone', true));
  v_email := lower(nullif(trim(coalesce(p->>'email', '')), ''));
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := null; end if;
  v_cat := left(nullif(trim(coalesce(p->>'category', '')), ''), 120);
  v_area := left(nullif(trim(coalesce(p->>'area', p->>'brancharea', '')), ''), 120);
  v_city := left(nullif(trim(coalesce(p->>'city', '')), ''), 80);
  v_when := nullif(trim(coalesce(p->>'date', '') || ' ' || coalesce(p->>'time', '')), '');
  v_lead := left(nullif(trim(coalesce(p->>'leadid', p->>'lead_id', '')), ''), 64);
  if v_lead is null then v_lead := 'JD-' || coalesce(v_phone, 'x') || '-' || coalesce(v_when, to_char(now(), 'YYYYMMDDHH24MI')); end if;

  -- A test from the dashboard: kept in the list, nothing else.
  if coalesce(p->>'test', '') = '1' then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, area, city, result, raw)
    values (v_studio, v_lead, v_name, v_phone, v_email, v_cat, v_area, v_city, 'test', p) on conflict (studio_id, lead_id) do nothing;
    return 'RECEIVED';
  end if;
  -- The same lead again: taken once.
  if exists (select 1 from public.justdial_leads where studio_id = v_studio and lead_id = v_lead) then return 'RECEIVED'; end if;
  if v_phone is null then
    insert into public.justdial_leads (studio_id, lead_id, name, phone, email, category, area, city, result, raw)
    values (v_studio, v_lead, v_name, nullif(app.digits(coalesce(p->>'mobile', p->>'phone')), ''), v_email, v_cat, v_area, v_city, 'no_mobile', p);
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
            'From Justdial' || coalesce(': ' || v_cat, '') || coalesce(', ' || v_area, '') || coalesce(', ' || v_city, ''))
    returning id into v_member;
    v_known := null;
  end if;

  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, v_member, 'Enquiry', now(), 'open', 'Phone',
          'New Justdial lead' || coalesce(': searched "' || v_cat || '"', '')
          || coalesce(' in ' || nullif(concat_ws(', ', v_area, v_city), ''), '')
          || coalesce(' on ' || v_when, '')
          || case when v_known is not null then '. Already with you as ' || trim(v_known) || coalesce(' (gave the name ' || v_name || ')', '') else '' end
          || '. Call them now: Justdial sends the same enquiry to other gyms nearby.',
          'system')
  returning id into v_id;

  insert into public.justdial_leads (studio_id, lead_id, member_id, name, phone, email, category, area, city, result, raw)
  values (v_studio, v_lead, v_member, v_name, v_phone, v_email, v_cat, v_area, v_city, case when v_known is null then 'new' else 'known' end, p);
  return 'RECEIVED';
end $$;
revoke all on function public.justdial_lead(text, jsonb) from public;
grant execute on function public.justdial_lead(text, jsonb) to anon, authenticated;

-- The owner's card: on or off, the key for the link, the latest leads.
create or replace function public.justdial_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the Justdial link'; end if;
  select coalesce(settings->'justdial', '{}') into v from public.studios where id = p_studio;
  return jsonb_build_object(
    'active', coalesce((v->>'active')::boolean, true) and v->>'key' is not null, 'key', v->>'key', 'since', v->>'since',
    'today', (select count(*) from public.justdial_leads where studio_id = p_studio and result <> 'test' and created_at >= (app.today(p_studio)::timestamp at time zone 'Asia/Kolkata')),
    'total', (select count(*) from public.justdial_leads where studio_id = p_studio and result <> 'test'),
    'leads', coalesce((select jsonb_agg(jsonb_build_object('at', l.created_at, 'name', l.name, 'phone', l.phone, 'category', l.category,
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
  if p_new_key or v->>'key' is null then
    v := v || jsonb_build_object('key', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 'since', now());
  end if;
  v := v || jsonb_build_object('active', coalesce(p_active, true));
  update public.studios set settings = jsonb_set(settings, '{justdial}', v) where id = p_studio;
  return public.justdial_admin(p_studio);
end $$;
revoke all on function public.justdial_save(uuid, boolean, boolean) from public, anon;
grant execute on function public.justdial_save(uuid, boolean, boolean) to authenticated;
