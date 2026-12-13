-- Part 60: the 66-Day Hybrid Challenge, free in the app, and App Premium priced country by country (owner, 13 Dec 2026).
-- * The challenge is the 66-day program Sabir supplied (the days themselves are in the app: src/data/challenge-66.json). Every client
--   can start it for free: the days they've done, the three daily habits and their maxes (for the kg of every %) are kept
--   here. The team sees who started, who's active and who finished.
-- * App Premium's starting prices become the owner's list, one price per country in its own currency: US $5.99 / $49.99,
--   UK £4.99 / £39.99, UAE, Saudi Arabia and Qatar 19.99 / 149, Kuwait KWD 1.49 / 11.99, Australia A$8.99 / A$69.99, Canada
--   and Singapore 7.99 / 59.99, Malaysia RM12.90 / RM99.90. Other high-income countries pay the US price; middle-income
--   countries $2.99 / $22.99; the rest $1.99 / $14.99. India keeps the App Premium lengths in rupees. Tiers the owner
--   already changed are kept; the earlier starting tiers, if saved unchanged, give way to these.
-- * Kuwaiti dinars (and Bahraini and Omani) have three decimals: Razorpay is asked for fils (×1000), not ×100.

-- Amounts as Razorpay counts them: paise or cents (×100), or fils for the three-decimal dinars (×1000, last digit 0).
create or replace function app.money_minor(p_amount numeric, p_currency text)
returns bigint language sql immutable as $$
  select case when upper(coalesce(p_currency, 'INR')) in ('KWD', 'BHD', 'OMR') then (round(p_amount, 2) * 1000)::bigint
              else round(p_amount * 100)::bigint end;
$$;

create or replace function app.premium_currency_ok(p text)
returns boolean language sql immutable as $$
  select p = any (array['INR', 'USD', 'EUR', 'GBP', 'AED', 'SAR', 'QAR', 'KWD', 'BHD', 'OMR', 'SGD', 'AUD', 'CAD', 'NZD', 'MYR', 'HKD', 'CHF']);
$$;

-- The starting prices, country by country.
create or replace function app.default_premium_regions()
returns jsonb language sql immutable as $$
  select '[
    {"code": "us", "name": "United States", "currency": "USD", "month": 5.99, "year": 49.99, "countries": ["US"]},
    {"code": "gb", "name": "United Kingdom", "currency": "GBP", "month": 4.99, "year": 39.99, "countries": ["GB"]},
    {"code": "ae", "name": "United Arab Emirates", "currency": "AED", "month": 19.99, "year": 149, "countries": ["AE"]},
    {"code": "sa", "name": "Saudi Arabia", "currency": "SAR", "month": 19.99, "year": 149, "countries": ["SA"]},
    {"code": "qa", "name": "Qatar", "currency": "QAR", "month": 19.99, "year": 149, "countries": ["QA"]},
    {"code": "kw", "name": "Kuwait", "currency": "KWD", "month": 1.49, "year": 11.99, "countries": ["KW"]},
    {"code": "au", "name": "Australia", "currency": "AUD", "month": 8.99, "year": 69.99, "countries": ["AU"]},
    {"code": "ca", "name": "Canada", "currency": "CAD", "month": 7.99, "year": 59.99, "countries": ["CA"]},
    {"code": "sg", "name": "Singapore", "currency": "SGD", "month": 7.99, "year": 59.99, "countries": ["SG"]},
    {"code": "my", "name": "Malaysia", "currency": "MYR", "month": 12.90, "year": 99.90, "countries": ["MY"]},
    {"code": "high", "name": "Other high-income countries", "currency": "USD", "month": 5.99, "year": 49.99,
     "countries": ["IE", "NZ", "HK", "JP", "KR", "TW", "BH", "OM", "IL", "CH", "NO", "IS", "SE", "DK", "FI", "DE", "AT", "NL", "BE", "LU",
                   "FR", "IT", "ES", "PT", "MC", "LI", "AD", "SM", "BN"]},
    {"code": "mid", "name": "Middle-income countries", "currency": "USD", "month": 2.99, "year": 22.99,
     "countries": ["TH", "CN", "BR", "MX", "AR", "CL", "UY", "CO", "PE", "CR", "PA", "DO", "TR", "ZA", "RU", "KZ", "PL", "CZ", "SK", "HU",
                   "RO", "BG", "HR", "SI", "RS", "EE", "LV", "LT", "GR", "CY", "MT", "MU", "MV", "BW", "NA", "GA", "AZ", "GE", "AM", "SC"]},
    {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 1.99, "year": 14.99, "countries": ["*"]}
  ]'::jsonb;
