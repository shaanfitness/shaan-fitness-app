-- Shaan Fitness · part 52: App Premium as its own product, the old YDL plans off sale, and coach plans with more in them.
--
-- * App Premium is not coaching: the app itself plans more precisely around the client's body, health check and goals
--   (every training style and diet style, diets for their blood test and likes, the best recipes). The owner sets its
--   lengths and prices (Online booking › App Premium); clients buy it in the app with Razorpay, or the desk gives it
--   (cash, UPI, card or free). A new Premium starts when the current one ends.
-- * The plans exported from YDL go off sale and out of the app, once. The website's lengths (Advanced, Elite and VIP
--   Coaching for 4 and 12 weeks, Day Club …) become plans the desk can sell. The owner can turn any plan back on.
-- * Coaching in the app = a coaching plan (Advanced Training, Elite or VIP Coaching, personal training) or a plan from a coach.
-- * Coach plans carry more: the workout's weekly progression; the diet's recipes per meal, supplements, training-day and
--   rest-day targets and workout timing (kept as "extras" with the plan, shown to the client).

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. The old plans off sale (once per studio; the owner can turn plans back on and nothing here undoes that)
-- ---------------------------------------------------------------------------------------------------------------------
do $$
declare s record; prog jsonb; term jsonb;
begin
  for s in select id, settings from public.studios loop
    continue when coalesce(s.settings->'done'->>'plans_52', '') = 'yes';
    for prog in select * from jsonb_array_elements(coalesce(app.booking_settings(s.id)->'programs', '[]'::jsonb)) loop
      continue when coalesce(prog->>'active', 'true') = 'false';
      for term in select * from jsonb_array_elements(coalesce(prog->'terms', '[]'::jsonb)) loop
        continue when coalesce(term->>'sale', 'on') <> 'on' or coalesce(term->>'auto', 'false') = 'true' or coalesce(term->>'flexible', 'false') = 'true'
          or coalesce(nullif(term->>'price', ''), nullif(term->>'general_price', '')) is null;
        begin
          perform app.online_plan(s.id, prog, term);
        exception when others then raise notice 'Plan % % not made: %', prog->>'code', term->>'code', sqlerrm;
        end;
      end loop;
    end loop;
    update public.plans set active = false, show_in_app = false
    where studio_id = s.id and coalesce(plan_code, '') not like 'WEB-%' and (active or show_in_app);
    update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{done}', coalesce(settings->'done', '{}'::jsonb) || '{"plans_52": "yes"}') where id = s.id;
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. App Premium
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.app_premium (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  term_code text not null,
  term_label text not null,
  days int not null check (days between 1 and 800),
  amount numeric(10, 2) not null default 0 check (amount >= 0),
  status text not null default 'pending' check (status in ('pending', 'paid', 'cancelled')),
  method text check (method is null or method in ('online', 'cash', 'upi', 'card', 'free')),
  starts_on date,
  ends_on date,
  rzp_order_id text unique,
  rzp_payment_id text,
  rzp_method text,
  captured_at timestamptz,
  note text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  paid_at timestamptz,
  last_checked_at timestamptz,
  last_error text
);
create index if not exists app_premium_member on public.app_premium (member_id, status, ends_on);
create index if not exists app_premium_studio on public.app_premium (studio_id, created_at desc);
alter table public.app_premium enable row level security;
drop policy if exists app_premium_read on public.app_premium;
create policy app_premium_read on public.app_premium for select to authenticated using (app.is_staff(studio_id));
grant select on public.app_premium to authenticated;

-- The lengths and prices (the owner's, else these to start with).
create or replace function app.premium_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'enabled', coalesce((s.settings->'premium'->>'enabled')::boolean, true),
    'terms', coalesce(s.settings->'premium'->'terms', '[
      {"code": "1m", "label": "1 month", "days": 30, "price": 499},
      {"code": "3m", "label": "3 months", "days": 90, "price": 1299},
      {"code": "12m", "label": "12 months", "days": 365, "price": 3999}]'::jsonb),
    'saved', s.settings->'premium' is not null)
  from public.studios s where s.id = p_studio;
$$;

-- Until when the member has App Premium (null: not now).
create or replace function app.premium_until(p_member uuid)
returns date language sql stable security definer set search_path = '' as $$
  select max(x.ends_on) from public.app_premium x join public.members m on m.id = x.member_id
  where x.member_id = p_member and x.status = 'paid' and x.ends_on >= app.today(m.studio_id)
    and x.starts_on <= app.today(m.studio_id) + 400;
