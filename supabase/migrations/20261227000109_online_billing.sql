-- Part 90: online training in billing, and the app for online clients.
-- 1. Every online package is a plan in billing (category "Online Training"), kept in step both ways: the desk bills it
--    like any plan (Add or Renew Subscription), and the bill starts or renews the client's online training.
-- 2. Online training sold in the app (Razorpay) or started from Online Training makes its bill and receipt, so it shows
--    in billing, receipts, registers and reports like everything else.
-- 3. An online plan is not a studio membership: it doesn't open the door or the fingerprint device, and the studio's
--    "we miss you" messages and at-risk checks (both about coming to the studio) leave it out.
-- 4. The app knows who trains online (no studio plan running or booked): their app is built around online coaching
--    until they choose to train at the studio.

alter table public.plans add column if not exists online_package_id uuid references public.online_packages(id) on delete set null;
create unique index if not exists plans_online_package_uidx on public.plans (online_package_id) where online_package_id is not null;
alter table public.online_clients add column if not exists subscription_id uuid references public.subscriptions(id) on delete set null;
create index if not exists online_clients_subscription_idx on public.online_clients (subscription_id) where subscription_id is not null;
alter table public.online_clients drop constraint if exists online_clients_method_check;
alter table public.online_clients add constraint online_clients_method_check
  check (method is null or method in ('razorpay', 'cash', 'upi', 'card', 'bank', 'free', 'bill'));