$$;

-- The tiers as a comparable shape (countries sorted), to tell the old starting tiers from the owner's own.
create or replace function app.premium_regions_norm(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_agg(jsonb_build_object('code', r->>'code', 'name', r->>'name', 'currency', r->>'currency',
    'month', (r->>'month')::numeric, 'year', (r->>'year')::numeric,
    'countries', (select coalesce(jsonb_agg(c order by c), '[]'::jsonb) from jsonb_array_elements_text(coalesce(r->'countries', '[]'::jsonb)) c)) order by o), '[]'::jsonb)
  from jsonb_array_elements(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) with ordinality x(r, o);
$$;

do $$
declare v_old jsonb := '[
    {"code": "high", "name": "High-income countries", "currency": "USD", "month": 9.99, "year": 59.99,
     "countries": ["US", "CA", "GB", "IE", "AU", "NZ", "SG", "HK", "JP", "KR", "TW", "AE", "SA", "QA", "KW", "BH", "OM", "IL", "CH", "NO", "IS",
                   "SE", "DK", "FI", "DE", "AT", "NL", "BE", "LU", "FR", "IT", "ES", "PT", "MC", "LI", "AD", "SM", "BN"]},
    {"code": "mid", "name": "Middle-income countries", "currency": "USD", "month": 4.99, "year": 29.99,
     "countries": ["MY", "TH", "CN", "BR", "MX", "AR", "CL", "UY", "CO", "PE", "CR", "PA", "DO", "TR", "ZA", "RU", "KZ", "PL", "CZ", "SK", "HU",
                   "RO", "BG", "HR", "SI", "RS", "EE", "LV", "LT", "GR", "CY", "MT", "MU", "MV", "BW", "NA", "GA", "AZ", "GE", "AM", "SC"]},
    {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 2.99, "year": 17.99, "countries": ["*"]}
  ]'::jsonb;
begin
  update public.studios set settings = settings #- '{premium,regions}'
  where settings->'premium'->'regions' is not null
    and app.premium_regions_norm(settings->'premium'->'regions') = app.premium_regions_norm(v_old);
end $$;

