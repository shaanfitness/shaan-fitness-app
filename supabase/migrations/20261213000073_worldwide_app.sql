-- Part 59: the Shaan Fitness app for anyone, anywhere (owner, 13 Dec 2026).
-- * Anyone can make a free account at www.shaanfitness.com/join with an email and a password: no gym membership. They
--   are "app members": the free level (Basic) of workouts, plans and the library, the community, and chat with the team.
-- * App Premium (part 52) is a monthly or yearly plan priced by where they live. Countries sit in price tiers the owner
--   edits (App Premium page); India keeps the App Premium lengths and rupee prices already set. Elsewhere it's charged in
--   the tier's currency (US dollars to start) through the gym's Razorpay, which needs international payments switched on.
-- * Where they live comes from their connection (Cloudflare tells the website the country) when they sign up, and stays
--   with the account: a later trip doesn't change their price. It's kept in members.app_country (a two-letter code);
--   members.country stays the address's country as the desk types it ("India").

alter table public.members drop constraint if exists members_country_check;
alter table public.members add column if not exists app_country text;
alter table public.members drop constraint if exists members_app_country_check;
alter table public.members add constraint members_app_country_check check (app_country is null or app_country ~ '^[A-Z]{2}$');
alter table public.members add column if not exists app_only boolean not null default false;
create index if not exists members_app_only_idx on public.members (studio_id, created_at desc) where app_only;

alter table public.app_premium add column if not exists currency text not null default 'INR';
alter table public.app_premium add column if not exists region text;
alter table public.app_premium add column if not exists country text;

alter table app.client_logins drop constraint if exists client_logins_made_by_check;
alter table app.client_logins add constraint client_logins_made_by_check check (made_by in ('booking', 'desk', 'signup'));

-- The price tiers to start with: high-income countries, middle-income countries, and the rest of the world, in US dollars.
create or replace function app.default_premium_regions()
returns jsonb language sql immutable as $$
  select '[
    {"code": "high", "name": "High-income countries", "currency": "USD", "month": 9.99, "year": 59.99,
     "countries": ["US", "CA", "GB", "IE", "AU", "NZ", "SG", "HK", "JP", "KR", "TW", "AE", "SA", "QA", "KW", "BH", "OM", "IL", "CH", "NO", "IS",
                   "SE", "DK", "FI", "DE", "AT", "NL", "BE", "LU", "FR", "IT", "ES", "PT", "MC", "LI", "AD", "SM", "BN"]},
    {"code": "mid", "name": "Middle-income countries", "currency": "USD", "month": 4.99, "year": 29.99,
     "countries": ["MY", "TH", "CN", "BR", "MX", "AR", "CL", "UY", "CO", "PE", "CR", "PA", "DO", "TR", "ZA", "RU", "KZ", "PL", "CZ", "SK", "HU",
                   "RO", "BG", "HR", "SI", "RS", "EE", "LV", "LT", "GR", "CY", "MT", "MU", "MV", "BW", "NA", "GA", "AZ", "GE", "AM", "SC"]},
    {"code": "rest", "name": "Rest of the world", "currency": "USD", "month": 2.99, "year": 17.99, "countries": ["*"]}
  ]'::jsonb;
$$;

-- Currencies a tier can use (all with paise / cents, as Razorpay charges them).
create or replace function app.premium_currency_ok(p text)
returns boolean language sql immutable as $$
  select p = any (array['INR', 'USD', 'EUR', 'GBP', 'AED', 'SAR', 'QAR', 'SGD', 'AUD', 'CAD', 'NZD', 'MYR', 'HKD', 'CHF']);
$$;

create or replace function app.premium_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'enabled', coalesce((s.settings->'premium'->>'enabled')::boolean, true),
    'worldwide', coalesce((s.settings->'premium'->>'worldwide')::boolean, true),
    'terms', coalesce(s.settings->'premium'->'terms', '[
      {"code": "1m", "label": "1 month", "days": 30, "price": 499},
      {"code": "3m", "label": "3 months", "days": 90, "price": 1299},
      {"code": "12m", "label": "12 months", "days": 365, "price": 3999}]'::jsonb),
    'regions', coalesce(s.settings->'premium'->'regions', app.default_premium_regions()),
    'saved', s.settings->'premium' is not null)
  from public.studios s where s.id = p_studio;
