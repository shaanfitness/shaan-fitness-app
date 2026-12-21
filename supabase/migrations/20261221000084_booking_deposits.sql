-- Shaan Fitness · part 68: pay part now to hold a seat, the rest by a date (Advanced Training in January).
--
-- * The owner sets deposits in Online booking › Deposits: a program and plan length, the part paid now, when the rest
--   is due, and which start dates it is for. To start with: Advanced Training, 4 weeks (₹4,999): ₹2,000 now holds the
--   seat, the ₹2,999 balance is due by Mon 4 Jan 2027 (before 5 January), for start dates in January 2027.
-- * On the website's payment step the client chooses: pay the deposit now, or pay in full. Razorpay is asked for the
--   deposit only; the seat counts as taken once the deposit is paid (as any paid booking).
-- * The bill is for the whole plan; the payment is the deposit. The rest shows like any balance: in the Balance Due
--   Register (CSV), as the "Balance due" follow-up for the front desk (two days before it is due), and in the balance
--   WhatsApp reminder when that is switched on. The balance is due the day before the start at the latest.
-- * The receipt, its WhatsApp message and email say what was paid, the balance and when it is due.
-- * The seats per start time are unchanged: Advanced Training has 8 at each time, set in Online booking › Start times.

alter table public.online_bookings add column if not exists full_price numeric(12,2);
alter table public.online_bookings add column if not exists balance_due date;
comment on column public.online_bookings.full_price is 'With a deposit: the plan''s price (amount is the deposit paid now). Null: paid in full.';
comment on column public.online_bookings.balance_due is 'With a deposit: the date the rest is due by.';

-- The deposits as saved: [{program, term, amount, due, from, to, active}].
create or replace function app.clean_deposits(p jsonb)
returns jsonb language plpgsql stable set search_path = '' as $$
declare d jsonb; v jsonb := '[]'::jsonb; v_amt numeric; v_due date; v_from date; v_to date;
begin
  if p is null or jsonb_typeof(p) <> 'array' then return '[]'::jsonb; end if;
  if jsonb_array_length(p) > 12 then raise exception 'At most 12 deposits'; end if;
  for d in select * from jsonb_array_elements(p) loop
    if coalesce(d->>'program', '') !~ '^[a-z0-9_]{2,20}$' or coalesce(d->>'term', '') !~ '^[a-z0-9_]{1,20}$' then
      raise exception 'Choose the program and plan length for each deposit';
    end if;
    begin
      v_amt := round((d->>'amount')::numeric);
      v_due := nullif(d->>'due', '')::date;
      v_from := nullif(d->>'from', '')::date;
      v_to := nullif(d->>'to', '')::date;
    exception when others then raise exception 'Check the deposit amounts and dates';
    end;
    if v_amt is null or v_amt < 1 or v_amt > 500000 then raise exception 'A deposit must be more than 0'; end if;
    if v_due is null then raise exception 'Choose the date the balance is due by'; end if;
    if v_from is not null and v_to is not null and v_to < v_from then raise exception 'A deposit''s start dates end before they begin'; end if;
    v := v || jsonb_build_array(jsonb_build_object('program', d->>'program', 'term', d->>'term', 'amount', v_amt, 'due', v_due,
      'from', v_from, 'to', v_to, 'active', coalesce((d->>'active')::boolean, true)));
  end loop;
  return v;
end $$;

-- The deposit for a booking, if one is offered: {amount, balance, due}. The balance is due by the rule's date, and the
-- day before the start at the latest; it must still be at least a day away, and the deposit less than the price.
create or replace function app.booking_deposit(p_studio uuid, cfg jsonb, p_program text, p_term text, p_start date, p_price numeric)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d jsonb; v_due date; v_amt numeric; v_today date := app.today(p_studio);
begin
  if p_start is null or coalesce(p_price, 0) <= 0 then return null; end if;
  for d in select x from jsonb_array_elements(case when jsonb_typeof(cfg->'deposits') = 'array' then cfg->'deposits' else '[]'::jsonb end) x loop
    continue when not coalesce((d->>'active')::boolean, true) or d->>'program' is distinct from p_program or d->>'term' is distinct from p_term;
    continue when p_start < coalesce(nullif(d->>'from', '')::date, p_start) or p_start > coalesce(nullif(d->>'to', '')::date, p_start);
    v_due := least(nullif(d->>'due', '')::date, p_start - 1);
    v_amt := round((d->>'amount')::numeric);
    continue when v_due is null or v_due <= v_today or v_amt is null or v_amt < 1 or v_amt >= p_price;
    return jsonb_build_object('amount', v_amt, 'balance', p_price - v_amt, 'due', v_due);
  end loop;
  return null;
