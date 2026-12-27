-- Rollback for part 92 (20261227000111_partner_codes). The codes and labels go; referrals already credited stay.
drop trigger if exists members_partner_source on public.members;
drop trigger if exists referral_partners_codes on public.referral_partners;
drop trigger if exists referral_partners_source_list on public.referral_partners;
drop function if exists app.members_partner_source();
drop function if exists app.referral_partners_fill_codes();
drop function if exists app.referral_partners_source_list();
drop function if exists public.referral_code_find(uuid, text);
drop function if exists public.booking_referral_code(jsonb);
drop function if exists public.referral_partner_codes_save(uuid, text, text);
drop function if exists app.partner_label(public.referral_partners);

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

drop function if exists app.new_promo_code(uuid, text, uuid);
drop function if exists app.partner_code_taken(uuid, text, uuid);
alter table public.members drop constraint if exists members_referral_via_check;
alter table public.members drop column if exists referral_via;
drop index if exists public.referral_partners_promo_uidx;
alter table public.referral_partners drop constraint if exists referral_partners_promo_check;
alter table public.referral_partners drop column if exists promo_code;
alter table public.referral_partners drop column if exists source_label;
