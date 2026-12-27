-- Part 88 (27 Dec 2026): referral partners.
--
-- A partner (a local influencer like Youga, a doctor, anyone who sends people) has a client account at Shaan Fitness and
-- a link to the coaching pop-up: www.shaanfitness.com/book?ref=<code> (utm_source=<code>&utm_medium=referral is added
-- for the funnel). The questions decide the plan, as for everyone. Whoever comes through the link and leaves their
-- details is that partner's referral, whatever the questions point them to (Advanced Training, Elite or VIP Coaching,
-- Day Club): members.referred_by_member_id is the partner's client account, so Clients › Client Referrals and the
-- partner's own client profile list them, like a client's referral.
-- * The owner adds a partner in Online booking › Referral partners: name, mobile, type and link code. Their client
--   account is the one with that mobile, or a new one; they sign in to the app like any client.
-- * Partners by profession: influencers and creators; doctors, physiotherapists, dietitians; coaches and trainers;
--   companies (HR, wellness); others. Each has a profile for their work (an influencer's handle and audience, a
--   doctor's specialty and clinic, a company's team size), which they keep up to date themselves in the app.
-- * The app gives each partner a dashboard for their profession: their link at work for creators (how many opened it,
--   came, are pending, joined and paid); "refer a patient" or "refer someone" for doctors, therapists, coaches and
--   companies, with what the coach should know, and how regularly that person trains when they agreed to share it.
--   For each referral: their first name and initial, plan, dates, amount paid and status. Never a mobile, email,
--   photo or other personal detail, and nothing a partner can change but their own profile.
-- * A link's code is kept on the visitor's phone for 30 days (like a team member's link). A team member's code is
--   always the team member's.
-- * Recorded at the WhatsApp-number step (booking_plan_lead), when a booking becomes an enquiry for the desk
--   (app.booking_lead) and when it's paid (app.booking_finalize): both set the booking's client.
-- * First come, first kept: someone already referred (by a client, the team or anyone), or known to the studio before,
--   keeps what they have. A partner is never their own referral.
-- * When a partner is added, people who came through their code in the 30 days before are added too (Youga's link went
--   out on 27 Dec 2026, before this part).
-- Rewards for partners are for later: the referral statuses are what they would be paid on.

create table if not exists public.referral_partners (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  code text not null check (code ~ '^[a-z0-9-]{2,24}$'),
  kind text not null default 'other' check (kind in ('influencer', 'doctor', 'physio', 'dietitian', 'coach', 'corporate', 'other')),
  -- Their profile, by profession: handle, audience, niche; specialty, practice, registration, qualification;
  -- discipline, organisation; company, team_size; profession; city, about.
  profile jsonb not null default '{}'::jsonb,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index if not exists referral_partners_code_idx on public.referral_partners (studio_id, code);
create unique index if not exists referral_partners_member_idx on public.referral_partners (member_id);
alter table public.referral_partners enable row level security;
drop policy if exists referral_partners_read on public.referral_partners;
create policy referral_partners_read on public.referral_partners for select to authenticated using (app.is_desk(studio_id));
grant select on public.referral_partners to authenticated;
-- People a partner referred directly from the app (a doctor's patient, a coach's athlete): what the coach should know,
-- and whether they agreed to share how regularly they train with the partner.
create table if not exists public.partner_referrals (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  partner_id uuid not null references public.referral_partners(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  note text check (length(note) <= 400),
  share_progress boolean not null default false,
  created_at timestamptz not null default now(),
  unique (partner_id, member_id)
);
alter table public.partner_referrals enable row level security;
drop policy if exists partner_referrals_read on public.partner_referrals;
create policy partner_referrals_read on public.partner_referrals for select to authenticated using (app.is_desk(studio_id));
grant select on public.partner_referrals to authenticated;

-- The partner whose link someone came through (with referred_by_member_id, the partner's client account).
alter table public.members add column if not exists referral_partner_id uuid references public.referral_partners(id) on delete set null;
create index if not exists members_referral_partner_idx on public.members (referral_partner_id) where referral_partner_id is not null;

-- The partner a visitor's link names: ?ref=<code> (the source's "staff"), or utm_source=<code> with utm_medium=referral.
create or replace function app.partner_of(p_studio uuid, p_source jsonb)
returns uuid language sql stable security definer set search_path = '' as $$
  with c as (select lower(nullif(trim(p_source->>'staff'), '')) as ref,
                    case when p_source->>'utm_medium' = 'referral' then lower(nullif(trim(p_source->>'utm_source'), '')) end as utm)
  select r.id from public.referral_partners r, c
  where r.studio_id = p_studio and r.active
    and ((r.code = c.ref and not exists (select 1 from public.staff s where s.studio_id = p_studio and s.active and lower(s.ref_code) = c.ref))
         or r.code = c.utm)
  order by (r.code = c.ref) desc nulls last
  limit 1
$$;

create or replace function app.credit_partner(p_member uuid, p_source jsonb, p_since timestamptz default null, p_partner uuid default null)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; r public.referral_partners; n int;
begin
  if p_member is null or p_source is null then return false; end if;
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null then return false; end if;
  select * into r from public.referral_partners where id = app.partner_of(m.studio_id, p_source) and (p_partner is null or id = p_partner);
  if r.id is null or r.member_id = m.id then return false; end if;
  update public.members set referred_by_member_id = r.member_id, referral_partner_id = r.id
  where id = m.id and referral_partner_id is null and referred_by_member_id is null and referred_by_staff_id is null
    and nullif(trim(coalesce(third_party_referral, '')), '') is null
    and created_at > coalesce(p_since, now() - interval '1 day');
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- A booking gets its client when it becomes an enquiry for the desk or is paid: credit the link's partner then.
create or replace function app.online_booking_partner()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.member_id is not null and new.member_id is distinct from old.member_id then
    perform app.credit_partner(new.member_id, new.source);
  end if;
  return new;
end $$;
drop trigger if exists online_bookings_partner on public.online_bookings;
create trigger online_bookings_partner after update of member_id on public.online_bookings
  for each row execute function app.online_booking_partner();

-- People who came through a partner's code since p_since: their bookings keep the link's source; a plan asked for on
-- WhatsApp keeps "Came from: <utm_source>." in its follow-up.
create or replace function app.partner_backfill(p_partner uuid, p_since timestamptz)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r public.referral_partners; x record; n int := 0;
begin
  select * into r from public.referral_partners where id = p_partner;
  if r.id is null then return 0; end if;
  for x in select b.member_id, b.source from public.online_bookings b
           where b.studio_id = r.studio_id and b.member_id is not null and b.source is not null and b.created_at >= p_since
             and (lower(b.source->>'staff') = r.code or lower(b.source->>'utm_source') = r.code) order by b.created_at loop
    if app.credit_partner(x.member_id, x.source, p_since, r.id) then n := n + 1; end if;
  end loop;
  for x in select f.member_id from public.follow_ups f
           where f.studio_id = r.studio_id and f.created_at >= p_since and f.notes like 'Asked for their plan on WhatsApp:%'
             and f.notes like '%Came from: ' || r.code || '.%' order by f.created_at loop
    if app.credit_partner(x.member_id, jsonb_build_object('utm_source', r.code, 'utm_medium', 'referral'), p_since, r.id) then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- A referral's status, as the partner sees it: pending (left their details), joined (a plan, payment still due),
-- paid (a plan paid in full). With their latest plan.
create or replace function app.referral_status(p_member uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((
    select jsonb_build_object('status', case when app.sub_balance(s.id) > 0 then 'joined' else 'paid' end,
      'plan', p.name, 'start', s.start_date, 'end', s.base_end_date,
      'paid', coalesce((select sum(case when x.kind = 'payment' then x.amount when x.kind = 'refund' then -x.amount else 0 end)
                        from public.payments x where x.member_id = p_member and x.status = 'paid'), 0),
      'due', app.sub_balance(s.id))
    from public.subscriptions s left join public.plans p on p.id = s.plan_id
    where s.member_id = p_member and s.deleted_at is null and s.kind <> 'trial'
    order by s.start_date desc, s.created_at desc limit 1),
    jsonb_build_object('status', 'pending', 'paid', 0, 'due', 0))
$$;
revoke all on function app.partner_of(uuid, jsonb), app.credit_partner(uuid, jsonb, timestamptz, uuid), app.online_booking_partner(),
  app.partner_backfill(uuid, timestamptz), app.referral_status(uuid) from public, anon, authenticated;

-- A partner's profile, kept to the fields for their work: short text, no markup.
create or replace function app.clean_partner_profile(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) from (
    select k, left(regexp_replace(trim(p->>k), '\s+', ' ', 'g'), case when k = 'about' then 300 else 120 end) as v
    from unnest(array['handle', 'audience', 'niche', 'specialty', 'practice', 'registration', 'qualification', 'discipline',
                      'organisation', 'company', 'team_size', 'profession', 'city', 'about']) k
    where jsonb_typeof(p) = 'object' and nullif(trim(coalesce(p->>k, '')), '') is not null) x
$$;
create or replace function app.partner_kinds() returns text[] language sql immutable as $$
  select array['influencer', 'doctor', 'physio', 'dietitian', 'coach', 'corporate', 'other'] $$;

-- Online booking › Referral partners (owner and front desk): each partner, their code and how their referrals stand.
create or replace function public.referral_partners_list(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see referral partners'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'member_id', r.member_id, 'name', pm.full_name, 'phone', pm.phone, 'code', r.code,
      'kind', r.kind, 'profile', r.profile, 'active', r.active, 'created_at', r.created_at, 'has_login', pm.user_id is not null,
      'came', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null),
      'pending', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'pending'),
      'joined', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'joined'),
      'paid', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'paid'))
      order by r.active desc, pm.full_name)
    from public.referral_partners r join public.members pm on pm.id = r.member_id where r.studio_id = p_studio), '[]'::jsonb);
