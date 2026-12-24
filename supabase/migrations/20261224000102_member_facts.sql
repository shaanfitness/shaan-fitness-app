-- Part 84: the members list, the dashboard and every client list load fast. Each client's plan status, current plan,
-- check-ins and follow-ups were worked out again for all 2,000+ clients on every page load (and four times over for
-- the totals), which on the live database ran past its time limit. Now they are kept in member_facts, brought up to
-- date the moment a plan, freeze, check-in or follow-up changes, and each new day by the hourly job.

-- How a client's facts are worked out (the old member_overview's own rules, unchanged).
create or replace view app.member_facts_calc as
 SELECT m.id AS member_id,
    m.studio_id,
        CASE
            WHEN sub.any_active THEN 'active'::text
            WHEN sub.any_pending THEN 'pending'::text
            WHEN COALESCE(sub.n, 0::bigint) > 0 THEN 'inactive'::text
            ELSE 'none'::text
        END AS live_status,
    cur.id AS current_subscription_id,
    cur.plan_id AS current_plan_id,
    cur.plan_name AS current_plan_name,
    cur.service_ids AS current_service_ids,
    cur.start_date AS current_start_date,
    cur.end_date AS current_end_date,
    COALESCE(sub.n, 0::bigint) AS subscription_count,
    COALESCE(sub.had_trial, false) AS had_trial,
    COALESCE(sub.on_trial, false) AS on_trial,
    att.last_check_in,
    COALESCE(att.total, 0::bigint) AS checkins_total,
    COALESCE(att.now_in, false) AS checked_in_now,
    fu.last_note AS last_follow_up_note,
    fu.last_at AS last_follow_up_at,
    fu.next_due AS next_follow_up_at,
    app.today(m.studio_id) AS computed_on,
    now() AS computed_at
   FROM public.members m
     LEFT JOIN public.staff ab ON ab.id = m.added_by
     LEFT JOIN public.staff tr ON tr.id = m.trainer_id
     LEFT JOIN LATERAL ( SELECT count(*) FILTER (WHERE z.kind = ANY (ARRAY['gym'::text, 'pt'::text])) AS n,
            bool_or((z.kind = ANY (ARRAY['gym'::text, 'pt'::text])) AND (z.st = ANY (ARRAY['active'::text, 'frozen'::text]))) AS any_active,
            bool_or((z.kind = ANY (ARRAY['gym'::text, 'pt'::text])) AND z.st = 'pending'::text) AS any_pending,
            bool_or(z.kind = 'trial'::text) AS had_trial,
            bool_or(z.kind = 'trial'::text AND (z.st = ANY (ARRAY['active'::text, 'pending'::text, 'frozen'::text]))) AS on_trial
           FROM ( SELECT s.kind,
                    app.subscription_state(s.*) AS st
                   FROM public.subscriptions s
                  WHERE s.member_id = m.id AND s.deleted_at IS NULL AND s.cancelled_at IS NULL) z) sub ON true
     LEFT JOIN LATERAL ( SELECT s.id,
            s.plan_id,
            p.name AS plan_name,
            p.service_ids,
            s.start_date,
            s.end_date
           FROM public.subscriptions s
             JOIN public.plans p ON p.id = s.plan_id
          WHERE s.member_id = m.id AND s.deleted_at IS NULL AND s.cancelled_at IS NULL AND s.status = 'live'::text AND (s.kind = ANY (ARRAY['gym'::text, 'pt'::text]))
          ORDER BY (app.today(s.studio_id) >= s.start_date AND app.today(s.studio_id) <= s.end_date) DESC, s.end_date DESC
         LIMIT 1) cur ON true
     LEFT JOIN LATERAL ( SELECT max(a.check_in) AS last_check_in,
            count(*) FILTER (WHERE a.status = 'present'::text) AS total,
            bool_or(a.date = app.today(a.studio_id) AND a.status = 'present'::text AND a.check_out IS NULL) AS now_in
           FROM public.attendance a
          WHERE a.member_id = m.id) att ON true
     LEFT JOIN LATERAL ( SELECT ( SELECT COALESCE(f.response_note, f.notes) AS "coalesce"
                   FROM public.follow_ups f
                  WHERE f.member_id = m.id
                  ORDER BY (COALESCE(f.responded_at, f.created_at)) DESC
                 LIMIT 1) AS last_note,
            ( SELECT max(COALESCE(f.responded_at, f.created_at)) AS max
                   FROM public.follow_ups f
                  WHERE f.member_id = m.id) AS last_at,
            ( SELECT min(f.due_at) AS min
                   FROM public.follow_ups f
                  WHERE f.member_id = m.id AND f.status = 'open'::text) AS next_due) fu ON true
  WHERE m.deleted_at IS NULL;

create table if not exists public.member_facts as select * from app.member_facts_calc with no data;
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'public.member_facts'::regclass and contype = 'p') then
    alter table public.member_facts add primary key (member_id);
  end if;