-- The membership category online plans sit in (not listed among the studio's services in the app), made when first needed.
create or replace function app.online_service(p_studio uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid;
begin
  select id into v_id from public.services where studio_id = p_studio and name = 'Online Training';
  if v_id is null then
    insert into public.services (studio_id, name, show_in_app, active, sort) values (p_studio, 'Online Training', false, true, 990)
    on conflict (studio_id, name) do nothing returning id into v_id;
    if v_id is null then select id into v_id from public.services where studio_id = p_studio and name = 'Online Training'; end if;
  end if;
  return v_id;
end $$;

create or replace function app.is_online_plan(p_plan uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_plan is not null and exists (select 1 from public.plans p where p.id = p_plan and p.online_package_id is not null)
$$;

-- A package's plan: same name, length (weeks in days) and rupee price; on or off with the package.
create or replace function app.online_package_plan(p public.online_packages)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid; v_service uuid := app.online_service(p.studio_id); v_price numeric := coalesce(nullif(p.prices->>'INR', '')::numeric, 0);
begin
  select id into v_id from public.plans where online_package_id = p.id;
  if v_id is null then
    insert into public.plans (studio_id, name, kind, service_ids, show_in_app, terms, tenure_value, tenure_unit, price, active,
      unlimited_sessions, includes_personal_coach, app_level, app_sequence, online_package_id)
    values (p.studio_id, p.name, 'gym', case when v_service is null then '{}'::uuid[] else array[v_service] end, false, p.summary,
      p.weeks * 7, 'days', v_price, p.active, true, true, 'coaching', 900 + p.sort, p.id)
    returning id into v_id;
  else
    update public.plans set name = p.name, tenure_value = p.weeks * 7, tenure_unit = 'days', price = v_price, discount_price = null, active = p.active,
      service_ids = case when v_service = any (service_ids) then service_ids else service_ids || v_service end
    where id = v_id and ((name, tenure_value, tenure_unit, price, discount_price, active) is distinct from (p.name, p.weeks * 7, 'days', v_price, null::numeric, p.active)
                         or not (v_service = any (service_ids)));
  end if;
  return v_id;
end $$;

create or replace function app.online_package_synced()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.online_package_plan(new);
  return null;
end $$;
drop trigger if exists online_packages_plan on public.online_packages;
create trigger online_packages_plan after insert or update of name, weeks, prices, active, summary on public.online_packages
  for each row execute function app.online_package_synced();

-- The other way: the plan changed in Membership Plans changes its package (name, price, on or off, whole weeks).
create or replace function app.online_plan_synced()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_price numeric := coalesce(new.discount_price, new.price);
begin
  if new.online_package_id is null then return null; end if;
  update public.online_packages set name = new.name, active = new.active,
    prices = case when v_price > 0 then prices || jsonb_build_object('INR', v_price) else prices - 'INR' end,
    weeks = case when new.tenure_unit = 'days' and new.tenure_value % 7 = 0 and new.tenure_value between 7 and 728 then new.tenure_value / 7 else weeks end,
    updated_at = now()
  where id = new.online_package_id
    and (name, active, nullif(prices->>'INR', '')::numeric, weeks) is distinct from
        (new.name, new.active, nullif(v_price, 0),
         case when new.tenure_unit = 'days' and new.tenure_value % 7 = 0 and new.tenure_value between 7 and 728 then new.tenure_value / 7 else weeks end);
  return null;
end $$;
drop trigger if exists plans_online_package on public.plans;
create trigger plans_online_package after update of name, price, discount_price, active, tenure_value, tenure_unit on public.plans
  for each row when (new.online_package_id is not null) execute function app.online_plan_synced();

select app.online_package_plan(p) from public.online_packages p;

-- Online training sold in the app or started from Online Training: its bill, and the receipt for what was paid.
-- The bill is in rupees: what was paid when it was rupees, else the package's rupee price (the payment's own currency
-- is on the bill's note).
create or replace function app.online_bill(p_id uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; pk public.online_packages; pl public.plans; st public.studios; v_plan uuid; v_today date;
  v_full numeric; v_net numeric; v_rate numeric := 0; v_sub public.subscriptions; v_date date; v_mode text;
begin
  select * into c from public.online_clients where id = p_id for update;
  if c.id is null or c.subscription_id is not null or c.status not in ('active', 'paused') then return c.subscription_id; end if;
  select * into pk from public.online_packages where id = c.package_id;
  if pk.id is null then return null; end if;
  v_plan := app.online_package_plan(pk);
  select * into pl from public.plans where id = v_plan;
  select * into st from public.studios where id = c.studio_id;
  v_today := app.today(c.studio_id);
  v_date := least(v_today, coalesce((c.paid_at at time zone coalesce(nullif(st.timezone, ''), 'Asia/Kolkata'))::date, v_today));
  v_full := case when c.method = 'free' then 0 when c.currency = 'INR' then coalesce(c.amount, 0) else coalesce(nullif(pk.prices->>'INR', '')::numeric, 0) end;
  -- Prices include tax: with GST on, the bill is split so its total is what was paid (as online booking does).
  if coalesce((st.settings->'gst'->>'enabled')::boolean, false) then v_rate := coalesce((st.settings->'gst'->>'rate')::numeric, 0); end if;
  v_net := v_full;
  if v_rate > 0 and v_full > 0 then
    v_net := floor(v_full / (1 + v_rate / 100) * 100) / 100;
    -- To the paisa: the largest price before tax whose total isn't more than what was paid.
    while v_net + 0.01 + round((v_net + 0.01) * v_rate / 100, 2) <= v_full loop v_net := v_net + 0.01; end loop;
    while v_net > 0 and v_net + round(v_net * v_rate / 100, 2) > v_full loop v_net := v_net - 0.01; end loop;
  end if;
  perform set_config('app.online_bill', 'on', true);
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, base_price, selling_price, gst_rate,
    trainer_id, note, balance_due_date)
  values (c.studio_id, c.member_id, pl.id, 'gym', v_date, c.start_date, c.end_date, greatest(pl.price, v_full), v_net, v_rate, c.coach_id,
    left('Online training' || case c.method when 'razorpay' then ', paid in the app' when 'free' then ', given free' else ', started from Online Training' end
      || case when c.currency <> 'INR' and c.amount is not null then ' (' || c.currency || ' ' || c.amount || ')' else '' end
      || coalesce('. Razorpay ' || c.rzp_payment_id, '') || '.', 500),
    c.start_date)
  returning * into v_sub;
  update public.online_clients set subscription_id = v_sub.id, updated_at = now() where id = c.id;
  if v_full > 0 then
    v_mode := case c.method when 'razorpay' then 'RazorPay' when 'cash' then 'CASH' when 'upi' then 'UPI' when 'card' then 'Card'
                            when 'bank' then 'NEFT or Bank Transfer' else 'ONLINE' end;
    insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status, reference, note)
    values (c.studio_id, c.member_id, v_sub.id, 'payment', 'subscription', v_date, least(v_full, v_sub.total_amount), v_mode, 'paid', c.rzp_payment_id,
            case when c.method = 'razorpay' then 'Paid in the app' else 'Online training' end);
  end if;
  perform set_config('app.online_bill', '', true);
  return v_sub.id;
end $$;

-- The desk bills an online plan (Add or Renew Subscription): that starts the client's online training, or renews the
-- one running to the new bill's end.
create or replace function app.online_from_bill()
returns trigger language plpgsql security definer set search_path = '' as $$
declare pk public.online_packages; c public.online_clients; v_weeks int;
begin
  if new.kind = 'trial' or new.plan_id is null or coalesce(current_setting('app.online_bill', true), '') = 'on' then return null; end if;
  select k.* into pk from public.plans p join public.online_packages k on k.id = p.online_package_id where p.id = new.plan_id;
  if pk.id is null then return null; end if;
  v_weeks := greatest(1, least(104, ceil((new.end_date - new.start_date + 1) / 7.0)::int));
  select * into c from public.online_clients where member_id = new.member_id and status in ('active', 'paused') order by created_at desc limit 1;
  if c.id is not null then
    update public.online_clients set package_id = pk.id, package_name = pk.name, subscription_id = new.id,
      end_date = greatest(coalesce(end_date, new.end_date), new.end_date),
      weeks = greatest(1, least(104, ceil((greatest(coalesce(end_date, new.end_date), new.end_date) - coalesce(start_date, new.start_date) + 1) / 7.0)::int)),
      coach_id = coalesce(new.trainer_id, coach_id), updated_at = now()
    where id = c.id returning * into c;
    insert into public.notifications (studio_id, member_id, title, body)
    values (c.studio_id, c.member_id, 'Online training renewed', 'Your ' || c.package_name || ' now runs until ' || to_char(c.end_date, 'FMDD Mon YYYY') || '.');
    return null;
  end if;
  select * into c from public.online_clients where member_id = new.member_id and status in ('requested', 'pending') order by created_at desc limit 1;
  if c.id is null then
    insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, currency, created_by)
    values (new.studio_id, new.member_id, pk.id, pk.name, v_weeks, 'pending', 'INR', (select auth.uid())) returning * into c;
  end if;
  update public.online_clients set package_id = pk.id, package_name = pk.name, weeks = v_weeks, start_date = new.start_date, end_date = new.end_date,
    amount = new.total_amount, currency = 'INR', method = 'bill', coach_id = coalesce(new.trainer_id, coach_id), subscription_id = new.id,
    rzp_order_id = null, updated_at = now()
  where id = c.id;
  perform app.online_paid(c.id, null, 'bill');
  return null;
end $$;
drop trigger if exists subscriptions_online on public.subscriptions;
create trigger subscriptions_online after insert on public.subscriptions for each row execute function app.online_from_bill();

-- The bill changes: new dates (an extension, a freeze, an edit) move the online training's end; a deleted or cancelled
-- bill stops it; a bill upgraded, downgraded or transferred away ends it (a new online bill starts or renews it again).
create or replace function app.online_bill_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(current_setting('app.online_bill', true), '') = 'on' then return null; end if;
  if new.deleted_at is not null or new.cancelled_at is not null then
    update public.online_clients set status = 'cancelled', updated_at = now() where subscription_id = new.id and status in ('active', 'paused');
  elsif new.status <> 'live' then
    update public.online_clients set status = 'ended', end_date = least(coalesce(end_date, app.today(studio_id)), app.today(studio_id)), updated_at = now()
    where subscription_id = new.id and status in ('active', 'paused');
  elsif new.end_date is distinct from old.end_date or new.start_date is distinct from old.start_date then
    update public.online_clients set end_date = new.end_date, start_date = case when start_date = old.start_date then new.start_date else start_date end,
      updated_at = now()
    where subscription_id = new.id and status in ('active', 'paused');
  end if;
  return null;
end $$;
drop trigger if exists subscriptions_online_changed on public.subscriptions;
create trigger subscriptions_online_changed after update on public.subscriptions
  for each row when (old.deleted_at is distinct from new.deleted_at or old.cancelled_at is distinct from new.cancelled_at or old.status is distinct from new.status
                     or old.start_date is distinct from new.start_date or old.base_end_date is distinct from new.base_end_date
                     or old.extension_days is distinct from new.extension_days or old.frozen_days is distinct from new.frozen_days)
  execute function app.online_bill_changed();

-- The desk makes the bill for online training started before this part (Online Training › a client › Make the bill).
create or replace function public.online_make_bill(p_id uuid)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; v_id uuid;
begin
  select * into c from public.online_clients where id = p_id;
  if c.id is null or not app.is_desk(c.studio_id) then raise exception 'You can''t bill this client''s online training'; end if;
  if c.subscription_id is not null then raise exception 'This online training already has its bill'; end if;
  if c.status not in ('active', 'paused') then raise exception 'Only running online training can be billed'; end if;
  v_id := app.online_bill(c.id);
  if v_id is null then raise exception 'This online training has no package to bill'; end if;
  return v_id;
end $$;
revoke all on function public.online_make_bill(uuid) from public, anon;
grant execute on function public.online_make_bill(uuid) to authenticated;
revoke all on function app.online_bill(uuid), app.online_package_plan(public.online_packages), app.online_service(uuid) from public, anon, authenticated;

-- Online clients train online: their app is built around online coaching until a studio plan is running or booked.
create or replace function app.training_mode(p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when exists (select 1 from public.online_clients o where o.member_id = p_member and o.status in ('active', 'paused')
                             and coalesce(o.end_date, app.today(o.studio_id)) >= app.today(o.studio_id))
               and not exists (select 1 from public.subscriptions s where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null
                                 and s.status = 'live' and s.kind in ('gym', 'pt') and not app.is_online_plan(s.plan_id)
                                 and app.subscription_state(s) in ('active', 'frozen', 'pending'))
         then 'online' else 'studio' end
$$;

-- An online plan doesn't open the studio's door or fingerprint device.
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
                   and not app.is_online_plan(s.plan_id)
                   and app.subscription_state(s) in ('active', 'frozen')) then
    return not (coalesce((v_set->>'block_users_expired')::boolean, true) and app.center_on(m.studio_id, 'bio_deactivate_on_expiry'));
  end if;
  if coalesce((v_set->>'block_users_freeze')::boolean, false) and not exists (
       select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
         and not app.is_online_plan(s.plan_id) and app.subscription_state(s) = 'active') then
    return false;
  end if;
  if coalesce((v_set->>'block_users_balance')::boolean, false) and app.center_on(m.studio_id, 'bio_deactivate_on_balance') and exists (
       select 1 from public.subscription_overview o where o.member_id = m.id and o.balance_amount > 0
         and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')) then
    return false;
  end if;
  return true;
end $$;

-- "We miss you" is about missed studio sessions: online plans aren't counted.
create or replace function app.run_absence_messages()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r record; m public.members; cfg jsonb; v_n int := 0; v_today date; v_after date; v_missed int; v_text text; v_second boolean;
begin
  for r in select distinct on (s.member_id) s.member_id, s.studio_id, s.id as sub_id, s.start_date, b.days, b.start_time, mm.absence_from
           from public.subscriptions s
           join public.studios st on st.id = s.studio_id and st.active
           join public.members mm on mm.id = s.member_id and mm.deleted_at is null and mm.active
           left join public.batches b on b.id = s.batch_id
           where s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
             and not app.is_online_plan(s.plan_id)
             and app.subscription_state(s) = 'active'
           order by s.member_id, s.end_date desc loop
    v_today := app.today(r.studio_id);
    cfg := app.door_settings(r.studio_id);
    continue when not coalesce((cfg->>'miss_you')::boolean, true);
    continue when extract(isodow from v_today) = 7 or app.is_holiday(r.studio_id, v_today);   -- the gym is closed
    -- Since they last came, or since the plan started (or since they came over from YDL).
    v_after := greatest(r.start_date - 1, coalesce((select max(a.date) from public.attendance a where a.member_id = r.member_id and a.status = 'present'), r.start_date - 1),
                        coalesce(nullif(cfg->>'miss_you_from', '')::date, v_today) - 1,
                        coalesce(r.absence_from, r.start_date) - 1);     -- a client brought over from YDL: from the day they came
    v_missed := app.missed_days(r.studio_id, r.days, v_after, v_today);
    continue when v_missed < 3;
    v_second := v_missed >= 7;
    continue when exists (select 1 from public.member_nudges n where n.member_id = r.member_id
                            and n.kind = case when v_second then 'absent7' else 'absent3' end and n.key = v_after::text);
    -- A client who already got the first message for this absence gets only the second one at 7 days, and the
    -- other way round: someone found at 7 days for the first time gets the second (it says "a while").
    insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'absent3', v_after::text) on conflict do nothing;
    if v_second then
      insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'absent7', v_after::text) on conflict do nothing;
    end if;
    select * into m from public.members where id = r.member_id;
    v_text := app.miss_you_text(m, v_missed, case when r.start_time is not null then app.clock_text(r.start_time) end, v_second);
    insert into public.notifications (studio_id, member_id, title, body) values (r.studio_id, m.id, 'We miss you', v_text);
    perform app.queue_site_message(m, 'whatsapp', 'irregular', v_text, null, 'absent:' || m.id || ':' || v_after || ':' || case when v_second then '7' else '3' end);
    if v_second then
      insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, subscription_id, source)
      values (r.studio_id, m.id, 'Irregular Member', now(), 'open', 'Phone',
        'Hasn''t come in for ' || v_missed || ' training days (last came ' || coalesce(to_char(nullif(v_after, r.start_date - 1), 'FMDD Mon'), 'never, plan started ' || to_char(r.start_date, 'FMDD Mon'))
        || '). Two encouraging messages have gone. Call to check how they are and help them back.', r.sub_id, 'system');
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- At-risk is about coming to the studio: online plans aren't counted (online training has its own check-ins and
-- end-of-plan alert).
create or replace function app.risk_reasons(p_member uuid, p_today date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s record; cfg jsonb; v_after date; v_last date; v_missed int; v_recent int; v_before int; v_days int; v_out jsonb := '[]'::jsonb;
  v_from date; v_weeks numeric;
begin
  select sub.*, b.days as batch_days, m.absence_from, m.studio_id as m_studio into s
  from public.subscriptions sub join public.members m on m.id = sub.member_id
  left join public.batches b on b.id = sub.batch_id
  where sub.member_id = p_member and sub.deleted_at is null and sub.cancelled_at is null and sub.status = 'live' and sub.kind in ('gym', 'pt')
    and not app.is_online_plan(sub.plan_id)
    and app.subscription_state(sub) = 'active'
  order by sub.end_date desc limit 1;
  if s.id is null then return v_out; end if;
  cfg := app.door_settings(s.studio_id);
  v_last := (select max(a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date <= p_today);
  -- Away / never came: training days missed in a row, from the same start as "we miss you".
  v_after := greatest(s.start_date - 1, coalesce(v_last, s.start_date - 1),
                      coalesce(nullif(cfg->>'miss_you_from', '')::date, p_today) - 1, coalesce(s.absence_from, s.start_date) - 1);
  v_missed := app.missed_days(s.studio_id, s.batch_days, v_after, p_today);
  if v_missed >= 3 and (v_last is null or v_last < s.start_date) and s.start_date >= coalesce(s.absence_from, s.start_date) then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'never', 'level', 3,
      'text', 'Hasn''t come in since the plan started on ' || to_char(s.start_date, 'FMDD Mon') || ' (' || v_missed || ' training days)'));
  elsif v_missed >= 3 then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'away', 'level', case when v_missed >= 7 then 3 else 2 end,
      'text', 'Away ' || v_missed || ' training days' || coalesce(' (last came ' || to_char(v_last, 'FMDD Mon') || ')', '')));
  else
    -- Slowing down: the last 14 days against their usual weeks (the 8 weeks before), only with enough history.
    v_recent := (select count(distinct a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date between p_today - 13 and p_today);
    v_from := greatest(p_today - 69, s.start_date);
    v_before := (select count(distinct a.date) from public.attendance a where a.member_id = p_member and a.status = 'present' and a.date between v_from and p_today - 14);
    v_weeks := greatest((p_today - 14 - v_from + 1) / 7.0, 0);
    -- Two weeks with no more visits than one usual week.
    if v_weeks >= 4 and v_before >= 6 and v_before / v_weeks >= 2 and v_recent <= v_before / v_weeks then
      v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'slowing', 'level', 1,
        'text', 'Coming less: ' || v_recent || ' visit' || case when v_recent = 1 then '' else 's' end || ' in 2 weeks (usually about '
          || round(v_before / v_weeks)::int || ' a week)'));
    end if;
  end if;
  -- Ending with nothing after it.
  v_days := s.end_date - p_today;
  if v_days between 0 and 7 and not exists (
       select 1 from public.subscriptions n where n.member_id = p_member and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
         and n.status = 'live' and n.end_date > s.end_date) then
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'ending', 'level', case when v_days <= 3 then 2 else 1 end,
      'text', 'Plan ends ' || case v_days when 0 then 'today' when 1 then 'tomorrow' else 'on ' || to_char(s.end_date, 'Dy FMDD Mon') end || ', not renewed yet'));
  end if;
  return v_out;
