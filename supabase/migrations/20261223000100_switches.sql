-- Part 83: the Fitness Center and App Permission switches that saved but did nothing now do what they say. This file has
-- the rules the database keeps; the app's screens follow the rest.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. SMS Permissions: "Send Message On Enquiry / On Expiry / On Birthday" switch those automatic messages off (WhatsApp
--    and email; the gym has no SMS sender). A switched-off message is kept as "not sent" with the reason.
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.center_on(p_studio uuid, p_key text, p_default boolean default true)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.center_setting(p_studio, p_key) #>> '{}')::boolean, p_default);
$$;
create or replace function app.app_on(p_studio uuid, p_key text, p_default boolean default true)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.app_setting(p_studio, p_key) #>> '{}')::boolean, p_default);
$$;

create or replace function app.skip_switched_off_messages()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_n int;
begin
  update public.messages m set status = 'skipped', attempts = greatest(m.attempts, 3),
    error = 'Not sent: "' || case when m.source = 'enquiry' then 'Send Message On Enquiry' when m.source = 'birthday' then 'Send Message On Birthday'
                                  else 'Send Message On Expiry' end || '" is off in Fitness Center Settings.'
  where m.status = 'queued' and m.channel in ('whatsapp', 'email', 'sms') and m.scope is null
    and ((m.source = 'enquiry' and not app.center_on(m.studio_id, 'sms_on_enquiry'))
      or (m.source = 'birthday' and not app.center_on(m.studio_id, 'sms_on_birthday'))
      or (m.source in ('on_expiry', 'before_expiry', 'after_expiry') and not app.center_on(m.studio_id, 'sms_on_expiry')));
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- The sender looks at the switches first (the rest of it is part 80's, unchanged).
do $do$
declare v_def text;
begin
  select pg_get_functiondef('app.run_message_sender(int)'::regprocedure) into v_def;
  if v_def not like '%skip_switched_off_messages%' then
    v_def := regexp_replace(v_def, E'\nbegin\n', E'\nbegin\n  perform app.skip_switched_off_messages();\n');
    execute v_def;
  end if;
end $do$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Block Membership Upgrade: upgrades only in the first N days of the plan (0: always).
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.upgrade_subscription(p jsonb)
returns uuid language plpgsql security invoker set search_path = '' as $$
declare s public.subscriptions; v_days int;
begin
  select * into s from public.subscriptions where id = (p->>'subscription_id')::uuid;
  if s.id is not null then
    v_days := coalesce((app.center_setting(s.studio_id, 'upgrade_block_days') #>> '{}')::int, 0);
    if v_days > 0 and app.today(s.studio_id) - s.start_date > v_days then
      raise exception 'Upgrades are allowed only in the first % days of a plan (Fitness Center Settings › Block Membership Upgrade). This plan started on %.',
        v_days, to_char(s.start_date, 'FMDD Mon YYYY');
    end if;
  end if;
  return app.change_plan(p, 'upgrade');
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. The door. "Deactivate Member From Device On Expiry / On Balance" (Fitness Center Settings) work together with the
--    Biometric Settings' own rules: a client is kept out only when both say so. "Allow Expired Members to Check-in/
--    Check Out" (App Permission) lets a client whose plan has ended in by the app's door QR.
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.member_has_access(p_member uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare m public.members; v_set jsonb; v_today date;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or m.deleted_at is not null then return false; end if;
  select coalesce(settings->'biometric', '{}') into v_set from public.studios where id = m.studio_id;
  v_today := app.today(m.studio_id);
  -- a running membership (PT plans count when "Personal training filter" allows them)
  if not exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and (s.kind = 'gym' or (s.kind = 'pt' and coalesce((v_set->>'allow_pt_access')::boolean, true)))
                   and app.subscription_state(s) in ('active', 'frozen')) then
    return not (coalesce((v_set->>'block_users_expired')::boolean, true) and app.center_on(m.studio_id, 'bio_deactivate_on_expiry'));
  end if;
  if coalesce((v_set->>'block_users_freeze')::boolean, false) and not exists (
       select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
         and app.subscription_state(s) = 'active') then
    return false;
  end if;
  if coalesce((v_set->>'block_users_balance')::boolean, false) and app.center_on(m.studio_id, 'bio_deactivate_on_balance') and exists (
       select 1 from public.subscription_overview o where o.member_id = m.id and o.balance_amount > 0
         and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')) then
    return false;
  end if;
  return true;
end $$;

create or replace function app.member_app_access(p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.member_has_access(p_member)
    or (app.app_on(m.studio_id, 'allow_expired_checkin', false)
        and exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'))
  from public.members m where m.id = p_member;
$$;

do $do$
declare v_def text;
begin
  select pg_get_functiondef('public.door_check_in(jsonb)'::regprocedure) into v_def;
  if v_def like '%app.member_has_access(m.id)%' then
    execute replace(v_def, 'app.member_has_access(m.id)', 'app.member_app_access(m.id)');
  end if;
  -- "Does Fitness Center Has ESSL Biometric Device: No": the morning check sends nothing to a device.
  select pg_get_functiondef('app.device_access_check(uuid)'::regprocedure) into v_def;
  if v_def not like '%has_essl%' then
    execute regexp_replace(v_def, E'\nbegin\n', E'\nbegin\n  if not app.center_on(p_studio, ''has_essl'') then return 0; end if;\n');
  end if;
end $do$;

-- Email Alerts (Biometric): when a device that was working hasn't been heard from for 30 minutes during the day, one
-- email a day to the alert address (it goes once Gmail is connected in Email Manager).
create or replace function app.device_offline_alerts()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare d record; v_n int := 0; v_to text; v_id uuid;
begin
  for d in select b.*, s.name as studio_name from public.biometric_devices b join public.studios s on s.id = b.studio_id and s.active
           where b.active and b.last_seen_at between now() - interval '2 days' and now() - interval '30 minutes'
             and extract(hour from now() at time zone s.timezone) between 5 and 22 loop
    continue when not app.center_on(d.studio_id, 'bio_email_alert') or not app.center_on(d.studio_id, 'has_essl');
    v_to := nullif(lower(trim(coalesce(app.center_setting(d.studio_id, 'bio_alert_email') #>> '{}', ''))), '');
    continue when v_to is null or v_to !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$';
    insert into public.messages (studio_id, channel, to_name, to_address, subject, body, source, dedupe_key)
    values (d.studio_id, 'email', d.studio_name, v_to, 'The fingerprint device "' || d.name || '" is offline',
      'The fingerprint device "' || d.name || '" (' || d.serial || ') was last heard from at '
      || to_char(d.last_seen_at at time zone 'Asia/Kolkata', 'FMHH12:MI AM, FMDD Mon') || '. Check its power and internet; clients can use the door QR meanwhile.',
      'single', 'device-offline:' || d.id || ':' || app.today(d.studio_id))
    on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing returning id into v_id;
    if v_id is not null then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $$;
revoke all on function app.device_offline_alerts(), app.skip_switched_off_messages() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-device-offline';
      perform cron.schedule('shaan-device-offline', '*/15 * * * *', 'select app.device_offline_alerts()');
    exception when others then raise notice 'Device alerts not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Send Data Export Emails: the Monday business report also goes to these addresses (comma-separated).
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.business_report_extra(p_studio uuid)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_main public.messages; v_to text; v_n int := 0;
begin
  select * into v_main from public.messages where studio_id = p_studio and channel = 'email' and source = 'report' and dedupe_key like 'report:%'
    and dedupe_key not like 'report:%:%' order by created_at desc limit 1;
  if v_main.id is null or v_main.created_at < now() - interval '1 day' then return 0; end if;
  for v_to in select distinct lower(trim(x)) from regexp_split_to_table(coalesce(app.center_setting(p_studio, 'export_emails') #>> '{}', ''), '[,;\s]+') x
              where trim(x) ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' and lower(trim(x)) <> v_main.to_address loop
    insert into public.messages (studio_id, channel, to_name, to_address, subject, body, html, source, dedupe_key)
    values (p_studio, 'email', v_to, v_to, v_main.subject, v_main.body, v_main.html, 'report', v_main.dedupe_key || ':' || v_to)
    on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
create or replace function app.run_business_report_emails()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare s record; v_n int := 0;
begin
  for s in select id from public.studios where active loop
    begin
      if app.business_report_email(s.id) = 'queued' then v_n := v_n + 1; end if;
      perform app.business_report_extra(s.id);
    exception when others then raise notice 'Weekly report for %: %', s.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;
revoke all on function app.business_report_extra(uuid), app.run_business_report_emails() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 5. Cancel/Reject/Delete PT Request Access: when "Only these can cancel" is Yes, only the owner and the team members
--    whose designation is ticked can cancel or delete an appointment (clients still cancel their own).
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.check_appointment_cancel()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_row public.appointments := case when tg_op = 'DELETE' then old else new end; st public.staff;
begin
  if tg_op = 'UPDATE' and (new.status is not distinct from old.status or new.status <> 'cancelled') then return new; end if;
  if not app.center_on(v_row.studio_id, 'pt_request_cancel_only', false) then return case when tg_op = 'DELETE' then old else new end; end if;
  select * into st from public.staff where id = app.my_staff_id(v_row.studio_id);
  if st.id is null or st.role = 'owner' then return case when tg_op = 'DELETE' then old else new end; end if;
  if not (coalesce(st.employee_type, '') = any (coalesce(array(select jsonb_array_elements_text(app.center_setting(v_row.studio_id, 'pt_cancel_access'))), '{}'))
          or coalesce(st.designation, '') = any (coalesce(array(select jsonb_array_elements_text(app.center_setting(v_row.studio_id, 'pt_cancel_access'))), '{}'))) then
    raise exception 'Only % can cancel or delete appointments (Fitness Center Settings › Cancel/Reject/Delete PT Request Access)',
      coalesce((select string_agg(x, ', ') from jsonb_array_elements_text(app.center_setting(v_row.studio_id, 'pt_cancel_access')) x), 'the owner');
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
drop trigger if exists appointments_cancel_access on public.appointments;
create trigger appointments_cancel_access before update of status or delete on public.appointments
  for each row execute function app.check_appointment_cancel();

-- ---------------------------------------------------------------------------------------------------------------------
-- 6. Push Notification to all Coaches: the coaches get a notice in the coach app for each event ticked.
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.coach_notices (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  staff_id uuid not null references public.staff(id) on delete cascade,
  kind text not null check (kind in ('CLASSBOOKED', 'CLASSCANCELLED', 'WAITINGLIST', 'FREEZED', 'MAKEPAY')),
  member_id uuid references public.members(id) on delete cascade,
  title text not null,
  body text,
  link text,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists coach_notices_staff_idx on public.coach_notices (staff_id, created_at desc);
alter table public.coach_notices enable row level security;
drop policy if exists coach_notices_own on public.coach_notices;
create policy coach_notices_own on public.coach_notices for select to authenticated using (staff_id in (select app.my_staff_ids()));
drop policy if exists coach_notices_read on public.coach_notices;
create policy coach_notices_read on public.coach_notices for update to authenticated using (staff_id in (select app.my_staff_ids())) with check (staff_id in (select app.my_staff_ids()));
grant select, update (read_at) on public.coach_notices to authenticated;

create or replace function app.notify_coaches(p_studio uuid, p_kind text, p_member uuid, p_title text, p_body text, p_link text)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_n int;
begin
  if not (app.center_setting(p_studio, 'push_to_coaches') ? p_kind) then return 0; end if;
  insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
  select p_studio, s.id, p_kind, p_member, p_title, p_body, p_link
  from public.staff s where s.studio_id = p_studio and s.role = 'coach' and s.active and s.user_id is not null;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function app.notify_coaches(uuid, text, uuid, text, text, text) from public, anon, authenticated;

create or replace function app.coach_notice_events()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text; v_what text;
begin
  select coalesce(m.full_name, 'A client') into v_name from public.members m where m.id = new.member_id;
  if tg_table_name = 'class_bookings' then
    select coalesce(b.name, 'a class') || ' on ' || to_char(new.class_date, 'FMDy FMDD Mon') into v_what from public.batches b where b.id = new.batch_id;
    if tg_op = 'INSERT' and new.deleted_at is null then
      perform app.notify_coaches(new.studio_id, case when new.status = 'waiting' then 'WAITINGLIST' else 'CLASSBOOKED' end, new.member_id,
        case when new.status = 'waiting' then v_name || ' is on the waiting list' else v_name || ' booked a class' end, v_what, '/classes');
    elsif tg_op = 'UPDATE' and new.cancelled_at is not null and old.cancelled_at is null then
      perform app.notify_coaches(new.studio_id, 'CLASSCANCELLED', new.member_id, v_name || ' cancelled a class', v_what, '/classes');
    end if;
  elsif tg_table_name = 'freezes' and tg_op = 'INSERT' then
    perform app.notify_coaches(new.studio_id, 'FREEZED', new.member_id, v_name || ' froze their plan',
      new.days || ' days from ' || to_char(new.start_date, 'FMDD Mon') || case when new.status = 'requested' then ' (asked in the app)' else '' end, '/clients/' || new.member_id);
  elsif tg_table_name = 'payments' and tg_op = 'INSERT' and new.kind = 'payment' and new.added_by is null and new.status = 'paid' then
    perform app.notify_coaches(new.studio_id, 'MAKEPAY', new.member_id, v_name || ' paid in the app', '₹' || to_char(new.amount, 'FM99,99,99,990'), '/clients/' || new.member_id);
  end if;
  return null;
end $$;
drop trigger if exists class_bookings_coach_notice on public.class_bookings;
create trigger class_bookings_coach_notice after insert or update of cancelled_at on public.class_bookings for each row execute function app.coach_notice_events();
drop trigger if exists freezes_coach_notice on public.freezes;
create trigger freezes_coach_notice after insert on public.freezes for each row execute function app.coach_notice_events();
drop trigger if exists payments_coach_notice on public.payments;
create trigger payments_coach_notice after insert on public.payments for each row execute function app.coach_notice_events();

-- ---------------------------------------------------------------------------------------------------------------------
-- 7. Customer and Trainer Prefix Name (App Permission): new client and trainer codes start with them.
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.next_code(p_studio uuid, p_kind text, p_date date default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v_cfg jsonb; v_key text; v_d date; v_code text; v_tries int := 0; v_prefix text;
begin
  select coalesce(s.settings->p_kind, '{}'::jsonb) into v_cfg from public.studios s where s.id = p_studio;
  v_prefix := case p_kind when 'member_code' then app.app_setting(p_studio, 'customer_prefix_name') #>> '{}'
                          when 'trainer_code' then app.app_setting(p_studio, 'trainer_prefix_name') #>> '{}' end;
  if nullif(trim(coalesce(v_prefix, '')), '') is not null then v_cfg := v_cfg || jsonb_build_object('prefix', trim(v_prefix)); end if;
  v_d = coalesce(p_date, app.today(p_studio));
  v_key = p_kind || case v_cfg->>'restart'
    when 'year' then ':' || to_char(v_d, 'YYYY')
    when 'financial_year' then ':FY' || to_char(v_d - interval '3 months', 'YYYY')
    when 'month' then ':' || to_char(v_d, 'YYYY-MM')
    else '' end;
  loop
    v_code := app.format_number(v_cfg, app.next_counter(p_studio, v_key, coalesce((v_cfg->>'start')::bigint, 1)));
    exit when not app.code_taken(p_studio, p_kind, v_code);
    v_tries := v_tries + 1;
    if v_tries >= 100000 then raise exception 'No free % number left in this series: change its numbering in Settings', p_kind; end if;
  end loop;
  return v_code;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 8. Glucose Tracker (App Permission): blood sugar on the Track page, fasting and two hours after a meal (mg/dL).
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.daily_logs add column if not exists glucose_fasting smallint check (glucose_fasting is null or glucose_fasting between 20 and 600);
alter table public.daily_logs add column if not exists glucose_after smallint check (glucose_after is null or glucose_after between 20 and 600);

-- ---------------------------------------------------------------------------------------------------------------------
-- 9. Hide Pincode (App Permission): the client's details don't ask for a PIN code or postcode (one given is still kept).
-- ---------------------------------------------------------------------------------------------------------------------
do $do$
declare v_def text;
begin
  select pg_get_functiondef('app.details_missing(public.members)'::regprocedure) into v_def;
  if v_def not like '%hide_pincode%' then
    execute replace(v_def, 'not app.postcode_ok(m.pincode, m.country)', 'not (app.app_on(m.studio_id, ''hide_pincode'', false) or app.postcode_ok(m.pincode, m.country))');
  end if;
  select pg_get_functiondef('public.save_my_details(jsonb)'::regprocedure) into v_def;
  if v_def not like '%hide_pincode%' then
    execute replace(v_def, 'if not app.postcode_ok(trim(coalesce(p->>''pincode'', '''')), v_country) then',
      'if not app.app_on(m.studio_id, ''hide_pincode'', false) and not app.postcode_ok(trim(coalesce(p->>''pincode'', '''')), v_country) then');
  end if;
end $do$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 10. Show Terms And Condition in Customer App (After Login): the client agrees once; the date is kept.
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.members add column if not exists terms_agreed_at timestamptz;
create or replace function public.agree_terms()
returns timestamptz language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member(null); v_at timestamptz := now();
begin
  if m.id is null then raise exception 'Sign in with your own account'; end if;
  update public.members set terms_agreed_at = v_at where id = m.id;
  return v_at;
end $$;
create or replace function public.my_terms_agreed()
returns timestamptz language sql stable security definer set search_path = '' as $$ select (app.my_member(null)).terms_agreed_at $$;
revoke all on function public.agree_terms(), public.my_terms_agreed() from public, anon;
grant execute on function public.agree_terms(), public.my_terms_agreed() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 11. Enable Cardio Analysis (App Permission and Fitness Center): cardio minutes a week on My analysis, from the cardio
--     the client ticked as done in their plan (timed moves and cardio exercises).
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.cardio_analysis(p_member uuid default null, p_weeks int default 8)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_member uuid; v_studio uuid; v_today date; v_from date;
begin
  if p_member is null then
    select m.id, m.studio_id into v_member, v_studio from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1;
  elsif app.is_self(p_member) or app.sees_member(p_member) then
    select m.id, m.studio_id into v_member, v_studio from public.members m where m.id = p_member;
  end if;
  if v_member is null then raise exception 'Client not found'; end if;
  v_today := app.today(v_studio);
  v_from := date_trunc('week', v_today)::date - 7 * (least(greatest(coalesce(p_weeks, 8), 1), 26) - 1);
  return (
    select coalesce(jsonb_agg(jsonb_build_object('week', w.wk, 'minutes', coalesce(c.mins, 0)) order by w.wk), '[]'::jsonb)
    from (select g::date as wk from generate_series(v_from, v_today, interval '7 days') g) w
    left join (
      select date_trunc('week', l.date)::date as wk,
             round(sum(coalesce(l.sets_done, i.sets, 1) * coalesce(i.time, 0) * case i.time_unit when 'hours' then 60 when 'mins' then 1 else 1 / 60.0 end))::int as mins
      from public.workout_logs l join public.workout_plan_items i on i.id = l.item_id
      where l.member_id = v_member and l.date between v_from and v_today and coalesce(i.time, 0) > 0
        and (i.time_unit in ('mins', 'hours') or lower(coalesce(i.exercise_type, '') || ' ' || coalesce(i.body_part, '')) like '%cardio%')
      group by 1) c on c.wk = w.wk);
end $$;
revoke all on function public.cardio_analysis(uuid, int) from public, anon;
grant execute on function public.cardio_analysis(uuid, int) to authenticated;
