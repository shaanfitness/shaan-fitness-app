-- Part 92: a referral code for every partner, and a partner's credit however people come.
-- Sabir, 27 Dec 14:22: "Not only through link, either through walk-in or WhatsApp etc., also based on his promotion! And
-- source of promotion will be @kakinadaautographs, his Insta ID ... give each one a short and unique creative referral
-- code, where using the code can directly add into their source of promotion and their referral, and visible on their
-- dashboard too."
-- 1. Each partner has a short code made from their name and a word from training (YOUGAFIT, RAMESHLIFT…), unique in the
--    studio (no partner or team member's link uses it), and a Source of Promotion label: their Instagram handle
--    (@kakinadaautographs), else their name. The label is added to the studio's Source of Promotion list.
-- 2. The code works everywhere: in a link (?ref=YOUGAFIT), typed on the website, or given at the studio (walk-in,
--    WhatsApp, a call: the desk types it, picks the partner's Source of Promotion, or enters them as "Referred by").
-- 3. Credited by any of these, the person is the partner's referral, their Source of Promotion is the partner's label,
--    and the partner's dashboard shows how they came (link, code, at the studio, or referred from the app). First come,
--    first kept, and never their own referral.

alter table public.referral_partners add column if not exists promo_code text;
alter table public.referral_partners add column if not exists source_label text;
alter table public.referral_partners drop constraint if exists referral_partners_promo_check;
alter table public.referral_partners add constraint referral_partners_promo_check check (promo_code is null or promo_code ~ '^[A-Z0-9]{4,12}$');
alter table public.referral_partners drop constraint if exists referral_partners_label_check;
alter table public.referral_partners add constraint referral_partners_label_check check (source_label is null or length(trim(source_label)) between 2 and 60);
create unique index if not exists referral_partners_promo_uidx on public.referral_partners (studio_id, promo_code) where promo_code is not null;
alter table public.members add column if not exists referral_via text;
alter table public.members drop constraint if exists members_referral_via_check;
alter table public.members add constraint members_referral_via_check check (referral_via is null or referral_via in ('link', 'code', 'studio', 'app'));

-- Taken: a partner's link code or referral code, or a team member's booking link code, in this studio.
create or replace function app.partner_code_taken(p_studio uuid, p_code text, p_except uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.referral_partners r where r.studio_id = p_studio and r.id is distinct from p_except
                   and (upper(r.promo_code) = upper(p_code) or upper(r.code) = upper(p_code)))
      or exists (select 1 from public.staff s where s.studio_id = p_studio and upper(s.ref_code) = upper(p_code))
$$;

-- Their name (a title like Dr. left out, 6 letters at most) and a word from training: YOUGAFIT, RAMESHLIFT, then
-- YOUGAFIT2 … when all are taken.
create or replace function app.new_promo_code(p_studio uuid, p_name text, p_except uuid default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v_words text[] := regexp_split_to_array(upper(trim(coalesce(p_name, ''))), '\s+'); v_base text; w text; v text; n int := 1;
begin
  v_base := regexp_replace(coalesce(v_words[1], ''), '[^A-Z]', '', 'g');
  if v_base in ('DR', 'MR', 'MRS', 'MS', 'SRI', 'SMT') and array_length(v_words, 1) > 1 then v_base := regexp_replace(v_words[2], '[^A-Z]', '', 'g'); end if;
  if length(v_base) > 6 then v_base := left(v_base, 5); end if;
  if length(v_base) < 2 then v_base := 'SF'; end if;
  foreach w in array array['FIT', 'LIFT', 'FLEX', 'PUMP', 'RISE', 'MOVE', 'BURN'] loop
    v := v_base || w;
    if not app.partner_code_taken(p_studio, v, p_except) then return v; end if;
  end loop;
  loop
    n := n + 1; v := v_base || 'FIT' || n;
    exit when not app.partner_code_taken(p_studio, v, p_except);
  end loop;
  return v;
end $$;

-- How the partner shows as a Source of Promotion: their Instagram handle (@kakinadaautographs), else their name.
create or replace function app.partner_label(r public.referral_partners)
returns text language sql stable security definer set search_path = '' as $$
  select left(coalesce(
    nullif(trim(r.source_label), ''),
    case when nullif(trim(r.profile->>'handle'), '') is not null then '@' || ltrim(regexp_replace(trim(r.profile->>'handle'), '^https?://(www\.)?instagram\.com/', ''), '@') end,
    (select nullif(trim(m.first_name || coalesce(' ' || nullif(trim(m.last_name), ''), '')), '') from public.members m where m.id = r.member_id),
    'Referral partner'), 60)
$$;

-- Every partner gets their code and label when added (or when they have none); the label joins the studio's Source of
-- Promotion list so the desk can pick it.
create or replace function app.referral_partners_fill_codes()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.promo_code is null then
    new.promo_code := app.new_promo_code(new.studio_id, (select m.first_name || ' ' || coalesce(m.last_name, '') from public.members m where m.id = new.member_id), new.id);
  end if;
  new.source_label := app.partner_label(new);
  return new;
end $$;
drop trigger if exists referral_partners_codes on public.referral_partners;
create trigger referral_partners_codes before insert or update of promo_code, source_label, profile on public.referral_partners
  for each row execute function app.referral_partners_fill_codes();

create or replace function app.referral_partners_source_list()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.list_items (studio_id, list, label, sort)
  values (new.studio_id, 'source_promotion', new.source_label, 5)
  on conflict (studio_id, list, label) do update set active = true;
  return null;
end $$;
drop trigger if exists referral_partners_source_list on public.referral_partners;
create trigger referral_partners_source_list after insert or update of source_label on public.referral_partners
  for each row execute function app.referral_partners_source_list();

-- Partners already added: their codes and labels now (one at a time, so two with the same name get different codes).
do $$ declare v_id uuid; begin
  for v_id in select id from public.referral_partners where promo_code is null or source_label is null order by created_at loop
    update public.referral_partners set promo_code = promo_code where id = v_id;
  end loop;
end $$;

-- A link or a typed code (?ref=youga, ?ref=YOUGAFIT, a code typed on the website): the partner it names.
create or replace function app.partner_of(p_studio uuid, p_source jsonb)
returns uuid language sql stable security definer set search_path = '' as $$
  with c as (select lower(nullif(trim(p_source->>'staff'), '')) as ref,
                    case when p_source->>'utm_medium' = 'referral' then lower(nullif(trim(p_source->>'utm_source'), '')) end as utm)
  select r.id from public.referral_partners r, c
  where r.studio_id = p_studio and r.active
    and (((r.code = c.ref or lower(r.promo_code) = c.ref)
          and not exists (select 1 from public.staff s where s.studio_id = p_studio and s.active and lower(s.ref_code) = c.ref))
         or r.code = c.utm or lower(r.promo_code) = c.utm)
  order by (r.code = c.ref or lower(r.promo_code) = c.ref) desc nulls last
  limit 1
$$;

-- Credited from the website (a link or a typed code): as before (someone new, or who came since), now with how they
-- came and the partner's Source of Promotion (in place of the website's own "Website").
create or replace function app.credit_partner(p_member uuid, p_source jsonb, p_since timestamptz default null, p_partner uuid default null)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; r public.referral_partners; n int;
begin
  if p_member is null or p_source is null then return false; end if;
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null then return false; end if;
  select * into r from public.referral_partners where id = app.partner_of(m.studio_id, p_source) and (p_partner is null or id = p_partner);
  if r.id is null or r.member_id = m.id then return false; end if;
  update public.members set referred_by_member_id = r.member_id, referral_partner_id = r.id,
    referral_via = case when r.promo_code is not null and upper(r.promo_code) in (upper(coalesce(p_source->>'staff', '')), upper(coalesce(p_source->>'utm_source', ''))) then 'code' else 'link' end,
    source_promotion = case when coalesce(source_promotion, '') in ('', 'Website', 'Unknown', 'Other', 'Enquiry QR or Link') then r.source_label else source_promotion end
  where id = m.id and referral_partner_id is null and referred_by_member_id is null and referred_by_staff_id is null
    and nullif(trim(coalesce(third_party_referral, '')), '') is null
    and created_at > coalesce(p_since, now() - interval '1 day');
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- At the studio (a walk-in, a WhatsApp chat, a call): the desk picks the partner's Source of Promotion, or enters the
-- partner as "Referred by", or types the code (which fills both). Any of these makes them the partner's referral, with
-- the partner's label as their Source of Promotion. Someone already referred (by a partner, a team member, another
-- member or a third party) keeps who referred them; a partner is never their own referral. Referred from the partner's
-- app, it's marked so.
create or replace function app.members_partner_source()
returns trigger language plpgsql security definer set search_path = '' as $$
declare r public.referral_partners;
begin
  if new.referral_partner_id is not null then
    if tg_op = 'INSERT' and new.referral_via is null then   -- partner_refer: referred from the partner's app
      select * into r from public.referral_partners where id = new.referral_partner_id;
      new.referral_via := 'app';
      new.source_promotion := coalesce(r.source_label, new.source_promotion);
    end if;
    return new;
  end if;
  if new.referred_by_member_id is not null and (tg_op = 'INSERT' or new.referred_by_member_id is distinct from old.referred_by_member_id) then
    select * into r from public.referral_partners where member_id = new.referred_by_member_id and studio_id = new.studio_id and active;
  end if;
  if r.id is null and nullif(trim(coalesce(new.source_promotion, '')), '') is not null
     and (tg_op = 'INSERT' or new.source_promotion is distinct from old.source_promotion) then
    select * into r from public.referral_partners where studio_id = new.studio_id and active and lower(source_label) = lower(trim(new.source_promotion))
    order by created_at limit 1;
  end if;
  if r.id is null or r.member_id = new.id then return new; end if;
  if new.referred_by_staff_id is not null or nullif(trim(coalesce(new.third_party_referral, '')), '') is not null
     or (new.referred_by_member_id is not null and new.referred_by_member_id <> r.member_id) then
    return new;
  end if;
  new.referral_partner_id := r.id;
  new.referred_by_member_id := r.member_id;
  new.referral_via := coalesce(new.referral_via, 'studio');
  new.source_promotion := r.source_label;
  return new;
end $$;
drop trigger if exists members_partner_source on public.members;
create trigger members_partner_source before insert or update of source_promotion, referred_by_member_id on public.members
  for each row execute function app.members_partner_source();

-- Referrals credited before this part: how they came, and the partner's Source of Promotion where the website's was.
update public.members m set referral_via = case when exists (select 1 from public.partner_referrals pr where pr.member_id = m.id and pr.partner_id = m.referral_partner_id) then 'app' else 'link' end
where m.referral_partner_id is not null and m.referral_via is null;
update public.members m set source_promotion = r.source_label
from public.referral_partners r
where r.id = m.referral_partner_id and coalesce(m.source_promotion, '') in ('', 'Website', 'Unknown', 'Other', 'Enquiry QR or Link');

-- The desk types a code (a walk-in, a WhatsApp chat): whose it is, to fill Source of Promotion and "Referred by".
create or replace function public.referral_code_find(p_studio uuid, p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r public.referral_partners; m public.members;
begin
  if not app.is_staff(p_studio) then raise exception 'Not allowed'; end if;
  select * into r from public.referral_partners where studio_id = p_studio and active
    and (upper(promo_code) = upper(trim(coalesce(p_code, ''))) or upper(code) = upper(trim(coalesce(p_code, '')))) limit 1;
  if r.id is null then return null; end if;
  select * into m from public.members where id = r.member_id;
  return jsonb_build_object('partner_id', r.id, 'member_id', m.id, 'name', m.full_name, 'client_code', coalesce(m.member_code, m.enquiry_code),
    'promo_code', r.promo_code, 'source_label', r.source_label, 'kind', r.kind);
end $$;

-- The website checks a typed code (only that it's a partner's, and their first name to thank).
create or replace function public.booking_referral_code(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); r public.referral_partners;
begin
  if v_studio is null or length(trim(coalesce(p->>'code', ''))) not between 2 and 24 then return jsonb_build_object('ok', false); end if;
  select * into r from public.referral_partners where studio_id = v_studio and active
    and (upper(promo_code) = upper(trim(p->>'code')) or upper(code) = upper(trim(p->>'code'))) limit 1;
  if r.id is null then return jsonb_build_object('ok', false); end if;
  return jsonb_build_object('ok', true, 'code', coalesce(r.promo_code, r.code), 'name', (select m.first_name from public.members m where m.id = r.member_id));
end $$;

-- The owner changes a partner's code or their Source of Promotion label.
create or replace function public.referral_partner_codes_save(p_id uuid, p_promo text, p_label text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.referral_partners; v_code text := upper(regexp_replace(coalesce(p_promo, ''), '\s', '', 'g')); v_old text;
begin
  select * into r from public.referral_partners where id = p_id;
  if r.id is null or not app.is_owner(r.studio_id) then raise exception 'Only the owner can change referral partners'; end if;
  if v_code !~ '^[A-Z0-9]{4,12}$' then raise exception 'The referral code is 4 to 12 letters or numbers.'; end if;
  if app.partner_code_taken(r.studio_id, v_code, r.id) then raise exception '"%" is already someone''s code. Choose another.', v_code; end if;
  v_old := r.source_label;
  update public.referral_partners set promo_code = v_code, source_label = nullif(left(trim(coalesce(p_label, '')), 60), '') where id = r.id returning * into r;
  -- Their referrals follow a new label.
  if r.source_label is distinct from v_old then
    update public.members set source_promotion = r.source_label where referral_partner_id = r.id and source_promotion is not distinct from v_old;
  end if;
  return jsonb_build_object('promo_code', r.promo_code, 'source_label', r.source_label);
end $$;

-- The owner's list and the partner's dashboard, with the code, the label and how each referral came.
create or replace function public.referral_partners_list(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see referral partners'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'member_id', r.member_id, 'name', pm.full_name, 'phone', pm.phone, 'code', r.code,
      'kind', r.kind, 'profile', r.profile, 'active', r.active, 'promo_code', r.promo_code, 'source_label', r.source_label, 'created_at', r.created_at, 'has_login', pm.user_id is not null,
      'came', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null),
      'pending', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'pending'),
      'joined', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'joined'),
      'paid', (select count(*) from public.members m where m.referral_partner_id = r.id and m.deleted_at is null and app.referral_status(m.id)->>'status' = 'paid'))
      order by r.active desc, pm.full_name)
    from public.referral_partners r join public.members pm on pm.id = r.member_id where r.studio_id = p_studio), '[]'::jsonb);