end $$;

-- Paid or started: as before, and now billed (part 90); a start on a later day says so; a bill's own end date is kept.
create or replace function app.online_paid(p_id uuid, p_payment text, p_method text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; v_today date; v_coach uuid; m public.members;
begin
  select * into c from public.online_clients where id = p_id for update;
  if c.id is null or c.status in ('active', 'paused', 'ended') then return; end if;
  select * into m from public.members where id = c.member_id;
  v_today := app.today(c.studio_id);
  v_coach := coalesce(c.coach_id, m.trainer_id, (select s.id from public.staff s where s.studio_id = c.studio_id and s.role = 'coach' and s.active
                                                  and s.user_id is not null order by (s.ydl_code = 'SFT-13633') desc nulls last, s.created_at limit 1));
  update public.online_clients set status = 'active', start_date = coalesce(start_date, v_today), end_date = coalesce(end_date, coalesce(start_date, v_today) + weeks * 7 - 1),
    rzp_payment_id = coalesce(p_payment, rzp_payment_id), paid_at = coalesce(paid_at, now()), method = coalesce(method, p_method),
    checkin_weekday = coalesce(checkin_weekday, extract(isodow from coalesce(start_date, v_today))::smallint), coach_id = v_coach, updated_at = now()
  where id = c.id returning * into c;
  insert into public.notifications (studio_id, member_id, title, body)
  values (c.studio_id, c.member_id, 'Welcome to online training', 'Your ' || c.package_name
          || case when c.start_date > v_today then ' starts on ' || to_char(c.start_date, 'FMDay FMDD Mon') else ' starts today' end
          || '. Your coach will send your plans; check in every ' || to_char(c.start_date, 'FMDay') || ' in the app (Online training).');
  if v_coach is not null then
    insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
    values (c.studio_id, v_coach, 'ONLINEJOIN', c.member_id, m.full_name || ' started online training', c.package_name || ' · make their workout and diet', '/coach/clients/' || c.member_id);
  end if;
  perform app.add_alert(c.studio_id, 'plan', c.member_id, 'Online training sold: ' || m.full_name,
    c.package_name || ' · ' || c.currency || ' ' || c.amount || coalesce(' · ' || c.method, ''), '/online', c.id);
  -- Part 90: sold in the app or started from Online Training, it's billed like any plan (a bill and its receipt).
  if coalesce(p_method, '') <> 'bill' then perform app.online_bill(c.id); end if;
end $$;

-- The clients' bills on the Online Training board.
create or replace function public.online_board(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_desk boolean := app.is_desk(p_studio); v_mine uuid[]; v_today date := app.today(p_studio);
begin
  if not v_desk and not app.is_staff(p_studio) then raise exception 'Not allowed'; end if;
  v_mine := array(select app.my_staff_ids());
  return jsonb_build_object(
    'clients', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'member_id', c.member_id, 'name', m.full_name, 'phone', m.phone, 'code', coalesce(m.member_code, m.enquiry_code),
        'country', m.app_country, 'package', c.package_name, 'weeks', c.weeks, 'status', c.status, 'start_date', c.start_date, 'end_date', c.end_date,
        'amount', c.amount, 'currency', c.currency, 'method', c.method, 'coach_id', c.coach_id, 'coach', s.full_name, 'call_link', c.call_link,
        'checkin_weekday', c.checkin_weekday, 'notes', c.notes, 'created_at', c.created_at, 'subscription_id', c.subscription_id,
        'invoice_no', (select b.invoice_no from public.subscriptions b where b.id = c.subscription_id),
        'last_checkin', (select max(k.checked_on) from public.online_checkins k where k.online_client_id = c.id),
        'open', (select count(*) from public.online_checkins k where k.online_client_id = c.id and k.replied_at is null),
        'due', c.status = 'active' and not exists (select 1 from public.online_checkins k where k.online_client_id = c.id and k.checked_on > v_today - 7)
               and c.start_date <= v_today - 7)
      order by (c.status = 'requested') desc, (c.status = 'active') desc, c.end_date nulls last, c.created_at desc)
      from public.online_clients c join public.members m on m.id = c.member_id left join public.staff s on s.id = c.coach_id
      where c.studio_id = p_studio and (v_desk or c.coach_id = any (v_mine)) and (c.status <> 'cancelled' or c.created_at > now() - interval '30 days')), '[]'::jsonb),
    'checkins', coalesce((select jsonb_agg(to_jsonb(k) - 'studio_id' || jsonb_build_object('name', m.full_name, 'package', c.package_name) order by k.created_at)
      from public.online_checkins k join public.online_clients c on c.id = k.online_client_id join public.members m on m.id = k.member_id
      where k.studio_id = p_studio and k.replied_at is null and (v_desk or c.coach_id = any (v_mine))), '[]'::jsonb),
    'coaches', case when v_desk then coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name) order by s.full_name)
      from public.staff s where s.studio_id = p_studio and s.role = 'coach' and s.active), '[]'::jsonb) else '[]'::jsonb end);
