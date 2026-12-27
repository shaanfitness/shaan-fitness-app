-- Rollback for part 90 (20261227000109_online_billing). Puts back what the functions were before, removes the triggers,
-- functions and columns. Bills already made stay (they're real bills); the online plans stay as plans, unlinked.
drop trigger if exists online_packages_plan on public.online_packages;
drop trigger if exists plans_online_package on public.plans;
drop trigger if exists subscriptions_online on public.subscriptions;
drop trigger if exists subscriptions_online_changed on public.subscriptions;
drop function if exists public.online_make_bill(uuid);
drop function if exists app.online_bill(uuid);
drop function if exists app.online_from_bill();
drop function if exists app.online_bill_changed();
drop function if exists app.online_package_synced();
drop function if exists app.online_plan_synced();
drop function if exists app.online_package_plan(public.online_packages);
drop function if exists app.online_service(uuid);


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

create or replace function app.risk_reasons(p_member uuid, p_today date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s record; cfg jsonb; v_after date; v_last date; v_missed int; v_recent int; v_before int; v_days int; v_out jsonb := '[]'::jsonb;
  v_from date; v_weeks numeric;
begin
  select sub.*, b.days as batch_days, m.absence_from, m.studio_id as m_studio into s
  from public.subscriptions sub join public.members m on m.id = sub.member_id
  left join public.batches b on b.id = sub.batch_id
  where sub.member_id = p_member and sub.deleted_at is null and sub.cancelled_at is null and sub.status = 'live' and sub.kind in ('gym', 'pt')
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
  update public.online_clients set status = 'active', start_date = coalesce(start_date, v_today), end_date = coalesce(start_date, v_today) + weeks * 7 - 1,
    rzp_payment_id = coalesce(p_payment, rzp_payment_id), paid_at = coalesce(paid_at, now()), method = coalesce(method, p_method),
    checkin_weekday = coalesce(checkin_weekday, extract(isodow from coalesce(start_date, v_today))::smallint), coach_id = v_coach, updated_at = now()
  where id = c.id returning * into c;
  insert into public.notifications (studio_id, member_id, title, body)
  values (c.studio_id, c.member_id, 'Welcome to online training', 'Your ' || c.package_name || ' starts today. Your coach will send your plans; check in every '
          || to_char(c.start_date, 'FMDay') || ' in the app (Online training).');
  if v_coach is not null then
    insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
    values (c.studio_id, v_coach, 'ONLINEJOIN', c.member_id, m.full_name || ' started online training', c.package_name || ' · make their workout and diet', '/coach/clients/' || c.member_id);
  end if;
  perform app.add_alert(c.studio_id, 'plan', c.member_id, 'Online training sold: ' || m.full_name,
    c.package_name || ' · ' || c.currency || ' ' || c.amount || coalesce(' · ' || c.method, ''), '/online', c.id);
end $$;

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
        'checkin_weekday', c.checkin_weekday, 'notes', c.notes, 'created_at', c.created_at,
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
    'app_only', m.app_only, 'country', coalesce(m.app_country, 'IN'),
    'premium', jsonb_build_object('enabled', prem->'enabled', 'pay', app.pay_ready(m.studio_id), 'terms', offer->'terms', 'currency', offer->>'currency', 'region', offer->>'region'),
    'coaching', case when m.app_only then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('code', pr->>'code', 'name', pr->>'name', 'format', pr->>'format', 'summary', pr->>'summary',
        'terms', (select coalesce(jsonb_agg(jsonb_build_object('code', t->>'code', 'label', t->>'label', 'days', (t->>'days')::int,
                    'price', coalesce(nullif(t->>'price', '')::numeric, nullif(t->>'general_price', '')::numeric))), '[]'::jsonb)
                  from jsonb_array_elements(pr->'terms') t where coalesce(t->>'sale', 'on') = 'on' and coalesce(t->>'auto', 'false') <> 'true'
                    and coalesce(t->>'flexible', 'false') <> 'true' and coalesce(nullif(t->>'price', ''), nullif(t->>'general_price', '')) is not null)))
      from jsonb_array_elements(coalesce(cfg->'programs', '[]'::jsonb)) pr
      where pr->>'family' = 'coaching' and coalesce(pr->>'active', 'true') <> 'false'), '[]'::jsonb) end);
end $$;

drop function if exists app.training_mode(uuid);
drop function if exists app.is_online_plan(uuid);
update public.online_clients set method = null where method = 'bill';
alter table public.online_clients drop constraint if exists online_clients_method_check;
alter table public.online_clients add constraint online_clients_method_check check (method is null or method in ('razorpay', 'cash', 'upi', 'card', 'bank', 'free'));
drop index if exists public.online_clients_subscription_idx;
alter table public.online_clients drop column if exists subscription_id;
drop index if exists public.plans_online_package_uidx;
alter table public.plans drop column if exists online_package_id;
