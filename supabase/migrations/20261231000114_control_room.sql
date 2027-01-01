-- Shaan Fitness · part 95 (31 Dec 2026): the Control Room — Shaan Fitness as the provider of this software to other
-- gyms, the way YDL provides its software to Shaan Fitness.
--
-- What YDL does for a gym that subscribes (read from YDL on 31 Dec 2026, owner and staff logins) and what this part
-- gives Sabir to do the same:
-- * A subscription per gym with an end date; after it ends (and a few days' grace) the gym is deactivated.
--   YDL: "Your YDL subscription is expiring on 02 Feb 2027 and will get auto-deactivated post expiry", renewal by
--   bank/UPI and a screenshot to their team. Here: studio_subscriptions (plan, status, ends, grace) and
--   app.studio_locked: a gym past its grace, suspended or cancelled is locked in the database itself (app.has_role),
--   not only in the menu (YDL hides menus but its pages still open by address).
-- * Modules switched on or off per gym. YDL: one "FEATURE LOCKED" page with a feature key
--   (/merchant/subcription/upgrade/<KEY>/) for both a plan's missing feature and a staff right. Here: plans with a
--   module list, per-gym extras on/off, and my_subscription for the app to lock pages with the same message.
-- * Paid add-ons and limits (YDL: DLT SMS ₹999 a year with credits). Here: limits per plan or gym (staff, members,
--   branches), shown against what the gym uses.
-- * The provider's records: payments received (each can extend the end date), notes, and a log of every change.
-- * New gyms: the provider creates the gym, its owner and the owner's login in one step (YDL gives the gym its login).
--
-- Gyms with no subscription row (Shaan Fitness itself today) work exactly as before: everything on, nothing locked.
-- Shaan Fitness is set as the provider's own gym: lifetime, every module.
-- Only the people in platform_admins (Sabir) can open the Control Room.

-- Who runs the Control Room -------------------------------------------------------------------------------------------
create table if not exists public.platform_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  added_at timestamptz not null default now()
);
alter table public.platform_admins enable row level security;
revoke all on public.platform_admins from anon, authenticated;

create or replace function app.is_platform_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.platform_admins a where a.user_id = (select auth.uid()));
$$;
revoke all on function app.is_platform_admin() from public, anon;
grant execute on function app.is_platform_admin() to authenticated;

-- The studio owner's login (Sabir) runs it; if that email isn't a login, the owner of the first gym does.
insert into public.platform_admins (user_id)
select u.id from auth.users u where lower(u.email) = 'shaanfitnessgym@gmail.com'
on conflict do nothing;
insert into public.platform_admins (user_id)
select s.user_id from public.staff s
where not exists (select 1 from public.platform_admins) and s.role = 'owner' and s.active and s.user_id is not null
  and s.studio_id = (select id from public.studios order by created_at limit 1)
on conflict do nothing;

-- Plans, subscriptions, payments, settings, log -------------------------------------------------------------------------
create table if not exists public.platform_plans (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 1 and 60),
  description text,
  price_month numeric(12,2) not null default 0 check (price_month >= 0),
  price_year numeric(12,2) check (price_year is null or price_year >= 0),
  currency text not null default 'INR',
  modules text[] not null default '{}',
  limits jsonb not null default '{}',
  trial_days int not null default 0 check (trial_days between 0 and 90),
  active boolean not null default true,
  sort int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.platform_plans enable row level security;
revoke all on public.platform_plans from anon, authenticated;

create table if not exists public.studio_subscriptions (
  studio_id uuid primary key references public.studios(id) on delete cascade,
  plan_id uuid references public.platform_plans(id) on delete set null,
  status text not null default 'active' check (status in ('trial', 'active', 'lifetime', 'suspended', 'cancelled')),
  started_on date not null default current_date,
  ends_on date,
  grace_days int not null default 7 check (grace_days between 0 and 60),
  modules_on text[] not null default '{}',
  modules_off text[] not null default '{}',
  limits jsonb not null default '{}',
  notes text,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
alter table public.studio_subscriptions enable row level security;
revoke all on public.studio_subscriptions from anon, authenticated;

create table if not exists public.platform_payments (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0),
  currency text not null default 'INR',
  method text not null default 'upi' check (method in ('upi', 'bank', 'cash', 'card', 'razorpay', 'other')),
  reference text,
  paid_on date not null default current_date,
  months int not null default 0 check (months between 0 and 36),
  note text,
  created_at timestamptz not null default now(),
  created_by uuid
);
create index if not exists platform_payments_studio_idx on public.platform_payments (studio_id, paid_on desc);
alter table public.platform_payments enable row level security;
revoke all on public.platform_payments from anon, authenticated;