end $$;

-- The app's level, now with how the client trains (online or at the studio).
create or replace function public.my_app_tier()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; prem jsonb; offer jsonb;
begin
  if m.id is null then return null; end if;
  cfg := app.booking_settings(m.studio_id);
  prem := app.premium_settings(m.studio_id);
  offer := app.premium_offer(m.studio_id, m.app_country);
  return jsonb_build_object(
    'tier', app.member_tier(m.id),
    'premium_until', app.premium_until(m.id),
    'app_only', m.app_only, 'country', coalesce(m.app_country, 'IN'), 'mode', app.training_mode(m.id),
    'premium', jsonb_build_object('enabled', prem->'enabled', 'pay', app.pay_ready(m.studio_id), 'terms', offer->'terms', 'currency', offer->>'currency', 'region', offer->>'region'),
    'coaching', case when m.app_only then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('code', pr->>'code', 'name', pr->>'name', 'format', pr->>'format', 'summary', pr->>'summary',
        'terms', (select coalesce(jsonb_agg(jsonb_build_object('code', t->>'code', 'label', t->>'label', 'days', (t->>'days')::int,
                    'price', coalesce(nullif(t->>'price', '')::numeric, nullif(t->>'general_price', '')::numeric))), '[]'::jsonb)
                  from jsonb_array_elements(pr->'terms') t where coalesce(t->>'sale', 'on') = 'on' and coalesce(t->>'auto', 'false') <> 'true'
                    and coalesce(t->>'flexible', 'false') <> 'true' and coalesce(nullif(t->>'price', ''), nullif(t->>'general_price', '')) is not null)))
      from jsonb_array_elements(coalesce(cfg->'programs', '[]'::jsonb)) pr
      where pr->>'family' = 'coaching' and coalesce(pr->>'active', 'true') <> 'false'), '[]'::jsonb) end);
end $$;
