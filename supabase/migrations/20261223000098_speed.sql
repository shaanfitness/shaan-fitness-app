-- Shaan Fitness · part 82: faster dashboard, lists and app.
-- The row rules (RLS) asked "is this person the owner or front desk of this row's studio?" once for every row read:
-- with all of YDL's history in (2,187 clients, 3,500 bills, 34,000 check-ins, 9,000 follow-ups) the dashboard took
-- seconds. Now each rule asks once per query: "the studios where I'm owner / front desk / staff" and "the client
-- records that are mine" are worked out once and checked against each row. Who can see what is exactly the same.

-- The studios where the signed-in person has one of these roles (active staff only), worked out once per query.
create or replace function app.studios_with_role(p_roles public.staff_role[])
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct s.studio_id from public.staff s
  where s.user_id = (select auth.uid()) and s.active and s.role = any (p_roles);
$$;
create or replace function app.desk_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select app.studios_with_role(array['owner', 'front_desk']::public.staff_role[]);
$$;
create or replace function app.staff_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select app.studios_with_role(array['owner', 'front_desk', 'coach', 'doctor']::public.staff_role[]);
$$;
create or replace function app.owner_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select app.studios_with_role(array['owner']::public.staff_role[]);
$$;
-- Studios where the person sees every client (owner, or front desk not limited to their own clients).
create or replace function app.all_clients_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct s.studio_id from public.staff s
  where s.user_id = (select auth.uid()) and s.active
    and (s.role = 'owner' or (s.role = 'front_desk' and not coalesce((s.permissions->>'only_his_clients')::boolean, false)));
$$;
-- The client records of the signed-in person (a client may have more than one, at different branches).
create or replace function app.my_member_ids() returns setof uuid language sql stable security definer set search_path = '' as $$
  select m.id from public.members m where m.user_id = (select auth.uid());
$$;
-- The clients in the person's care (as coach or doctor on the care team, or as their trainer).
create or replace function app.my_care_members() returns setof uuid language sql stable security definer set search_path = '' as $$
  select c.member_id from public.care_team c join public.staff s on s.id = c.staff_id
  where c.role = any (array['coach', 'doctor']::public.care_role[]) and s.user_id = (select auth.uid()) and s.active
  union
  select m.id from public.members m join public.staff s on s.id = m.trainer_id
  where s.user_id = (select auth.uid()) and s.active;
$$;
revoke all on function app.studios_with_role(public.staff_role[]), app.desk_studios(), app.staff_studios(), app.owner_studios(),
  app.all_clients_studios(), app.my_member_ids(), app.my_care_members() from public, anon;
grant execute on function app.studios_with_role(public.staff_role[]), app.desk_studios(), app.staff_studios(), app.owner_studios(),
  app.all_clients_studios(), app.my_member_ids(), app.my_care_members() to authenticated;

