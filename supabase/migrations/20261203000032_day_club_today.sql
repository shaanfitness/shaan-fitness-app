-- Online booking, part 19: Day Club starts today.
--
-- Day Club memberships no longer wait for 1 January 2027: they can start today, at any of today's times still to come
-- (or any later day). Self training (Day Club, 5AM Club) can start the same day; coaching still starts tomorrow at the
-- earliest. 5AM Club keeps its 1 January start; the owner changes it in Dashboard › Online booking › Earliest start.

-- The studio's clock time now (its own time zone).
create or replace function app.now_time(p_studio uuid)
returns time language sql stable security definer set search_path = '' as $$
  select (now() at time zone coalesce((select s.timezone from public.studios s where s.id = p_studio), 'Asia/Kolkata'))::time;
$$;

create or replace function app.default_booking()
returns jsonb language sql immutable as $$
  select '{
    "enabled": true, "key_id": null, "hold_minutes": 15, "days_ahead": 60, "site_url": "https://www.shaanfitness.com", "founding": {"program": "dayclub", "from": "2026-12-03", "to": "2026-12-31", "limit": 50},
    "programs": [
      {"code": "advanced", "name": "Advanced Training", "family": "coaching", "kind": "gym", "active": true, "format": "Group of about 8, one coach", "sale_from": null, "start_from": null, "summary": "Coached group training at a fixed time, six days a week.", "includes": ["Six coached sessions a week at your start time", "Strength, conditioning and mobility in planned blocks", "Your coach corrects every rep", "Monthly body-composition check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": null, "extension_days": 7, "price": 4999, "general_price": null, "steam": "2 shared steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": null, "extension_days": 21, "price": 13999, "general_price": null, "steam": "6 shared steam sessions"}
       ]},
      {"code": "elite", "name": "Elite Coaching", "family": "coaching", "kind": "pt", "active": true, "format": "One coach, two of you, side by side", "sale_from": null, "start_from": null, "summary": "Side-by-side personal training: your coach and a training partner.", "includes": ["12 sessions with your coach beside you", "Your own written plan", "A diet plan around the food you eat", "Weekly progress check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 7999, "general_price": null, "steam": "4 shared steam sessions with your training partner"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 21999, "general_price": null, "steam": "12 shared steam sessions with your training partner"}
       ]},
      {"code": "vip", "name": "VIP Coaching", "family": "coaching", "kind": "pt", "active": true, "format": "One coach, only you", "sale_from": null, "start_from": null, "summary": "One-on-one personal training: the coach is yours for every session.", "includes": ["12 one-on-one sessions", "Fully personal programming and form correction", "A diet plan and weekly progress reviews", "Private steam sessions", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 14999, "general_price": null, "steam": "8 private steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 41999, "general_price": null, "steam": "24 private steam sessions"}
       ]},
      {"code": "club5am", "name": "5AM Club", "family": "general", "kind": "gym", "active": true, "format": "45-minute session at 5:00 AM", "sale_from": null, "start_from": "2027-01-01", "summary": "Train before the day starts, with a trainer on the floor.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]},
      {"code": "dayclub", "name": "Day Club", "family": "general", "kind": "gym", "active": true, "format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM", "sale_from": null, "start_from": null, "summary": "Not a crowded gym. A coached studio, at a daytime price.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly progress check-in"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]},
      {"code": "evening", "name": "Evening", "family": "general", "kind": "gym", "active": false, "format": "90-minute sessions starting 5:00, 5:30 or 6:00 PM", "sale_from": null, "start_from": "2027-01-01", "summary": "After work, at a fixed start time, never crowded.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}
       ]}
    ]
  }'::jsonb;
$$;

do $$ begin
  -- Saved settings: Day Club's earliest start was 1 January 2027 (only where the owner hadn't changed it).
  update public.studios st set settings = jsonb_set(st.settings, '{booking,programs}', (
      select jsonb_agg(case when p->>'code' = 'dayclub' and p->>'start_from' = '2027-01-01'
        then p || '{"start_from": null}'::jsonb else p end order by ord)
      from jsonb_array_elements(st.settings->'booking'->'programs') with ordinality t(p, ord)))
  where jsonb_typeof(st.settings->'booking'->'programs') = 'array';
end $$;

create or replace function app.booking_window(p_studio uuid, prog jsonb, cfg jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_first date; v_min date; v_max date;
begin
  -- Self training (Day Club, 5AM Club) can start today while one of its times is still to come today; coaching starts
  -- tomorrow at the earliest, so the coach can plan the first session.
  v_first := case when prog->>'family' = 'general' and exists (
      select 1 from public.online_slots s where s.studio_id = p_studio and s.program = prog->>'code' and s.active and not s.restricted
        and s.start_time > app.now_time(p_studio)) then v_today else v_today + 1 end;
  v_min := greatest(v_first, coalesce(nullif(prog->>'start_from', '')::date, v_first));
  if extract(isodow from v_min) = 7 then v_min := v_min + 1; end if;
  v_max := v_min + least(greatest(coalesce((cfg->>'days_ahead')::int, 60), 7), 180);
  return jsonb_build_object('min', v_min, 'max', v_max,
    'open', nullif(prog->>'sale_from', '') is null or v_today >= (prog->>'sale_from')::date,
    'opens', nullif(prog->>'sale_from', ''));
end $$;

create or replace function public.booking_availability(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; v_start date; v_end date; v_now time;
begin
  if v_studio is null then raise exception 'Online booking is closed right now.'; end if;
  cfg := app.booking_settings(v_studio);
  v_prog := app.booking_program(cfg, p->>'program');
  if v_prog is null then raise exception 'Choose a program.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  -- Starting today: times that have already begun today can't be booked.
  v_now := case when v_start = app.today(v_studio) then app.now_time(v_studio) end;
  return jsonb_build_object(
    'start', v_start, 'end', v_end, 'window', app.booking_window(v_studio, v_prog, cfg),
    'founding', app.booking_founding(v_studio, cfg),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'label', s.label, 'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'), 'note', s.note,
        'capacity', s.capacity, 'left', case when s.restricted or s.start_time <= v_now then 0 else greatest(s.capacity - app.slot_taken(s.id, v_start, v_end), 0) end,
        'price', app.slot_price(s.prices, v_term), 'general_price', app.slot_list_price(s.list_prices, v_term), 'restricted', s.restricted, 'passed', coalesce(s.start_time <= v_now, false))
        order by s.start_time), '[]'::jsonb)
      from public.online_slots s
      where s.studio_id = v_studio and s.program = v_prog->>'code' and s.active and app.slot_price(s.prices, v_term) is not null));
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
  if v_start = app.today(v_studio) and sl.start_time <= app.now_time(v_studio) then
    raise exception 'Sorry, % has already started today. Pick a later time, or start tomorrow.', app.clock_text(sl.start_time);
  end if;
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

revoke execute on function app.now_time(uuid) from public;