$$;

-- A paid Premium: it starts when the current one ends (or today).
create or replace function app.premium_paid(p_id uuid, p_payment text, p_via text, p_method text default null)
returns public.app_premium language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; v_start date; v_name text;
begin
  select * into r from public.app_premium where id = p_id for update;
  if r.id is null or r.status = 'paid' then return r; end if;
  select greatest(app.today(r.studio_id), coalesce(max(x.ends_on) + 1, app.today(r.studio_id))) into v_start
  from public.app_premium x where x.member_id = r.member_id and x.status = 'paid' and x.ends_on >= app.today(r.studio_id);
  update public.app_premium set status = 'paid', paid_at = now(), starts_on = v_start, ends_on = v_start + r.days - 1,
    method = coalesce(method, 'online'), rzp_payment_id = coalesce(p_payment, rzp_payment_id), rzp_method = coalesce(p_method, rzp_method), last_error = null
  where id = r.id returning * into r;
  select full_name into v_name from public.members where id = r.member_id;
  insert into public.notifications (studio_id, member_id, title, body)
  values (r.studio_id, r.member_id, 'App Premium is on', 'Your App Premium runs until ' || to_char(r.ends_on, 'FMDD Mon YYYY')
          || '. Every training style, diets for your health check and the best recipes are open.');
  if r.amount > 0 then
    perform app.add_alert(r.studio_id, 'plan', r.member_id, v_name || ' bought App Premium',
      r.term_label || ', ₹' || to_char(r.amount, 'FM99,99,999') || ' (' || coalesce(r.method, 'online') || ', via ' || p_via || ').', '/premium', r.id);
  end if;
  return r;
end $$;