end $$;

-- The owner adds a partner (name, mobile, type, link code), or changes a partner's type, or pauses or restarts them. The
-- code can't change once added: it's in the links already shared. Their client account is the one with that mobile, or
-- a new one (an enquiry; they sign in to the app like any client).
create or replace function public.referral_partner_save(p_studio uuid, p_id uuid, p_name text default null, p_phone text default null,
  p_kind text default 'other', p_code text default null, p_active boolean default true, p_profile jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_name text := left(regexp_replace(regexp_replace(trim(coalesce(p_name, '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 60);
  v_code text := lower(trim(coalesce(p_code, ''))); v_kind text := coalesce(nullif(p_kind, ''), 'other');
  v_digits text := coalesce(app.digits(p_phone), ''); v_phone text; m public.members; r public.referral_partners; v_added int := 0;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change referral partners'; end if;
  if v_kind <> all (app.partner_kinds()) then raise exception 'Choose the partner''s type.'; end if;
  if p_id is not null then
    update public.referral_partners set kind = v_kind, active = coalesce(p_active, active),
      profile = case when p_profile is null then profile else profile || app.clean_partner_profile(p_profile) end
    where id = p_id and studio_id = p_studio returning * into r;
    if r.id is null then raise exception 'Partner not found.'; end if;
    return jsonb_build_object('id', r.id, 'code', r.code, 'kind', r.kind, 'active', r.active, 'member_id', r.member_id);
  end if;
  if v_name = '' then raise exception 'Enter the partner''s name.'; end if;
  v_phone := case when length(v_digits) = 10 then v_digits when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter the partner''s 10-digit mobile number.'; end if;
  if v_code !~ '^[a-z0-9-]{2,24}$' then raise exception 'The link code is 2 to 24 small letters, numbers or dashes.'; end if;
  if exists (select 1 from public.staff s where s.studio_id = p_studio and lower(s.ref_code) = v_code) then
    raise exception 'A team member''s booking link already uses "%". Choose another code.', v_code; end if;
  if exists (select 1 from public.referral_partners x where x.studio_id = p_studio and x.code = v_code) then
    raise exception 'Another partner already uses "%". Choose another code.', v_code; end if;
  -- Same mobile number = same person.
  select x.* into m from public.members x
  where x.studio_id = p_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at limit 1;
  if m.id is null then
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (p_studio, 'enquiry', split_part(v_name, ' ', 1), nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), v_phone,
            'Other', app.today(p_studio), 'Referral partner (' || v_kind || ').')
    returning * into m;
  end if;
  if exists (select 1 from public.referral_partners x where x.member_id = m.id) then
    raise exception '% is already a referral partner.', m.full_name; end if;
  insert into public.referral_partners (studio_id, member_id, code, kind, active, created_by, profile)
  values (p_studio, m.id, v_code, v_kind, coalesce(p_active, true), app.my_staff_id(p_studio), app.clean_partner_profile(p_profile)) returning * into r;
  -- People who came through this code in the last 30 days (the code is kept on a phone for 30 days).
  v_added := app.partner_backfill(r.id, now() - interval '30 days');
  return jsonb_build_object('id', r.id, 'code', r.code, 'kind', r.kind, 'active', r.active, 'member_id', r.member_id, 'name', m.full_name, 'added', v_added);
end $$;

-- The app's "My referrals" for a partner: their link code, the counts, and each referral without personal details.
create or replace function public.my_partner_referrals()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare me public.members := app.my_member_row(); r public.referral_partners;
begin
  if me.id is null then return null; end if;
  select * into r from public.referral_partners where member_id = me.id and active;
  if r.id is null then return null; end if;
  return jsonb_build_object('code', r.code, 'kind', r.kind, 'since', r.created_at, 'name', me.first_name, 'full_name', trim(me.first_name || coalesce(' ' || nullif(trim(me.last_name), ''), '')), 'profile', r.profile,
    -- An influencer's link at work: the people who opened the booking pop-up through it (each visit once), all time and
    -- in the last 7 days. Only counts: the funnel keeps no names or numbers.
    'opened', (select count(distinct e.session) from public.booking_events e where e.studio_id = r.studio_id and e.event = 'open' and app.partner_of(r.studio_id, e.source) = r.id),
    'opened_week', (select count(distinct e.session) from public.booking_events e where e.studio_id = r.studio_id and e.event = 'open'
                    and e.created_at > now() - interval '7 days' and app.partner_of(r.studio_id, e.source) = r.id),
    'referrals', coalesce((
      select jsonb_agg(jsonb_build_object('n', q.n, 'name', q.label, 'came', q.came, 'direct', q.pr_id is not null, 'note', q.note) || q.st
        -- How regularly they train, only for someone who agreed to share it with this partner (a doctor's patient).
        || case when q.share then jsonb_build_object('sessions_30', (select count(*) from public.attendance a where a.member_id = q.mid
                  and a.status = 'present' and a.date > app.today(r.studio_id) - 30),
                'last_visit', (select max(a.date) from public.attendance a where a.member_id = q.mid and a.status = 'present')) else '{}'::jsonb end
        order by q.came desc)
      from (select row_number() over (order by m.created_at) as n, m.id as mid, m.created_at as came, app.referral_status(m.id) as st,
                   trim(m.first_name || coalesce(' ' || left(nullif(trim(m.last_name), ''), 1) || '.', '')) as label,
                   pr.id as pr_id, pr.note, coalesce(pr.share_progress, false) as share
            from public.members m left join public.partner_referrals pr on pr.member_id = m.id and pr.partner_id = r.id
            where m.referral_partner_id = r.id and m.deleted_at is null) q), '[]'::jsonb));
end $$;

-- A partner refers someone from the app (a doctor's patient, a coach's athlete, a company's employee): their name, mobile
-- and what the coach should know. They become an enquiry for the front desk, with a follow-up to call them, and the
-- partner's referral (first come, first kept: someone already known keeps what they had, and the partner isn't told
-- whether they were). Up to 20 a day.
create or replace function public.partner_refer(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me public.members := app.my_member_row(); r public.referral_partners; m public.members; v_name text; v_digits text; v_phone text;
  v_note text := nullif(left(regexp_replace(trim(coalesce(p->>'note', '')), '\s+', ' ', 'g'), 400), ''); v_first text; v_last text; v_who text; v_new boolean := false;
begin
  select * into r from public.referral_partners where member_id = me.id and active;
  if me.id is null or r.id is null then raise exception 'This is for Shaan Fitness referral partners.'; end if;
  v_name := left(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 60);
  if v_name = '' then raise exception 'Enter their name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter their 10-digit mobile number.'; end if;
  if app.same_phone(me.phone, v_phone) then raise exception 'That''s your own number. Enter the mobile number of the person you''re referring.'; end if;
  if (select count(*) from public.partner_referrals x where x.partner_id = r.id and x.created_at > now() - interval '1 day') >= 20 then
    raise exception 'That''s 20 referrals today. The team will call them; add more tomorrow.'; end if;
  select x.* into m from public.members x where x.studio_id = r.studio_id and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := split_part(v_name, ' ', 1); v_last := left(nullif(trim(substr(v_name, length(v_first) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes, referred_by_member_id, referral_partner_id)
    values (r.studio_id, 'enquiry', v_first, v_last, v_phone, 'Other', app.today(r.studio_id), 'Referred by ' || me.full_name || '.', r.member_id, r.id)
    returning * into m;
    v_new := true;
  end if;
  if m.referral_partner_id = r.id then
    insert into public.partner_referrals (studio_id, partner_id, member_id, note, share_progress)
    values (r.studio_id, r.id, m.id, v_note, coalesce((p->>'share_progress')::boolean, false))
    on conflict (partner_id, member_id) do update set note = coalesce(excluded.note, partner_referrals.note), share_progress = excluded.share_progress;
  end if;
  v_who := me.full_name || ' (' || case r.kind when 'doctor' then 'doctor' when 'physio' then 'physiotherapist' when 'dietitian' then 'dietitian'
    when 'coach' then 'coach' when 'corporate' then 'company' when 'influencer' then 'influencer' else 'partner' end || ')';
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (r.studio_id, m.id, 'Referral', now(), 'open', 'Phone',
    'Referred by ' || v_who || ': ' || v_name || '.' || coalesce(' What the coach should know: ' || v_note, '')
    || case when v_new then '' else ' (Already in our records.)' end || ' Call to book their first session.', 'system');
  perform app.add_alert(r.studio_id, 'booking', m.id, me.full_name || ' referred ' || v_name, coalesce(v_note, 'Call to book their first session.'), '/clients/' || m.id, null);
  return jsonb_build_object('ok', true);
end $$;

-- A partner keeps their own profile up to date (the fields for their work only).
create or replace function public.partner_profile_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me public.members := app.my_member_row(); r public.referral_partners;
begin
  if me.id is null then raise exception 'This is for Shaan Fitness referral partners.'; end if;
  update public.referral_partners set profile = app.clean_partner_profile(p) where member_id = me.id and active returning * into r;
  if r.id is null then raise exception 'This is for Shaan Fitness referral partners.'; end if;
  return r.profile;
end $$;

revoke all on function app.clean_partner_profile(jsonb) from public, anon;
revoke all on function public.referral_partners_list(uuid), public.referral_partner_save(uuid, uuid, text, text, text, text, boolean, jsonb),
  public.my_partner_referrals(), public.partner_refer(jsonb), public.partner_profile_save(jsonb) from public, anon;
grant execute on function public.referral_partners_list(uuid), public.referral_partner_save(uuid, uuid, text, text, text, text, boolean, jsonb),
  public.my_partner_referrals(), public.partner_refer(jsonb), public.partner_profile_save(jsonb) to authenticated;

-- Their WhatsApp number for their plan (part 29), now crediting the link's partner. Otherwise as it was.
create or replace function public.booking_plan_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_summary text; v_url text; v_text text; v_source jsonb := app.clean_source(p->'source'); v_msg uuid;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  v_prog := app.booking_program(cfg, p->>'recommended');
  if v_prog is null then raise exception 'Choose a program first.'; end if;
  -- Only letters and spaces: this goes into a message sent from the studio's number.
  v_name := left(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 40);
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30
     or (select count(*) from public.follow_ups f join public.members x on x.id = f.member_id
         where x.studio_id = v_studio and app.same_phone(x.phone, v_phone) and f.notes like 'Asked for their plan on WhatsApp%' and f.created_at > now() - interval '1 day') >= 2 then
    return jsonb_build_object('ok', true);   -- already sent today: no second message
  end if;
  v_summary := nullif(left(trim(coalesce(p->'consult'->>'summary', '')), 600), '');

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := coalesce(nullif(split_part(v_name, ' ', 1), ''), 'Website');
    v_last := left(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  end if;

  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/book?plan=' || (v_prog->>'code');
  v_text := 'Hi ' || coalesce(nullif(split_part(v_name, ' ', 1), ''), m.first_name) || ', here is the plan our consultation picked for you at Shaan Fitness:' || E'\n\n'
    || (v_prog->>'name') || coalesce(': ' || (v_prog->>'format'), '') || '.' || E'\n\n'
    || 'See the live times and prices and book your seat: ' || v_url || E'\n'
    || 'Questions? Reply here and a coach will help.';
  v_msg := app.queue_message(m, 'whatsapp', 'enquiry', v_text, null, 'plan:' || m.id || ':' || to_char(now(), 'YYYYMMDD'));
  update public.messages set scope = 'website' where id = v_msg;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, m.id, 'Ready To Sign Up', now(), 'open', 'Phone',
    'Asked for their plan on WhatsApp: ' || (v_prog->>'name') || ' recommended.' || coalesce(' ' || v_summary, '')
    || coalesce(' Came from: ' || app.source_name(v_source) || '.', '') || ' Call to help them pick a time and book.', 'system')
  on conflict do nothing;
  perform app.add_alert(v_studio, 'booking', m.id, coalesce(nullif(v_name, ''), m.first_name) || ' asked for their plan: ' || (v_prog->>'name'),
    coalesce(v_summary, 'From the website consultation.'), '/online-bookings', null);
  perform app.credit_partner(m.id, v_source);   -- part 88: a partner's link makes them the partner's referral
  perform app.track_event(v_studio, p->>'session', 'lead', v_prog->>'code', null, v_source);
  return jsonb_build_object('ok', true);
end $$;