-- Checkout: the order in the right minor units.
create or replace function public.premium_start(p_term text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; offer jsonb; t jsonb; r public.app_premium; x jsonb; st public.studios;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  cfg := app.premium_settings(m.studio_id);
  if not (cfg->>'enabled')::boolean then raise exception 'App Premium isn''t on sale right now. Ask the front desk.'; end if;
  offer := app.premium_offer(m.studio_id, m.app_country);
  select e into t from jsonb_array_elements(offer->'terms') e where e->>'code' = p_term;
  if t is null or coalesce(nullif(t->>'price', '')::numeric, 0) <= 0 then raise exception 'Choose a length of App Premium'; end if;
  if not app.pay_ready(m.studio_id) then raise exception 'Online payment isn''t set up yet. Ask the front desk to give you App Premium.'; end if;
  if (select count(*) from public.app_premium where member_id = m.id and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many tries. Try again in an hour or ask the front desk.';
  end if;
  insert into public.app_premium (studio_id, member_id, term_code, term_label, days, amount, currency, region, country)
  values (m.studio_id, m.id, t->>'code', left(t->>'label', 40), (t->>'days')::int, (t->>'price')::numeric, offer->>'currency', offer->>'region', offer->>'country')
  returning * into r;
  x := app.razorpay(m.studio_id, 'POST', '/orders', jsonb_build_object('amount', app.money_minor(r.amount, r.currency), 'currency', r.currency,
         'receipt', 'PRM-' || left(replace(r.id::text, '-', ''), 12), 'notes', jsonb_build_object('premium', r.id, 'member', m.member_code, 'country', r.country)));
  if coalesce((x->>'status')::int, 0) not between 200 and 299 or x->'body'->>'id' is null then
    update public.app_premium set status = 'cancelled', last_error = left(coalesce(x->'body'->'error'->>'description', x->>'error', 'Razorpay ' || coalesce(x->>'status', 'no answer')), 300) where id = r.id;
    -- Razorpay without international payments: no error (that would undo this), a message, and the gym told once a day.
    if r.currency <> 'INR' and coalesce(x->'body'->'error'->>'description', '') ~* 'currency|international' then
      if not exists (select 1 from public.staff_alerts a where a.studio_id = m.studio_id and a.title like 'App Premium: international payment%' and a.created_at > now() - interval '1 day') then
        perform app.add_alert(m.studio_id, 'plan', m.id, 'App Premium: international payment not switched on',
          'A member in ' || coalesce(r.country, '?') || ' tried to pay ' || r.currency || ' ' || r.amount || '. Switch on international payments in Razorpay.', '/premium', r.id);
      end if;
      return jsonb_build_object('mode', 'unavailable', 'message', 'Payment from your country isn''t switched on yet. The gym has been told; try again in a day or two.');
    end if;
    raise exception 'Payment did not start: %', coalesce(x->'body'->'error'->>'description', 'Razorpay could not be reached. Try again in a minute.');
  end if;
  update public.app_premium set rzp_order_id = x->'body'->>'id' where id = r.id returning * into r;
  select * into st from public.studios where id = m.studio_id;
  return jsonb_build_object('mode', 'pay', 'token', r.id, 'key', app.booking_settings(m.studio_id)->>'key_id', 'order_id', r.rzp_order_id,
    'amount', app.money_minor(r.amount, r.currency), 'currency', r.currency, 'name', st.name, 'description', 'App Premium · ' || r.term_label,
    'prefill', jsonb_build_object('name', m.full_name, 'email', coalesce(m.email, ''), 'contact', case when coalesce(m.phone, '') <> '' then '+91' || m.phone else '' end));
end $$;
revoke all on function public.premium_start(text) from public, anon;
grant execute on function public.premium_start(text) to authenticated;

create or replace function app.premium_capture(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; x jsonb;
begin
  select * into r from public.app_premium where id = p_id;
  if r.id is null or r.status <> 'paid' or r.captured_at is not null or r.rzp_payment_id is null then return; end if;
  update public.app_premium set last_checked_at = now() where id = r.id;
  x := app.razorpay(r.studio_id, 'GET', '/payments/' || r.rzp_payment_id);
  if x->'body'->>'status' = 'authorized' then
    x := app.razorpay(r.studio_id, 'POST', '/payments/' || r.rzp_payment_id || '/capture', jsonb_build_object('amount', app.money_minor(r.amount, r.currency), 'currency', r.currency));
  end if;
  if x->'body'->>'status' = 'captured' then
    update public.app_premium set captured_at = now(), rzp_method = coalesce(rzp_method, x->'body'->>'method') where id = r.id;
  else
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->'body'->>'status', x->>'status', 'no answer'), 300) where id = r.id;
  end if;
end $$;

create or replace function app.premium_poll(p_id uuid, p_via text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; x jsonb; it jsonb;
begin
  select * into r from public.app_premium where id = p_id;
  if r.id is null or r.status <> 'pending' or r.rzp_order_id is null then return r.status; end if;
  update public.app_premium set last_checked_at = now() where id = r.id;
  x := app.razorpay(r.studio_id, 'GET', '/orders/' || r.rzp_order_id || '/payments');
  if coalesce((x->>'status')::int, 0) not between 200 and 299 then
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->>'status'), 300) where id = r.id;
    return r.status;
  end if;
  for it in select * from jsonb_array_elements(coalesce(x->'body'->'items', '[]'::jsonb)) loop
    if it->>'status' in ('captured', 'authorized') and (it->>'amount')::bigint = app.money_minor(r.amount, r.currency) then
      perform app.premium_paid(r.id, it->>'id', p_via, it->>'method');
      perform app.premium_capture(r.id);
      return 'paid';
    end if;
  end loop;
  return r.status;