-- Rewrite every row rule that asks per row into the once-per-query form. The meaning is the same:
--   app.is_desk(studio_id)           = studio_id IN (the studios where I'm owner or front desk)
--   app.is_staff(studio_id), app.is_owner(studio_id), app.has_role(studio_id, roles): likewise
--   app.is_self(member_id)           = member_id IN (my client records)
--   app.in_care_team(member_id)      = member_id IN (the clients in my care)
--   members: app.can_see_client(...) = studio IN (studios where I see every client) OR the per-row check (for front
--   desk limited to their own clients); app.in_care_team(id), id = my record: likewise.
do $$
declare p record; q text; c text; nq text; nc text; stmt text;
  function_rx constant text[] := array[
    'app\.is_desk\(studio_id\)', '(studio_id IN ( SELECT app.desk_studios() AS desk_studios))',
    'app\.is_staff\(studio_id\)', '(studio_id IN ( SELECT app.staff_studios() AS staff_studios))',
    'app\.is_owner\(studio_id\)', '(studio_id IN ( SELECT app.owner_studios() AS owner_studios))',
    'app\.has_role\(studio_id, (ARRAY\[[^]]*\])\)', '(studio_id IN ( SELECT app.studios_with_role(\1) AS studios_with_role))',
    'app\.is_self\(member_id\)', '(member_id IN ( SELECT app.my_member_ids() AS my_member_ids))',
    'app\.in_care_team\(member_id\)', '(member_id IN ( SELECT app.my_care_members() AS my_care_members))'];
  i int;
begin
  for p in select schemaname, tablename, policyname, cmd, qual, with_check from pg_policies where schemaname = 'public' loop
    q := p.qual; c := p.with_check; nq := q; nc := c;
    i := 1;
    while i < array_length(function_rx, 1) loop
      if nq is not null then nq := regexp_replace(nq, function_rx[i], function_rx[i + 1], 'g'); end if;
      if nc is not null then nc := regexp_replace(nc, function_rx[i], function_rx[i + 1], 'g'); end if;
      i := i + 2;
    end loop;
    if p.tablename = 'members' then
      if nq is not null then
        nq := regexp_replace(nq, 'app\.can_see_client\(studio_id, added_by, trainer_id\)',
          '((studio_id IN ( SELECT app.all_clients_studios() AS all_clients_studios)) OR app.can_see_client(studio_id, added_by, trainer_id))', 'g');
        nq := regexp_replace(nq, 'app\.in_care_team\(id\)', '(id IN ( SELECT app.my_care_members() AS my_care_members))', 'g');
      end if;
      if nc is not null then
        nc := regexp_replace(nc, 'app\.can_see_client\(studio_id, added_by, trainer_id\)',
          '((studio_id IN ( SELECT app.all_clients_studios() AS all_clients_studios)) OR app.can_see_client(studio_id, added_by, trainer_id))', 'g');
      end if;
    end if;
    if nq is distinct from q or nc is distinct from c then
      stmt := format('alter policy %I on %I.%I', p.policyname, p.schemaname, p.tablename);
      if nq is not null then stmt := stmt || format(' using (%s)', nq); end if;
      if nc is not null then stmt := stmt || format(' with check (%s)', nc); end if;
      execute stmt;
    end if;
  end loop;
end $$;

-- The dashboard's numbers: who's inside now reads only today's check-ins; balances come straight from the bills.
create or replace function public.dashboard_summary(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with d as (select app.today(p_studio) as today,
                    coalesce((select (s.settings->>'about_to_expire_days')::int from public.studios s where s.id = p_studio), 7) as soon,
                    (select s.capacity from public.studios s where s.id = p_studio) as capacity),
  pay as (
    select x.receipt_date, x.amount from public.payments x
    where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid'
  ),
  subs as (
    select s.*, app.subscription_state(s) as st from public.subscriptions s
    join public.members m on m.id = s.member_id
    where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
      and m.deleted_at is null and m.active and not m.app_only
  ),
  bal as (      -- what's still to pay on each bill (as subscription_overview works it out, without its other columns)
    select s.member_id, greatest(s.total_amount - coalesce(x.paid, 0) - coalesce(x.written_off, 0), 0) as balance_amount
    from public.subscriptions s
    left join lateral (
      select sum(case when y.kind = 'payment' then y.amount when y.kind = 'refund' then -y.amount else 0 end) as paid,
             sum(case when y.kind = 'write_off' then y.amount else 0 end) as written_off
      from public.payments y where y.subscription_id = s.id and y.purpose = 'subscription' and y.status = 'paid'
    ) x on true
    where s.studio_id = p_studio and app.subscription_state(s) not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')
  ),
  latest as (   -- each member's latest gym / PT subscription
    select distinct on (s.member_id, s.kind) s.member_id, s.kind, s.st, s.end_date
    from subs s where s.kind in ('gym', 'pt')
    order by s.member_id, s.kind, s.end_date desc
  ),
  live as (     -- members with a running gym / PT plan
    select distinct member_id from subs where kind in ('gym', 'pt') and st in ('active', 'frozen')
  ),
  soon as (     -- … ending within the "about to expire" days
    select distinct s.member_id from subs s, d where s.kind in ('gym', 'pt') and s.st in ('active', 'frozen') and s.end_date between d.today and d.today + d.soon
  ),
  owing as (select distinct member_id from bal where balance_amount > 0),
  had as (select distinct member_id from latest),
  -- YDL "current traffic": clients who checked in today; and yesterday's, for the quick links
  t_today as (select distinct a.member_id from public.attendance a, d where a.studio_id = p_studio and a.date = d.today and a.status = 'present'),
  t_yday as (select distinct a.member_id from public.attendance a, d where a.studio_id = p_studio and a.date = d.today - 1 and a.status = 'present'),
  inside as (select count(*) as n from public.attendance a, d where a.studio_id = p_studio and a.date = d.today and app.is_inside(a))
  select jsonb_build_object(
    'today', (select today from d),
    'today_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date = d.today),
    'month_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('month', d.today)::date and receipt_date <= d.today),
    'year_collection', (select coalesce(sum(amount), 0) from pay, d where receipt_date >= date_trunc('year', d.today)::date and receipt_date <= d.today),
    'balance_amount', (select coalesce(sum(balance_amount), 0) from bal),
    'balance_clients', (select count(*) from owing),
    'active_gym', (select count(*) from subs where kind = 'gym' and st in ('active', 'frozen')),
    -- YDL counts every subscription in status "Expired": ended and not renewed (a renewed one is "Used")
    'expired_gym', (select count(*) from subs s where s.kind = 'gym' and s.st = 'expired' and not exists (
                      select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                        and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)),
    'active_pt', (select count(*) from subs where kind = 'pt' and st in ('active', 'frozen')),
    'expired_pt', (select count(*) from subs s where s.kind = 'pt' and s.st = 'expired' and not exists (
                      select 1 from public.subscriptions r where r.member_id = s.member_id and r.kind = s.kind and r.id <> s.id
                        and r.start_date > s.start_date and r.deleted_at is null and r.cancelled_at is null)),
    'open_enquiries', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry'
                         and m.lead_status = 'open' and m.active and m.deleted_at is null),
    'active_members', (select count(*) from live),
    'members_total', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null),
    'present_checkins', (select n from inside),
    'checkins_today', (select count(*) from t_today),
    'capacity', (select capacity from d),
    'checkins_men', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'male'),
    'checkins_women', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'female'),
    'checkins_other', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender = 'other'),
    'checkins_unknown', (select count(*) from t_today t join public.members m on m.id = t.member_id where m.gender is null),
    'app_installs', (select count(*) from public.members m where m.studio_id = p_studio and m.deleted_at is null
                       and (m.user_id is not null or m.app_installed_at is not null)),
    -- the three alerts at the top: clients in today's traffic
    'present_expired', (select count(*) from t_today t where t.member_id in (select member_id from had) and t.member_id not in (select member_id from live)),
    'present_about', (select count(*) from t_today t where t.member_id in (select member_id from soon)),
    'present_balance', (select count(*) from t_today t where t.member_id in (select member_id from owing)),
    -- quick links: yesterday's traffic
    'yesterday_expired', (select count(*) from t_yday t where t.member_id in (select member_id from had) and t.member_id not in (select member_id from live)),
    'yesterday_balance', (select count(*) from t_yday t where t.member_id in (select member_id from owing)),
    -- kept for the registers' links
    'expired_recent', (select count(distinct l.member_id) from latest l, d where l.st = 'expired' and l.end_date >= d.today - 30
                         and l.member_id not in (select member_id from live)),
    'about_to_expire', (select count(*) from soon)
  );
$$;
