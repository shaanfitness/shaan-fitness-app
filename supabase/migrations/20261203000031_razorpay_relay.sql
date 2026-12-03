-- Online booking, part 18: Razorpay through the website.
--
-- On Supabase the database's own HTTPS call to api.razorpay.com failed ("OpenSSL SSL_read: SSL_ERROR_SYSCALL") and the
-- customer saw that text. Now:
--   * Razorpay calls go through the website (https://www.shaanfitness.com/razorpay/api/v1/…, which only forwards to
--     api.razorpay.com), and straight to Razorpay only if the website doesn't answer;
--   * if a payment still can't be started, the booking comes in as a request (the team calls them), never an error;
--   * the owner can check the keys from the dashboard (Online booking › Razorpay › Check Razorpay).

-- An HTTP call with the whole answer (app.http_call keeps the first 4000 characters, too few for Razorpay's lists).
create or replace function app.http_full(p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 10000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare s text := app.ext_schema('http'); v_status int; v_content text;
begin
  if s is null then raise exception 'Online payments need the http extension (Supabase › Database › Extensions › http)'; end if;
  perform set_config('http.timeout_msec', p_timeout_ms::text, true);
  begin execute format('select %I.http_set_curlopt(''CURLOPT_TIMEOUT_MS'', %L)', s, p_timeout_ms::text); exception when others then null; end;
  execute format('select r.status, r.content from %1$I.http(($1::%1$I.http_method, $2, coalesce((select array_agg(%1$I.http_header(h.key, h.value)) '
                 || 'from jsonb_each_text($3) h), array[]::%1$I.http_header[]), $4, $5)::%1$I.http_request) r', s)
    into v_status, v_content
    using upper(p_method), p_url, coalesce(p_headers, '{}'::jsonb), p_type, p_body;
  return jsonb_build_object('status', v_status, 'body', left(coalesce(v_content, ''), 200000));
end $$;

-- One call to Razorpay's API. Through the website first; straight to api.razorpay.com if the website didn't answer
-- quickly with Razorpay's own JSON. Returns {status, body, via}, or {status: 0, error} when neither got through.
create or replace function app.razorpay_send(p_site text, p_auth text, p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_headers jsonb := jsonb_build_object('Authorization', p_auth, 'Accept', 'application/json', 'User-Agent', 'ShaanFitness/1.0');
  v_payload text := case when p_body is null then null else p_body::text end;
  v_t0 timestamptz := clock_timestamp(); r jsonb; v_json jsonb; v_err text;
begin
  if p_site ~ '^https://[A-Za-z0-9.-]+$' then
    begin
      r := app.http_full(upper(p_method), p_site || '/razorpay/api/v1' || p_path, v_headers, 'application/json', v_payload, 1900);
      v_json := app.try_json(r->>'body');
      if v_json is not null and jsonb_typeof(v_json) = 'object' and coalesce((r->>'status')::int, 0) between 200 and 499 then
        return jsonb_build_object('status', (r->>'status')::int, 'body', v_json, 'via', 'website');
      end if;
      v_err := 'website ' || coalesce(r->>'status', '?');
    exception when others then v_err := 'website: ' || sqlerrm;
    end;
  end if;
  -- Straight to Razorpay, only when there's time left (the website calls have about 3 seconds in all).
  if clock_timestamp() - v_t0 < interval '1 second' then
    begin
      r := app.http_full(upper(p_method), 'https://api.razorpay.com/v1' || p_path, v_headers, 'application/json', v_payload, 900);
      v_json := app.try_json(r->>'body');
      if v_json is not null and jsonb_typeof(v_json) = 'object' and coalesce((r->>'status')::int, 0) between 200 and 599 then
        return jsonb_build_object('status', (r->>'status')::int, 'body', v_json, 'via', 'direct');
      end if;
      v_err := concat_ws('; ', v_err, 'direct ' || coalesce(r->>'status', '?'));
    exception when others then v_err := concat_ws('; ', v_err, 'direct: ' || sqlerrm);
    end;
  end if;
  return jsonb_build_object('status', 0, 'body', jsonb_build_object('error', jsonb_build_object('description', 'Razorpay could not be reached')),
                            'error', left(coalesce(v_err, 'no answer'), 300));
end $$;

-- One call to Razorpay's API (https://api.razorpay.com/v1) with the studio's keys. Returns {status, body, via}.
create or replace function app.razorpay(p_studio uuid, p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_key text; v_secret text;
begin
  v_key := nullif(trim(app.booking_settings(p_studio)->>'key_id'), '');
  select value into v_secret from public.studio_secrets where studio_id = p_studio and key = 'razorpay_key_secret';
  if v_key is null or v_secret is null then raise exception 'Online payments are not set up yet'; end if;
  return app.razorpay_send(app.app_links(p_studio)->>'site',
    'Basic ' || replace(encode(convert_to(v_key || ':' || v_secret, 'UTF8'), 'base64'), E'\n', ''), p_method, p_path, p_body);
end $$;

-- For the owner: do the saved keys work? Asks Razorpay for one order.
create or replace function public.razorpay_check(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r jsonb; v_status int; v_mode text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can check Razorpay'; end if;
  v_mode := case when app.booking_settings(p_studio)->>'key_id' like 'rzp_live_%' then 'live' else 'test' end;
  if not app.pay_ready(p_studio) then
    return jsonb_build_object('ok', false, 'status', null, 'message', 'Enter the Key Id and Key Secret, save, then check.');
  end if;
  r := app.razorpay(p_studio, 'GET', '/orders?count=1');
  v_status := coalesce((r->>'status')::int, 0);
  return jsonb_build_object('ok', v_status = 200, 'status', v_status, 'via', r->>'via', 'mode', v_mode,
    'message', case
      when v_status = 200 then 'Connected. Razorpay accepted your ' || v_mode || ' keys, so the website can take payments.'
      when v_status = 401 then 'Razorpay says the Key Id or Key Secret is wrong. Copy both again from Razorpay › API Keys, save, and check again.'
      when v_status = 0 then 'Razorpay could not be reached (' || coalesce(r->>'error', 'no answer') || '). Bookings still come in as requests. Try again in a minute.'
      else 'Razorpay answered ' || v_status || ': ' || coalesce(r->'body'->'error'->>'description', 'no details') end);
end $$;

create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text; v_err text;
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
  if not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then
    raise exception '% opens for booking on %.', v_prog->>'name', to_char((v_prog->>'sale_from')::date, 'FMDD Month YYYY');
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;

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

  -- Pressing Pay again for the same thing gets the same order.
  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and term = v_term->>'code' and start_date = v_start
    and status = 'held' and hold_until > now() + interval '2 minutes' and rzp_order_id is not null
  order by created_at desc limit 1;
  if b.id is not null then
    update public.online_bookings set name = v_name, email = coalesce(v_email, email),
      consult = case when v_consult = '{}'::jsonb then consult else v_consult end where id = b.id returning * into b;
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
    amount, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, case when app.slot_list_price(sl.list_prices, v_term) > v_price then app.slot_list_price(sl.list_prices, v_term) end,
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
    'notes', jsonb_build_object('booking', b.id, 'plan', b.program_name || ' ' || b.term_label, 'slot', v_slot_text, 'start', v_start::text)));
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

revoke all on function public.razorpay_check(uuid) from public, anon;
grant execute on function public.razorpay_check(uuid) to authenticated;
revoke execute on function app.http_full(text, text, jsonb, text, text, int) from public;
revoke execute on function app.razorpay_send(text, text, text, text, jsonb) from public;