create table if not exists public.platform_settings (
  id boolean primary key default true check (id),
  provider_name text not null default 'Shaan Fitness',
  support_phone text,
  support_email text,
  upi_id text,
  bank_details text,
  renew_note text,
  updated_at timestamptz not null default now()
);
insert into public.platform_settings (id) values (true) on conflict do nothing;
alter table public.platform_settings enable row level security;
revoke all on public.platform_settings from anon, authenticated;

create table if not exists public.platform_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor uuid,
  studio_id uuid,
  action text not null,
  details jsonb
);
create index if not exists platform_log_studio_idx on public.platform_log (studio_id, at desc);
alter table public.platform_log enable row level security;
revoke all on public.platform_log from anon, authenticated;

-- The gyms already here (the provider's own): lifetime, every module (no plan means every module). Nothing is locked
-- by this update.
insert into public.studio_subscriptions (studio_id, status, notes)
select s.id, 'lifetime', 'The provider''s own gym.' from public.studios s
on conflict do nothing;

-- The modules a plan can hold (the app's menu groups; core is always on) ---------------------------------------------
create or replace function app.platform_modules()
returns text[] language sql immutable set search_path = '' as $$
  select array['analysis', 'offers', 'classes', 'accounts_plus', 'messaging', 'trainers', 'attendance', 'member_app',
               'app_premium', 'website_booking', 'online_training', 'partners', 'wallet', 'store', 'multi_branch']::text[];
$$;

-- The gym's state ---------------------------------------------------------------------------------------------------
create or replace function app.today_ist()
returns date language sql stable set search_path = '' as $$ select (now() at time zone 'Asia/Kolkata')::date; $$;

-- Locked: suspended, cancelled, or past its end date and grace. Cheap enough for app.has_role (one row by key).
create or replace function app.studio_locked(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.studio_subscriptions s
    where s.studio_id = p_studio
      and (s.status in ('suspended', 'cancelled')
           or (s.status in ('trial', 'active') and s.ends_on is not null and s.ends_on + s.grace_days < app.today_ist()))
  );
$$;
revoke all on function app.studio_locked(uuid) from public, anon;
grant execute on function app.studio_locked(uuid) to authenticated;

create or replace function app.studio_state(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.studio_subscriptions; p public.platform_plans; v_status text; v_days int; v_mods text[];
begin
  select * into s from public.studio_subscriptions where studio_id = p_studio;
  if s.studio_id is null then
    return jsonb_build_object('status', 'unmanaged', 'locked', false, 'all', true, 'modules', null);
  end if;
  select * into p from public.platform_plans where id = s.plan_id;
  v_status := s.status;
  if s.ends_on is not null then v_days := s.ends_on - app.today_ist(); end if;
  if s.status in ('trial', 'active') and v_days is not null and v_days < 0 then
    v_status := case when -v_days <= s.grace_days then 'grace' else 'expired' end;
  end if;
  if p.id is not null then
    v_mods := array(select distinct m from unnest(p.modules || s.modules_on) m where not (m = any (s.modules_off)) order by 1);
  elsif s.status <> 'lifetime' then
    v_mods := array(select distinct m from unnest(s.modules_on) m where not (m = any (s.modules_off)) order by 1);
  end if;
  return jsonb_build_object(
    'status', v_status, 'set_status', s.status,
    'locked', v_status in ('expired', 'suspended', 'cancelled'),
    'ends_on', s.ends_on, 'days_left', v_days, 'grace_days', s.grace_days,
    'grace_until', case when s.ends_on is not null then s.ends_on + s.grace_days end,
    'plan', p.name, 'plan_id', p.id,
    'all', v_mods is null, 'modules', to_jsonb(v_mods),
    'limits', coalesce(p.limits, '{}'::jsonb) || s.limits);
end $$;
revoke all on function app.studio_state(uuid) from public, anon;

-- A locked gym can't be used: the database refuses, not only the menu (YDL hides a locked page from the menu, but the
-- page still opens by its address). Locked means the whole gym, its team and its clients' app, as YDL deactivates the
-- Customer App with the gym. The provider's tables and the gym's own subscription stay readable through
-- my_subscription, so the lock screen can say why and how to renew.
create or replace function app.locked_studios()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select s.studio_id from public.studio_subscriptions s
  where s.status in ('suspended', 'cancelled')
     or (s.status in ('trial', 'active') and s.ends_on is not null and s.ends_on + s.grace_days < app.today_ist());
$$;
revoke all on function app.locked_studios() from public, anon;
grant execute on function app.locked_studios() to authenticated;

-- 1. Every table with a gym's rows: a locked gym's rows can't be read or written by anyone signed in, its team or its
--    clients (one extra rule that must also hold; the gym's own rules are unchanged). Visitors to a website read through
--    its own functions, as before.
do $$
declare t record; v_rule text;
begin
  for t in
    select c.relname from pg_catalog.pg_class c
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    join pg_catalog.pg_attribute a on a.attrelid = c.oid and a.attname = 'studio_id' and not a.attisdropped
    where n.nspname = 'public' and c.relkind in ('r', 'p') and c.relrowsecurity
      and c.relname not in ('studio_subscriptions', 'platform_payments', 'platform_log')
  loop
    -- A person's own staff or client record stays readable, so the app knows whose gym it is and shows why it's locked.
    v_rule := case when t.relname in ('staff', 'members') then 'studio_id is null or user_id = (select auth.uid()) or studio_id not in (select app.locked_studios())'
                   else 'studio_id is null or studio_id not in (select app.locked_studios())' end;
    execute format('drop policy if exists studio_open on public.%I', t.relname);
    execute format('create policy studio_open on public.%I as restrictive for all to authenticated using (%s) with check (%s)', t.relname, v_rule, v_rule);
  end loop;
end $$;

-- 2. The checks the app's functions use: a locked gym's team and clients are no one there.
create or replace function app.has_role(p_studio uuid, p_roles public.staff_role[])
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.role = any (p_roles)
  ) and not app.studio_locked(p_studio);
$$;

create or replace function app.my_staff_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s where s.user_id = (select auth.uid()) and s.active and not app.studio_locked(s.studio_id);
$$;

create or replace function app.my_staff_id(p_studio uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s
  where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and not app.studio_locked(s.studio_id)
  order by case s.role when 'owner' then 0 when 'front_desk' then 1 when 'coach' then 2 else 3 end
  limit 1;
$$;

create or replace function app.studios_with_role(p_roles public.staff_role[])
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct s.studio_id from public.staff s
  where s.user_id = (select auth.uid()) and s.active and s.role = any (p_roles) and not app.studio_locked(s.studio_id);
$$;

create or replace function app.all_clients_studios()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct s.studio_id from public.staff s
  where s.user_id = (select auth.uid()) and s.active
    and (s.role = 'owner' or (s.role = 'front_desk' and not coalesce((s.permissions->>'only_his_clients')::boolean, false)))
    and not app.studio_locked(s.studio_id);
$$;

create or replace function app.can(p_studio uuid, p_key text, p_sub text default 'on')
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_owner(p_studio) or exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.deleted_at is null and s.role = 'front_desk'
      and coalesce(app.access_control(p_studio) -> coalesce(s.access_type, 'front_desk_exec') -> p_key, '[]'::jsonb) ? p_sub
      and not app.studio_locked(s.studio_id)
  );
$$;

create or replace function app.my_member_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select m.id from public.members m where m.user_id = (select auth.uid()) and not app.studio_locked(m.studio_id);
$$;

create or replace function app.my_member(p_member uuid default null)
returns public.members language sql stable security definer set search_path = '' as $$
  select m.* from public.members m
  where m.user_id = (select auth.uid()) and m.deleted_at is null and (p_member is null or m.id = p_member)
    and not app.studio_locked(m.studio_id)
  order by m.created_at limit 1;
$$;

create or replace function app.my_member_row()
returns public.members language sql stable security definer set search_path = '' as $$
  select m.* from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null and not app.studio_locked(m.studio_id)
  order by m.created_at limit 1;
$$;

create or replace function app.in_studio(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_staff(p_studio)
      or exists (select 1 from public.members m where m.studio_id = p_studio and m.user_id = (select auth.uid()) and m.deleted_at is null
                 and not app.studio_locked(m.studio_id));
$$;

create or replace function app.me_in(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case
    when app.my_staff_id(p_studio) is not null then jsonb_build_object('staff', app.my_staff_id(p_studio))
    else (select jsonb_build_object('member', m.id) from public.members m where m.studio_id = p_studio and m.user_id = (select auth.uid()) and m.deleted_at is null
            and not app.studio_locked(m.studio_id)
          order by m.created_at limit 1) end;
$$;

create or replace function app.is_self(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.members m where m.id = p_member and m.user_id = (select auth.uid()) and not app.studio_locked(m.studio_id));
$$;

-- What the gym's team sees: its plan, modules, end date, what it uses against its limits, and (owner) how to renew.
-- It works while the gym is locked: it reads the staff and client records itself.
create or replace function public.my_subscription(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; st jsonb; ps public.platform_settings;
begin
  select s.role::text into v_role from public.staff s
  where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.deleted_at is null
  order by case s.role when 'owner' then 0 else 1 end limit 1;
  st := app.studio_state(p_studio);
  -- A client: only whether their gym's app is open (the lock screen tells them to speak to the gym).
  if v_role is null and exists (select 1 from public.members m where m.studio_id = p_studio and m.user_id = (select auth.uid()) and m.deleted_at is null) then
    return jsonb_build_object('status', st->>'status', 'locked', (st->>'locked')::boolean, 'member', true,
      'app_on', (st->>'all')::boolean or (st->'modules') ? 'member_app');
  end if;
  if v_role is null then raise exception 'Only this gym''s team can see its subscription.'; end if;
  select * into ps from public.platform_settings where id;
  return st || jsonb_build_object(
    'owner', v_role = 'owner',
    'usage', jsonb_build_object(
      'staff', (select count(*) from public.staff x where x.studio_id = p_studio and x.active and x.deleted_at is null),
      'members', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'member' and m.deleted_at is null)),
    'provider', jsonb_build_object('name', ps.provider_name, 'phone', ps.support_phone, 'email', ps.support_email)
      || case when v_role = 'owner' then jsonb_build_object('upi_id', ps.upi_id, 'bank_details', ps.bank_details, 'renew_note', ps.renew_note) else '{}'::jsonb end,
    'platform_admin', app.is_platform_admin());
end $$;
revoke all on function public.my_subscription(uuid) from public, anon;
grant execute on function public.my_subscription(uuid) to authenticated;

-- The Control Room -------------------------------------------------------------------------------------------------
create or replace function app.cr_guard()
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_platform_admin() then raise exception 'Only the Control Room team can do this.'; end if;
end $$;

create or replace function app.cr_log(p_studio uuid, p_action text, p_details jsonb)
returns void language sql volatile security definer set search_path = '' as $$
  insert into public.platform_log (actor, studio_id, action, details) values ((select auth.uid()), p_studio, p_action, p_details);
$$;

create or replace function public.platform_me()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('admin', app.is_platform_admin());
$$;
grant execute on function public.platform_me() to authenticated;

-- Every gym, with its owner, plan, state, size and last payment.
create or replace function public.cr_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.cr_guard();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', st.id, 'name', st.name, 'branch', st.branch_name, 'city', st.city, 'slug', st.slug, 'created_at', st.created_at,
      'owner', (select jsonb_build_object('name', o.full_name, 'phone', o.phone, 'email', o.email, 'login', o.user_id is not null)
                from public.staff o where o.studio_id = st.id and o.role = 'owner' and o.deleted_at is null order by o.created_at limit 1),
      'state', app.studio_state(st.id),
      'sub', (select jsonb_build_object('status', s.status, 'plan_id', s.plan_id, 'started_on', s.started_on, 'ends_on', s.ends_on,
                'grace_days', s.grace_days, 'modules_on', s.modules_on, 'modules_off', s.modules_off, 'limits', s.limits,
                'notes', s.notes)
              from public.studio_subscriptions s where s.studio_id = st.id),
      'members', (select count(*) from public.members m where m.studio_id = st.id and m.kind = 'member' and m.deleted_at is null),
      'staff', (select count(*) from public.staff x where x.studio_id = st.id and x.active and x.deleted_at is null),
      'last_payment', (select jsonb_build_object('amount', p.amount, 'paid_on', p.paid_on) from public.platform_payments p
                       where p.studio_id = st.id order by p.paid_on desc, p.created_at desc limit 1),
      'paid_total', (select coalesce(sum(p.amount), 0) from public.platform_payments p where p.studio_id = st.id))
      order by st.created_at)
    from public.studios st), '[]'::jsonb);