end $$;

-- Razorpay's webhook: bookings as before; App Premium orders compared in their own minor units.
create or replace function public.razorpay_webhook(p_body text, p_signature text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare j jsonb; v_order text; v_pay jsonb; b public.online_bookings; v_secret text; r public.app_premium;
begin
  begin j := p_body::jsonb; exception when others then return 'ignored'; end;
  v_pay := j#>'{payload,payment,entity}';
  v_order := coalesce(v_pay->>'order_id', j#>>'{payload,order,entity,id}');
  if v_order is null then return 'ignored'; end if;
  select * into b from public.online_bookings where rzp_order_id = v_order;
  if b.id is null then
    select * into r from public.app_premium where rzp_order_id = v_order;
    if r.id is null then return 'ignored'; end if;
    select value into v_secret from public.studio_secrets where studio_id = r.studio_id and key = 'razorpay_webhook_secret';
    if v_secret is null or app.hmac_hex(p_body, v_secret) <> lower(coalesce(p_signature, '')) then return 'bad signature'; end if;
    if j->>'event' in ('payment.captured', 'payment.authorized', 'order.paid') and v_pay->>'id' is not null then
      if (v_pay->>'amount')::bigint <> app.money_minor(r.amount, r.currency) then
        update public.app_premium set last_error = 'Razorpay sent a payment of a different amount: ' || (v_pay->>'id') where id = r.id;
        return 'amount differs';
      end if;
      perform app.premium_paid(r.id, v_pay->>'id', 'webhook', v_pay->>'method');
      if j->>'event' in ('payment.captured', 'order.paid') or v_pay->>'status' = 'captured' then
        update public.app_premium set captured_at = coalesce(captured_at, now()) where id = r.id;
      else
        begin perform app.premium_capture(r.id); exception when others then null; end;
      end if;
    end if;
    return 'ok';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = b.studio_id and key = 'razorpay_webhook_secret';
  if v_secret is null or app.hmac_hex(p_body, v_secret) <> lower(coalesce(p_signature, '')) then return 'bad signature'; end if;
  if j->>'event' in ('payment.captured', 'payment.authorized', 'order.paid') and v_pay->>'id' is not null then
    if (v_pay->>'amount')::bigint <> round(b.amount * 100)::bigint then
      update public.online_bookings set last_error = 'Razorpay sent a payment of a different amount: ' || (v_pay->>'id') where id = b.id;
      return 'amount differs';
    end if;
    b := app.booking_finalize(b.id, v_pay->>'id', null, 'webhook', v_pay->>'method');
    if j->>'event' in ('payment.captured', 'order.paid') or v_pay->>'status' = 'captured' then
      update public.online_bookings set captured_at = coalesce(captured_at, now()), rzp_method = coalesce(rzp_method, v_pay->>'method') where id = b.id;
    end if;
  elsif j->>'event' = 'payment.failed' and b.status = 'held' then
    update public.online_bookings set last_error = left('Payment failed: ' || coalesce(v_pay->>'error_description', 'no reason given'), 300) where id = b.id;
  end if;
  return 'ok';
end $$;

-- The owner's settings: now up to 40 price tiers (one per country fits).
create or replace function public.premium_settings_save(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_terms jsonb := '[]'::jsonb; t jsonb; cur jsonb; v_regions jsonb; g jsonb; v_codes text[] := '{}'; v_seen text[] := '{}'; c text; v_rest boolean := false;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can set App Premium'; end if;
  cur := app.premium_settings(p_studio);
  for t in select * from jsonb_array_elements(case when jsonb_typeof(p->'terms') = 'array' then p->'terms' else cur->'terms' end) limit 6 loop
    if coalesce(t->>'code', '') !~ '^[a-z0-9]{1,6}$' or length(trim(coalesce(t->>'label', ''))) not between 1 and 40
       or coalesce(t->>'days', '') !~ '^\d{1,3}$' or (t->>'days')::int not between 1 and 800
       or coalesce(t->>'price', '') !~ '^\d{1,6}(\.\d{1,2})?$' or (t->>'price')::numeric > 100000 then
      raise exception 'Each length needs a short code, a name, 1–800 days and a price';
    end if;
    v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', t->>'code', 'label', trim(t->>'label'), 'days', (t->>'days')::int, 'price', (t->>'price')::numeric));
  end loop;
  if jsonb_array_length(v_terms) = 0 then raise exception 'Add at least one length'; end if;
  if jsonb_typeof(p->'regions') = 'array' then
    if jsonb_array_length(p->'regions') > 40 then raise exception 'Keep to 40 price tiers'; end if;
    v_regions := '[]'::jsonb;
    for g in select * from jsonb_array_elements(p->'regions') loop
      if coalesce(g->>'code', '') !~ '^[a-z0-9]{1,12}$' or g->>'code' = any (v_codes) or length(trim(coalesce(g->>'name', ''))) not between 1 and 60 then
        raise exception 'Each price tier needs its own short code and a name';
      end if;
      if not app.premium_currency_ok(coalesce(g->>'currency', '')) then raise exception '% isn''t a currency the app can charge in', coalesce(g->>'currency', 'That'); end if;
      if coalesce(g->>'month', '') !~ '^\d{1,6}(\.\d{1,2})?$' or coalesce(g->>'year', '') !~ '^\d{1,6}(\.\d{1,2})?$' then
        raise exception 'Give % a monthly and a yearly price', trim(g->>'name');
      end if;
      for c in select upper(trim(x)) from jsonb_array_elements_text(case when jsonb_typeof(g->'countries') = 'array' then g->'countries' else '[]'::jsonb end) x loop
        if c = '*' then v_rest := true; continue; end if;
        if c !~ '^[A-Z]{2}$' then raise exception '% isn''t a two-letter country code', c; end if;
        if c = 'IN' then raise exception 'India uses the lengths above, not a tier'; end if;
        if c = any (v_seen) then raise exception '% is in two tiers', c; end if;
        v_seen := v_seen || c;
      end loop;
      v_codes := v_codes || (g->>'code');
      v_regions := v_regions || jsonb_build_array(jsonb_build_object('code', g->>'code', 'name', trim(g->>'name'), 'currency', g->>'currency',
        'month', (g->>'month')::numeric, 'year', (g->>'year')::numeric,
        'countries', (select coalesce(jsonb_agg(distinct upper(trim(x))), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(g->'countries') = 'array' then g->'countries' else '[]'::jsonb end) x where trim(x) <> '')));
    end loop;
    if jsonb_array_length(v_regions) = 0 then raise exception 'Keep at least one price tier'; end if;
    if not v_rest then raise exception 'Put * in one tier''s countries, for every country not listed'; end if;
  else
    v_regions := cur->'regions';
  end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{premium}',
    jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, (cur->>'enabled')::boolean), 'worldwide', coalesce((p->>'worldwide')::boolean, (cur->>'worldwide')::boolean),
      'terms', v_terms, 'regions', v_regions)) where id = p_studio;
  return public.premium_admin(p_studio);