end $$;
create index if not exists member_facts_day_idx on public.member_facts (computed_on);
alter table public.member_facts enable row level security;
drop policy if exists member_facts_read on public.member_facts;
create policy member_facts_read on public.member_facts for select to authenticated
  using (studio_id in (select app.staff_studios()) or member_id in (select app.my_member_ids()));
grant select on public.member_facts to authenticated;
revoke all on app.member_facts_calc from public, anon, authenticated;

create or replace function app.refresh_member_facts(p_ids uuid[])
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_n int;
begin
  if p_ids is null or cardinality(p_ids) = 0 then return 0; end if;
  -- A client deleted (or moved away) has no facts.
  delete from public.member_facts f where f.member_id = any (p_ids)
    and not exists (select 1 from public.members m where m.id = f.member_id and m.deleted_at is null);
  insert into public.member_facts select * from app.member_facts_calc c where c.member_id = any (p_ids)
  on conflict (member_id) do update set (studio_id, live_status, current_subscription_id, current_plan_id, current_plan_name, current_service_ids,
    current_start_date, current_end_date, subscription_count, had_trial, on_trial, last_check_in, checkins_total, checked_in_now,
    last_follow_up_note, last_follow_up_at, next_follow_up_at, computed_on, computed_at)
  = (excluded.studio_id, excluded.live_status, excluded.current_subscription_id, excluded.current_plan_id, excluded.current_plan_name, excluded.current_service_ids,
    excluded.current_start_date, excluded.current_end_date, excluded.subscription_count, excluded.had_trial, excluded.on_trial, excluded.last_check_in,
    excluded.checkins_total, excluded.checked_in_now, excluded.last_follow_up_note, excluded.last_follow_up_at, excluded.next_follow_up_at,
    excluded.computed_on, excluded.computed_at);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- A new day (plans start, end and unfreeze by the date): the facts not worked out today, a batch at a time.
create or replace function app.refresh_stale_member_facts(p_limit int default 5000)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_ids uuid[];
begin
  select array_agg(m.id) into v_ids from (
    select m.id from public.members m left join public.member_facts f on f.member_id = m.id
    where m.deleted_at is null and (f.member_id is null or f.computed_on < app.today(m.studio_id)) limit p_limit) m;
  return app.refresh_member_facts(v_ids);
end $$;
revoke all on function app.refresh_member_facts(uuid[]), app.refresh_stale_member_facts(int) from public, anon, authenticated;

-- Kept up to date by the changes themselves (once per statement, so an import of thousands of rows is one refresh).
create or replace function app.member_facts_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_ids uuid[];
begin
  if tg_table_name = 'plans' then
    select array_agg(distinct f.member_id) into v_ids from public.member_facts f where f.current_plan_id in (select id from new_rows);
  elsif tg_op = 'DELETE' then
    select array_agg(distinct member_id) into v_ids from old_rows where member_id is not null;
  elsif tg_op = 'UPDATE' then
    select array_agg(distinct x) into v_ids from (select member_id as x from new_rows union select member_id from old_rows) z where x is not null;
  else
    select array_agg(distinct member_id) into v_ids from new_rows where member_id is not null;
  end if;
  perform app.refresh_member_facts(v_ids);
  return null;
end $$;
create or replace function app.member_facts_new_member()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.refresh_member_facts((select array_agg(id) from new_rows));
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['subscriptions', 'freezes', 'attendance', 'follow_ups'] loop
    execute format('drop trigger if exists %I on public.%I', t || '_facts_ins', t);
    execute format('drop trigger if exists %I on public.%I', t || '_facts_upd', t);
    execute format('drop trigger if exists %I on public.%I', t || '_facts_del', t);
    execute format('create trigger %I after insert on public.%I referencing new table as new_rows for each statement execute function app.member_facts_changed()', t || '_facts_ins', t);
    execute format('create trigger %I after update on public.%I referencing new table as new_rows old table as old_rows for each statement execute function app.member_facts_changed()', t || '_facts_upd', t);
    execute format('create trigger %I after delete on public.%I referencing old table as old_rows for each statement execute function app.member_facts_changed()', t || '_facts_del', t);
  end loop;
end $$;
drop trigger if exists plans_facts_upd on public.plans;
create trigger plans_facts_upd after update on public.plans referencing new table as new_rows for each statement execute function app.member_facts_changed();
drop trigger if exists members_facts_ins on public.members;
create trigger members_facts_ins after insert on public.members referencing new table as new_rows for each statement execute function app.member_facts_new_member();
-- A client deleted, brought back or moved to another studio.
create or replace function app.member_facts_member_moved()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.refresh_member_facts((select array_agg(n.id) from new_rows n join old_rows o on o.id = n.id
    where n.deleted_at is distinct from o.deleted_at or n.studio_id is distinct from o.studio_id));
  return null;
