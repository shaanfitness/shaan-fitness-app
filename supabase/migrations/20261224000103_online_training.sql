-- Part 84 (2): online training. Packages the gym sells to clients anywhere (a coach, plans made for them, a check-in each
-- week, video calls, chat), bought in the app or given at the desk; the coach answers each check-in; the dashboard has
-- the clients, the check-ins and the packages in one place.

create table if not exists public.online_packages (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null check (length(trim(name)) between 2 and 80),
  summary text check (summary is null or length(summary) <= 600),
  weeks int not null check (weeks between 1 and 104),
  includes text[] not null default '{}' check (cardinality(includes) <= 12),
  calls_per_month int not null default 0 check (calls_per_month between 0 and 30),
  checkin_days int not null default 7 check (checkin_days in (7, 14)),
  -- The price in each currency the gym sells in: {"INR": 4999, "USD": 79}. A client abroad pays in their own currency
  -- when it's set, else in US dollars.
  prices jsonb not null default '{}'::jsonb check (jsonb_typeof(prices) = 'object'),
  active boolean not null default true,
  sort int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists online_packages_studio_idx on public.online_packages (studio_id, active, sort);

create table if not exists public.online_clients (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  package_id uuid references public.online_packages(id) on delete set null,
  package_name text not null,
  weeks int not null check (weeks between 1 and 104),
  coach_id uuid references public.staff(id) on delete set null,
  status text not null default 'pending' check (status in ('pending', 'requested', 'active', 'paused', 'ended', 'cancelled')),
  start_date date,
  end_date date,
  amount numeric(12, 2),
  currency text not null default 'INR' check (currency ~ '^[A-Z]{3}$'),
  method text check (method is null or method in ('razorpay', 'cash', 'upi', 'card', 'bank', 'free')),
  rzp_order_id text,
  rzp_payment_id text,
  paid_at timestamptz,
  checkin_weekday smallint check (checkin_weekday is null or checkin_weekday between 1 and 7),
  call_link text check (call_link is null or call_link ~ '^https://'),
  notes text check (notes is null or length(notes) <= 2000),
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists online_clients_studio_idx on public.online_clients (studio_id, status);
create index if not exists online_clients_member_idx on public.online_clients (member_id, created_at desc);
create index if not exists online_clients_coach_idx on public.online_clients (coach_id) where coach_id is not null;

create table if not exists public.online_checkins (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  online_client_id uuid not null references public.online_clients(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  week_no int not null,
  checked_on date not null,
  weight numeric(5, 1) check (weight is null or weight between 20 and 400),
  waist numeric(5, 1) check (waist is null or waist between 30 and 250),
  sleep_hours numeric(3, 1) check (sleep_hours is null or sleep_hours between 0 and 16),
  energy smallint check (energy is null or energy between 1 and 5),
  workouts_done smallint check (workouts_done is null or workouts_done between 0 and 14),
  diet_score smallint check (diet_score is null or diet_score between 1 and 5),
  wins text check (wins is null or length(wins) <= 1000),
  struggles text check (struggles is null or length(struggles) <= 1000),
  question text check (question is null or length(question) <= 1000),
  coach_reply text check (coach_reply is null or length(coach_reply) <= 2000),
  replied_at timestamptz,
  replied_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (online_client_id, checked_on)
);
create index if not exists online_checkins_client_idx on public.online_checkins (online_client_id, checked_on desc);
create index if not exists online_checkins_open_idx on public.online_checkins (studio_id, created_at desc) where replied_at is null;

alter table public.online_packages enable row level security;
alter table public.online_clients enable row level security;
alter table public.online_checkins enable row level security;
drop policy if exists online_packages_read on public.online_packages;
create policy online_packages_read on public.online_packages for select to authenticated
  using (studio_id in (select app.staff_studios()) or (active and studio_id in (select m.studio_id from public.members m where m.id in (select app.my_member_ids()))));
drop policy if exists online_packages_desk on public.online_packages;
create policy online_packages_desk on public.online_packages for all to authenticated
  using (studio_id in (select app.desk_studios())) with check (studio_id in (select app.desk_studios()));
drop policy if exists online_clients_read on public.online_clients;
create policy online_clients_read on public.online_clients for select to authenticated
  using (studio_id in (select app.desk_studios()) or coach_id in (select app.my_staff_ids()) or member_id in (select app.my_member_ids()));
drop policy if exists online_checkins_read on public.online_checkins;
create policy online_checkins_read on public.online_checkins for select to authenticated
  using (studio_id in (select app.desk_studios()) or member_id in (select app.my_member_ids())
         or online_client_id in (select c.id from public.online_clients c where c.coach_id in (select app.my_staff_ids())));
grant select, insert, update, delete on public.online_packages to authenticated;
grant select on public.online_clients, public.online_checkins to authenticated;

-- The coach hears of new clients and check-ins (on the coach home, "For you").
alter table public.coach_notices drop constraint if exists coach_notices_kind_check;
alter table public.coach_notices add constraint coach_notices_kind_check
  check (kind in ('CLASSBOOKED', 'CLASSCANCELLED', 'WAITINGLIST', 'FREEZED', 'MAKEPAY', 'ONLINEJOIN', 'ONLINECHECKIN'));

-- The owner asked for online training (24 Dec), so the app's switch for it goes on with the first packages.
update public.studios s set settings = jsonb_set(coalesce(s.settings, '{}'::jsonb), '{app}', coalesce(s.settings->'app', '{}'::jsonb) || '{"is_online_training": true}'::jsonb, true)
where s.active and not exists (select 1 from public.online_packages p where p.studio_id = s.id);

-- Packages to start with, with no price: clients can ask about them, and they're sold in the app once the owner sets
-- the prices (Online training › Packages).
insert into public.online_packages (studio_id, name, summary, weeks, includes, calls_per_month, prices, sort)
select s.id, x.name, x.summary, x.weeks, x.includes, x.calls, x.prices, x.sort
from public.studios s
cross join (values
  ('Online Coaching · 4 weeks', 'Coach Sabir and the team train you wherever you are: a workout and a diet made for you, changed every week from your check-in.', 4,
   array['Workout plan made for you', 'Diet plan made for you', 'A check-in with your coach every week', 'A video call every 2 weeks', 'Chat with your coach'], 2,
   '{}'::jsonb, 1),
  ('Online Coaching · 12 weeks', 'Three months of coaching wherever you are, with a video call every week and a full review each month.', 12,
   array['Workout plan made for you', 'Diet plan made for you', 'A check-in with your coach every week', 'A video call every week', 'Chat with your coach', 'A full review every 4 weeks'], 4,
   '{}'::jsonb, 2)
) as x(name, summary, weeks, includes, calls, prices, sort)
where s.active and not exists (select 1 from public.online_packages p where p.studio_id = s.id);

-- Online training is coaching: the client gets everything coaching opens in the app.
create or replace function app.member_tier(p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and app.coaching_plan(p, s.kind))
      or exists (select 1 from public.subscriptions s where s.member_id = p_member and s.plan_id is null and s.kind = 'pt' and s.deleted_at is null
                   and s.cancelled_at is null and s.status = 'live' and app.subscription_state(s) in ('active', 'frozen'))
      or exists (select 1 from public.member_workouts w where w.member_id = p_member and w.active and w.assigned_by is not null and w.expires_on >= current_date)
      or exists (select 1 from public.member_diets d where d.member_id = p_member and d.active and d.assigned_by is not null and d.expires_on >= current_date)
      or exists (select 1 from public.online_clients o where o.member_id = p_member and o.status in ('active', 'paused') and coalesce(o.end_date, current_date) >= current_date)
      then 'coaching'
    when app.premium_until(p_member) is not null
      or exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and p.app_level = 'premium')
      then 'premium'
    else 'basic' end
$$;

-- The price of a package for a client: their own currency when the package has it, else US dollars, else rupees.
create or replace function app.online_price(p public.online_packages, p_currency text)
returns jsonb language sql stable set search_path = '' as $$
  select case
    when (p.prices->>coalesce(p_currency, 'INR')) is not null then jsonb_build_object('currency', coalesce(p_currency, 'INR'), 'amount', (p.prices->>coalesce(p_currency, 'INR'))::numeric)
    when coalesce(p_currency, 'INR') <> 'INR' and (p.prices->>'USD') is not null then jsonb_build_object('currency', 'USD', 'amount', (p.prices->>'USD')::numeric)
    when coalesce(p_currency, 'INR') = 'INR' or (p.prices->>'INR') is not null then jsonb_build_object('currency', 'INR', 'amount', (p.prices->>'INR')::numeric)
  end;
$$;

-- What the client sees: the packages with their price, and their own online training if they have it.
create or replace function public.online_offer()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_cur text; c public.online_clients;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  v_cur := coalesce(app.premium_offer(m.studio_id, coalesce(m.app_country, 'IN'))->>'currency', 'INR');
  select * into c from public.online_clients where member_id = m.id and status in ('active', 'paused', 'requested', 'pending')
    order by (status = 'active') desc, (status = 'paused') desc, created_at desc limit 1;
  return jsonb_build_object(
    'packages', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'summary', p.summary, 'weeks', p.weeks, 'includes', p.includes,
        'calls_per_month', p.calls_per_month, 'price', app.online_price(p, v_cur)) order by p.sort, p.weeks)
      from public.online_packages p where p.studio_id = m.studio_id and p.active), '[]'::jsonb),
    'pay_ready', app.pay_ready(m.studio_id),
    'mine', case when c.id is null then null else jsonb_build_object('id', c.id, 'package', c.package_name, 'weeks', c.weeks, 'status', c.status,
      'start_date', c.start_date, 'end_date', c.end_date, 'call_link', c.call_link, 'checkin_weekday', c.checkin_weekday,
      'week_no', case when c.start_date is null then null else greatest(1, (app.today(c.studio_id) - c.start_date) / 7 + 1) end,
      'coach', (select jsonb_build_object('name', s.full_name, 'photo', s.photo_url) from public.staff s where s.id = c.coach_id),
      'checked_this_week', exists (select 1 from public.online_checkins k where k.online_client_id = c.id and k.checked_on > app.today(c.studio_id) - 6),
      'checkins', coalesce((select jsonb_agg(to_jsonb(k) - 'studio_id' order by k.checked_on desc) from (
          select * from public.online_checkins k where k.online_client_id = c.id order by k.checked_on desc limit 8) k), '[]'::jsonb)) end);