end $$;
revoke all on function public.premium_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.premium_settings_save(uuid, jsonb) to authenticated;

-- The 66-Day Hybrid Challenge -------------------------------------------------------------------------------------------------
create table if not exists public.challenge_runs (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  code text not null check (code ~ '^[a-z0-9_]{2,30}$'),
  started_on date not null,
  done jsonb not null default '{}'::jsonb,          -- {"1": "2026-12-13T07:10:00+05:30", ...}
  habits jsonb not null default '{}'::jsonb,        -- {"2026-12-13": ["walk", "cold_shower"], ...}
  maxes jsonb not null default '{}'::jsonb,         -- {"squat": 100, "snatch": 60, "clean": 80, "squat_retest": 110}
  days_done int not null default 0,
  last_done_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (member_id, code)
);
create index if not exists challenge_runs_studio_idx on public.challenge_runs (studio_id, code, last_done_at desc);
alter table public.challenge_runs enable row level security;
revoke all on public.challenge_runs from anon, authenticated;

-- What each challenge has: its days and daily habits.
create or replace function app.challenge_info(p_code text)
returns jsonb language sql immutable as $$
  select case p_code when 'hybrid66' then '{"total": 66, "habits": ["no_processed", "walk", "cold_shower"], "maxes": ["squat", "snatch", "clean", "squat_retest"]}'::jsonb end;