end $$;
revoke all on function public.cr_overview() from public, anon;
grant execute on function public.cr_overview() to authenticated;

create or replace function public.cr_plans()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.cr_guard();
  return coalesce((select jsonb_agg(to_jsonb(p) || jsonb_build_object(
      'gyms', (select count(*) from public.studio_subscriptions s where s.plan_id = p.id)) order by p.sort, p.price_month, p.name)
    from public.platform_plans p), '[]'::jsonb);
end $$;
revoke all on function public.cr_plans() from public, anon;
grant execute on function public.cr_plans() to authenticated;

-- Modules outside the list are dropped, so a typo never becomes a module.
create or replace function app.cr_modules(p jsonb)
returns text[] language sql immutable set search_path = '' as $$
  select coalesce(array(select distinct x from jsonb_array_elements_text(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) x
                        where x = any (app.platform_modules()) order by 1), '{}');
$$;

create or replace function app.cr_limits(p jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(jsonb_object_agg(k, (v #>> '{}')::int), '{}'::jsonb)
  from jsonb_each(case when jsonb_typeof(p) = 'object' then p else '{}'::jsonb end) as e(k, v)
  where k in ('staff', 'members', 'branches') and (v #>> '{}') ~ '^[0-9]{1,6}$';
$$;

create or replace function public.cr_plan_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; r public.platform_plans;
begin
  perform app.cr_guard();
  if length(trim(coalesce(p->>'name', ''))) = 0 then raise exception 'Give the plan a name.'; end if;
  if v_id is null then
    insert into public.platform_plans (name, description, price_month, price_year, currency, modules, limits, trial_days, active, sort)
    values (trim(p->>'name'), nullif(trim(p->>'description'), ''), coalesce((p->>'price_month')::numeric, 0), nullif(p->>'price_year', '')::numeric,
            coalesce(nullif(p->>'currency', ''), 'INR'), app.cr_modules(p->'modules'), app.cr_limits(p->'limits'),
            coalesce((p->>'trial_days')::int, 0), coalesce((p->>'active')::boolean, true), coalesce((p->>'sort')::int, 0))
    returning * into r;
  else
    update public.platform_plans set name = trim(p->>'name'), description = nullif(trim(p->>'description'), ''),
      price_month = coalesce((p->>'price_month')::numeric, 0), price_year = nullif(p->>'price_year', '')::numeric,
      currency = coalesce(nullif(p->>'currency', ''), 'INR'), modules = app.cr_modules(p->'modules'), limits = app.cr_limits(p->'limits'),
      trial_days = coalesce((p->>'trial_days')::int, 0), active = coalesce((p->>'active')::boolean, true),
      sort = coalesce((p->>'sort')::int, sort), updated_at = now()
    where id = v_id returning * into r;
    if r.id is null then raise exception 'Plan not found.'; end if;
  end if;
  perform app.cr_log(null, case when v_id is null then 'plan_created' else 'plan_saved' end, to_jsonb(r));
  return to_jsonb(r);
end $$;
revoke all on function public.cr_plan_save(jsonb) from public, anon;
grant execute on function public.cr_plan_save(jsonb) to authenticated;

-- A gym's subscription: plan, status, dates, grace, extra modules on/off, limits, notes.
create or replace function public.cr_subscription_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := (p->>'studio_id')::uuid; r public.studio_subscriptions;
begin
  perform app.cr_guard();
  if not exists (select 1 from public.studios where id = v_studio) then raise exception 'Gym not found.'; end if;
  if coalesce(p->>'status', 'active') not in ('trial', 'active', 'lifetime', 'suspended', 'cancelled') then raise exception 'Unknown status.'; end if;
  if (p->>'status') in ('trial', 'active') and nullif(p->>'ends_on', '') is null then raise exception 'A trial or active subscription needs an end date.'; end if;
  insert into public.studio_subscriptions as s (studio_id, plan_id, status, started_on, ends_on, grace_days, modules_on, modules_off, limits,
                                           notes, updated_at, updated_by)
  values (v_studio, nullif(p->>'plan_id', '')::uuid, coalesce(p->>'status', 'active'), coalesce(nullif(p->>'started_on', '')::date, app.today_ist()),
          nullif(p->>'ends_on', '')::date, coalesce((p->>'grace_days')::int, 7), app.cr_modules(p->'modules_on'), app.cr_modules(p->'modules_off'),
          app.cr_limits(p->'limits'), nullif(trim(p->>'notes'), ''), now(), (select auth.uid()))
  on conflict (studio_id) do update set plan_id = excluded.plan_id, status = excluded.status, started_on = excluded.started_on,
    ends_on = excluded.ends_on, grace_days = excluded.grace_days, modules_on = excluded.modules_on, modules_off = excluded.modules_off,
    limits = excluded.limits, notes = excluded.notes, updated_at = now(), updated_by = excluded.updated_by
  returning * into r;
  perform app.cr_log(v_studio, 'subscription_saved', to_jsonb(r));
  return app.studio_state(v_studio);
end $$;
revoke all on function public.cr_subscription_save(jsonb) from public, anon;
grant execute on function public.cr_subscription_save(jsonb) to authenticated;

-- A payment received: kept, and (with months) the end date moves on from today or the current end, whichever is later
-- (a trial's paid months start today). A trial or a suspended gym that pays becomes active.
create or replace function public.cr_payment_add(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := (p->>'studio_id')::uuid; v_months int := coalesce((p->>'months')::int, 0); r public.platform_payments; s public.studio_subscriptions;
begin
  perform app.cr_guard();
  if not exists (select 1 from public.studios where id = v_studio) then raise exception 'Gym not found.'; end if;
  insert into public.platform_payments (studio_id, amount, currency, method, reference, paid_on, months, note, created_by)
  values (v_studio, (p->>'amount')::numeric, coalesce(nullif(p->>'currency', ''), 'INR'), coalesce(nullif(p->>'method', ''), 'upi'),
          nullif(trim(p->>'reference'), ''), coalesce(nullif(p->>'paid_on', '')::date, app.today_ist()), v_months, nullif(trim(p->>'note'), ''),
          (select auth.uid()))
  returning * into r;
  if v_months > 0 then
    insert into public.studio_subscriptions (studio_id, status, ends_on, updated_by)
    values (v_studio, 'active', (app.today_ist() + make_interval(months => v_months))::date, (select auth.uid()))
    on conflict (studio_id) do update set
      ends_on = (case when public.studio_subscriptions.status = 'trial' then app.today_ist()
                      else greatest(coalesce(public.studio_subscriptions.ends_on, app.today_ist()), app.today_ist()) end
                 + make_interval(months => v_months))::date,
      status = case when public.studio_subscriptions.status in ('trial', 'suspended') then 'active' else public.studio_subscriptions.status end,
      updated_at = now(), updated_by = (select auth.uid())
    returning * into s;
  end if;
  perform app.cr_log(v_studio, 'payment_added', to_jsonb(r));
  return jsonb_build_object('payment', to_jsonb(r), 'state', app.studio_state(v_studio));
end $$;
revoke all on function public.cr_payment_add(jsonb) from public, anon;
grant execute on function public.cr_payment_add(jsonb) to authenticated;

create or replace function public.cr_payments(p_studio uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.cr_guard();
  return coalesce((select jsonb_agg(to_jsonb(x) || jsonb_build_object('gym', st.name) order by x.paid_on desc, x.created_at desc)
    from public.platform_payments x join public.studios st on st.id = x.studio_id
    where p_studio is null or x.studio_id = p_studio), '[]'::jsonb);
end $$;
revoke all on function public.cr_payments(uuid) from public, anon;
grant execute on function public.cr_payments(uuid) to authenticated;

create or replace function public.cr_log_list(p_studio uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.cr_guard();
  return coalesce((select jsonb_agg(jsonb_build_object('at', l.at, 'action', l.action, 'gym', st.name, 'details', l.details) order by l.at desc)
    from (select * from public.platform_log where p_studio is null or studio_id = p_studio order by at desc limit 200) l
    left join public.studios st on st.id = l.studio_id), '[]'::jsonb);
end $$;
revoke all on function public.cr_log_list(uuid) from public, anon;
grant execute on function public.cr_log_list(uuid) to authenticated;

-- A new gym: the gym, its owner, and the subscription (a trial when the plan has trial days); with a password, the
-- owner's login works at once (their 10-digit mobile number or email).
create or replace function public.cr_studio_create(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_name text := trim(coalesce(p->>'name', '')); v_slug text; v_studio uuid; v_owner uuid; v_plan public.platform_plans;
        v_first text := trim(coalesce(p->>'owner_first_name', '')); v_phone text := nullif(app.digits(p->>'owner_phone'), '');
        v_email text := nullif(lower(trim(p->>'owner_email')), ''); v_user uuid; v_login text; v_days int; v_status text;
begin
  perform app.cr_guard();
  if length(v_name) = 0 then raise exception 'Give the gym a name.'; end if;
  if length(v_first) = 0 then raise exception 'Add the owner''s first name.'; end if;
  if v_phone is null and v_email is null then raise exception 'Add the owner''s mobile number or email: that is their login.'; end if;
  if v_phone is not null and app.login_email(v_phone) is null then raise exception 'Enter a 10-digit Indian mobile number.'; end if;
  select * into v_plan from public.platform_plans where id = nullif(p->>'plan_id', '')::uuid;
  v_slug := trim(both '-' from regexp_replace(lower(v_name || coalesce('-' || nullif(trim(p->>'city'), ''), '')), '[^a-z0-9]+', '-', 'g'));
  if exists (select 1 from public.studios where slug = v_slug) then v_slug := v_slug || '-' || substr(md5(random()::text), 1, 4); end if;

  insert into public.studios (name, branch_name, slug, city, state, mobile, email)
  values (v_name, nullif(trim(p->>'branch_name'), ''), v_slug, nullif(trim(p->>'city'), ''), nullif(trim(p->>'state'), ''),
          case when v_phone is not null then right(v_phone, 10) end, v_email)
  returning id into v_studio;

  insert into public.staff (studio_id, role, access_type, first_name, last_name, phone, email)
  values (v_studio, 'owner', 'owner', v_first, nullif(trim(p->>'owner_last_name'), ''), case when v_phone is not null then right(v_phone, 10) end, v_email)
  returning id into v_owner;

  v_days := coalesce(nullif(p->>'trial_days', '')::int, v_plan.trial_days, 0);
  v_status := case when v_days > 0 then 'trial' else 'active' end;
  insert into public.studio_subscriptions (studio_id, plan_id, status, ends_on, grace_days, notes, updated_by)
  values (v_studio, v_plan.id, v_status,
          case when v_days > 0 then app.today_ist() + v_days else coalesce(nullif(p->>'ends_on', '')::date, (app.today_ist() + interval '1 month')::date) end,
          coalesce((p->>'grace_days')::int, 7), nullif(trim(p->>'notes'), ''), (select auth.uid()));

  if nullif(p->>'password', '') is not null then
    perform app.check_password(p->>'password');
    v_login := coalesce(v_email, app.login_email(v_phone));
    select u.id into v_user from auth.users u where lower(u.email) = v_login limit 1;
    if v_user is null then v_user := app.make_auth_user(v_login, trim(v_first || ' ' || coalesce(p->>'owner_last_name', '')), v_phone); end if;
    perform app.set_login_password(v_user, p->>'password');
    update public.staff set user_id = v_user where id = v_owner;
  end if;

  perform app.cr_log(v_studio, 'gym_created', jsonb_build_object('name', v_name, 'plan', v_plan.name, 'status', v_status, 'login', v_user is not null));
  return jsonb_build_object('studio_id', v_studio, 'slug', v_slug, 'owner_id', v_owner, 'login', v_login,
                            'mobile', case when v_phone is not null then right(v_phone, 10) end, 'state', app.studio_state(v_studio));
end $$;
revoke all on function public.cr_studio_create(jsonb) from public, anon;
grant execute on function public.cr_studio_create(jsonb) to authenticated;

create or replace function public.cr_settings()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.cr_guard();
  return (select to_jsonb(s) from public.platform_settings s where s.id);
end $$;
revoke all on function public.cr_settings() from public, anon;
grant execute on function public.cr_settings() to authenticated;

create or replace function public.cr_settings_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.platform_settings;
begin
  perform app.cr_guard();
  update public.platform_settings set
    provider_name = coalesce(nullif(trim(p->>'provider_name'), ''), provider_name),
    support_phone = nullif(trim(p->>'support_phone'), ''), support_email = nullif(trim(p->>'support_email'), ''),
    upi_id = nullif(trim(p->>'upi_id'), ''), bank_details = nullif(trim(p->>'bank_details'), ''),
    renew_note = nullif(trim(p->>'renew_note'), ''), updated_at = now()
  where id returning * into r;
  perform app.cr_log(null, 'settings_saved', to_jsonb(r));
  return to_jsonb(r);
end $$;
revoke all on function public.cr_settings_save(jsonb) from public, anon;
grant execute on function public.cr_settings_save(jsonb) to authenticated;
