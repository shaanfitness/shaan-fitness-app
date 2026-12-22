-- Shaan Fitness · part 73: the dashboard designs (owner, 22 Dec 2026).
--
-- Fitness Center Settings › Dashboard Homepage Design now changes the dashboard. The designs that show trends, the
-- enquiry-to-paid funnel or today's lists read them here, in one call. Like dashboard_summary it runs as the person
-- asking (security invoker), so each role sees only what it may read. JIT is off for it: compiling this one query took
-- Postgres about 4 seconds, against 0.07 seconds to simply run it.

create or replace function public.dashboard_designs(p_studio uuid)
returns jsonb language sql stable security invoker set search_path = '' set jit = off as $$
  with d as materialized (
    select app.today(p_studio) as today,
           date_trunc('month', app.today(p_studio))::date as m0
  ),
  pay as materialized (
    select p.receipt_date, p.amount from public.payments p, d
    where p.studio_id = p_studio and p.kind = 'payment' and p.status = 'paid' and p.receipt_date >= (d.m0 - interval '6 months')::date
  ),
  att as materialized (
    select a.date, a.member_id from public.attendance a, d
    where a.studio_id = p_studio and a.status = 'present' and a.date >= (d.m0 - interval '1 month')::date
  ),
  enq as materialized (
    select m.id, coalesce(m.enquiry_date, (m.created_at at time zone 'Asia/Kolkata')::date) as on_day from public.members m, d
    where m.studio_id = p_studio and m.deleted_at is null and m.enquiry_date is not null
      and coalesce(m.enquiry_date, (m.created_at at time zone 'Asia/Kolkata')::date) >= (d.m0 - interval '1 month')::date
  ),
  sales as materialized (   -- bills, not counting deleted or cancelled ones; a client's first gym or PT bill makes them a new client
    select s.id, s.member_id, s.kind, s.invoice_date, s.is_renewal, s.total_amount,
           not exists (select 1 from public.subscriptions e where e.member_id = s.member_id and e.kind in ('gym', 'pt') and e.id <> s.id
                         and e.deleted_at is null and e.cancelled_at is null
                         and (e.invoice_date < s.invoice_date or (e.invoice_date = s.invoice_date and e.created_at < s.created_at))) as first_bill
    from public.subscriptions s, d
    where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.invoice_date >= (d.m0 - interval '6 months')::date
  ),
  -- Month to date against the same days of last month (the 31st compares with last month's end).
  cmp as materialized (select d.today, d.m0, (d.m0 - interval '1 month')::date as p0,
                 least((d.m0 - interval '1 month')::date + (d.today - d.m0), d.m0 - 1) as p1 from d)
  select jsonb_build_object(
    'today', (select today from d),
    'days', (select coalesce(jsonb_agg(jsonb_build_object(
               'date', g.day,
               'checkins', (select count(*) from att where att.date = g.day),
               'enquiries', (select count(*) from enq where enq.on_day = g.day),
               'collected', (select coalesce(sum(amount), 0) from pay where pay.receipt_date = g.day)) order by g.day), '[]'::jsonb)
             from d, generate_series(d.today - 13, d.today, interval '1 day') as gs(t), lateral (select gs.t::date as day) g),
    'months', (select coalesce(jsonb_agg(jsonb_build_object(
               'month', to_char(g.m, 'YYYY-MM'),
               'collected', (select coalesce(sum(amount), 0) from pay where pay.receipt_date >= g.m and pay.receipt_date < (g.m + interval '1 month')::date),
               'new_clients', (select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date >= g.m and s.invoice_date < (g.m + interval '1 month')::date),
               'renewals', (select count(*) from sales s where s.kind in ('gym', 'pt') and not s.first_bill and s.invoice_date >= g.m and s.invoice_date < (g.m + interval '1 month')::date)
             ) order by g.m), '[]'::jsonb)
             from d, generate_series(d.m0 - interval '5 months', d.m0, interval '1 month') as gs(t), lateral (select gs.t::date as m) g),
    'compare', (select jsonb_build_object(
               'collected', jsonb_build_array((select coalesce(sum(amount), 0) from pay where receipt_date between c.m0 and c.today),
                                              (select coalesce(sum(amount), 0) from pay where receipt_date between c.p0 and c.p1)),
               'checkins', jsonb_build_array((select count(*) from att where date between c.m0 and c.today),
                                             (select count(*) from att where date between c.p0 and c.p1)),
               'enquiries', jsonb_build_array((select count(*) from enq where on_day between c.m0 and c.today),
                                              (select count(*) from enq where on_day between c.p0 and c.p1)),
               'new_clients', jsonb_build_array((select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date between c.m0 and c.today),
                                                (select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date between c.p0 and c.p1)),
               'renewals', jsonb_build_array((select count(*) from sales s where s.kind in ('gym', 'pt') and not s.first_bill and s.invoice_date between c.m0 and c.today),
                                             (select count(*) from sales s where s.kind in ('gym', 'pt') and not s.first_bill and s.invoice_date between c.p0 and c.p1)),
               'days', c.today - c.m0 + 1) from cmp c),
    'today_counts', (select jsonb_build_object(
               'enquiries', (select count(*) from enq where on_day = d.today),
               'receipts', (select count(*) from pay where receipt_date = d.today),
               'collected', (select coalesce(sum(amount), 0) from pay where receipt_date = d.today),
               'due', (select count(*) from public.follow_ups f where f.studio_id = p_studio and f.status = 'open'
                         and (f.due_at at time zone 'Asia/Kolkata')::date = d.today),
               'overdue', (select count(*) from public.follow_ups f where f.studio_id = p_studio and f.status = 'open'
                         and (f.due_at at time zone 'Asia/Kolkata')::date < d.today),
               'done', (select count(*) from public.follow_ups f where f.studio_id = p_studio and f.status <> 'open'
                         and (f.responded_at at time zone 'Asia/Kolkata')::date = d.today),
               'new_clients', (select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date = d.today),
               'appointments', (select count(*) from public.appointments a where a.studio_id = p_studio and a.appointment_date = d.today
                                  and a.status not in ('cancelled', 'rescheduled'))) from d),
    'funnel', (select jsonb_build_object(
               'prospects', (select count(*) from public.members m where m.studio_id = p_studio and m.kind = 'enquiry' and m.lead_status = 'open'
                               and m.active and m.deleted_at is null),
               'enquiries_month', (select count(*) from enq where on_day >= d.m0),
               'trials', (select count(distinct s.member_id) from public.subscriptions s where s.studio_id = p_studio and s.kind = 'trial'
                            and s.deleted_at is null and s.cancelled_at is null and s.start_date <= d.today and s.end_date >= d.today),
               'trials_month', (select count(distinct s.member_id) from public.subscriptions s where s.studio_id = p_studio and s.kind = 'trial'
                                  and s.deleted_at is null and s.cancelled_at is null and s.start_date >= d.m0),
               'paid_month', (select count(*) from sales s where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date >= d.m0),
               'renewed_month', (select count(*) from sales s where s.kind in ('gym', 'pt') and not s.first_bill and s.invoice_date >= d.m0)) from d),
    'lists', (select jsonb_build_object(
               'enquiries', (select coalesce(jsonb_agg(x order by x.on_day desc, x.created_at desc), '[]'::jsonb) from (
                   select o.id, o.full_name, o.client_code, o.country_code, o.phone, o.source_enquiry, o.convertibility, o.lead_status,
                          coalesce(o.enquiry_date, (o.created_at at time zone 'Asia/Kolkata')::date) as on_day, o.created_at
                   from public.member_overview o where o.studio_id = p_studio and o.kind = 'enquiry' and o.active
                   order by coalesce(o.enquiry_date, (o.created_at at time zone 'Asia/Kolkata')::date) desc, o.created_at desc limit 8) x),
               'receipts', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
                   select p.id, p.member_id, p.member_name, p.client_code, p.member_country_code, p.member_phone, p.amount, p.mode, p.plan_name,
                          p.receipt_no, p.receipt_date, p.created_at
                   from public.payment_overview p where p.studio_id = p_studio and p.kind = 'payment' and p.status = 'paid'
                   order by p.receipt_date desc, p.created_at desc limit 8) x),
               'prospects', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
                   select o.id, o.full_name, o.client_code, o.country_code, o.phone, o.convertibility, o.source_enquiry, o.next_follow_up_at,
                          coalesce(o.enquiry_date, (o.created_at at time zone 'Asia/Kolkata')::date) as on_day
                   from public.member_overview o where o.studio_id = p_studio and o.kind = 'enquiry' and o.lead_status = 'open' and o.active
                   order by case lower(coalesce(o.convertibility, '')) when 'hot' then 0 when 'warm' then 1 when 'cold' then 3 else 2 end,
                            o.next_follow_up_at nulls last, o.enquiry_date desc nulls last limit 8) x),
               'trials', (select coalesce(jsonb_agg(x order by x.start_date desc), '[]'::jsonb) from (
                   select distinct on (s.member_id) s.member_id as id, m.full_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.country_code, m.phone,
                          pl.name as plan_name, s.start_date, s.end_date
                   from public.subscriptions s join public.members m on m.id = s.member_id left join public.plans pl on pl.id = s.plan_id, d
                   where s.studio_id = p_studio and s.kind = 'trial' and s.deleted_at is null and s.cancelled_at is null and m.deleted_at is null
                     and s.end_date >= d.today - 30
                   order by s.member_id, s.start_date desc limit 8) x),
               'paid', (select coalesce(jsonb_agg(x order by x.invoice_date desc), '[]'::jsonb) from (
                   select s.member_id as id, m.full_name, coalesce(m.member_code, m.enquiry_code) as client_code, m.country_code, m.phone,
                          pl.name as plan_name, s.invoice_date, s.total_amount
                   from sales s join public.subscriptions t on t.id = s.id join public.members m on m.id = s.member_id
                   left join public.plans pl on pl.id = t.plan_id, d
                   where s.kind in ('gym', 'pt') and s.first_bill and s.invoice_date >= d.m0 - 30 and m.deleted_at is null
                   order by s.invoice_date desc limit 8) x),
               'appointments', (select coalesce(jsonb_agg(x order by x.start_time), '[]'::jsonb) from (
                   select a.id, a.title, a.start_time, a.end_time, a.status, a.member_id, m.full_name
                   from public.appointments a left join public.members m on m.id = a.member_id, d
                   where a.studio_id = p_studio and a.appointment_date = d.today and a.status not in ('cancelled', 'rescheduled')
                   order by a.start_time limit 12) x)
             ) from d)
  );
$$;

revoke all on function public.dashboard_designs(uuid) from public, anon;
grant execute on function public.dashboard_designs(uuid) to authenticated;
