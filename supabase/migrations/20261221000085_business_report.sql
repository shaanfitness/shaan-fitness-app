-- Shaan Fitness · part 69: the business report (Reports › Business report), and a weekly email of it every Monday.
--
-- Counts and totals only: no names, phone numbers or other client details, in the dashboard or the email.
-- * As of today: active clients by programme and start time; running plans against active clients (what is left out
--   and why); plans ending in the next 14 and 30 days; balances still to collect, by age, with those on ended plans
--   (mostly from YDL's history) shown apart; active clients who haven't come in for 7+ and 14+ days.
-- * For the chosen dates: money collected by month, programme and method, with refunds apart; new sales and renewals
--   by month, programme and source; new people who enquired, by source; Justdial leads; visits by start time.
-- * The dashboard's headline counts leave out deleted and deactivated clients and online-app-only members, like the
--   report, so a test or left client drops out once deactivated.
-- * The owner downloads each table as CSV, or all of them in one file. Every Monday at 7 AM the last week's report
--   (Monday to Sunday) is emailed to the gym's email address, once the gym's email is connected (Email Manager).

-- The programme a plan belongs to: the website's plans by their program; the older (YDL) plans by their names.
create or replace function app.report_program(p_name text, p_code text, p_kind text)
returns text language sql immutable set search_path = '' as $$
  select case
    when coalesce(p_code, '') like 'WEB-%' then split_part(p_name, ' · ', 1)
    when p_kind = 'trial' or p_name ~* '(free tri|demo)' then 'Trial'
    when p_name ~* 'vip' then 'VIP Coaching'
    when p_name ~* 'elite' then 'Elite Coaching'
    when p_name ~* 'advanced' then 'Advanced Training'
    when p_name ~* 'day club' then 'Day Club'
    when p_name ~* 'access plus' then 'Access Plus'
    when p_name ~* '5 ?am' then '5AM Club'
    when p_name ~* '(p\.t|personal training)' then 'Personal training'
    when p_name ~* '(s\.p|semi)' then 'Semi-private'
    when p_name ~* '(group|g\.n\.t)' then 'Group training'
    when p_name ~* 'steam' then 'Steam'
    when p_name ~* '(fee|maintenance)' then 'Fees'
    else 'General gym'
  end
$$;

-- How a payment was made, in a few kinds.
create or replace function app.report_method(p_mode text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p_mode is null or trim(p_mode) = '' then 'Other'
    when p_mode ~* 'razor' then 'Razorpay'
    when p_mode ~* '(upi|gpay|google ?pay|phone ?pe|paytm|bhim)' then 'UPI'
    when p_mode ~* 'cash' then 'Cash'
    when p_mode ~* '(card|debit|credit|pos)' then 'Card'
    when p_mode ~* '(neft|imps|rtgs|bank|transfer|cheque)' then 'Bank transfer'
    else 'Other'
  end
$$;

-- Where a client came from, in a few names.
create or replace function app.report_source(p text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p is null or trim(p) = '' or p ~* '^\s*(unknown|n\/?a|none|nil|-+)\s*$' then 'Not recorded'
    when p ~* 'just ?dial' then 'Justdial'
    when p ~* '(website|online)' then 'Website'
    when p ~* 'insta' then 'Instagram'
    when p ~* '(facebook|\mfb\M|meta)' then 'Facebook'
    when p ~* 'google' then 'Google'
    when p ~* 'whats ?app' then 'WhatsApp'
    when p ~* '(walk|direct)' then 'Walk-in'
    when p ~* '(refer|friend|member)' then 'Referral'
    else initcap(left(trim(p), 40))
  end
$$;

-- The plans running on a day, with why a plan isn't counted as an active client (deleted or deactivated client,
-- the online app only, a trial), its programme and its start time.
create or replace function app.report_running(p_studio uuid, p_day date)
returns table (subscription_id uuid, member_id uuid, kind text, program text, slot text, frozen boolean, excluded text,
               start_date date, end_date date)
language sql stable security definer set search_path = '' as $$
  select s.id, s.member_id, s.kind, app.report_program(p.name, p.plan_code, s.kind),
    coalesce((select b.name from public.batches b where b.id = coalesce(s.batch_id,
               (select bm.batch_id from public.batch_members bm where bm.member_id = s.member_id limit 1))), 'No start time'),
    exists (select 1 from public.freezes f where f.subscription_id = s.id and f.status = 'approved' and p_day between f.start_date and f.end_date),
    case when m.deleted_at is not null then 'deleted' when not m.active then 'deactivated' when m.app_only then 'app'
         when s.kind = 'trial' then 'trial' end,
    s.start_date, s.end_date
  from public.subscriptions s join public.plans p on p.id = s.plan_id join public.members m on m.id = s.member_id
  where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and not s.mark_used
    and not (s.sessions_total is not null and s.sessions_total > 0 and s.sessions_used >= s.sessions_total)
    and p_day between s.start_date and s.end_date;
$$;

-- A table of the report: {key, title, note, columns, rows}.
create or replace function app.report_table(p_key text, p_title text, p_note text, p_columns text[], p_rows jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_object('key', p_key, 'title', p_title, 'note', p_note, 'columns', to_jsonb(p_columns), 'rows', coalesce(p_rows, '[]'::jsonb));
$$;

create or replace function app.business_report_data(p_studio uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := app.today(p_studio); v_tz text; t jsonb := '[]'::jsonb; r jsonb; run jsonb;
begin
  select coalesce(st.timezone, 'Asia/Kolkata') into v_tz from public.studios st where st.id = p_studio;

  -- 1. Active clients today, by programme and start time.
  select jsonb_agg(jsonb_build_array(program, slot, clients, plans, frozen) order by program, slot) into r from (
    select program, slot, count(distinct member_id) clients, count(*) plans, count(*) filter (where frozen) frozen
    from app.report_running(p_studio, v_today) where excluded is null group by program, slot) y;
  select jsonb_build_array('All programmes', '', count(distinct member_id), count(*), count(*) filter (where frozen)) into run
  from app.report_running(p_studio, v_today) where excluded is null;
  t := t || app.report_table('active', 'Active clients today, by programme and start time',
    'A client with two plans (gym and personal training, say) is counted in each programme, and once in the total. Frozen: on a freeze today, still a client.',
    array['Programme', 'Start time', 'Active clients', 'Running plans', 'Frozen today'], coalesce(r, '[]'::jsonb) || jsonb_build_array(run));

  -- 2. Running plans against active clients.
  select jsonb_build_array(
      jsonb_build_array('Plans running today', count(*)),
      jsonb_build_array('Less: plans of deleted clients', -(count(*) filter (where excluded = 'deleted'))),
      jsonb_build_array('Less: plans of deactivated clients', -(count(*) filter (where excluded = 'deactivated'))),
      jsonb_build_array('Less: the online app only (shown apart)', -(count(*) filter (where excluded = 'app'))),
      jsonb_build_array('Less: free trials', -(count(*) filter (where excluded = 'trial'))),
      jsonb_build_array('Less: a second plan of the same client', -(count(*) filter (where excluded is null) - count(distinct member_id) filter (where excluded is null))),
      jsonb_build_array('Active clients', count(distinct member_id) filter (where excluded is null)),
      jsonb_build_array('Online app only: clients (not in the gym count)', count(distinct member_id) filter (where excluded = 'app')))
  into r from app.report_running(p_studio, v_today);
  t := t || app.report_table('reconcile', 'Running plans and active clients today',
    'How the plans running today become the active-client count. Deactivated clients are hidden from the client lists; their plans may still show as running.',
    array['Line', 'Count'], r);

  -- 3. Plans ending in the next 14 and 30 days.
  select jsonb_agg(jsonb_build_array(program, e14, r14, e30, r30) order by program) into r from (
    select program, count(*) filter (where end_date <= v_today + 14) e14, count(*) filter (where end_date <= v_today + 14 and renewed) r14,
      count(*) e30, count(*) filter (where renewed) r30
    from (select u.*, exists (select 1 from public.subscriptions n where n.member_id = u.member_id and n.kind = u.kind and n.id <> u.subscription_id
                              and n.start_date > u.start_date and n.deleted_at is null and n.cancelled_at is null) as renewed
          from app.report_running(p_studio, v_today) u where u.excluded is null and u.end_date <= v_today + 30) z
    group by program) y;
  t := t || app.report_table('expiries', 'Plans ending in the next 14 and 30 days, by programme',
    'Renewed: the client already has their next plan.', array['Programme', 'Ending in 14 days', 'Renewed (14 days)', 'Ending in 30 days', 'Renewed (30 days)'], r);

  -- 4. Balances still to collect today, by age from the bill date.
  select jsonb_agg(jsonb_build_array(program, plan, clients, bills, total, a30, a60, a90, a91) order by plan desc, program) into r from (
    select app.report_program(o.plan_name, o.plan_code, o.kind) program,
      case when o.end_date < v_today then 'Plan ended' else 'Plan running or to start' end plan,
      count(distinct o.member_id) clients, count(*) bills, round(sum(o.balance_amount)) total,
      round(coalesce(sum(o.balance_amount) filter (where v_today - o.invoice_date <= 30), 0)) a30,
      round(coalesce(sum(o.balance_amount) filter (where v_today - o.invoice_date between 31 and 60), 0)) a60,
      round(coalesce(sum(o.balance_amount) filter (where v_today - o.invoice_date between 61 and 90), 0)) a90,
      round(coalesce(sum(o.balance_amount) filter (where v_today - o.invoice_date > 90), 0)) a91
    from public.subscription_overview o
    where o.studio_id = p_studio and o.deleted_at is null and o.cancelled_at is null and not o.member_deleted and o.kind <> 'trial' and o.balance_amount > 0.009
    group by 1, 2) y;
  t := t || app.report_table('outstanding', 'Balances still to collect today, by programme and age',
    'Age is counted from the bill date. Balances on plans that have ended are shown apart: most come from YDL''s history and are not this month''s money to collect.',
    array['Programme', 'Plan', 'Clients', 'Bills', 'Balance (₹)', '0–30 days (₹)', '31–60 days (₹)', '61–90 days (₹)', '90+ days (₹)'], r);

  -- 5. Inactive: active clients who haven't come in (frozen ones are excused).
  select jsonb_agg(jsonb_build_array(program, clients, d7, d14) order by program) into r from (
    select program, count(distinct member_id) clients,
      count(distinct member_id) filter (where not frozen and v_today - seen >= 7) d7, count(distinct member_id) filter (where not frozen and v_today - seen >= 14) d14
    from (select u.program, u.member_id, u.frozen,
            greatest(u.start_date, (select m.absence_from from public.members m where m.id = u.member_id),
                     (select max(a.date) from public.attendance a where a.member_id = u.member_id and a.status = 'present')) as seen
          from app.report_running(p_studio, v_today) u where u.excluded is null) z
    group by program) y;
  t := t || app.report_table('inactive', 'Active clients who haven''t come in, by programme',
    'Counted from their last visit, or from their start date (for clients brought over from YDL, from the day they were brought over). Clients on a freeze are left out.',
    array['Programme', 'Active clients', 'No visit for 7+ days', 'No visit for 14+ days'], r);

  -- 6. Money collected in the dates, by month, programme and method; refunds apart.
  select jsonb_agg(jsonb_build_array(mon, program, method, n, amount) order by mon, program, method) into r from (
    select to_char(x.receipt_date, 'YYYY-MM') mon,
      case when x.purpose = 'subscription' then app.report_program(p.name, p.plan_code, s.kind) else initcap(replace(x.purpose, '_', ' ')) end program,
      app.report_method(x.mode) method, count(*) n, round(sum(x.amount)) amount
    from public.payments x left join public.subscriptions s on s.id = x.subscription_id left join public.plans p on p.id = s.plan_id
    where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid' and x.receipt_date between p_from and p_to
    group by 1, 2, 3) y;
  select jsonb_build_array('All', '', '', count(*), round(coalesce(sum(x.amount), 0))) into run
  from public.payments x where x.studio_id = p_studio and x.kind = 'payment' and x.status = 'paid' and x.receipt_date between p_from and p_to;
  t := t || app.report_table('collected', 'Money collected, by month, programme and method',
    'By receipt date. Refunds are in the next table, not taken off here. Cancelled receipts are left out.',
    array['Month', 'Programme', 'Method', 'Receipts', 'Collected (₹)'], coalesce(r, '[]'::jsonb) || jsonb_build_array(run));
  select jsonb_agg(jsonb_build_array(mon, program, method, n, amount) order by mon, program, method) into r from (
    select to_char(x.receipt_date, 'YYYY-MM') mon,
      case when x.purpose = 'subscription' then app.report_program(p.name, p.plan_code, s.kind) else initcap(replace(x.purpose, '_', ' ')) end program,
      app.report_method(x.mode) method, count(*) n, round(sum(x.amount)) amount
    from public.payments x left join public.subscriptions s on s.id = x.subscription_id left join public.plans p on p.id = s.plan_id
    where x.studio_id = p_studio and x.kind = 'refund' and x.status = 'paid' and x.receipt_date between p_from and p_to
    group by 1, 2, 3) y;
  t := t || app.report_table('refunds', 'Refunds, by month, programme and method', null, array['Month', 'Programme', 'Method', 'Refunds', 'Refunded (₹)'], r);

  -- 7. New sales and renewals, by bill month, programme and source.
  select jsonb_agg(jsonb_build_array(mon, program, kind, source, bills, billed, collected) order by mon, program, kind, source) into r from (
    select to_char(o.invoice_date, 'YYYY-MM') mon, app.report_program(o.plan_name, o.plan_code, o.kind) program,
      case when o.is_renewal or exists (select 1 from public.subscriptions e where e.member_id = o.member_id and e.id <> o.id and e.kind <> 'trial'
                                          and e.deleted_at is null and e.cancelled_at is null and e.start_date < o.start_date) then 'Renewal' else 'New' end kind,
      app.report_source(m.source_promotion) source, count(*) bills, round(sum(o.total_amount)) billed, round(sum(o.paid_amount)) collected
    from public.subscription_overview o join public.members m on m.id = o.member_id
    where o.studio_id = p_studio and o.deleted_at is null and o.cancelled_at is null and o.kind <> 'trial' and o.invoice_date between p_from and p_to
    group by 1, 2, 3, 4) y;
  t := t || app.report_table('sales', 'New sales and renewals, by month, programme and source',
    'By bill date. Renewal: the client had a plan before this one. Collected: paid on these bills so far.',
    array['Month', 'Programme', 'New or renewal', 'Source', 'Bills', 'Billed (₹)', 'Collected (₹)'], r);

  -- 8. New people who enquired, by source; Justdial's leads.
  select jsonb_agg(jsonb_build_array(source, n, joined, still) order by n desc, source) into r from (
    select app.report_source(m.source_promotion) source, count(*) n, count(*) filter (where m.kind = 'member') joined, count(*) filter (where m.kind = 'enquiry') still
    from public.members m where m.studio_id = p_studio and m.deleted_at is null and not m.app_only and m.enquiry_date between p_from and p_to
    group by 1) y;
  t := t || app.report_table('leads', 'New people who enquired, by source',
    'By enquiry date. Joined: now a client with a plan. Someone already known who enquires again is not counted here.',
    array['Source', 'New people', 'Joined', 'Still enquiries'], r);
  select jsonb_build_array(jsonb_build_array(count(*) filter (where j.result in ('new', 'known', 'no_mobile')), count(*) filter (where j.result = 'new'),
           count(*) filter (where j.result = 'known'), count(*) filter (where j.result = 'no_mobile'))) into r
  from public.justdial_leads j where j.studio_id = p_studio and (j.created_at at time zone v_tz)::date between p_from and p_to;
  t := t || app.report_table('justdial', 'Justdial leads received', 'Through the Justdial link, in the dates. Tests are left out.',
    array['Leads', 'New to us', 'Already known', 'No mobile number'], r);

  -- 9. Visits by start time.
  select jsonb_agg(jsonb_build_array(slot, visits, clients, days) order by slot) into r from (
    select coalesce(b.name, 'No start time · ' || to_char(date_trunc('hour', a.check_in at time zone v_tz), 'FMHH12 AM') || ' check-ins') slot,
      count(*) visits, count(distinct a.member_id) clients, count(distinct a.date) days
    from public.attendance a left join public.batches b on b.id = a.batch_id
    where a.studio_id = p_studio and a.status = 'present' and a.date between p_from and p_to
    group by 1) y;
  t := t || app.report_table('attendance', 'Visits, by start time', 'Check-ins without a start time are grouped by the hour they came in.',
    array['Start time', 'Visits', 'Different clients', 'Days'], r);

  return jsonb_build_object('studio', (select st.name from public.studios st where st.id = p_studio), 'from', p_from, 'to', p_to,
    'today', v_today, 'made_at', now(), 'tables', t,
    'email', jsonb_build_object('weekly', coalesce((select (st.settings->'report'->>'weekly_email')::boolean from public.studios st where st.id = p_studio), true),
      'to', (select st.email from public.studios st where st.id = p_studio), 'connected', app.channel_ready(p_studio, 'email')));
end $$;

create or replace function public.business_report(p_studio uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the business report'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose the dates of the report'; end if;
  if p_to - p_from > 400 then raise exception 'At most 400 days at a time'; end if;
  return app.business_report_data(p_studio, p_from, p_to);
end $$;

-- The dashboard's headline numbers (active members, gym and PT, about to expire …) count the same clients as the
-- business report: clients who were deleted or deactivated, and online-app-only members, are left out. To keep a test
-- or left client out of the counts, deactivate them in their profile.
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
  bal as (
    select o.member_id, o.balance_amount, o.state from public.subscription_overview o
    where o.studio_id = p_studio and o.state not in ('deleted', 'cancelled', 'transferred', 'upgraded', 'downgraded')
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
  inside as (select count(*) as n from public.attendance a where a.studio_id = p_studio and app.is_inside(a))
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


-- The Monday email on or off.
create or replace function public.business_report_email_set(p_studio uuid, p_on boolean)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change this'; end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{report}',
    coalesce(settings->'report', '{}'::jsonb) || jsonb_build_object('weekly_email', coalesce(p_on, true))) where id = p_studio;
end $$;

-- The report as an email: each table as a small HTML table.
create or replace function app.business_report_html(p jsonb)
returns text language plpgsql stable set search_path = '' as $$
declare tb jsonb; row jsonb; v text := ''; c text; i int;
begin
  for tb in select * from jsonb_array_elements(p->'tables') loop
    v := v || '<h3 style="margin:26px 0 6px;font-size:16px">' || app.html_escape(tb->>'title') || '</h3>';
    if nullif(tb->>'note', '') is not null then v := v || '<p style="margin:0 0 8px;font-size:12px;color:#5A607A">' || app.html_escape(tb->>'note') || '</p>'; end if;
    if jsonb_array_length(tb->'rows') = 0 then v := v || '<p style="margin:0;font-size:13px;color:#5A607A">Nothing in these dates.</p>'; continue; end if;
    v := v || '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="border-collapse:collapse;font-size:13px;width:100%"><tr>';
    for c in select * from jsonb_array_elements_text(tb->'columns') loop
      v := v || '<th style="text-align:left;padding:6px 8px;border-bottom:2px solid #1B2140;font-size:12px">' || app.html_escape(c) || '</th>';
    end loop;
    v := v || '</tr>';
    for row in select * from jsonb_array_elements(tb->'rows') loop
      v := v || '<tr>';
      for i in 0 .. jsonb_array_length(row) - 1 loop
        v := v || '<td style="padding:5px 8px;border-bottom:1px solid #E3E6EF;' || case when jsonb_typeof(row->i) = 'number' then 'text-align:right;font-variant-numeric:tabular-nums' else '' end || '">'
          || app.html_escape(case when jsonb_typeof(row->i) = 'number' then to_char((row->>i)::numeric, 'FM99,99,99,99,990') else coalesce(row->>i, '') end) || '</td>';
      end loop;
      v := v || '</tr>';
    end loop;
    v := v || '</table>';
  end loop;
  return v;
end $$;

-- Every Monday: last week's report (Monday to Sunday) to the gym's email, once email is connected and the owner hasn't
-- switched it off. One email a week (the same week again is not sent twice).
create or replace function app.business_report_email(p_studio uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare st public.studios; v_today date := app.today(p_studio); v_to date; v_from date; rep jsonb; v_id uuid; v_sub text;
begin
  select * into st from public.studios where id = p_studio;
  if st.id is null then return 'no studio'; end if;
  if not coalesce((st.settings->'report'->>'weekly_email')::boolean, true) then return 'off'; end if;
  if nullif(trim(coalesce(st.email, '')), '') is null then return 'no email address'; end if;
  if not app.channel_ready(p_studio, 'email') then return 'email not connected'; end if;
  v_to := v_today - extract(isodow from v_today)::int;
  v_from := v_to - 6;
  rep := app.business_report_data(p_studio, v_from, v_to);
  v_sub := st.name || ' weekly report, ' || to_char(v_from, 'FMDD Mon') || ' – ' || to_char(v_to, 'FMDD Mon YYYY');
  insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, html, source, dedupe_key)
  values (p_studio, 'email', null, st.name, lower(trim(st.email)), v_sub,
    v_sub || '. Counts and totals for last week, and where things stand today. Open Analysis › Business report in the dashboard for the same tables as CSV files.',
    app.email_html(p_studio, v_sub,
      '<p style="margin:0 0 6px;font-size:14px;line-height:1.6">Counts and totals for ' || to_char(v_from, 'FMDy FMDD Mon') || ' to ' || to_char(v_to, 'FMDy FMDD Mon')
      || ', and where things stand on ' || to_char(v_today, 'FMDy FMDD Mon') || '. No client names or numbers.</p>' || app.business_report_html(rep),
      'Open the business report', rtrim(coalesce(nullif(app.booking_settings(p_studio)->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/analysis/business-report'),
    'report', 'report:' || v_from)
  on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing
  returning id into v_id;
  return case when v_id is null then 'already sent' else 'queued' end;
end $$;

create or replace function app.run_business_report_emails()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare s record; v_n int := 0;
begin
  for s in select id from public.studios loop
    begin
      if app.business_report_email(s.id) = 'queued' then v_n := v_n + 1; end if;
    exception when others then raise notice 'Weekly report not made for %: %', s.id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

alter table public.messages drop constraint if exists messages_source_check;
alter table public.messages add constraint messages_source_check check (source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry',
  'after_expiry', 'irregular', 'enquiry', 'bill', 'paid_balance', 'bulk', 'test', 'single', 'account', 'session', 'door', 'report'));

revoke all on function app.report_program(text, text, text), app.report_method(text), app.report_source(text), app.report_running(uuid, date),
  app.report_table(text, text, text, text[], jsonb), app.business_report_data(uuid, date, date), app.business_report_html(jsonb),
  app.business_report_email(uuid), app.run_business_report_emails() from public, anon, authenticated;
revoke all on function public.business_report(uuid, date, date), public.business_report_email_set(uuid, boolean) from public, anon;
grant execute on function public.business_report(uuid, date, date), public.business_report_email_set(uuid, boolean) to authenticated;

-- Mondays at 7:00 AM in Kakinada (01:30 UTC).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-weekly-report';
      perform cron.schedule('shaan-weekly-report', '30 1 * * 1', 'select app.run_business_report_emails()');
    exception when others then raise notice 'Weekly report email not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;