end $$;

-- The client buys a package in the app (Razorpay, as App Premium); without online payment it becomes a request.
create or replace function public.online_start(p_package uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); p public.online_packages; v_price jsonb; c public.online_clients; x jsonb; st public.studios;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  select * into p from public.online_packages where id = p_package and studio_id = m.studio_id and active;
  if p.id is null then raise exception 'Choose a package'; end if;
  if exists (select 1 from public.online_clients where member_id = m.id and status in ('active', 'paused')) then
    raise exception 'You already have online training. Ask your coach to change or renew it.';
  end if;
  if (select count(*) from public.online_clients where member_id = m.id and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'Too many tries. Try again in an hour or message the gym.';
  end if;
  v_price := app.online_price(p, coalesce(app.premium_offer(m.studio_id, coalesce(m.app_country, 'IN'))->>'currency', 'INR'));
  if exists (select 1 from public.online_clients where member_id = m.id and status = 'requested' and package_id = p.id and created_at > now() - interval '2 days') then
    return jsonb_build_object('mode', 'request');
  end if;
  insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, amount, currency, created_by)
  values (m.studio_id, m.id, p.id, p.name, p.weeks, 'pending', nullif(v_price->>'amount', '')::numeric, coalesce(v_price->>'currency', 'INR'), (select auth.uid()))
  returning * into c;
  -- No price for them yet, or no online payment: a request the desk calls back about.
  if c.amount is null or c.amount <= 0 or not app.pay_ready(m.studio_id) then
    update public.online_clients set status = 'requested' where id = c.id;
    perform app.add_alert(m.studio_id, 'plan', m.id, 'Online training request: ' || m.full_name,
      m.full_name || coalesce(' (' || m.app_country || ')', '') || ' wants ' || p.name || coalesce(' (' || c.currency || ' ' || c.amount || ')', '')
      || '. Call them to agree the price and take the payment, then Online training › Start it.', '/online', c.id);
    return jsonb_build_object('mode', 'request');
  end if;
  x := app.razorpay(m.studio_id, 'POST', '/orders', jsonb_build_object('amount', round(c.amount * 100)::bigint, 'currency', c.currency,
         'receipt', 'ONL-' || left(replace(c.id::text, '-', ''), 12), 'notes', jsonb_build_object('online', c.id, 'member', m.member_code)));
  if coalesce((x->>'status')::int, 0) not between 200 and 299 or x->'body'->>'id' is null then
    update public.online_clients set status = 'requested' where id = c.id;
    perform app.add_alert(m.studio_id, 'plan', m.id, 'Online training request: ' || m.full_name,
      m.full_name || ' tried to pay for ' || p.name || ' and the payment did not start (' || coalesce(x->'body'->'error'->>'description', 'no answer from Razorpay') || '). Call them.', '/online', c.id);
    return jsonb_build_object('mode', 'request');
  end if;
  update public.online_clients set rzp_order_id = x->'body'->>'id' where id = c.id returning * into c;
  select * into st from public.studios where id = m.studio_id;
  return jsonb_build_object('mode', 'pay', 'token', c.id, 'key', app.booking_settings(m.studio_id)->>'key_id', 'order_id', c.rzp_order_id,
    'amount', round(c.amount * 100)::bigint, 'currency', c.currency, 'name', st.name, 'description', c.package_name,
    'prefill', jsonb_build_object('name', m.full_name, 'email', coalesce(m.email, ''), 'contact', case when coalesce(m.phone, '') <> '' then '+91' || m.phone else '' end));