end $$;
revoke all on function app.clean_deposits(jsonb), app.booking_deposit(uuid, jsonb, text, text, date, numeric) from public, anon, authenticated;

create or replace function public.booking_catalog(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return null; end if;
  cfg := app.booking_settings(v_studio);
  return jsonb_build_object(
    'enabled', coalesce((cfg->>'enabled')::boolean, true),
    'pay', app.pay_ready(v_studio),
    'mode', case when cfg->>'key_id' like 'rzp_live_%' then 'live' when cfg->>'key_id' like 'rzp_test_%' then 'test' end,
    'today', app.today(v_studio),
    'hold_minutes', coalesce((cfg->>'hold_minutes')::int, 15),
    'founding', app.booking_founding(v_studio, cfg),
    -- Paying part now to hold a seat (Advanced Training in January, say): the rules still open today.
    'deposits', (select coalesce(jsonb_agg(jsonb_build_object('program', d->>'program', 'term', d->>'term', 'amount', (d->>'amount')::numeric,
                   'due', d->>'due', 'from', d->>'from', 'to', d->>'to')), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'deposits') = 'array' then cfg->'deposits' else '[]'::jsonb end) d
                 where coalesce((d->>'active')::boolean, true) and (d->>'due')::date > app.today(v_studio)),
    'booked_week', (select count(*) from public.online_bookings b where b.studio_id = v_studio and b.status = 'paid' and b.paid_at > now() - interval '7 days'),
    'programs', (select coalesce(jsonb_agg(p || jsonb_build_object('window', app.booking_window(v_studio, p, cfg),
                   'terms', (select coalesce(jsonb_agg(t order by o), '[]'::jsonb) from jsonb_array_elements(p->'terms') with ordinality x(t, o)
                             where coalesce(t->>'sale', 'on') <> 'off'),
                   'flexible', case when coalesce((p->>'flexible')::boolean, false) and app.term_pricing(p)->>'max_days' is not null
                     then jsonb_build_object('min_days', 2, 'max_days', (app.term_pricing(p)->>'max_days')::int) end) order by ord), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) with ordinality t(p, ord)
                 where coalesce((p->>'active')::boolean, true)),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
                       'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'),
                       'note', s.note, 'capacity', s.capacity, 'prices', app.slot_prices_all(s.prices, app.booking_program(cfg, s.program), false),
                       'list_prices', app.slot_prices_all(s.list_prices, app.booking_program(cfg, s.program), true), 'restricted', s.restricted)
                       order by s.program, s.start_time), '[]'::jsonb)
              from public.online_slots s where s.studio_id = v_studio and s.active));
end $$;

create or replace function public.save_booking_settings(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare cfg jsonb; v_key text; f jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change online booking'; end if;
  cfg := app.booking_settings(p_studio);
  if p ? 'enabled' then cfg := cfg || jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, true)); end if;
  if p ? 'key_id' then
    v_key := nullif(trim(coalesce(p->>'key_id', '')), '');
    if v_key is not null and v_key !~ '^rzp_(test|live)_[A-Za-z0-9]{6,40}$' then
      raise exception 'The Key Id starts with rzp_test_ or rzp_live_ (Razorpay › Account & Settings › API Keys)';
    end if;
    cfg := cfg || jsonb_build_object('key_id', v_key);
  end if;
  if p ? 'hold_minutes' then cfg := cfg || jsonb_build_object('hold_minutes', least(greatest(coalesce((p->>'hold_minutes')::int, 15), 5), 60)); end if;
  if p ? 'days_ahead' then cfg := cfg || jsonb_build_object('days_ahead', least(greatest(coalesce((p->>'days_ahead')::int, 60), 7), 180)); end if;
  if p ? 'founding' then
    f := p->'founding';
    if f is null or jsonb_typeof(f) <> 'object' or nullif(f->>'program', '') is null then
      cfg := cfg || jsonb_build_object('founding', null);
    else
      begin perform (f->>'from')::date, (f->>'to')::date; exception when others then raise exception 'Check the founding offer dates'; end;
      cfg := cfg || jsonb_build_object('founding', jsonb_build_object('program', f->>'program', 'from', f->>'from', 'to', f->>'to',
        'limit', least(greatest(coalesce((f->>'limit')::int, 0), 0), 1000)));
    end if;
  end if;
  if p ? 'programs' then cfg := cfg || jsonb_build_object('programs', app.clean_booking_programs(p->'programs')); end if;
  if p ? 'deposits' then cfg := cfg || jsonb_build_object('deposits', app.clean_deposits(p->'deposits')); end if;
  update public.studios set settings = settings || jsonb_build_object('booking', cfg) where id = p_studio;