end $$;

create or replace function public.my_partner_referrals()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare me public.members := app.my_member_row(); r public.referral_partners;
begin
  if me.id is null then return null; end if;
  select * into r from public.referral_partners where member_id = me.id and active;
  if r.id is null then return null; end if;
  return jsonb_build_object('code', r.code, 'kind', r.kind, 'since', r.created_at, 'name', me.first_name, 'full_name', trim(me.first_name || coalesce(' ' || nullif(trim(me.last_name), ''), '')), 'profile', r.profile,
    'promo_code', r.promo_code, 'source_label', r.source_label,
    -- An influencer's link at work: the people who opened the booking pop-up through it (each visit once), all time and
    -- in the last 7 days. Only counts: the funnel keeps no names or numbers.
    'opened', (select count(distinct e.session) from public.booking_events e where e.studio_id = r.studio_id and e.event = 'open' and app.partner_of(r.studio_id, e.source) = r.id),
    'opened_week', (select count(distinct e.session) from public.booking_events e where e.studio_id = r.studio_id and e.event = 'open'
                    and e.created_at > now() - interval '7 days' and app.partner_of(r.studio_id, e.source) = r.id),
    'referrals', coalesce((
      select jsonb_agg(jsonb_build_object('n', q.n, 'name', q.label, 'came', q.came, 'direct', q.pr_id is not null, 'note', q.note, 'via', q.via) || q.st
        -- How regularly they train, only for someone who agreed to share it with this partner (a doctor's patient).
        || case when q.share then jsonb_build_object('sessions_30', (select count(*) from public.attendance a where a.member_id = q.mid
                  and a.status = 'present' and a.date > app.today(r.studio_id) - 30),
                'last_visit', (select max(a.date) from public.attendance a where a.member_id = q.mid and a.status = 'present')) else '{}'::jsonb end
        order by q.came desc)
      from (select row_number() over (order by m.created_at) as n, m.id as mid, m.created_at as came, app.referral_status(m.id) as st,
                   trim(m.first_name || coalesce(' ' || left(nullif(trim(m.last_name), ''), 1) || '.', '')) as label,
                   pr.id as pr_id, pr.note, coalesce(pr.share_progress, false) as share,
                   case when pr.id is not null then 'app' else m.referral_via end as via
            from public.members m left join public.partner_referrals pr on pr.member_id = m.id and pr.partner_id = r.id
            where m.referral_partner_id = r.id and m.deleted_at is null) q), '[]'::jsonb));
end $$;

revoke all on function public.referral_code_find(uuid, text), public.referral_partner_codes_save(uuid, text, text) from public, anon;
grant execute on function public.referral_code_find(uuid, text), public.referral_partner_codes_save(uuid, text, text) to authenticated;
revoke all on function public.booking_referral_code(jsonb) from public;
grant execute on function public.booking_referral_code(jsonb) to anon, authenticated;
revoke all on function app.new_promo_code(uuid, text, uuid), app.partner_code_taken(uuid, text, uuid) from public, anon, authenticated;