end $$;

-- Paid: it starts today, the check-in day is today's weekday, the coach and the gym are told.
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

create or replace function public.online_confirm(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); c public.online_clients; v_secret text;
begin
  select * into c from public.online_clients where id = nullif(p->>'token', '')::uuid and member_id = m.id;
  if c.id is null then raise exception 'We could not find that payment.'; end if;
  if c.status = 'active' then return jsonb_build_object('status', 'active'); end if;
  if c.rzp_order_id is distinct from p->>'order_id' or nullif(p->>'payment_id', '') is null then
    raise exception 'This payment does not match. If money was taken, message the gym with the payment ID.';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = c.studio_id and key = 'razorpay_key_secret';
  if v_secret is null or app.hmac_hex(c.rzp_order_id || '|' || (p->>'payment_id'), v_secret) <> lower(coalesce(p->>'signature', '')) then
    raise exception 'We could not check this payment yet. If money was taken it is safe: your coaching starts within the hour. Payment ID: %', p->>'payment_id';
  end if;
  perform app.online_paid(c.id, p->>'payment_id', 'razorpay');
  return jsonb_build_object('status', 'active');
end $$;

-- Every 15 minutes: a payment the app didn't hear back about (the phone closed), checked with Razorpay.
create or replace function app.online_check_pending()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; x jsonb; v_pay jsonb; v_n int := 0;
begin
  for c in select * from public.online_clients where status = 'pending' and rzp_order_id is not null and created_at > now() - interval '3 days' loop
    begin
      x := app.razorpay(c.studio_id, 'GET', '/orders/' || c.rzp_order_id || '/payments');
      select e into v_pay from jsonb_array_elements(coalesce(x->'body'->'items', '[]'::jsonb)) e where e->>'status' in ('captured', 'authorized') limit 1;
      if v_pay is not null then
        if v_pay->>'status' = 'authorized' then
          perform app.razorpay(c.studio_id, 'POST', '/payments/' || (v_pay->>'id') || '/capture', jsonb_build_object('amount', round(c.amount * 100)::bigint, 'currency', c.currency));
        end if;
        perform app.online_paid(c.id, v_pay->>'id', 'razorpay');
        v_n := v_n + 1;
      end if;
    exception when others then raise notice 'Online payment check %: %', c.id, sqlerrm;
    end;
  end loop;
  update public.online_clients set status = 'cancelled', updated_at = now() where status = 'pending' and created_at < now() - interval '3 days';
  return v_n;