end $$;

create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text; v_err text; v_dep jsonb; v_full numeric; v_due date; v_list numeric;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time); end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if coalesce(v_term->>'sale', 'on') <> 'on' then raise exception 'That plan length isn''t sold right now. Choose another.'; end if;
  if not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then
    raise exception '% opens for booking on %.', v_prog->>'name', to_char((v_prog->>'sale_from')::date, 'FMDD Month YYYY');
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  if v_start = app.today(v_studio) and sl.start_time <= app.now_time(v_studio) then
    raise exception 'Sorry, % has already started today. Pick a later time, or start tomorrow.', app.clock_text(sl.start_time);
  end if;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;
  v_list := app.slot_list_price(sl.list_prices, v_term);
  -- Part now, the rest by a date before the start (part 68): the seat is held once the part is paid; the bill is for the
  -- whole plan and the balance shows like any other balance due.
  if coalesce((p->>'deposit')::boolean, false) then
    v_dep := app.booking_deposit(v_studio, cfg, v_prog->>'code', v_term->>'code', v_start, v_price);
    if v_dep is null then raise exception 'Paying part now isn''t offered for this start date. Pay in full, or call or WhatsApp us.'; end if;
    v_full := v_price; v_price := (v_dep->>'amount')::numeric; v_due := (v_dep->>'due')::date;
  end if;

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if not coalesce((p->>'agree')::boolean, false) then raise exception 'Please read and accept the membership rules.'; end if;
  -- The mobile number is confirmed with a code on WhatsApp (once WhatsApp is connected); the email only if they chose to.
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
  v_consult := case when jsonb_typeof(p->'consult') = 'object' then p->'consult' else '{}'::jsonb end;
  if length(v_consult::text) > 4000 then v_consult := jsonb_build_object('summary', left(v_consult->>'summary', 600)); end if;
  v_hold := least(greatest(coalesce((cfg->>'hold_minutes')::int, 15), 5), 60);
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  -- One at a time per start time, so two people can't take the last seat together.
  perform pg_advisory_xact_lock(hashtext('booking:' || sl.id::text));
  if (select count(*) from public.online_bookings where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many bookings right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'You have started several bookings in the last hour. Please call or WhatsApp us and we will help.';
  end if;

  -- Pressing Pay again for the same thing gets the same order, also after closing the payment window (which gave the
  -- seat back): the seat is held again if it is still free.
  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and term = v_term->>'code' and start_date = v_start
    and status = 'held' and rzp_order_id is not null and created_at > now() - interval '30 minutes' and full_price is not distinct from v_full
  order by created_at desc limit 1;
  if b.id is not null then
    if b.hold_until <= now() + interval '2 minutes' and app.slot_taken(sl.id, v_start, v_end, b.id) >= sl.capacity then
      raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
    end if;
    update public.online_bookings set name = v_name, email = coalesce(v_email, email),
      consult = case when v_consult = '{}'::jsonb then consult else v_consult end,
      hold_until = greatest(hold_until, now() + make_interval(mins => v_hold)) where id = b.id returning * into b;
    return app.booking_pay_payload(b);
  end if;
  -- Their other unpaid holds give their seats back.
  update public.online_bookings set status = 'replaced', hold_until = now()
  where studio_id = v_studio and phone = v_phone and status = 'held';

  if app.slot_taken(sl.id, v_start, v_end) >= sl.capacity then
    raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  end if;
  v_found := app.booking_founding(v_studio, cfg);

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, full_price, balance_due, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, v_full, v_due, case when v_list > coalesce(v_full, v_price) then v_list end,
    (v_found->>'active')::boolean and v_found->>'program' = v_prog->>'code',
    v_name, v_phone, v_email, v_consult, left(nullif(trim(coalesce(p->>'recommended', '')), ''), 20), left(nullif(trim(coalesce(p->>'page', '')), ''), 80),
    case when app.pay_ready(v_studio) then 'held' else 'requested' end, now() + make_interval(mins => v_hold),
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;

  perform app.track_event(v_studio, b.session, 'pay', b.program, b.amount, b.source);
  if b.status = 'requested' then
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;

  v_order := app.razorpay(v_studio, 'POST', '/orders', jsonb_build_object(
    'amount', round(v_price * 100)::bigint, 'currency', 'INR', 'receipt', 'SF-' || upper(left(replace(b.id::text, '-', ''), 12)),
    'notes', jsonb_strip_nulls(jsonb_build_object('booking', b.id, 'plan', b.program_name || ' ' || b.term_label, 'slot', v_slot_text, 'start', v_start::text,
      'deposit', case when v_full is not null then 'Balance ' || app.money_text(v_full - v_price) || ' due by ' || to_char(v_due, 'FMDD Mon YYYY') end))));
  if coalesce((v_order->>'status')::int, 0) not between 200 and 299 or nullif(v_order->'body'->>'id', '') is null then
    -- Payment couldn't start: the booking still comes in, as a request the team calls about.
    v_err := left('Payment did not start: ' || coalesce(v_order->'body'->'error'->>'description', v_order->>'error', 'Razorpay ' || coalesce(v_order->>'status', 'no answer')), 300);
    update public.online_bookings set status = 'requested', hold_until = null, last_error = v_err where id = b.id returning * into b;
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  update public.online_bookings set rzp_order_id = v_order->'body'->>'id' where id = b.id returning * into b;
  return app.booking_pay_payload(b);
end $$;

create or replace function app.booking_finalize(p_id uuid, p_payment text, p_signature text, p_via text, p_method text default null)
returns public.online_bookings language plpgsql security definer set search_path = '' as $$
declare
  b public.online_bookings; sl public.online_slots; st public.studios; m public.members; cfg jsonb; v_prog jsonb; v_term jsonb;
  v_plan uuid; v_sub public.subscriptions; v_pay public.payments; v_rate numeric := 0; v_net numeric; v_total numeric; v_taken int;
  v_url text; v_text text; v_first text; v_last text; v_summary text; v_msg uuid; v_full numeric; v_bal numeric; v_due_text text;
begin
  select * into b from public.online_bookings where id = p_id for update;
  if b.id is null then raise exception 'Booking not found'; end if;
  if b.status = 'paid' then return b; end if;
  if b.status not in ('held', 'expired', 'replaced', 'failed') then raise exception 'This booking can''t take a payment'; end if;
  select * into st from public.studios where id = b.studio_id;
  select * into sl from public.online_slots where id = b.slot_id;
  cfg := app.booking_settings(b.studio_id);
  v_prog := coalesce(app.booking_program(cfg, b.program), jsonb_build_object('code', b.program, 'name', b.program_name, 'kind', b.plan->>'kind'));
  v_term := coalesce(app.booking_term(v_prog, b.term), jsonb_build_object('code', b.term, 'label', b.term_label, 'days', b.plan->'days',
            'sessions', b.plan->'sessions', 'extension_days', b.plan->'extension_days', 'general_price', b.general_price));
  v_taken := case when sl.id is null then 0 else app.slot_taken(sl.id, b.start_date, b.end_date, b.id) end;
  v_summary := nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), '');
  -- A deposit (part 68): the bill is for the whole plan, the payment is the deposit, the rest is a balance due.
  v_full := coalesce(b.full_price, b.amount);
  v_bal := greatest(v_full - b.amount, 0);
  v_due_text := to_char(coalesce(b.balance_due, b.start_date), 'FMDy FMDD Mon YYYY');

  -- The client: same mobile number = same person.
  select x.* into m from public.members x
  where x.studio_id = b.studio_id and x.deleted_at is null and app.same_phone(x.phone, b.phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := left(split_part(b.name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(b.name, length(split_part(b.name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date, notes)
    values (b.studio_id, 'member', v_first, v_last, b.phone, b.email, 'Website', app.today(b.studio_id),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  else
    update public.members set email = coalesce(email, b.email),
      notes = coalesce(notes, case when v_summary is not null then 'Website consultation: ' || v_summary end)
    where id = m.id returning * into m;
  end if;

  -- Prices online include tax: with GST on, the bill is split so its total is what was paid.
  if coalesce((st.settings->'gst'->>'enabled')::boolean, false) then v_rate := coalesce((st.settings->'gst'->>'rate')::numeric, 0); end if;
  v_net := v_full;
  if v_rate > 0 then
    v_net := floor(v_full / (1 + v_rate / 100) * 100) / 100;
    if v_net + round(v_net * v_rate / 100, 2) > v_full then v_net := v_net - 0.01; end if;
  end if;

  v_plan := app.online_plan(b.studio_id, v_prog, v_term);
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, sessions_total,
    base_price, selling_price, gst_rate, note, batch_id, balance_due_date)
  values (b.studio_id, m.id, v_plan, case when v_prog->>'kind' = 'pt' then 'pt' else 'gym' end, app.today(b.studio_id), b.start_date, b.end_date,
    nullif(b.plan->>'sessions', '')::int, coalesce(b.general_price, v_full), v_net, v_rate,
    left('Booked online: ' || b.slot_text || '. Razorpay ' || coalesce(p_payment, '') || case when b.founding then '. Founding member.' else '' end
      || case when v_bal > 0 then '. Deposit Rs. ' || app.money_text(b.amount) || ' paid online; balance Rs. ' || app.money_text(v_bal) || ' due by ' || v_due_text || '.' else '' end, 500),
    sl.batch_id, coalesce(b.balance_due, b.start_date))
  returning * into v_sub;
  select total_amount into v_total from public.subscriptions where id = v_sub.id;
  insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status, reference, note)
  values (b.studio_id, m.id, v_sub.id, 'payment', 'subscription', app.today(b.studio_id), least(b.amount, v_total), 'RazorPay', 'paid',
    p_payment, case when v_bal > 0 then 'Deposit paid online' else 'Paid online' end || coalesce(' (' || p_method || ')', ''))
  returning * into v_pay;
  if sl.batch_id is not null then
    insert into public.batch_members (batch_id, member_id, studio_id) values (sl.batch_id, m.id, b.studio_id) on conflict do nothing;
  end if;

  update public.online_bookings set status = 'paid', paid_at = now(), paid_via = p_via, rzp_payment_id = p_payment,
    rzp_signature = coalesce(p_signature, rzp_signature), rzp_method = coalesce(p_method, rzp_method),
    member_id = m.id, subscription_id = v_sub.id, payment_id = v_pay.id, batch_id = sl.batch_id,
    invoice_no = (select invoice_no from public.subscriptions where id = v_sub.id), receipt_no = v_pay.receipt_no,
    over_capacity = sl.id is not null and v_taken >= sl.capacity, last_error = null
  where id = b.id returning * into b;
  -- The balance: the usual "Balance due" follow-up for the front desk, two days before it is due.
  if v_bal > 0 then
    perform app.balance_follow_up(v_sub.id);
    update public.follow_ups set due_at = greatest(now(), due_at - interval '2 days')
    where subscription_id = v_sub.id and type = 'Balance due' and status = 'open' and source = 'system';
  end if;

  -- The receipt on WhatsApp (in place of the usual new-bill message) and by email.
  select * into m from public.members where id = m.id;
  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/booking/receipt/' || b.token;
  v_text := 'Hi ' || m.first_name || ', welcome to ' || st.name || '.' || E'\n\n'
    || case when v_bal > 0 then
         'Deposit received: Rs. ' || app.money_text(b.amount) || ' for ' || b.program_name || ' (' || b.term_label || '). Your seat is held.' || E'\n'
         || 'Balance: Rs. ' || app.money_text(v_bal) || ', due by ' || v_due_text || '. Please pay it at the front desk by then.' || E'\n'
       else 'Payment received: Rs. ' || app.money_text(b.amount) || ' for ' || b.program_name || ' (' || b.term_label || ').' || E'\n' end
    || 'Starts ' || to_char(b.start_date, 'FMDy FMDD Mon YYYY') || ', ' || b.slot_text || '.' || E'\n'
    || 'Receipt ' || coalesce(b.receipt_no, '') || ': ' || v_url || E'\n\n'
    || app.app_links_text(b.studio_id)
    || 'We will call you to confirm your first session. Please arrive 10 minutes early.';
  v_msg := app.queue_message(m, 'whatsapp', 'bill', v_text, null, 'bill:' || v_sub.id);
  update public.messages set scope = 'website' where id = v_msg;
  if b.email is not null then
    insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, html, source, dedupe_key, scope)
    values (b.studio_id, 'email', m.id, m.full_name, b.email, 'Your ' || st.name || ' receipt ' || coalesce(b.receipt_no, ''), v_text,
            app.receipt_email_html(b.id), 'bill', 'online:' || b.id, 'website')
    on conflict (studio_id, channel, dedupe_key) where dedupe_key is not null do nothing;
  end if;

  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, subscription_id, source)
  values (b.studio_id, m.id, 'Confirmation Calls', now(), 'open', 'Phone',
    'Booked and paid online: ' || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || case when v_bal > 0 then '. Deposit Rs. ' || app.money_text(b.amount) || ' paid by Razorpay; balance Rs. ' || app.money_text(v_bal) || ' due by ' || v_due_text || '.'
            else '. Rs. ' || app.money_text(b.amount) || ' paid by Razorpay.' end
    || case when b.founding then ' Founding member: keeps this price on on-time renewals, free body-composition assessment.' else '' end
    || case when b.over_capacity then ' This start time was already full when the payment came in: offer another time.' else '' end
    || coalesce(' ' || v_summary, '') || coalesce(' Came from: ' || app.source_name(b.source) || '.', '') || ' Call to welcome them and fix their first session.',
    v_sub.id, 'system')
  on conflict do nothing;
  perform app.track_event(b.studio_id, b.session, 'paid', b.program, b.amount, b.source);
  perform app.add_alert(b.studio_id, 'booking', m.id, b.name || ' booked ' || b.program_name || ' online',
    b.term_label || ' from ' || to_char(b.start_date, 'FMDD Mon') || ' · ' || b.slot_text || ' · Rs. ' || app.money_text(b.amount)
      || case when v_bal > 0 then ' deposit paid, Rs. ' || app.money_text(v_bal) || ' due by ' || to_char(b.balance_due, 'FMDD Mon') else ' paid' end,
    '/online-bookings', b.id);
  return b;
end $$;

create or replace function public.booking_receipt(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'status', b.status, 'token', b.token, 'name', b.name,
    'phone', left(b.phone, 2) || repeat('•', 6) || right(b.phone, 2), 'email', b.email,
    'program', b.program, 'program_name', b.program_name, 'term', b.term, 'term_label', b.term_label, 'slot_text', b.slot_text, 'plan', b.plan,
    'start_date', b.start_date, 'end_date', b.end_date, 'amount', b.amount, 'general_price', b.general_price, 'founding', b.founding,
    -- A deposit (part 68): the plan's price, when the rest is due, and what is still to pay now.
    'full_price', b.full_price, 'balance_due', b.balance_due,
    'balance_left', case when b.full_price is not null then (select o.balance_amount from public.subscription_overview o where o.id = b.subscription_id) end,
    'hold_until', b.hold_until, 'paid_at', b.paid_at, 'receipt_no', b.receipt_no, 'invoice_no', b.invoice_no,
    'member_code', (select m.member_code from public.members m where m.id = b.member_id),
    'payment_ref', b.rzp_payment_id, 'method', b.rzp_method, 'created_at', b.created_at,
    -- Who signs the receipt: the team member whose link or QR the client came through, else "Website Enrolled".
    'signed_by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website Enrolled'),
    -- Whether the receipt has gone out on WhatsApp and by email, and whether those are connected at all.
    'sent', jsonb_build_object(
      'whatsapp', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'whatsapp'
                     and m.dedupe_key = 'bill:' || b.subscription_id order by m.created_at desc limit 1),
      'email', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'email'
                  and m.dedupe_key = 'online:' || b.id order by m.created_at desc limit 1)),
    'channels', app.channel_state(b.studio_id),
    -- The client's app login: made when they paid; the receipt asks them to choose a password (for 30 days).
    'login', case when b.status = 'paid' and b.member_id is not null
      then app.login_state(b.member_id) || jsonb_build_object('can_set', b.paid_at > now() - interval '30 days') end,
    'studio', jsonb_build_object('name', st.name, 'branch', st.branch_name,
      'address', concat_ws(', ', nullif(st.street1, ''), nullif(st.street2, ''), nullif(st.locality, ''), nullif(st.city, ''), nullif(st.state, ''), nullif(st.pincode, '')),
      'phone', coalesce(nullif(st.settings->'website'->>'phone', ''), st.mobile), 'email', st.email, 'gstin', st.settings->'gst'->>'number'))
  from public.online_bookings b join public.studios st on st.id = b.studio_id
  where b.token = p_token and length(p_token) >= 24;