end $$;
drop trigger if exists members_facts_upd on public.members;
create trigger members_facts_upd after update on public.members referencing new table as new_rows old table as old_rows for each statement execute function app.member_facts_member_moved();
delete from public.member_facts f where not exists (select 1 from public.members m where m.id = f.member_id and m.deleted_at is null);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'member_facts_member_fk') then
    alter table public.member_facts add constraint member_facts_member_fk foreign key (member_id) references public.members(id) on delete cascade;
  end if;
end $$;

-- Every hour: any facts from an earlier day (after midnight, plans that started or ended).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-member-facts';
      perform cron.schedule('shaan-member-facts', '2 * * * *', 'select app.refresh_stale_member_facts()');
    exception when others then raise notice 'Member facts not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;

-- Everyone now (about two seconds for 2,000 clients).
select app.refresh_member_facts(array(select id from public.members where deleted_at is null));

-- The members view reads the kept facts: the same columns, in the same order.
create or replace view public.member_overview with (security_invoker = true) as
 SELECT m.id,
    m.studio_id,
    m.user_id,
    m.kind,
    m.enquiry_code,
    m.member_code,
    m.first_name,
    m.last_name,
    m.full_name,
    m.email,
    m.country_code,
    m.phone,
    m.phone_withheld,
    m.alt_country_code,
    m.alt_phone,
    m.guardian_phone,
    m.date_of_birth,
    m.gender,
    m.enquiry_date,
    m.added_by,
    m.ref_no,
    m.trainer_id,
    m.source_promotion,
    m.source_enquiry,
    m.primary_tag,
    m.secondary_tag,
    m.employment_status,
    m.occupation,
    m.referred_by_staff_id,
    m.referred_by_member_id,
    m.third_party_referral,
    m.interested_service_ids,
    m.street1,
    m.street2,
    m.city,
    m.state,
    m.country,
    m.pincode,
    m.emergency_first_name,
    m.emergency_last_name,
    m.emergency_email,
    m.emergency_phone,
    m.emergency_relationship,
    m.notes,
    m.lead_status,
    m.convertibility,
    m.tapped,
    m.level,
    m.photo_url,
    m.preferred_language,
    m.app_installed_at,
    m.biometric_code,
    m.rfid,
    m.active,
    m.converted_at,
    m.joined_on,
    m.deleted_at,
    m.deleted_by,
    m.created_at,
    m.updated_at,
    COALESCE(m.member_code, m.enquiry_code) AS client_code,
    ab.full_name AS added_by_name,
    tr.full_name AS trainer_name,
    tr.staff_code AS trainer_code,
        CASE
            WHEN m.date_of_birth IS NULL THEN NULL::integer
            ELSE EXTRACT(year FROM age(app.today(m.studio_id)::timestamp with time zone, m.date_of_birth::timestamp with time zone))::integer
        END AS age,
    to_char(m.date_of_birth::timestamp with time zone, 'MM-DD'::text) AS birthday_md,
    to_char(m.joined_on::timestamp with time zone, 'MM-DD'::text) AS anniversary_md,
    COALESCE(f.live_status, 'none'::text) AS live_status,
    f.current_subscription_id,
    f.current_plan_id,
    f.current_plan_name,
    f.current_service_ids,
    f.current_start_date,
    f.current_end_date,
    COALESCE(f.subscription_count, 0::bigint) AS subscription_count,
    COALESCE(f.had_trial, false) AS had_trial,
    COALESCE(f.on_trial, false) AS on_trial,
    f.last_check_in,
    COALESCE(f.checkins_total, 0::bigint) AS checkins_total,
    COALESCE(f.checked_in_now, false) AS checked_in_now,
    f.last_follow_up_note,
    f.last_follow_up_at,
    f.next_follow_up_at,
    m.user_id IS NOT NULL OR m.app_installed_at IS NOT NULL AS has_app
   FROM public.members m
     LEFT JOIN public.staff ab ON ab.id = m.added_by
     LEFT JOIN public.staff tr ON tr.id = m.trainer_id
     LEFT JOIN public.member_facts f ON f.member_id = m.id
  WHERE m.deleted_at IS NULL;
-- The studio's date, worked out once per request instead of once per row: a dashboard asked for it 35,000 times.
create or replace function app.today(p_studio uuid)
returns date language plpgsql stable security definer set search_path = '' as $$
declare v_key text := 'sf.today_' || coalesce(replace(p_studio::text, '-', ''), 'none'); v text; v_d date;
begin
  v := current_setting(v_key, true);
  if v is not null and v <> '' then return v::date; end if;
  v_d := (now() at time zone coalesce((select s.timezone from public.studios s where s.id = p_studio), 'Asia/Kolkata'))::date;
  perform set_config(v_key, v_d::text, true);
  return v_d;
end $$;