end $$;

-- The desk starts online training for a client (paid at the desk, by UPI, or free), or a request after a call.
create or replace function public.online_enrol(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; pk public.online_packages; c public.online_clients; v_start date;
begin
  select * into m from public.members where id = (p->>'member_id')::uuid and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'You can''t start online training for this client'; end if;
  if coalesce(p->>'method', '') not in ('cash', 'upi', 'card', 'bank', 'free', 'razorpay') then raise exception 'Choose how they paid'; end if;
  if exists (select 1 from public.online_clients where member_id = m.id and status in ('active', 'paused')) then
    raise exception '% already has online training: renew it from their row instead', m.first_name;
  end if;
  select * into pk from public.online_packages where id = (p->>'package_id')::uuid and studio_id = m.studio_id;
  if pk.id is null then raise exception 'Choose a package'; end if;
  v_start := coalesce(nullif(p->>'start_date', '')::date, app.today(m.studio_id));
  select * into c from public.online_clients where member_id = m.id and status = 'requested' order by created_at desc limit 1;
  if c.id is null then
    insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, currency, created_by)
    values (m.studio_id, m.id, pk.id, pk.name, pk.weeks, 'pending', coalesce(nullif(p->>'currency', ''), 'INR'), (select auth.uid())) returning * into c;
  end if;
  update public.online_clients set package_id = pk.id, package_name = pk.name, weeks = pk.weeks, start_date = v_start,
    amount = case when p->>'method' = 'free' then 0 else coalesce(nullif(p->>'amount', '')::numeric, (pk.prices->>'INR')::numeric) end,
    currency = coalesce(nullif(p->>'currency', ''), currency, 'INR'), method = p->>'method',
    coach_id = coalesce(nullif(p->>'coach_id', '')::uuid, coach_id), call_link = coalesce(nullif(trim(coalesce(p->>'call_link', '')), ''), call_link),
    notes = coalesce(nullif(trim(coalesce(p->>'notes', '')), ''), notes)
  where id = c.id;
  perform app.online_paid(c.id, null, p->>'method');
  return c.id;