$$;

create or replace function app.receipt_email_html(p_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare b public.online_bookings; v_url text; v_rows text := ''; r text[];
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null then return null; end if;
  v_url := (app.app_links(b.studio_id)->>'site') || '/booking/receipt/' || b.token;
  foreach r slice 1 in array array[
      array['Receipt', coalesce(b.receipt_no, '-')],
      array[case when b.full_price is not null then 'Deposit' else 'Paid' end, 'Rs. ' || to_char(round(b.amount), 'FM99,99,99,999') || coalesce(' by ' || nullif(upper(b.rzp_method), ''), ' online')],
      array['Balance', case when b.full_price is not null then 'Rs. ' || to_char(round(b.full_price - b.amount), 'FM99,99,99,999') || ' due by ' || to_char(b.balance_due, 'FMDy, FMDD Mon YYYY') end],
      array['Plan', b.program_name || ' · ' || b.term_label],
      array['Time', b.slot_text],
      array['Starts', to_char(b.start_date, 'FMDy, FMDD Mon YYYY')],
      array['Ends', to_char(b.end_date, 'FMDD Mon YYYY')],
      array['Signed by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website Enrolled')]] loop
    continue when r[2] is null;
    v_rows := v_rows || '<tr><td style="padding:9px 12px 9px 0;color:#5A607A;font-size:14px;width:84px;vertical-align:top;border-bottom:1px solid #E3E6EF">'
      || app.html_escape(r[1]) || '</td><td style="padding:9px 0;font-size:15px;font-weight:bold;border-bottom:1px solid #E3E6EF">' || app.html_escape(r[2]) || '</td></tr>';
  end loop;
  return app.email_html(b.studio_id, case when b.full_price is not null then 'Deposit received. Your seat is held, ' else 'Payment received. Welcome, ' end || split_part(b.name, ' ', 1) || '!',
    '<p style="margin:0 0 18px;font-size:15px;line-height:1.6">Thank you for joining. Here is your receipt. We will call you to confirm your first session; please arrive 10 minutes early on your start date.</p>'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' || v_rows || '</table>'
    || case when app.mobile_login(b.member_id) then
         '<p style="margin:18px 0 0;font-size:15px;line-height:1.6">Your Shaan Fitness app account is ready. Open your receipt and '
         || 'create your password, then sign in with your mobile number to see your plan, receipts and purchase history.</p>' else '' end
    || app.app_links_html(b.studio_id),
    'View and download your receipt', v_url);