$$;

create or replace function app.challenge_view(r public.challenge_runs)
returns jsonb language sql stable as $$
  select case when r.id is null then null else jsonb_build_object('code', r.code, 'started_on', r.started_on, 'done', r.done, 'habits', r.habits, 'maxes', r.maxes,
    'days_done', r.days_done, 'last_done_at', r.last_done_at, 'finished_at', r.finished_at,
    'next', (select min(d) from generate_series(1, (app.challenge_info(r.code)->>'total')::int) d where not r.done ? d::text)) end;
$$;

-- Their run, or null when they haven't started.
create or replace function public.my_challenge(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs;
begin
  if m.id is null or app.challenge_info(p_code) is null then return null; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code;
  return app.challenge_view(r);
end $$;

-- Start (or start again from Day 1: the days and habits clear, the maxes stay).
create or replace function public.my_challenge_start(p_code text, p_today date default null, p_again boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_day date := coalesce(p_today, current_date);
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if app.challenge_info(p_code) is null then raise exception 'There''s no such challenge'; end if;
  if v_day not between current_date - 1 and current_date + 1 then v_day := current_date; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code;
  if r.id is null then
    insert into public.challenge_runs (studio_id, member_id, code, started_on) values (m.studio_id, m.id, p_code, v_day) returning * into r;
  elsif p_again then
    update public.challenge_runs set started_on = v_day, done = '{}'::jsonb, habits = '{}'::jsonb, days_done = 0, last_done_at = null, finished_at = null, updated_at = now()
    where id = r.id returning * into r;
  end if;
  return app.challenge_view(r);
end $$;

-- A day done (or not done after all). The last one finishes the challenge.
create or replace function public.my_challenge_day(p_code text, p_day int, p_done boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_total int := (app.challenge_info(p_code)->>'total')::int; v_done jsonb;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  if p_day is null or p_day not between 1 and v_total then raise exception 'Choose a day from 1 to %', v_total; end if;
  v_done := case when p_done then r.done || jsonb_build_object(p_day::text, coalesce(r.done->>p_day::text, now()::text)) else r.done - p_day::text end;
  update public.challenge_runs set done = v_done, days_done = (select count(*) from jsonb_object_keys(v_done)),
    last_done_at = case when p_done then now() else last_done_at end,
    finished_at = case when (select count(*) from jsonb_object_keys(v_done)) >= v_total then coalesce(finished_at, now()) else null end,
    updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

-- A daily habit ticked or unticked, for their today (or the day before: time zones).
create or replace function public.my_challenge_habit(p_code text, p_date date, p_habit text, p_on boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs; v_key text; v_list jsonb;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if not coalesce(app.challenge_info(p_code)->'habits' ? p_habit, false) then raise exception 'There''s no such habit'; end if;
  if p_date is null or p_date not between current_date - 2 and current_date + 1 then raise exception 'Tick today''s habits'; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  v_key := p_date::text;
  v_list := coalesce(r.habits->v_key, '[]'::jsonb) - p_habit;
  if p_on then v_list := v_list || to_jsonb(p_habit); end if;
  update public.challenge_runs set habits = case when jsonb_array_length(v_list) = 0 then habits - v_key else habits || jsonb_build_object(v_key, v_list) end, updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

-- A 1-rep max (kg) for the loads: back squat, snatch, clean, and the back squat retest on Day 65. Null clears it.
create or replace function public.my_challenge_max(p_code text, p_lift text, p_kg numeric)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.challenge_runs;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  if not coalesce(app.challenge_info(p_code)->'maxes' ? p_lift, false) then raise exception 'There''s no such lift'; end if;
  if p_kg is not null and (p_kg < 1 or p_kg > 500) then raise exception 'Enter kilograms between 1 and 500'; end if;
  select * into r from public.challenge_runs where member_id = m.id and code = p_code for update;
  if r.id is null then raise exception 'Start the challenge first'; end if;
  update public.challenge_runs set maxes = case when p_kg is null then maxes - p_lift else maxes || jsonb_build_object(p_lift, trim_scale(round(p_kg, 1))) end, updated_at = now()
  where id = r.id returning * into r;
  return app.challenge_view(r);
end $$;

revoke all on function public.my_challenge(text), public.my_challenge_start(text, date, boolean), public.my_challenge_day(text, int, boolean),
  public.my_challenge_habit(text, date, text, boolean), public.my_challenge_max(text, text, numeric) from public, anon;
grant execute on function public.my_challenge(text), public.my_challenge_start(text, date, boolean), public.my_challenge_day(text, int, boolean),
  public.my_challenge_habit(text, date, text, boolean), public.my_challenge_max(text, text, numeric) to authenticated;
revoke all on function app.challenge_view(public.challenge_runs) from public, anon, authenticated;

-- The team: who started, who's active this week, who finished, and the latest runs.
create or replace function public.challenge_stats(p_studio uuid, p_code text default 'hybrid66')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Staff only'; end if;
  return jsonb_build_object(
    'started', (select count(*) from public.challenge_runs c where c.studio_id = p_studio and c.code = p_code),
    'active_week', (select count(*) from public.challenge_runs c where c.studio_id = p_studio and c.code = p_code and c.last_done_at > now() - interval '7 days'),
    'finished', (select count(*) from public.challenge_runs c where c.studio_id = p_studio and c.code = p_code and c.finished_at is not null),
    'app_members', (select count(*) from public.challenge_runs c join public.members m on m.id = c.member_id where c.studio_id = p_studio and c.code = p_code and m.app_only),
    'rows', coalesce((select jsonb_agg(z) from (
      select jsonb_build_object('member_id', c.member_id, 'name', m.full_name, 'code', m.member_code, 'app_only', m.app_only, 'country', coalesce(m.app_country, 'IN'),
        'started_on', c.started_on, 'days_done', c.days_done, 'last_done_at', c.last_done_at, 'finished_at', c.finished_at) z
      from public.challenge_runs c join public.members m on m.id = c.member_id
      where c.studio_id = p_studio and c.code = p_code and m.deleted_at is null
      order by coalesce(c.last_done_at, c.created_at) desc limit 100) q), '[]'::jsonb));
end $$;
revoke all on function public.challenge_stats(uuid, text) from public, anon;
grant execute on function public.challenge_stats(uuid, text) to authenticated;
