-- Part 78 (22 Dec 2026): the Growth design for the dashboard ("the CRM should guide me to grow the company").
--
-- One call for the owner: this month's collection against the target (₹3,40,000) and the break-even (₹3,00,000), with
-- what is needed per training day left; the money that can still come in this month (renewals due, balances, follow-ups
-- with an expected amount); today's moves ranked by money; coaching clients and the coaching renewals at stake; empty
-- coaching seats and what they are worth; and which lead sources turn into paying clients (last 90 days).
-- The target and break-even are kept in studio settings (growth.target, growth.breakeven) and can be changed there.

create or replace function app.growth_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'target', coalesce((s.settings->'growth'->>'target')::numeric, 340000),
    'breakeven', coalesce((s.settings->'growth'->>'breakeven')::numeric, 300000))
  from public.studios s where s.id = p_studio;
$$;
revoke all on function app.growth_settings(uuid) from public, anon, authenticated;

create or replace function app.is_coaching(p_name text, p_code text, p_kind text)
returns boolean language sql immutable set search_path = '' as $$
  select app.report_program(p_name, p_code, p_kind) in ('VIP Coaching', 'Elite Coaching', 'Advanced Training', 'Personal training', 'Semi-private', 'Group training')
$$;

create or replace function public.dashboard_growth(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_m0 date; v_m1 date; v_lm0 date; cfg jsonb; v_collected numeric; v_last numeric; v_left int;
  v_book jsonb := app.booking_settings(p_studio);
begin
  if not (app.is_owner(p_studio) or app.can(p_studio, 'dashboard_cards', 'month')) then raise exception 'Only the owner can see the growth numbers'; end if;
  v_m0 := date_trunc('month', v_today)::date; v_m1 := (v_m0 + interval '1 month - 1 day')::date; v_lm0 := (v_m0 - interval '1 month')::date;
  cfg := app.growth_settings(p_studio);
  v_collected := (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from public.payments p
                  where p.studio_id = p_studio and p.status = 'paid' and p.kind in ('payment', 'refund') and p.receipt_date between v_m0 and v_today);
  v_last := (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from public.payments p
             where p.studio_id = p_studio and p.status = 'paid' and p.kind in ('payment', 'refund')
               and p.receipt_date between v_lm0 and least((v_lm0 + (v_today - v_m0))::date, (v_m0 - 1)::date));
  v_left := (select count(*) from generate_series(v_today, v_m1, interval '1 day') g(d)
             where extract(isodow from g.d) <> 7 and not app.is_holiday(p_studio, g.d::date))::int;
  return jsonb_build_object(
    'today', v_today, 'month', to_char(v_m0, 'FMMonth'), 'target', cfg->'target', 'breakeven', cfg->'breakeven',
    'collected', v_collected, 'last_month_same_day', v_last, 'days_left', v_left,
    'last_month_total', (select coalesce(sum(case when p.kind = 'refund' then -p.amount else p.amount end), 0) from public.payments p
             where p.studio_id = p_studio and p.status = 'paid' and p.kind in ('payment', 'refund') and p.receipt_date between v_lm0 and v_m0 - 1),
    -- Money that can still come in this month.
    'can_come', jsonb_build_object(
      'renewals', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(x.total_amount), 0)) from (
          select distinct on (s.member_id) s.member_id, s.total_amount from public.subscriptions s join public.members m on m.id = s.member_id
          where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
            and s.end_date between v_today and v_m1 and m.deleted_at is null and m.active and not m.app_only
            and not exists (select 1 from public.subscriptions n where n.member_id = s.member_id and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
                              and n.status = 'live' and n.end_date > s.end_date)
          order by s.member_id, s.end_date desc) x),
      'balances', (select jsonb_build_object('count', count(distinct o.member_id), 'amount', coalesce(sum(o.balance_amount), 0)) from public.subscription_overview o
          where o.studio_id = p_studio and o.balance_amount > 0 and o.state in ('active', 'frozen', 'used')),
      'followups', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(f.expected_amount), 0)) from public.follow_ups f
          where f.studio_id = p_studio and f.status = 'open' and coalesce(f.expected_amount, 0) > 0
            and coalesce(f.expected_date, f.due_at::date) between v_m0 and v_m1)),
    -- Today's moves, by money: renewals due within 7 days, balances on running plans, follow-ups due with an amount.
    'moves', coalesce((select jsonb_agg(x order by (x->>'amount')::numeric desc) from (
      select x from (
        select jsonb_build_object('kind', 'renew', 'member_id', m.id, 'name', m.full_name, 'phone', m.phone, 'country_code', m.country_code,
          'amount', s.total_amount, 'text', 'Renew ' || app.report_program(p.name, p.plan_code, s.kind) || ': ends '
            || case s.end_date - v_today when 0 then 'today' when 1 then 'tomorrow' else to_char(s.end_date, 'Dy FMDD Mon') end) x
        from public.subscriptions s join public.members m on m.id = s.member_id left join public.plans p on p.id = s.plan_id
        where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
          and s.end_date between v_today and v_today + 7 and m.deleted_at is null and m.active and not m.app_only
          and not exists (select 1 from public.subscriptions n where n.member_id = s.member_id and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
                            and n.status = 'live' and n.end_date > s.end_date)
        union all
        select jsonb_build_object('kind', 'balance', 'member_id', m.id, 'name', m.full_name, 'phone', m.phone, 'country_code', m.country_code,
          'amount', o.balance_amount, 'text', 'Collect the balance on ' || app.report_program(o.plan_name, o.plan_code, o.kind))
        from public.subscription_overview o join public.members m on m.id = o.member_id
        where o.studio_id = p_studio and o.balance_amount > 0 and o.state in ('active', 'frozen', 'used') and m.deleted_at is null
        union all
        select jsonb_build_object('kind', 'followup', 'member_id', m.id, 'name', m.full_name, 'phone', m.phone, 'country_code', m.country_code,
          'amount', f.expected_amount, 'text', f.type || coalesce(': ' || left(f.notes, 80), ''))
        from public.follow_ups f join public.members m on m.id = f.member_id
        where f.studio_id = p_studio and f.status = 'open' and coalesce(f.expected_amount, 0) > 0 and f.due_at::date <= v_today and m.deleted_at is null
      ) t order by (x->>'amount')::numeric desc limit 8) y(x)), '[]'::jsonb),
    -- Coaching: clients now, and renewals at stake in the next 14 days.
    'coaching', jsonb_build_object(
      'clients', coalesce((select jsonb_agg(jsonb_build_object('program', prog, 'clients', n) order by n desc) from (
          select app.report_program(p.name, p.plan_code, s.kind) prog, count(distinct s.member_id) n
          from public.subscriptions s join public.members m on m.id = s.member_id left join public.plans p on p.id = s.plan_id
          where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and app.subscription_state(s) = 'active'
            and app.is_coaching(p.name, p.plan_code, s.kind) and m.deleted_at is null and m.active and not m.app_only
          group by 1) c), '[]'::jsonb),
      'at_stake', coalesce((select jsonb_agg(jsonb_build_object('member_id', m.id, 'name', m.full_name, 'program', app.report_program(p.name, p.plan_code, s.kind),
            'ends', s.end_date, 'amount', s.total_amount) order by s.end_date)
          from public.subscriptions s join public.members m on m.id = s.member_id left join public.plans p on p.id = s.plan_id
          where s.studio_id = p_studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.end_date between v_today and v_today + 14
            and app.is_coaching(p.name, p.plan_code, s.kind) and m.deleted_at is null and m.active
            and not exists (select 1 from public.subscriptions n where n.member_id = s.member_id and n.id <> s.id and n.deleted_at is null and n.cancelled_at is null
                              and n.status = 'live' and n.end_date > s.end_date)), '[]'::jsonb)),
    -- Empty coaching seats today, and what a month of each is worth.
    'seats', coalesce((select jsonb_agg(jsonb_build_object('program', sl.program, 'name', coalesce(pr->>'name', initcap(sl.program)), 'time', to_char(sl.start_time, 'FMHH12:MI AM'),
            'label', sl.label, 'capacity', sl.capacity, 'taken', app.slot_taken(sl.id, v_today, v_today),
            'price', (select (t->>'price')::numeric from jsonb_array_elements(coalesce(pr->'terms', '[]'::jsonb)) t where t->>'code' = '4w'))
          order by sl.program, sl.start_time)
        from public.online_slots sl
        left join lateral (select p from jsonb_array_elements(case when jsonb_typeof(v_book->'programs') = 'array' then v_book->'programs' else '[]'::jsonb end) p
                           where p->>'code' = sl.program limit 1) q(pr) on true
        where sl.studio_id = p_studio and sl.active and sl.program in ('advanced', 'elite', 'vip')), '[]'::jsonb),
    -- Where paying clients come from: people added in the last 90 days, by source.
    'sources', coalesce((select jsonb_agg(jsonb_build_object('source', src, 'leads', leads, 'joined', joined, 'revenue', revenue) order by revenue desc, leads desc) from (
        select app.report_source(m.source_promotion) src, count(*) leads,
          count(*) filter (where exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null and s.cancelled_at is null
                                           and s.kind <> 'trial' and s.total_amount > 0 and s.created_at >= m.created_at - interval '1 day')) joined,
          coalesce(sum((select sum(case when p.kind = 'refund' then -p.amount else p.amount end) from public.payments p
                        where p.member_id = m.id and p.status = 'paid' and p.kind in ('payment', 'refund') and p.receipt_date >= v_today - 90)), 0) revenue
        from public.members m
        where m.studio_id = p_studio and m.deleted_at is null and not m.app_only and m.created_at >= now() - interval '90 days'
          and coalesce(m.source_promotion, '') <> 'Imported from YDL'
        group by 1) s), '[]'::jsonb),
    'can_edit', app.is_owner(p_studio));
end $$;
grant execute on function public.dashboard_growth(uuid) to authenticated;

create or replace function public.dashboard_growth_set(p_studio uuid, p_target numeric, p_breakeven numeric)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the target'; end if;
  if p_target is null or p_target <= 0 or p_target > 100000000 or p_breakeven is null or p_breakeven <= 0 or p_breakeven > 100000000 then
    raise exception 'Enter the target and the break-even in rupees';
  end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{growth}',
    coalesce(settings->'growth', '{}'::jsonb) || jsonb_build_object('target', round(p_target), 'breakeven', round(p_breakeven)))
  where id = p_studio;
  return app.growth_settings(p_studio);
end $$;
grant execute on function public.dashboard_growth_set(uuid, numeric, numeric) to authenticated;