end $$;

create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.full_price, b.balance_due,
      case when b.full_price is not null then (select o.balance_amount from public.subscription_overview o where o.id = b.subscription_id) end as balance_left,
      b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, b.fail_count, b.failed_at, b.pay_later_at, m.member_code, m.enquiry_code, app.source_name(b.source) as source, b.source as source_detail,
      (select s.restricted from public.online_slots s where s.id = b.slot_id) as restricted,
      (select coalesce(jsonb_agg(jsonb_build_object('channel', x.channel, 'status', x.status, 'error', x.error, 'at', coalesce(x.sent_at, x.created_at))
                                 order by x.created_at), '[]'::jsonb)
       from public.messages x where b.member_id is not null and x.member_id = b.member_id and x.source in ('bill', 'enquiry')
         and x.created_at >= b.created_at - interval '1 minute' and x.created_at <= coalesce(b.paid_at, b.lead_at, b.created_at) + interval '1 hour') as messages
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;

-- To start with: Advanced Training, 4 weeks, ₹2,000 now and the rest by Mon 4 Jan 2027, for January starts.
do $$ begin
  update public.studios st set settings = jsonb_set(coalesce(st.settings, '{}'::jsonb), '{booking}',
    coalesce(st.settings->'booking', '{}'::jsonb) || jsonb_build_object('deposits', jsonb_build_array(jsonb_build_object(
      'program', 'advanced', 'term', '4w', 'amount', 2000, 'due', '2027-01-04', 'from', '2027-01-01', 'to', '2027-01-31', 'active', true))))
  where not coalesce(st.settings->'booking' ? 'deposits', false);
end $$;
