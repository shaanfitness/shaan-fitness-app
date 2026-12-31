-- Rollback for part 95 (the Control Room): the gym lock comes off every table and check, then the provider's tables
-- and functions go. The access checks go back to their earlier text (parts 1, 10, 37, 44, 45 and 98).

do $$
declare t record;
begin
  for t in select tablename from pg_catalog.pg_policies where schemaname = 'public' and policyname = 'studio_open' loop
    execute format('drop policy if exists studio_open on public.%I', t.tablename);
  end loop;
end $$;

create or replace function app.has_role(p_studio uuid, p_roles public.staff_role[])
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.role = any (p_roles)
  );
$$;

create or replace function app.my_staff_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s where s.user_id = (select auth.uid()) and s.active;
$$;

create or replace function app.my_staff_id(p_studio uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s
  where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active
  order by case s.role when 'owner' then 0 when 'front_desk' then 1 when 'coach' then 2 else 3 end
  limit 1;
$$;

create or replace function app.studios_with_role(p_roles public.staff_role[])
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct s.studio_id from public.staff s
  where s.user_id = (select auth.uid()) and s.active and s.role = any (p_roles);
$$;

create or replace function app.all_clients_studios() returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct s.studio_id from public.staff s
  where s.user_id = (select auth.uid()) and s.active
    and (s.role = 'owner' or (s.role = 'front_desk' and not coalesce((s.permissions->>'only_his_clients')::boolean, false)));
$$;

create or replace function app.can(p_studio uuid, p_key text, p_sub text default 'on')
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_owner(p_studio) or exists (
    select 1 from public.staff s
    where s.studio_id = p_studio and s.user_id = (select auth.uid()) and s.active and s.deleted_at is null and s.role = 'front_desk'
      and coalesce(app.access_control(p_studio) -> coalesce(s.access_type, 'front_desk_exec') -> p_key, '[]'::jsonb) ? p_sub
  );
$$;

create or replace function app.my_member_ids() returns setof uuid language sql stable security definer set search_path = '' as $$
  select m.id from public.members m where m.user_id = (select auth.uid());
$$;

create or replace function app.my_member(p_member uuid default null)
returns public.members language sql stable security definer set search_path = '' as $$
  select m.* from public.members m
  where m.user_id = (select auth.uid()) and m.deleted_at is null and (p_member is null or m.id = p_member)
  order by m.created_at limit 1;
$$;

create or replace function app.my_member_row()
returns public.members language sql stable security definer set search_path = '' as $$
  select m.* from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1;
$$;

create or replace function app.in_studio(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.is_staff(p_studio)
      or exists (select 1 from public.members m where m.studio_id = p_studio and m.user_id = (select auth.uid()) and m.deleted_at is null);
$$;

create or replace function app.me_in(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case
    when app.my_staff_id(p_studio) is not null then jsonb_build_object('staff', app.my_staff_id(p_studio))
    else (select jsonb_build_object('member', m.id) from public.members m where m.studio_id = p_studio and m.user_id = (select auth.uid()) and m.deleted_at is null
          order by m.created_at limit 1) end;
$$;

create or replace function app.is_self(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.members m where m.id = p_member and m.user_id = (select auth.uid()));
$$;

drop function if exists public.cr_settings_save(jsonb);
drop function if exists public.cr_settings();
drop function if exists public.cr_studio_create(jsonb);
drop function if exists public.cr_log_list(uuid);
drop function if exists public.cr_payments(uuid);
drop function if exists public.cr_payment_add(jsonb);
drop function if exists public.cr_subscription_save(jsonb);
drop function if exists public.cr_plan_save(jsonb);
drop function if exists app.cr_limits(jsonb);
drop function if exists app.cr_modules(jsonb);
drop function if exists public.cr_plans();
drop function if exists public.cr_overview();
drop function if exists public.platform_me();
drop function if exists app.cr_log(uuid, text, jsonb);
drop function if exists app.cr_guard();
drop function if exists public.my_subscription(uuid);
drop function if exists app.studio_state(uuid);
drop function if exists app.locked_studios();
drop function if exists app.studio_locked(uuid);
drop function if exists app.today_ist();
drop function if exists app.platform_modules();
drop function if exists app.is_platform_admin();
drop table if exists public.platform_log;
drop table if exists public.platform_settings;
drop table if exists public.platform_payments;
drop table if exists public.studio_subscriptions;
drop table if exists public.platform_plans;
drop table if exists public.platform_admins;