$$;

-- What App Premium costs where someone lives: India (or unknown: the gym's own clients) in rupees with the gym's lengths;
-- elsewhere their tier's monthly and yearly price, in its currency.
create or replace function app.premium_offer(p_studio uuid, p_country text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb := app.premium_settings(p_studio); c text := upper(coalesce(nullif(trim(p_country), ''), 'IN')); reg jsonb;
begin
  if c !~ '^[A-Z]{2}$' then c := 'IN'; end if;
  if c = 'IN' then
    return jsonb_build_object('region', 'in', 'name', 'India', 'currency', 'INR', 'country', c, 'terms', cfg->'terms');
  end if;
  select r into reg from jsonb_array_elements(cfg->'regions') r where coalesce(r->'countries', '[]'::jsonb) ? c limit 1;
  if reg is null then select r into reg from jsonb_array_elements(cfg->'regions') r where coalesce(r->'countries', '[]'::jsonb) ? '*' limit 1; end if;
  if reg is null then select r into reg from jsonb_array_elements(cfg->'regions') with ordinality x(r, o) order by o desc limit 1; end if;
  if reg is null then
    return jsonb_build_object('region', 'in', 'name', 'India', 'currency', 'INR', 'country', c, 'terms', cfg->'terms');
  end if;
  return jsonb_build_object('region', reg->>'code', 'name', reg->>'name', 'currency', reg->>'currency', 'country', c,
    'terms', (select coalesce(jsonb_agg(t order by (t->>'days')::int), '[]'::jsonb) from (
       select jsonb_build_object('code', '1m', 'label', '1 month', 'days', 30, 'price', (reg->>'month')::numeric) t where coalesce((reg->>'month')::numeric, 0) > 0
       union all
       select jsonb_build_object('code', '12m', 'label', '12 months', 'days', 365, 'price', (reg->>'year')::numeric) where coalesce((reg->>'year')::numeric, 0) > 0) x));
end $$;
revoke all on function app.premium_offer(uuid, text) from public, anon, authenticated;

-- The website's join page: whether sign-up is open and what Premium costs for this country.
create or replace function public.app_offer(p_slug text default null, p_country text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return null; end if;
  cfg := app.premium_settings(v_studio);
  return jsonb_build_object('open', (cfg->>'worldwide')::boolean, 'premium', (cfg->>'enabled')::boolean,
    'offer', app.premium_offer(v_studio, p_country), 'name', (select s.name from public.studios s where s.id = v_studio));
end $$;
revoke all on function public.app_offer(text, text) from public;
grant execute on function public.app_offer(text, text) to anon, authenticated;

-- A free account: an app member with an email login and their password. Nothing is sent; they sign in at once.
create or replace function public.app_signup(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'slug'); cfg jsonb; v_email text := lower(trim(coalesce(p->>'email', '')));
  v_first text := left(trim(coalesce(p->>'first_name', '')), 60); v_last text := nullif(left(trim(coalesce(p->>'last_name', '')), 60), '');
  v_country text := upper(nullif(trim(coalesce(p->>'country', '')), '')); v_member uuid; v_user uuid;
begin
  if v_studio is null then raise exception 'This page isn''t available.'; end if;
  cfg := app.premium_settings(v_studio);
  if not (cfg->>'worldwide')::boolean then raise exception 'Sign-up isn''t open right now.'; end if;
  if v_first = '' then raise exception 'Enter your first name.'; end if;
  if length(v_email) > 200 or v_email !~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' then raise exception 'Enter a valid email address.'; end if;
  perform app.check_password(p->>'password');
  if v_country is not null and v_country !~ '^[A-Z]{2}$' then v_country := null; end if;
  if (select count(*) from public.members m where m.studio_id = v_studio and m.app_only and m.created_at > now() - interval '1 hour') >= 300 then
    raise exception 'Many people are signing up right now. Try again in a few minutes.';
  end if;
  if exists (select 1 from auth.users u where lower(u.email) = v_email) then
    raise exception 'This email already has an account. Sign in, or use Forgot password.';
  end if;
  insert into public.members (studio_id, kind, first_name, last_name, email, phone_withheld, app_country, app_only)
  values (v_studio, 'member', v_first, v_last, v_email, true, coalesce(v_country, 'IN'), true) returning id into v_member;
  v_user := app.make_auth_user(v_email, trim(v_first || ' ' || coalesce(v_last, '')), null);
  update public.members set user_id = v_user where id = v_member;
  insert into app.client_logins (user_id, studio_id, member_id, login_email, made_by) values (v_user, v_studio, v_member, v_email, 'signup')
  on conflict (user_id) do update set member_id = excluded.member_id;
  perform app.set_login_password(v_user, p->>'password');
  return jsonb_build_object('ok', true, 'email', v_email);
end $$;
revoke all on function public.app_signup(jsonb) from public;
grant execute on function public.app_signup(jsonb) to anon, authenticated;

-- The member's level and App Premium at their price (their country's tier), with whether they're an app member.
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

-- Paying: the price and currency of the member's tier.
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
  x := app.razorpay(m.studio_id, 'POST', '/orders', jsonb_build_object('amount', round(r.amount * 100)::bigint, 'currency', r.currency,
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
    'amount', round(r.amount * 100)::bigint, 'currency', r.currency, 'name', st.name, 'description', 'App Premium · ' || r.term_label,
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
    x := app.razorpay(r.studio_id, 'POST', '/payments/' || r.rzp_payment_id || '/capture', jsonb_build_object('amount', round(r.amount * 100)::bigint, 'currency', r.currency));
  end if;
  if x->'body'->>'status' = 'captured' then
    update public.app_premium set captured_at = now(), rzp_method = coalesce(rzp_method, x->'body'->>'method') where id = r.id;
  else
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->'body'->>'status', x->>'status', 'no answer'), 300) where id = r.id;
  end if;
end $$;

-- The owner's settings: India's lengths, the price tiers by country, and whether anyone can sign up.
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
    v_regions := '[]'::jsonb;
    for g in select * from jsonb_array_elements(p->'regions') limit 12 loop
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

-- The dashboard: settings, app members by country, and the last Premiums sold or given (with their currency).
create or replace function public.premium_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Staff only'; end if;
  return app.premium_settings(p_studio) || jsonb_build_object('pay', app.pay_ready(p_studio),
    'active', (select count(distinct x.member_id) from public.app_premium x where x.studio_id = p_studio and x.status = 'paid' and x.ends_on >= app.today(p_studio) and x.starts_on <= app.today(p_studio)),
    'app_members', (select count(*) from public.members m where m.studio_id = p_studio and m.app_only and m.deleted_at is null),
    'app_members_week', (select count(*) from public.members m where m.studio_id = p_studio and m.app_only and m.deleted_at is null and m.created_at > now() - interval '7 days'),
    'countries', coalesce((select jsonb_agg(jsonb_build_object('country', c, 'members', n) order by n desc, c) from (
       select coalesce(m.app_country, 'IN') c, count(*) n from public.members m where m.studio_id = p_studio and m.app_only and m.deleted_at is null group by 1 order by 2 desc limit 20) q), '[]'::jsonb),
    'rows', coalesce((select jsonb_agg(z) from (
      select jsonb_build_object('id', x.id, 'member_id', x.member_id, 'name', m.full_name, 'code', m.member_code, 'label', x.term_label, 'amount', x.amount, 'currency', x.currency,
        'country', x.country, 'status', x.status, 'method', x.method, 'starts', x.starts_on, 'ends', x.ends_on, 'created_at', x.created_at, 'payment', x.rzp_payment_id,
        'error', x.last_error, 'by', (select s.full_name from public.staff s where s.id = x.created_by)) as z
      from public.app_premium x join public.members m on m.id = x.member_id
      where x.studio_id = p_studio and (x.status = 'paid' or x.created_at > now() - interval '7 days') order by x.created_at desc limit 200) q), '[]'::jsonb));
end $$;
revoke all on function public.premium_admin(uuid) from public, anon;
grant execute on function public.premium_admin(uuid) to authenticated;