end $$;

-- The desk or the coach changes it: coach, pause or go on, end, extend, the call link, the check-in day.
create or replace function public.online_update(p_id uuid, p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare c public.online_clients; v_desk boolean;
begin
  select * into c from public.online_clients where id = p_id;
  if c.id is null then raise exception 'Not found'; end if;
  v_desk := app.is_desk(c.studio_id);
  if not v_desk and not (c.coach_id in (select app.my_staff_ids())) then raise exception 'You can''t change this client''s online training'; end if;
  if p ? 'coach_id' and not v_desk then raise exception 'Only the front desk changes the coach'; end if;
  if p ? 'status' and coalesce(p->>'status', '') not in ('active', 'paused', 'ended', 'cancelled') then raise exception 'Choose active, paused, ended or cancelled'; end if;
  update public.online_clients set
    coach_id = case when p ? 'coach_id' then nullif(p->>'coach_id', '')::uuid else coach_id end,
    status = coalesce(nullif(p->>'status', ''), status),
    end_date = case when p ? 'add_weeks' then coalesce(end_date, app.today(studio_id)) + 7 * greatest(0, least(104, (p->>'add_weeks')::int)) else coalesce(nullif(p->>'end_date', '')::date, end_date) end,
    weeks = case when p ? 'add_weeks' then weeks + greatest(0, least(104, (p->>'add_weeks')::int)) else weeks end,
    call_link = case when p ? 'call_link' then nullif(trim(p->>'call_link'), '') else call_link end,
    checkin_weekday = coalesce(nullif(p->>'checkin_weekday', '')::smallint, checkin_weekday),
    notes = case when p ? 'notes' then nullif(trim(p->>'notes'), '') else notes end,
    updated_at = now()
  where id = c.id;
end $$;

-- The client's weekly check-in.
create or replace function public.online_checkin_save(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); c public.online_clients; v_id uuid; v_today date;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  select * into c from public.online_clients where member_id = m.id and status = 'active' order by created_at desc limit 1;
  if c.id is null then raise exception 'You don''t have online training running'; end if;
  v_today := app.today(c.studio_id);
  insert into public.online_checkins (studio_id, online_client_id, member_id, week_no, checked_on, weight, waist, sleep_hours, energy, workouts_done, diet_score, wins, struggles, question)
  values (c.studio_id, c.id, m.id, greatest(1, (v_today - c.start_date) / 7 + 1), v_today,
    nullif(p->>'weight', '')::numeric, nullif(p->>'waist', '')::numeric, nullif(p->>'sleep_hours', '')::numeric, nullif(p->>'energy', '')::smallint,
    nullif(p->>'workouts_done', '')::smallint, nullif(p->>'diet_score', '')::smallint,
    nullif(trim(coalesce(p->>'wins', '')), ''), nullif(trim(coalesce(p->>'struggles', '')), ''), nullif(trim(coalesce(p->>'question', '')), ''))
  on conflict (online_client_id, checked_on) do update set weight = excluded.weight, waist = excluded.waist, sleep_hours = excluded.sleep_hours,
    energy = excluded.energy, workouts_done = excluded.workouts_done, diet_score = excluded.diet_score, wins = excluded.wins,
    struggles = excluded.struggles, question = excluded.question
  returning id into v_id;
  if c.coach_id is not null then
    insert into public.coach_notices (studio_id, staff_id, kind, member_id, title, body, link)
    values (c.studio_id, c.coach_id, 'ONLINECHECKIN', m.id, m.full_name || ' checked in', 'Week ' || greatest(1, (v_today - c.start_date) / 7 + 1) || ' · reply in Online training', '/online/checkins');
  end if;
  return v_id;
end $$;

create or replace function public.online_checkin_reply(p_id uuid, p_text text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare k public.online_checkins; c public.online_clients;
begin
  select * into k from public.online_checkins where id = p_id;
  select * into c from public.online_clients where id = k.online_client_id;
  if k.id is null or not (app.is_desk(k.studio_id) or c.coach_id in (select app.my_staff_ids())) then raise exception 'You can''t answer this check-in'; end if;
  if length(trim(coalesce(p_text, ''))) < 2 then raise exception 'Write your answer'; end if;
  update public.online_checkins set coach_reply = left(trim(p_text), 2000), replied_at = now(), replied_by = app.my_staff_id(k.studio_id) where id = k.id;
  update public.coach_notices set read_at = now() where member_id = k.member_id and kind = 'ONLINECHECKIN' and read_at is null;
  insert into public.notifications (studio_id, member_id, title, body)
  values (k.studio_id, k.member_id, 'Your coach answered your check-in', left(trim(p_text), 300));
end $$;

-- The dashboard and the coach app: the clients and the check-ins waiting for an answer.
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

-- Every morning: the check-in reminder on each client's day, the end of finished coaching, and renewals to call.
create or replace function app.online_daily()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare c record; v_n int := 0;
begin
  update public.online_clients set status = 'ended', updated_at = now() where status in ('active', 'paused') and end_date < app.today(studio_id);
  for c in select oc.*, m.full_name from public.online_clients oc join public.members m on m.id = oc.member_id
           where oc.status = 'active' and oc.checkin_weekday = extract(isodow from app.today(oc.studio_id))
             and oc.start_date < app.today(oc.studio_id)
             and not exists (select 1 from public.online_checkins k where k.online_client_id = oc.id and k.checked_on > app.today(oc.studio_id) - 6) loop
    insert into public.notifications (studio_id, member_id, title, body)
    values (c.studio_id, c.member_id, 'Check-in day', 'Two minutes for your coach: how this week went. Open Online training in the app.');
    v_n := v_n + 1;
  end loop;
  for c in select oc.*, m.full_name from public.online_clients oc join public.members m on m.id = oc.member_id
           where oc.status = 'active' and oc.end_date = app.today(oc.studio_id) + 5 loop
    perform app.add_alert(c.studio_id, 'plan', c.member_id, 'Online training ends in 5 days: ' || c.full_name,
      c.package_name || ' ends on ' || to_char(c.end_date, 'FMDD Mon') || '. Call them about renewing.', '/online', c.id);
  end loop;
  return v_n;
end $$;
revoke all on function app.online_paid(uuid, text, text), app.online_check_pending(), app.online_daily() from public, anon, authenticated;
revoke all on function public.online_offer(), public.online_start(uuid), public.online_confirm(jsonb), public.online_enrol(jsonb), public.online_update(uuid, jsonb),
  public.online_checkin_save(jsonb), public.online_checkin_reply(uuid, text), public.online_board(uuid) from public, anon;
grant execute on function public.online_offer(), public.online_start(uuid), public.online_confirm(jsonb), public.online_enrol(jsonb), public.online_update(uuid, jsonb),
  public.online_checkin_save(jsonb), public.online_checkin_reply(uuid, text), public.online_board(uuid) to authenticated;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname in ('shaan-online-pending', 'shaan-online-daily');
      perform cron.schedule('shaan-online-pending', '*/15 * * * *', 'select app.online_check_pending()');
      perform cron.schedule('shaan-online-daily', '12 3 * * *', 'select app.online_daily()');
    exception when others then raise notice 'Online training jobs not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;