-- Makes sure an online payment's money is captured (Razorpay refunds payments left authorized).
create or replace function app.premium_capture(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; x jsonb;
begin
  select * into r from public.app_premium where id = p_id;
  if r.id is null or r.status <> 'paid' or r.captured_at is not null or r.rzp_payment_id is null then return; end if;
  update public.app_premium set last_checked_at = now() where id = r.id;
  x := app.razorpay(r.studio_id, 'GET', '/payments/' || r.rzp_payment_id);
  if x->'body'->>'status' = 'authorized' then
    x := app.razorpay(r.studio_id, 'POST', '/payments/' || r.rzp_payment_id || '/capture', jsonb_build_object('amount', round(r.amount * 100)::bigint, 'currency', 'INR'));
  end if;
  if x->'body'->>'status' = 'captured' then
    update public.app_premium set captured_at = now(), rzp_method = coalesce(rzp_method, x->'body'->>'method') where id = r.id;
  else
    update public.app_premium set last_error = left('Razorpay: ' || coalesce(x->'body'->'error'->>'description', x->'body'->>'status', x->>'status', 'no answer'), 300) where id = r.id;
  end if;
end $$;

-- Asks Razorpay about an order not yet paid here; a payment that went through makes it paid.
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
    if it->>'status' in ('captured', 'authorized') and (it->>'amount')::bigint = round(r.amount * 100)::bigint then
      perform app.premium_paid(r.id, it->>'id', p_via, it->>'method');
      perform app.premium_capture(r.id);
      return 'paid';
    end if;
  end loop;
  return r.status;
end $$;

-- The member: Premium's lengths and prices, until when they have it, and whether they can pay online.
create or replace function public.my_premium()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.app_premium;
begin
  if m.id is null then return null; end if;
  -- An order paid but not heard of yet (the app closed during payment): ask Razorpay, at most every 20 seconds.
  for r in select * from public.app_premium where member_id = m.id and status = 'pending' and rzp_order_id is not null
             and created_at > now() - interval '2 days' and (last_checked_at is null or last_checked_at < now() - interval '20 seconds') loop
    begin perform app.premium_poll(r.id, 'check');
    exception when others then update public.app_premium set last_error = left(sqlerrm, 300), last_checked_at = now() where id = r.id;
    end;
  end loop;
  return app.premium_settings(m.studio_id) || jsonb_build_object('until', app.premium_until(m.id), 'pay', app.pay_ready(m.studio_id),
    'history', coalesce((select jsonb_agg(jsonb_build_object('label', x.term_label, 'amount', x.amount, 'starts', x.starts_on, 'ends', x.ends_on, 'method', x.method) order by x.starts_on desc)
                         from public.app_premium x where x.member_id = m.id and x.status = 'paid'), '[]'::jsonb));
end $$;
revoke all on function public.my_premium() from public, anon;
grant execute on function public.my_premium() to authenticated;

-- The member pays: an order at Razorpay for the length they chose. Returns what Razorpay's checkout needs.
create or replace function public.premium_start(p_term text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; t jsonb; r public.app_premium; x jsonb; st public.studios;
begin
  if m.id is null then raise exception 'Sign in as a member'; end if;
  cfg := app.premium_settings(m.studio_id);
  if not (cfg->>'enabled')::boolean then raise exception 'App Premium isn''t on sale right now. Ask the front desk.'; end if;
  select e into t from jsonb_array_elements(cfg->'terms') e where e->>'code' = p_term;
  if t is null or coalesce(nullif(t->>'price', '')::numeric, 0) <= 0 then raise exception 'Choose a length of App Premium'; end if;
  if not app.pay_ready(m.studio_id) then raise exception 'Online payment isn''t set up yet. Ask the front desk to give you App Premium.'; end if;
  if (select count(*) from public.app_premium where member_id = m.id and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many tries. Try again in an hour or ask the front desk.';
  end if;
  insert into public.app_premium (studio_id, member_id, term_code, term_label, days, amount)
  values (m.studio_id, m.id, t->>'code', left(t->>'label', 40), (t->>'days')::int, (t->>'price')::numeric) returning * into r;
  x := app.razorpay(m.studio_id, 'POST', '/orders', jsonb_build_object('amount', round(r.amount * 100)::bigint, 'currency', 'INR',
         'receipt', 'PRM-' || left(replace(r.id::text, '-', ''), 12), 'notes', jsonb_build_object('premium', r.id, 'member', m.member_code)));
  if coalesce((x->>'status')::int, 0) not between 200 and 299 or x->'body'->>'id' is null then
    update public.app_premium set status = 'cancelled', last_error = left(coalesce(x->'body'->'error'->>'description', x->>'error', 'Razorpay ' || coalesce(x->>'status', 'no answer')), 300) where id = r.id;
    raise exception 'Payment did not start: %', coalesce(x->'body'->'error'->>'description', 'Razorpay could not be reached. Try again in a minute.');
  end if;
  update public.app_premium set rzp_order_id = x->'body'->>'id' where id = r.id returning * into r;
  select * into st from public.studios where id = m.studio_id;
  return jsonb_build_object('mode', 'pay', 'token', r.id, 'key', app.booking_settings(m.studio_id)->>'key_id', 'order_id', r.rzp_order_id,
    'amount', round(r.amount * 100)::bigint, 'currency', 'INR', 'name', st.name, 'description', 'App Premium · ' || r.term_label,
    'prefill', jsonb_build_object('name', m.full_name, 'email', coalesce(m.email, ''), 'contact', '+91' || coalesce(m.phone, '')));
end $$;
revoke all on function public.premium_start(text) from public, anon;
grant execute on function public.premium_start(text) to authenticated;

-- After Razorpay's checkout: the payment, checked with the studio's key before Premium starts.
create or replace function public.premium_confirm(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); r public.app_premium; v_secret text;
begin
  select * into r from public.app_premium where id = nullif(p->>'token', '')::uuid and member_id = m.id;
  if r.id is null then raise exception 'We could not find that payment.'; end if;
  if r.status = 'paid' then return jsonb_build_object('status', 'paid', 'until', app.premium_until(m.id)); end if;
  if r.rzp_order_id is distinct from p->>'order_id' or nullif(p->>'payment_id', '') is null then
    raise exception 'This payment does not match. If money was taken, show the front desk the payment ID.';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = r.studio_id and key = 'razorpay_key_secret';
  if v_secret is null or app.hmac_hex(r.rzp_order_id || '|' || (p->>'payment_id'), v_secret) <> lower(coalesce(p->>'signature', '')) then
    raise exception 'We could not check this payment yet. If money was taken it is safe: Premium starts within minutes. Payment ID: %', p->>'payment_id';
  end if;
  perform app.premium_paid(r.id, p->>'payment_id', 'checkout');
  begin perform app.premium_capture(r.id); exception when others then null; end;
  return jsonb_build_object('status', 'paid', 'until', app.premium_until(m.id));
end $$;
revoke all on function public.premium_confirm(jsonb) from public, anon;
grant execute on function public.premium_confirm(jsonb) to authenticated;

-- The desk gives Premium (paid at the desk, or free).
create or replace function public.premium_grant(p_member uuid, p_term text, p_method text, p_amount numeric default null, p_note text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; cfg jsonb; t jsonb; r public.app_premium;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'You can''t give App Premium'; end if;
  if p_method not in ('cash', 'upi', 'card', 'free') then raise exception 'Choose how they paid'; end if;
  cfg := app.premium_settings(m.studio_id);
  select e into t from jsonb_array_elements(cfg->'terms') e where e->>'code' = p_term;
  if t is null then raise exception 'Choose a length of App Premium'; end if;
  if p_amount is not null and p_amount not between 0 and 100000 then raise exception 'Amount between 0 and 1,00,000'; end if;
  insert into public.app_premium (studio_id, member_id, term_code, term_label, days, amount, method, note, created_by)
  values (m.studio_id, m.id, t->>'code', left(t->>'label', 40), (t->>'days')::int,
          case when p_method = 'free' then 0 else coalesce(p_amount, nullif(t->>'price', '')::numeric, 0) end, p_method,
          left(nullif(trim(coalesce(p_note, '')), ''), 300), app.my_staff_id(m.studio_id))
  returning * into r;
  r := app.premium_paid(r.id, null, 'desk');
  return jsonb_build_object('starts', r.starts_on, 'ends', r.ends_on);
end $$;
revoke all on function public.premium_grant(uuid, text, text, numeric, text) from public, anon;
grant execute on function public.premium_grant(uuid, text, text, numeric, text) to authenticated;

-- The owner: turn Premium on or off and set its lengths and prices.
create or replace function public.premium_settings_save(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_terms jsonb := '[]'::jsonb; t jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can set App Premium'; end if;
  for t in select * from jsonb_array_elements(case when jsonb_typeof(p->'terms') = 'array' then p->'terms' else '[]'::jsonb end) limit 6 loop
    if coalesce(t->>'code', '') !~ '^[a-z0-9]{1,6}$' or length(trim(coalesce(t->>'label', ''))) not between 1 and 40
       or coalesce(t->>'days', '') !~ '^\d{1,3}$' or (t->>'days')::int not between 1 and 800
       or coalesce(t->>'price', '') !~ '^\d{1,6}(\.\d{1,2})?$' or (t->>'price')::numeric > 100000 then
      raise exception 'Each length needs a short code, a name, 1–800 days and a price';
    end if;
    v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', t->>'code', 'label', trim(t->>'label'), 'days', (t->>'days')::int, 'price', (t->>'price')::numeric));
  end loop;
  if jsonb_array_length(v_terms) = 0 then raise exception 'Add at least one length'; end if;
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{premium}',
    jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, true), 'terms', v_terms)) where id = p_studio;
  return app.premium_settings(p_studio);
end $$;
revoke all on function public.premium_settings_save(uuid, jsonb) from public, anon;
grant execute on function public.premium_settings_save(uuid, jsonb) to authenticated;

-- The dashboard: settings and the last Premiums sold or given.
create or replace function public.premium_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Staff only'; end if;
  return app.premium_settings(p_studio) || jsonb_build_object('pay', app.pay_ready(p_studio),
    'active', (select count(distinct x.member_id) from public.app_premium x where x.studio_id = p_studio and x.status = 'paid' and x.ends_on >= app.today(p_studio) and x.starts_on <= app.today(p_studio)),
    'rows', coalesce((select jsonb_agg(z) from (
      select jsonb_build_object('id', x.id, 'member_id', x.member_id, 'name', m.full_name, 'code', m.member_code, 'label', x.term_label, 'amount', x.amount, 'status', x.status,
        'method', x.method, 'starts', x.starts_on, 'ends', x.ends_on, 'created_at', x.created_at, 'payment', x.rzp_payment_id, 'error', x.last_error,
        'by', (select s.full_name from public.staff s where s.id = x.created_by)) as z
      from public.app_premium x join public.members m on m.id = x.member_id
      where x.studio_id = p_studio and (x.status = 'paid' or x.created_at > now() - interval '7 days') order by x.created_at desc limit 200) q), '[]'::jsonb));
end $$;
revoke all on function public.premium_admin(uuid) from public, anon;
grant execute on function public.premium_admin(uuid) to authenticated;

-- A member's Premium for the desk (client profile).
create or replace function public.member_premium(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_member;
  if m.id is null or not app.is_staff(m.studio_id) then raise exception 'Staff only'; end if;
  return jsonb_build_object('until', app.premium_until(m.id), 'tier', app.member_tier(m.id), 'terms', app.premium_settings(m.studio_id)->'terms');
end $$;
revoke all on function public.member_premium(uuid) from public, anon;
grant execute on function public.member_premium(uuid) to authenticated;

-- Razorpay's webhook: bookings as before; App Premium orders too.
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
      if (v_pay->>'amount')::bigint <> round(r.amount * 100)::bigint then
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

-- Every 10 minutes: online Premium orders not yet heard of are asked about; paid ones are captured.
create or replace function app.run_premium_sweep()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r public.app_premium; v_n int := 0;
begin
  for r in select * from public.app_premium where status = 'pending' and rzp_order_id is not null and created_at between now() - interval '2 days' and now() - interval '3 minutes'
             and (last_checked_at is null or last_checked_at < now() - interval '5 minutes') limit 50 loop
    begin if app.premium_poll(r.id, 'sweep') = 'paid' then v_n := v_n + 1; end if;
    exception when others then update public.app_premium set last_error = left(sqlerrm, 300), last_checked_at = now() where id = r.id; end;
  end loop;
  for r in select * from public.app_premium where status = 'paid' and rzp_payment_id is not null and captured_at is null and paid_at > now() - interval '4 days' limit 50 loop
    begin perform app.premium_capture(r.id); exception when others then null; end;
  end loop;
  update public.app_premium set status = 'cancelled' where status = 'pending' and created_at < now() - interval '2 days';
  return v_n;
end $$;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-premium';
      perform cron.schedule('shaan-premium', '*/10 * * * *', 'select app.run_premium_sweep()');
    exception when others then raise notice 'App Premium checks not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. The app levels
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.coaching_plan(p public.plans, s_kind text)
returns boolean language sql immutable as $$
  select coalesce(s_kind = 'pt' or p.kind = 'pt' or p.includes_personal_coach or p.app_level = 'coaching' or p.tier in ('group', 'semi_private', 'elite')
    or p.plan_code ~* '^WEB-(ADVANCED|ELITE|VIP)-'
    or p.name ~* '(advanced training|elite (training|coaching)|vip coaching|group training|personal training|semi.?private|\mp\.?t\M|\ms\.p\M|coaching)', false)
$$;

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
      then 'coaching'
    when app.premium_until(p_member) is not null
      or exists (select 1 from public.subscriptions s join public.plans p on p.id = s.plan_id
                 where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
                   and app.subscription_state(s) in ('active', 'frozen') and p.app_level = 'premium')
      then 'premium'
    else 'basic' end
$$;

-- The member's level, App Premium's lengths and prices, and the coaching plans on sale (as the website sells them).
create or replace function public.my_app_tier()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); cfg jsonb; prem jsonb;
begin
  if m.id is null then return null; end if;
  cfg := app.booking_settings(m.studio_id);
  prem := app.premium_settings(m.studio_id);
  return jsonb_build_object(
    'tier', app.member_tier(m.id),
    'premium_until', app.premium_until(m.id),
    'premium', jsonb_build_object('enabled', prem->'enabled', 'pay', app.pay_ready(m.studio_id), 'terms', prem->'terms'),
    'coaching', coalesce((select jsonb_agg(jsonb_build_object('code', pr->>'code', 'name', pr->>'name', 'format', pr->>'format', 'summary', pr->>'summary',
        'terms', (select coalesce(jsonb_agg(jsonb_build_object('code', t->>'code', 'label', t->>'label', 'days', (t->>'days')::int,
                    'price', coalesce(nullif(t->>'price', '')::numeric, nullif(t->>'general_price', '')::numeric))), '[]'::jsonb)
                  from jsonb_array_elements(pr->'terms') t where coalesce(t->>'sale', 'on') = 'on' and coalesce(t->>'auto', 'false') <> 'true'
                    and coalesce(t->>'flexible', 'false') <> 'true' and coalesce(nullif(t->>'price', ''), nullif(t->>'general_price', '')) is not null)))
      from jsonb_array_elements(coalesce(cfg->'programs', '[]'::jsonb)) pr
      where pr->>'family' = 'coaching' and coalesce(pr->>'active', 'true') <> 'false'), '[]'::jsonb));
end $$;
revoke all on function public.my_app_tier() from public, anon;
grant execute on function public.my_app_tier() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Coach plans carry more
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.workout_plans add column if not exists extras jsonb;
alter table public.diet_plans add column if not exists extras jsonb;

-- The coach's extras for a plan they made: workout {progression, goals}; diet {recipes, supplements, cycling, timing, prefs}.
create or replace function public.coach_plan_extras_save(p_plan uuid, p_kind text, p_extras jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_member uuid;
begin
  if p_kind = 'workout' then select for_member_id into v_member from public.workout_plans where id = p_plan;
  elsif p_kind = 'diet' then select for_member_id into v_member from public.diet_plans where id = p_plan;
  else raise exception 'Unknown plan kind'; end if;
  if v_member is null or not app.trains_member(v_member) then raise exception 'You can''t change this plan'; end if;
  if jsonb_typeof(p_extras) is distinct from 'object' or length(p_extras::text) > 80000 then raise exception 'Too much in this plan'; end if;
  if p_kind = 'workout' then update public.workout_plans set extras = p_extras where id = p_plan;
  else update public.diet_plans set extras = p_extras where id = p_plan; end if;
end $$;
revoke all on function public.coach_plan_extras_save(uuid, text, jsonb) from public, anon;
grant execute on function public.coach_plan_extras_save(uuid, text, jsonb) to authenticated;

create or replace function public.my_coach_plans()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member_row(); v_today date;
begin
  if m.id is null then return null; end if;
  v_today := app.today(m.studio_id);
  return jsonb_build_object(
    'workout', (select jsonb_build_object('plan_id', w.plan_id, 'name', p.name, 'start', w.start_date, 'ends', w.expires_on, 'note', w.coach_note, 'instructions', p.instructions,
                  'coach', st.full_name, 'coach_photo', st.photo_url, 'title', coalesce(nullif(st.designation, ''), 'Coach'), 'extras', p.extras)
                from public.member_workouts w join public.workout_plans p on p.id = w.plan_id left join public.staff st on st.id = w.assigned_by
                where w.member_id = m.id and w.active and w.assigned_by is not null limit 1),
    'diet', (select jsonb_build_object('plan_id', d.plan_id, 'name', p.name, 'start', d.start_date, 'ends', d.expires_on, 'note', d.coach_note, 'instructions', p.instructions,
               'macros', p.macros, 'calories', p.calories_target, 'coach', st.full_name, 'coach_photo', st.photo_url, 'title', coalesce(nullif(st.designation, ''), 'Coach'), 'extras', p.extras)
             from public.member_diets d join public.diet_plans p on p.id = d.plan_id left join public.staff st on st.id = d.assigned_by
             where d.member_id = m.id and d.active and d.assigned_by is not null limit 1),
    'ended', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
      select jsonb_build_object('kind', 'workout', 'name', p.name, 'ended', w.expires_on, 'coach', st.full_name) as x
      from public.member_workouts w join public.workout_plans p on p.id = w.plan_id left join public.staff st on st.id = w.assigned_by
      where w.member_id = m.id and not w.active and w.expires_on between v_today - 7 and v_today and w.end_date = w.expires_on
        and not exists (select 1 from public.member_workouts y where y.member_id = m.id and y.active and y.assigned_by is not null)
      union all
      select jsonb_build_object('kind', 'diet', 'name', p.name, 'ended', d.expires_on, 'coach', st.full_name)
      from public.member_diets d join public.diet_plans p on p.id = d.plan_id left join public.staff st on st.id = d.assigned_by
      where d.member_id = m.id and not d.active and d.expires_on between v_today - 7 and v_today and d.end_date = d.expires_on
        and not exists (select 1 from public.member_diets y where y.member_id = m.id and y.active and y.assigned_by is not null)) z));
end $$;
revoke all on function public.my_coach_plans() from public, anon;
grant execute on function public.my_coach_plans() to authenticated;
