-- Part 16: Day Club's full timetable, actual and offer prices, requests for by-request times, and the sender.
-- Day Club runs 20 start times: 6:15, 7:30 and 8:45 AM (an hour each) and 10 AM to 7:30 PM (90 minutes each, a start
-- every 30 minutes, none between 12:30 and 2). The early mornings and 6:30, 7:00 and 7:30 PM are by request: the
-- website shows them with their price, and a visitor sends a request the front desk approves. Each start time has the
-- price paid and its actual price (shown struck through), both set in the dashboard. Seats: Advanced Training 8,
-- Elite Coaching 6, VIP Coaching 2, Day Club 10 a start time.
-- Messages go out by themselves: WhatsApp through the service connected in WhatsApp settings (UltraMsg, Green API or
-- Meta's Cloud API), email through the studio's own mailbox (Email Manager), relayed by the website's worker. Paid
-- online: the receipt on WhatsApp and by email. A new enquiry: the welcome with the app links and the website. While
-- YDL still sends the automatic messages, this app sends only the website's (and anything sent by hand); the owner
-- switches that in WhatsApp settings. A message that waited more than 2 days is never sent by itself.

-- ---------------------------------------------------------------------------
-- Start times: by request, and the actual price
-- ---------------------------------------------------------------------------
alter table public.online_slots add column if not exists restricted boolean not null default false;
alter table public.online_slots add column if not exists list_prices jsonb;
alter table public.online_slots drop constraint if exists online_slots_list_prices_check;
alter table public.online_slots add constraint online_slots_list_prices_check check (list_prices is null or jsonb_typeof(list_prices) = 'object');

-- The actual price of a start time for a plan length (its own, or the program's general price).
create or replace function app.slot_list_price(p_list jsonb, term jsonb)
returns numeric language sql immutable as $$
  select coalesce(nullif(p_list->>(term->>'code'), '')::numeric, nullif(term->>'general_price', '')::numeric);
$$;

create or replace function app.default_booking()
returns jsonb language sql immutable as $$
  select '{
    "enabled": true, "key_id": null, "hold_minutes": 15, "days_ahead": 60, "site_url": "https://www.shaanfitness.com", "founding": {"program": "dayclub", "from": "2026-12-08", "to": "2026-12-31", "limit": 50},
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
      {"code": "dayclub", "name": "Day Club", "family": "general", "kind": "gym", "active": true, "format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM; early mornings and late evenings by request", "sale_from": "2026-12-08", "start_from": "2027-01-01", "summary": "Not a crowded gym. A coached studio, at a daytime price.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly progress check-in"],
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

create or replace function app.seed_online_slots(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int; v_list text := '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}';
begin
  if exists (select 1 from public.online_slots where studio_id = p_studio) then return 0; end if;
  insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, list_prices, restricted, note)
  select p_studio, x.program, x.label, x.s::time, x.e::time, x.cap, x.prices::jsonb, case when x.program = 'dayclub' then v_list::jsonb end, x.r, x.note
  from (values
    ('club5am', '5AM Club', '05:00', '05:45', 14, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', false, null),
    ('dayclub', 'Day Club', '06:15', '07:15', 10, '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', true, null),
    ('dayclub', 'Day Club', '07:30', '08:30', 10, '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', true, null),
    ('dayclub', 'Day Club', '08:45', '09:45', 10, '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', true, null),
    ('dayclub', 'Day Club', '10:00', '11:30', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', false, null),
    ('dayclub', 'Day Club', '10:30', '12:00', 10, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', false, null),
    ('dayclub', 'Day Club', '11:00', '12:30', 10, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', false, null),
    ('dayclub', 'Day Club', '11:30', '13:00', 10, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', false, null),
    ('dayclub', 'Day Club', '12:00', '13:30', 10, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', false, null),
    ('dayclub', 'Day Club', '14:00', '15:30', 10, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', false, null),
    ('dayclub', 'Day Club', '14:30', '16:00', 10, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', false, null),
    ('dayclub', 'Day Club', '15:00', '16:30', 10, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', false, null),
    ('dayclub', 'Day Club', '15:30', '17:00', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', false, null),
    ('dayclub', 'Day Club', '16:00', '17:30', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', false, null),
    ('dayclub', 'Day Club', '16:30', '18:00', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', false, null),
    ('dayclub', 'Day Club', '17:00', '18:30', 10, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', false, null),
    ('dayclub', 'Day Club', '17:30', '19:00', 10, '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', false, null),
    ('dayclub', 'Day Club', '18:00', '19:30', 10, '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', false, 'One shared steam session a month included'),
    ('dayclub', 'Day Club', '18:30', '20:00', 10, '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', true, 'One shared steam session a month included'),
    ('dayclub', 'Day Club', '19:00', '20:30', 10, '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', true, 'One shared steam session a month included'),
    ('dayclub', 'Day Club', '19:30', '21:00', 10, '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', true, 'One shared steam session a month included'),
    ('advanced', 'Morning group', '06:15', '07:15', 8, null, false, null),
    ('advanced', 'Morning group', '07:30', '08:30', 8, null, false, null),
    ('advanced', 'Morning group', '08:45', '09:45', 8, null, false, null),
    ('advanced', 'Night group', '19:30', '20:30', 8, null, false, null),
    ('elite', 'Early morning', '05:00', '07:00', 6, null, false, 'Your coach fixes the exact time with you'),
    ('elite', 'Morning', '07:00', '10:00', 6, null, false, 'Your coach fixes the exact time with you'),
    ('elite', 'Late morning', '10:00', '13:00', 6, null, false, 'Your coach fixes the exact time with you'),
    ('elite', 'Afternoon', '14:00', '17:00', 6, null, false, 'Your coach fixes the exact time with you'),
    ('elite', 'Evening', '17:00', '19:30', 6, null, false, 'Your coach fixes the exact time with you'),
    ('elite', 'Night', '19:30', '21:00', 6, null, false, 'Your coach fixes the exact time with you'),
    ('vip', 'Early morning', '05:00', '07:00', 2, null, false, 'Your coach fixes the exact time with you'),
    ('vip', 'Morning', '07:00', '10:00', 2, null, false, 'Your coach fixes the exact time with you'),
    ('vip', 'Late morning', '10:00', '13:00', 2, null, false, 'Your coach fixes the exact time with you'),
    ('vip', 'Afternoon', '14:00', '17:00', 2, null, false, 'Your coach fixes the exact time with you'),
    ('vip', 'Evening', '17:00', '19:30', 2, null, false, 'Your coach fixes the exact time with you'),
    ('vip', 'Night', '19:30', '21:00', 2, null, false, 'Your coach fixes the exact time with you')
  ) as x(program, label, s, e, cap, prices, r, note);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

do $$
declare s record;
begin
  for s in select id from public.studios loop
    if exists (select 1 from public.online_slots where studio_id = s.id and program = 'dayclub') then
      -- The new start times (prices the owner already set on the others stay as they are).
      insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, restricted, note)
      select s.id, 'dayclub', 'Day Club', x.st::time, x.en::time, 10, x.prices::jsonb, x.r, x.note
      from (values
        ('06:15', '07:15', '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', true, null),
        ('07:30', '08:30', '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', true, null),
        ('08:45', '09:45', '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', true, null),
        ('12:00', '13:30', '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', false, null),
        ('18:30', '20:00', '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', true, 'One shared steam session a month included'),
        ('19:00', '20:30', '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', true, 'One shared steam session a month included'),
        ('19:30', '21:00', '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', true, 'One shared steam session a month included')
      ) as x(st, en, prices, r, note)
      on conflict (studio_id, program, start_time) do update set restricted = excluded.restricted, end_time = excluded.end_time, active = true;
      -- The actual price, struck through on the website: the general price, until the owner sets another.
      update public.online_slots set list_prices = '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}'
      where studio_id = s.id and program = 'dayclub' and list_prices is null;
    end if;
    -- Seats per start time.
    update public.online_slots set capacity = case program when 'advanced' then 8 when 'elite' then 6 when 'vip' then 2 when 'dayclub' then 10 end
    where studio_id = s.id and program in ('advanced', 'elite', 'vip', 'dayclub');
  end loop;
  update public.studios st set settings = jsonb_set(st.settings, '{booking,programs}', (
      select jsonb_agg(case when p->>'code' = 'dayclub'
        then p || '{"format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM; early mornings and late evenings by request"}'::jsonb
        else p end order by ord)
      from jsonb_array_elements(st.settings->'booking'->'programs') with ordinality t(p, ord)))
  where jsonb_typeof(st.settings->'booking'->'programs') = 'array';
end $$;

-- ---------------------------------------------------------------------------
-- Links the messages use: the app to install (Center settings › App links, as YDL has them) and the website
-- ---------------------------------------------------------------------------
create or replace function app.app_links(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'android', nullif(trim(coalesce(app.center_setting(p_studio, 'android_app_url') #>> '{}', '')), ''),
    'ios', nullif(trim(coalesce(app.center_setting(p_studio, 'ios_app_url') #>> '{}', '')), ''),
    'web', nullif(trim(coalesce(app.center_setting(p_studio, 'web_app_url') #>> '{}', '')), ''),
    'site', rtrim(coalesce(nullif(app.booking_settings(p_studio)->>'site_url', ''), 'https://www.shaanfitness.com'), '/'));
$$;

create or replace function app.app_links_text(p_studio uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare l jsonb := app.app_links(p_studio); v_name text;
begin
  if l->>'android' is null and l->>'ios' is null and l->>'web' is null then return ''; end if;
  select name into v_name from public.studios where id = p_studio;
  return 'Get the ' || coalesce(v_name, 'Shaan Fitness') || ' app:' || E'\n'
    || coalesce('Android: ' || (l->>'android') || E'\n', '')
    || coalesce('iPhone: ' || (l->>'ios') || E'\n', '')
    || case when l->>'android' is null and l->>'ios' is null then (l->>'web') || E'\n' else '' end
    || E'\n';
end $$;

-- Day Club's lowest monthly price (start times anyone can book), for "from Rs. 999 a month".
create or replace function app.dayclub_from(p_studio uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select min(app.slot_price(s.prices, t.t))
  from public.online_slots s
  cross join lateral (select app.booking_program(app.booking_settings(p_studio), 'dayclub') as p) pr
  cross join lateral (select x as t from jsonb_array_elements(coalesce(pr.p->'terms', '[]'::jsonb)) x where (x->>'days')::int = 28 limit 1) t
  where s.studio_id = p_studio and s.program = 'dayclub' and s.active and not s.restricted;
$$;

-- ---------------------------------------------------------------------------
-- The website's calls
-- ---------------------------------------------------------------------------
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
    'booked_week', (select count(*) from public.online_bookings b where b.studio_id = v_studio and b.status = 'paid' and b.paid_at > now() - interval '7 days'),
    'programs', (select coalesce(jsonb_agg(p || jsonb_build_object('window', app.booking_window(v_studio, p, cfg)) order by ord), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) with ordinality t(p, ord)
                 where coalesce((p->>'active')::boolean, true)),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
                       'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'),
                       'note', s.note, 'capacity', s.capacity, 'prices', s.prices, 'list_prices', s.list_prices, 'restricted', s.restricted)
                       order by s.program, s.start_time), '[]'::jsonb)
              from public.online_slots s where s.studio_id = v_studio and s.active));
end $$;

create or replace function public.booking_availability(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; v_start date; v_end date;
begin
  if v_studio is null then raise exception 'Online booking is closed right now.'; end if;
  cfg := app.booking_settings(v_studio);
  v_prog := app.booking_program(cfg, p->>'program');
  if v_prog is null then raise exception 'Choose a program.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  return jsonb_build_object(
    'start', v_start, 'end', v_end, 'window', app.booking_window(v_studio, v_prog, cfg),
    'founding', app.booking_founding(v_studio, cfg),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'label', s.label, 'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'), 'note', s.note,
        'capacity', s.capacity, 'left', greatest(s.capacity - app.slot_taken(s.id, v_start, v_end), 0),
        'price', app.slot_price(s.prices, v_term), 'general_price', app.slot_list_price(s.list_prices, v_term), 'restricted', s.restricted)
        order by s.start_time), '[]'::jsonb)
      from public.online_slots s
      where s.studio_id = v_studio and s.program = v_prog->>'code' and s.active and app.slot_price(s.prices, v_term) is not null));
end $$;

create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text;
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
  if sl.restricted then raise exception 'This time is by request. Send a request and we will call you to confirm it.'; end if;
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
    raise exception 'Payment could not be started (%). Please try again in a minute, or call us.',
      coalesce(v_order->'body'->'error'->>'description', 'Razorpay ' || coalesce(v_order->>'status', 'error'));
  end if;
  update public.online_bookings set rzp_order_id = v_order->'body'->>'id' where id = b.id returning * into b;
  return app.booking_pay_payload(b);
end $$;

-- A by-request time (early mornings, late evenings), or a time chosen before booking opens: no payment yet, the front
-- desk calls to confirm it. Asking again for the same time updates the same request.
--   p: studio?, slot_id, term, start?, name, phone, email?, session?, source?, website (robots)
create or replace function public.booking_request(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_list numeric; v_name text; v_digits text; v_phone text; v_email text; v_why text; v_slot_text text;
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
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if sl.restricted then v_why := 'restricted';
  elsif not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then v_why := 'presale';
  else raise exception 'This time can be booked and paid for right away.';
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;
  v_list := app.slot_list_price(sl.list_prices, v_term);

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and status = 'requested' and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many requests right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and status = 'requested' and created_at > now() - interval '7 days'
  order by created_at desc limit 1;
  if b.id is not null then
    update public.online_bookings set name = v_name, email = coalesce(v_email, email), term = v_term->>'code', term_label = v_term->>'label',
      start_date = v_start, end_date = v_end, amount = v_price, general_price = case when v_list > v_price then v_list end
    where id = b.id returning * into b;
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and status = 'requested' and created_at > now() - interval '1 day') >= 3 then
    raise exception 'We have your requests. Our team will call you, or WhatsApp us.';
  end if;

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label,
      'request', v_why),
    v_start, v_end, v_price, case when v_list > v_price then v_list end, false,
    v_name, v_phone, v_email, '{}'::jsonb, left(nullif(trim(coalesce(p->>'page', '')), ''), 80), 'requested', null,
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;
  perform app.track_event(v_studio, b.session, 'lead', b.program, b.amount, b.source);
  perform app.booking_lead(b.id, v_why);
  return jsonb_build_object('mode', 'request', 'token', b.token);
end $$;

create or replace function app.booking_lead(p_id uuid, p_why text)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.online_bookings; m public.members; v_first text; v_last text; v_note text;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or b.lead_at is not null then return; end if;
  select x.* into m from public.members x
  where x.studio_id = b.studio_id and x.deleted_at is null and app.same_phone(x.phone, b.phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := left(split_part(b.name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(b.name, length(split_part(b.name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date)
    values (b.studio_id, 'enquiry', v_first, v_last, b.phone, b.email, 'Website', app.today(b.studio_id))
    returning * into m;
  end if;
  v_note := case p_why when 'request' then 'Asked to book on the website: '
                       when 'restricted' then 'Asked for a by-request time on the website: '
                       when 'presale' then 'Chose a time on the website before booking opened: '
                       else 'Started booking on the website but didn''t finish paying: ' end
    || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || ', Rs. ' || app.money_text(b.amount) || '.'
    || coalesce(' ' || nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), ''), '')
    || coalesce(' Came from: ' || app.source_name(b.source) || '.', '')
    || case p_why when 'request' then ' Online payments are not set up yet: call to confirm the seat and take the payment.'
                  when 'restricted' then ' This time is by request: call to approve it (or offer another time) and take the payment.'
                  when 'presale' then ' Call or WhatsApp them when booking opens, or take the payment at the desk.'
                  else ' Call to help them finish.' end;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, expected_amount, source)
  values (b.studio_id, m.id, 'Ready To Sign Up', now(), 'open', 'Phone', v_note, b.amount, 'system')
  on conflict do nothing;
  perform app.add_alert(b.studio_id, 'booking', m.id,
    case p_why when 'request' then b.name || ' wants to book ' || b.program_name
               when 'restricted' then b.name || ' asked for ' || b.program_name || ' at ' || coalesce(b.plan->>'start', '') || ' (by request)'
               when 'presale' then b.name || ' chose ' || b.program_name || ' before booking opened'
               else b.name || ' didn''t finish booking ' || b.program_name end,
    v_note, '/online-bookings', b.id);
  update public.online_bookings set lead_at = now(), member_id = coalesce(member_id, m.id) where id = b.id;
end $$;

-- ---------------------------------------------------------------------------
-- Messages: email bodies, the welcome, what goes out
-- ---------------------------------------------------------------------------
alter table public.messages add column if not exists html text;                -- an email's designed version (the body is its plain text)
alter table public.messages add column if not exists scope text;               -- 'website': sent while YDL sends the rest
alter table public.messages add column if not exists provider_id text;         -- the WhatsApp service's or mailbox's id for it
alter table public.messages drop constraint if exists messages_scope_check;
alter table public.messages add constraint messages_scope_check check (scope is null or scope = 'website');
alter table public.messages drop constraint if exists messages_status_check;
alter table public.messages add constraint messages_status_check check (status in ('queued', 'sending', 'sent', 'failed', 'skipped'));

create or replace function app.html_escape(t text)
returns text language sql immutable as $$
  select replace(replace(replace(replace(coalesce(t, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;');
$$;

-- Plain text as HTML: links made clickable, line breaks kept.
create or replace function app.text_html(t text)
returns text language sql immutable as $$
  select replace(regexp_replace(app.html_escape(t), '(https?://[^\s<]+)', '<a href="\1" style="color:#C8102E;word-break:break-all">\1</a>', 'g'), E'\n', '<br>');
$$;

-- One email: the studio's name on top, the message, one button, and the studio's address and number at the foot.
-- Tables and inline styles only, so it looks the same in Gmail, Outlook and phone mail apps.
create or replace function app.email_html(p_studio uuid, p_heading text, p_inner text, p_button text default null, p_url text default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare st public.studios; v_phone text; v_addr text;
begin
  select * into st from public.studios where id = p_studio;
  v_phone := coalesce(nullif(st.settings->'website'->>'phone', ''), st.mobile);
  v_addr := concat_ws(', ', nullif(st.street1, ''), nullif(st.street2, ''), nullif(st.locality, ''), nullif(st.city, ''));
  return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'
    || app.html_escape(p_heading) || '</title></head>'
    || '<body style="margin:0;padding:0;background:#EEF0F6;-webkit-text-size-adjust:100%">'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#EEF0F6"><tr><td align="center" style="padding:24px 12px">'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:560px;background:#FFFFFF;border-radius:14px;overflow:hidden;'
    || 'font-family:''Century Gothic'',''Trebuchet MS'',Arial,Helvetica,sans-serif;color:#14182E">'
    || '<tr><td style="background:#080C24;padding:20px 28px;border-bottom:4px solid #E8283B">'
    || '<span style="color:#FFFFFF;font-size:19px;font-weight:bold;letter-spacing:3px">' || upper(app.html_escape(coalesce(st.name, 'Shaan Fitness'))) || '</span></td></tr>'
    || '<tr><td style="padding:28px 28px 30px">'
    || '<h1 style="margin:0 0 14px;font-size:22px;line-height:1.3;color:#080C24">' || app.html_escape(p_heading) || '</h1>'
    || coalesce(p_inner, '')
    || case when p_button is not null and p_url is not null then
         '<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:24px 0 0"><tr><td style="background:#E8283B;border-radius:10px">'
         || '<a href="' || app.html_escape(p_url) || '" style="display:inline-block;padding:13px 22px;color:#FFFFFF;font-size:15px;font-weight:bold;text-decoration:none">'
         || app.html_escape(p_button) || '</a></td></tr></table>' else '' end
    || '</td></tr>'
    || '<tr><td style="background:#F6F7FB;padding:18px 28px;font-size:12px;line-height:1.6;color:#5A607A">'
    || app.html_escape(coalesce(st.name, '')) || coalesce('<br>' || app.html_escape(nullif(v_addr, '')), '')
    || coalesce('<br>Call or WhatsApp ' || app.html_escape(v_phone), '') || '</td></tr>'
    || '</table></td></tr></table></body></html>';
end $$;

create or replace function app.app_links_html(p_studio uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare l jsonb := app.app_links(p_studio); v text := '';
begin
  if l->>'android' is null and l->>'ios' is null and l->>'web' is null then return ''; end if;
  if l->>'android' is not null then v := v || '<a href="' || app.html_escape(l->>'android') || '" style="color:#C8102E;font-weight:bold">Android app</a>'; end if;
  if l->>'ios' is not null then v := v || case when v <> '' then ' &nbsp;·&nbsp; ' else '' end || '<a href="' || app.html_escape(l->>'ios') || '" style="color:#C8102E;font-weight:bold">iPhone app</a>'; end if;
  if v = '' then v := '<a href="' || app.html_escape(l->>'web') || '" style="color:#C8102E;font-weight:bold">Open the app</a>'; end if;
  return '<p style="margin:20px 0 0;font-size:14px;line-height:1.7;color:#14182E">Get the app for your workouts, diet plan and progress:<br>' || v || '</p>';
end $$;

-- The receipt email for a paid online booking.
create or replace function app.receipt_email_html(p_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare b public.online_bookings; v_url text; v_rows text := ''; r text[];
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null then return null; end if;
  v_url := (app.app_links(b.studio_id)->>'site') || '/booking/receipt/' || b.token;
  foreach r slice 1 in array array[
      array['Receipt', coalesce(b.receipt_no, '-')],
      array['Paid', 'Rs. ' || to_char(round(b.amount), 'FM99,99,99,999') || coalesce(' by ' || nullif(upper(b.rzp_method), ''), ' online')],
      array['Plan', b.program_name || ' · ' || b.term_label],
      array['Time', b.slot_text],
      array['Starts', to_char(b.start_date, 'FMDy, FMDD Mon YYYY')],
      array['Ends', to_char(b.end_date, 'FMDD Mon YYYY')]] loop
    v_rows := v_rows || '<tr><td style="padding:9px 12px 9px 0;color:#5A607A;font-size:14px;width:84px;vertical-align:top;border-bottom:1px solid #E3E6EF">'
      || app.html_escape(r[1]) || '</td><td style="padding:9px 0;font-size:15px;font-weight:bold;border-bottom:1px solid #E3E6EF">' || app.html_escape(r[2]) || '</td></tr>';
  end loop;
  return app.email_html(b.studio_id, 'Payment received. Welcome, ' || split_part(b.name, ' ', 1) || '!',
    '<p style="margin:0 0 18px;font-size:15px;line-height:1.6">Thank you for joining. Here is your receipt. We will call you to confirm your first session; please arrive 10 minutes early on your start date.</p>'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' || v_rows || '</table>'
    || app.app_links_html(b.studio_id),
    'View and download your receipt', v_url);
end $$;

-- The welcome email for a new enquiry (the same words as the WhatsApp welcome).
create or replace function app.welcome_email_html(p_studio uuid, p_first text, p_text text)
returns text language plpgsql stable security definer set search_path = '' as $$
declare l jsonb := app.app_links(p_studio); v_name text;
begin
  select name into v_name from public.studios where id = p_studio;
  return app.email_html(p_studio, 'Welcome to ' || coalesce(v_name, 'Shaan Fitness'),
    '<p style="margin:0;font-size:15px;line-height:1.7">' || app.text_html(p_text) || '</p>', 'Visit our website', l->>'site');
end $$;

create or replace function app.default_whatsapp_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "instance_id": null, "number": null, "send_scope": "website",
  "birthday": true, "balance_due": true, "on_expiry": true, "before_expiry": true, "after_expiry": true, "irregular": true,
  "on_enquiry": true, "on_bill": true, "on_paid_balance": false,
  "auto_resend": true, "internationalization": true, "customized_bill": true,
  "salutation": "Dear", "before_expiry_days": 3, "after_expiry_days": 7, "irregular_days": 10,
  "birthday_template": "", "irregular_template": "", "enquiry_template": "", "customized_bill_template": "",
  "suffix_bill": "Feel free to contact us in case of any queries.",
  "suffix_before_expiry": "Renew Immediately to continue using the services.",
  "suffix_after_expiry": "Renew Immediately to continue using the services.",
  "suffix_on_expiry": "Renew Immediately to continue using the services.",
  "suffix_balance_due": "Renew Immediately to continue using the services.",
  "suffix_paid_balance": "Thank you for your payment."
}'::jsonb $$;

create or replace function app.default_sms_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "sender_id": null, "entity_id": null,
  "on_enquiry": false, "on_birthday": false, "before_expiry": false, "on_expiry": false, "on_bill": false,
  "templates": []
}'::jsonb $$;

create or replace function app.whatsapp_setting(p_studio uuid, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(s.settings->'whatsapp'->p_key, app.default_whatsapp_settings()->p_key) from public.studios s where s.id = p_studio;
$$;

create or replace function public.save_message_settings(p_studio uuid, p_channel text, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_def jsonb; v_new jsonb; k text;
begin
  perform app.require(p_studio, 'broadcast', 'on', 'change the message settings');
  if p_channel = 'whatsapp' then v_def := app.default_whatsapp_settings();
  elsif p_channel = 'sms' then v_def := app.default_sms_settings();
  else raise exception 'Unknown channel'; end if;
  if ((p ? 'provider') or (p ? 'send_scope')) and not app.is_owner(p_studio) then raise exception 'Only the owner can connect a message service'; end if;
  select coalesce(settings->p_channel, '{}'::jsonb) into v_new from public.studios where id = p_studio;
  for k in select jsonb_object_keys(p) loop
    if not (v_def ? k) then raise exception 'Unknown setting: %', k; end if;
    v_new := v_new || jsonb_build_object(k, p->k);
  end loop;
  if p_channel = 'whatsapp' then
    if coalesce(v_new->>'provider', 'none') not in ('none', 'ultramsg', 'greenapi', 'cloud_api') then raise exception 'Unknown WhatsApp service'; end if;
    if coalesce(v_new->>'send_scope', 'website') not in ('website', 'all') then raise exception 'Choose which messages this app sends'; end if;
    if coalesce(v_new->>'salutation', 'Dear') not in ('Dear', 'Hello', 'Respected', 'Hi', 'Hey', 'Greetings') then raise exception 'Unknown salutation'; end if;
    if coalesce((v_new->>'before_expiry_days')::int, 3) not between 1 and 60 or coalesce((v_new->>'after_expiry_days')::int, 7) not between 1 and 60
       or coalesce((v_new->>'irregular_days')::int, 10) not between 3 and 90 then
      raise exception 'Days should be between 1 and 60 (irregular: 3 to 90)';
    end if;
  else
    if coalesce(v_new->>'provider', 'none') not in ('none', 'msg91', 'fast2sms', 'textlocal') then raise exception 'Unknown SMS service'; end if;
    if v_new->>'sender_id' is not null and v_new->>'sender_id' !~ '^[A-Za-z]{6}$' then raise exception 'The sender ID (header) is 6 letters, e.g. SHAANF'; end if;
    if jsonb_typeof(coalesce(v_new->'templates', '[]'::jsonb)) <> 'array' then raise exception 'Templates should be a list'; end if;
  end if;
  update public.studios set settings = jsonb_set(settings, array[p_channel], v_new) where id = p_studio;
end $$;

create or replace function app.whatsapp_text(p_kind text, m public.members, p jsonb default '{}')
returns text language plpgsql stable security definer set search_path = '' as $$
declare w jsonb; v_tpl text; v_hi text; v_text text; v_app text; v_links jsonb := app.app_links(m.studio_id); v_from numeric := app.dayclub_from(m.studio_id);
begin
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = m.studio_id;
  v_app := nullif(trim(coalesce(app.center_setting(m.studio_id, 'web_app_url') #>> '{}', '')), '');
  v_hi := (w->>'salutation') || ' ' || trim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')) || ',';
  v_tpl := nullif(trim(coalesce(w->>(p_kind || '_template'), '')), '');
  v_text := case p_kind
    when 'birthday' then coalesce(v_tpl, v_hi || ' Hope your special day brings you all that your heart desire! Happy Birthday From {fitness_center_name} Family.')
    when 'irregular' then coalesce(v_tpl, 'Hi {cust_first_name} {cust_last_name}, ' || E'\n\n' || 'It has been long time you have visited our center. ' || E'\n\n'
                                              || 'Please visit us and let us restart this wonderful journey together - {fitness_center_name}')
    -- The welcome (as YDL sends it): the app to install, the website, and how to reach the studio.
    when 'enquiry' then coalesce(v_tpl, 'Hi {cust_first_name}, welcome to {fitness_center_name}!' || E'\n\n'
                                            || 'Thank you for your interest. Our team will call you shortly.' || E'\n\n'
                                            || app.app_links_text(m.studio_id)
                                            || 'Website: {site_url}' || E'\n'
                                            || case when v_from is not null then 'Day Club, from Rs. {dayclub_from} a month: {site_url}/day-club' || E'\n' else '' end
                                            || 'Call us: {fitness_center_phone}')
    when 'bill' then case when (w->>'customized_bill')::boolean and nullif(trim(coalesce(w->>'customized_bill_template', '')), '') is not null
                          then w->>'customized_bill_template'
                          else v_hi || E'\n\n' || 'Thanks for subscribing ''{membership}'', Your Total Billing Amount is Rs. {total_amount}. '
                               || case when v_app is not null then 'You can see your plan and receipts in our app : ' || E'\n' || '{web_app_url}' else '' end
                               || E'\n' || coalesce(w->>'suffix_bill', '') end
    when 'before_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) is expiring in {days} Days ({end_date}). ' || coalesce(w->>'suffix_before_expiry', '')
    when 'on_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) is expiring today. ' || coalesce(w->>'suffix_on_expiry', '')
    when 'after_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) has expired {days} Days ago. ' || coalesce(w->>'suffix_after_expiry', '')
    when 'balance_due' then v_hi || E'\n' || 'A balance of Rs. {balance_amount} is due for your Membership Plan ({membership}). ' || coalesce(w->>'suffix_balance_due', '')
    when 'paid_balance' then v_hi || E'\n' || 'We have received Rs. {amount} for your Membership Plan ({membership}). Balance remaining: Rs. {balance_amount}. '
                                 || coalesce(w->>'suffix_paid_balance', '')
  end;
  return app.render_message(v_text, m, jsonb_build_object('site_url', v_links->>'site', 'android_app_url', coalesce(v_links->>'android', ''),
    'ios_app_url', coalesce(v_links->>'ios', ''), 'dayclub_from', app.money_text(v_from)) || coalesce(p, '{}'::jsonb));
end $$;

create or replace function app.message_on_enquiry()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_text text; v_scope text := case when new.source_promotion = 'Website' then 'website' end;
begin
  if new.kind = 'enquiry' and coalesce((app.whatsapp_setting(new.studio_id, 'on_enquiry') #>> '{}')::boolean, false) then
    v_text := app.whatsapp_text('enquiry', new);
    v_id := app.queue_message(new, 'whatsapp', 'enquiry', v_text, null, 'enquiry:' || new.id);
    update public.messages set scope = v_scope where id = v_id;
    -- And by email, when they gave one.
    v_id := app.queue_message(new, 'email', 'enquiry', v_text, 'Welcome to ' || (select name from public.studios where id = new.studio_id), 'enquiry:' || new.id);
    update public.messages set scope = v_scope, html = app.welcome_email_html(new.studio_id, new.first_name, v_text) where id = v_id;
  end if;
  return null;
end $$;

create or replace function app.booking_finalize(p_id uuid, p_payment text, p_signature text, p_via text, p_method text default null)
returns public.online_bookings language plpgsql security definer set search_path = '' as $$
declare
  b public.online_bookings; sl public.online_slots; st public.studios; m public.members; cfg jsonb; v_prog jsonb; v_term jsonb;
  v_plan uuid; v_sub public.subscriptions; v_pay public.payments; v_rate numeric := 0; v_net numeric; v_total numeric; v_taken int;
  v_url text; v_text text; v_first text; v_last text; v_summary text; v_msg uuid;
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
  v_net := b.amount;
  if v_rate > 0 then
    v_net := floor(b.amount / (1 + v_rate / 100) * 100) / 100;
    if v_net + round(v_net * v_rate / 100, 2) > b.amount then v_net := v_net - 0.01; end if;
  end if;

  v_plan := app.online_plan(b.studio_id, v_prog, v_term);
  insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, sessions_total,
    base_price, selling_price, gst_rate, note, batch_id, balance_due_date)
  values (b.studio_id, m.id, v_plan, case when v_prog->>'kind' = 'pt' then 'pt' else 'gym' end, app.today(b.studio_id), b.start_date, b.end_date,
    nullif(b.plan->>'sessions', '')::int, coalesce(b.general_price, b.amount), v_net, v_rate,
    left('Booked online: ' || b.slot_text || '. Razorpay ' || coalesce(p_payment, '') || case when b.founding then '. Founding member.' else '' end, 500),
    sl.batch_id, b.start_date)
  returning * into v_sub;
  select total_amount into v_total from public.subscriptions where id = v_sub.id;
  insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status, reference, note)
  values (b.studio_id, m.id, v_sub.id, 'payment', 'subscription', app.today(b.studio_id), least(b.amount, v_total), 'RazorPay', 'paid',
    p_payment, 'Paid online' || coalesce(' (' || p_method || ')', ''))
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

  -- The receipt on WhatsApp (in place of the usual new-bill message) and by email.
  select * into m from public.members where id = m.id;
  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/booking/receipt/' || b.token;
  v_text := 'Hi ' || m.first_name || ', welcome to ' || st.name || '.' || E'\n\n'
    || 'Payment received: Rs. ' || app.money_text(b.amount) || ' for ' || b.program_name || ' (' || b.term_label || ').' || E'\n'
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
    || '. Rs. ' || app.money_text(b.amount) || ' paid by Razorpay.'
    || case when b.founding then ' Founding member: keeps this price on on-time renewals, free body-composition assessment.' else '' end
    || case when b.over_capacity then ' This start time was already full when the payment came in: offer another time.' else '' end
    || coalesce(' ' || v_summary, '') || coalesce(' Came from: ' || app.source_name(b.source) || '.', '') || ' Call to welcome them and fix their first session.',
    v_sub.id, 'system')
  on conflict do nothing;
  perform app.track_event(b.studio_id, b.session, 'paid', b.program, b.amount, b.source);
  perform app.add_alert(b.studio_id, 'booking', m.id, b.name || ' booked ' || b.program_name || ' online',
    b.term_label || ' from ' || to_char(b.start_date, 'FMDD Mon') || ' · ' || b.slot_text || ' · Rs. ' || app.money_text(b.amount) || ' paid',
    '/online-bookings', b.id);
  return b;
end $$;

create or replace function public.booking_plan_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_summary text; v_url text; v_text text; v_source jsonb := app.clean_source(p->'source'); v_msg uuid;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  v_prog := app.booking_program(cfg, p->>'recommended');
  if v_prog is null then raise exception 'Choose a program first.'; end if;
  -- Only letters and spaces: this goes into a message sent from the studio's number.
  v_name := left(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g'), 40);
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30
     or (select count(*) from public.follow_ups f join public.members x on x.id = f.member_id
         where x.studio_id = v_studio and app.same_phone(x.phone, v_phone) and f.notes like 'Asked for their plan on WhatsApp%' and f.created_at > now() - interval '1 day') >= 2 then
    return jsonb_build_object('ok', true);   -- already sent today: no second message
  end if;
  v_summary := nullif(left(trim(coalesce(p->'consult'->>'summary', '')), 600), '');

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := coalesce(nullif(split_part(v_name, ' ', 1), ''), 'Website');
    v_last := left(nullif(trim(substr(v_name, length(split_part(v_name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio),
            case when v_summary is not null then 'Website consultation: ' || v_summary end)
    returning * into m;
  end if;

  v_url := rtrim(coalesce(nullif(cfg->>'site_url', ''), 'https://www.shaanfitness.com'), '/') || '/book?plan=' || (v_prog->>'code');
  v_text := 'Hi ' || coalesce(nullif(split_part(v_name, ' ', 1), ''), m.first_name) || ', here is the plan our consultation picked for you at Shaan Fitness:' || E'\n\n'
    || (v_prog->>'name') || coalesce(': ' || (v_prog->>'format'), '') || '.' || E'\n\n'
    || 'See the live times and prices and book your seat: ' || v_url || E'\n'
    || 'Questions? Reply here and a coach will help.';
  v_msg := app.queue_message(m, 'whatsapp', 'enquiry', v_text, null, 'plan:' || m.id || ':' || to_char(now(), 'YYYYMMDD'));
  update public.messages set scope = 'website' where id = v_msg;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
  values (v_studio, m.id, 'Ready To Sign Up', now(), 'open', 'Phone',
    'Asked for their plan on WhatsApp: ' || (v_prog->>'name') || ' recommended.' || coalesce(' ' || v_summary, '')
    || coalesce(' Came from: ' || app.source_name(v_source) || '.', '') || ' Call to help them pick a time and book.', 'system')
  on conflict do nothing;
  perform app.add_alert(v_studio, 'booking', m.id, coalesce(nullif(v_name, ''), m.first_name) || ' asked for their plan: ' || (v_prog->>'name'),
    coalesce(v_summary, 'From the website consultation.'), '/online-bookings', null);
  perform app.track_event(v_studio, p->>'session', 'lead', v_prog->>'code', null, v_source);
  return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------------
-- The sender: every minute, the waiting WhatsApp messages and emails go out
-- ---------------------------------------------------------------------------
-- One HTTP call through the http extension (the local test database has none, so the tests replace this).
create or replace function app.http_call(p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 10000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare s text := app.ext_schema('http'); v_status int; v_content text;
begin
  if s is null then raise exception 'Sending needs the http extension (Supabase › Database › Extensions › http)'; end if;
  perform set_config('http.timeout_msec', p_timeout_ms::text, true);
  begin execute format('select %I.http_set_curlopt(''CURLOPT_TIMEOUT_MS'', %L)', s, p_timeout_ms::text); exception when others then null; end;
  execute format('select r.status, r.content from %1$I.http(($1::%1$I.http_method, $2, coalesce((select array_agg(%1$I.http_header(h.key, h.value)) '
                 || 'from jsonb_each_text($3) h), array[]::%1$I.http_header[]), $4, $5)::%1$I.http_request) r', s)
    into v_status, v_content
    using upper(p_method), p_url, coalesce(p_headers, '{}'::jsonb), p_type, p_body;
  return jsonb_build_object('status', v_status, 'body', left(coalesce(v_content, ''), 4000));
end $$;

create or replace function app.try_json(p text)
returns jsonb language plpgsql immutable as $$
begin return p::jsonb; exception when others then return null; end $$;

-- Percent-encoding for a form field (UTF-8), byte by byte.
create or replace function app.urlencode(p text)
returns text language sql immutable as $$
  select coalesce(string_agg(case when (y.b between 48 and 57) or (y.b between 65 and 90) or (y.b between 97 and 122) or y.b in (45, 46, 95, 126)
                                  then chr(y.b) else '%' || upper(lpad(to_hex(y.b), 2, '0')) end, '' order by y.i), '')
  from (select get_byte(t.x, i) as b, i
        from (select convert_to(coalesce(p, ''), 'UTF8') as x) t, generate_series(0, octet_length(t.x) - 1) i) y;
$$;

-- Whether WhatsApp and email are connected, and which messages go out.
create or replace function app.channel_state(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'whatsapp', coalesce(app.whatsapp_setting(p_studio, 'provider') #>> '{}', 'none') <> 'none'
                and nullif(trim(coalesce(app.whatsapp_setting(p_studio, 'instance_id') #>> '{}', '')), '') is not null
                and exists (select 1 from public.studio_secrets x where x.studio_id = p_studio and x.key = 'whatsapp_token'),
    'whatsapp_provider', coalesce(app.whatsapp_setting(p_studio, 'provider') #>> '{}', 'none'),
    'email', nullif(trim(coalesce(s.settings->'email'->>'host', '')), '') is not null
             and nullif(trim(coalesce(s.settings->'email'->>'username', '')), '') is not null
             and exists (select 1 from public.studio_secrets x where x.studio_id = p_studio and x.key = 'smtp_password'),
    'email_from', nullif(trim(coalesce(s.settings->'email'->>'username', '')), ''),
    'scope', coalesce(app.whatsapp_setting(p_studio, 'send_scope') #>> '{}', 'website'),
    'http', app.http_ready(),
    'waiting', (select count(*) from public.messages m where m.studio_id = p_studio and m.status = 'queued' and m.channel in ('whatsapp', 'email')))
  from public.studios s where s.id = p_studio;
$$;

create or replace function app.channel_ready(p_studio uuid, p_channel text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.channel_state(p_studio)->>p_channel)::boolean, false);
$$;

-- WhatsApp: {ok, id} or {ok: false, error}.
create or replace function app.deliver_whatsapp(x public.messages)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare w jsonb; v_tok text; v_inst text; v_to text := regexp_replace(coalesce(x.to_address, ''), '\D', '', 'g'); r jsonb; j jsonb; v_ok boolean;
begin
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = x.studio_id;
  select value into v_tok from public.studio_secrets where studio_id = x.studio_id and key = 'whatsapp_token';
  v_inst := nullif(trim(coalesce(w->>'instance_id', '')), '');
  if v_tok is null or v_inst is null or coalesce(w->>'provider', 'none') = 'none' then return jsonb_build_object('ok', false, 'wait', true); end if;
  if length(v_to) = 10 then v_to := '91' || v_to; end if;
  if length(v_to) not between 11 and 15 then return jsonb_build_object('ok', false, 'error', 'Not a WhatsApp number: ' || x.to_address); end if;
  if w->>'provider' = 'ultramsg' then
    r := app.http_call('POST', 'https://api.ultramsg.com/' || v_inst || '/messages/chat', '{}', 'application/x-www-form-urlencoded',
           'token=' || app.urlencode(v_tok) || '&to=' || app.urlencode('+' || v_to) || '&body=' || app.urlencode(x.body), 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and coalesce(j->>'sent', '') = 'true';
    return jsonb_build_object('ok', v_ok, 'id', j->>'id', 'error', case when not v_ok then coalesce(j->>'error', j->>'message', 'UltraMsg ' || (r->>'status') || ': ' || left(r->>'body', 200)) end);
  elsif w->>'provider' = 'greenapi' then
    r := app.http_call('POST', 'https://api.green-api.com/waInstance' || v_inst || '/sendMessage/' || v_tok, '{}', 'application/json',
           jsonb_build_object('chatId', v_to || '@c.us', 'message', x.body)::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j->>'idMessage' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j->>'idMessage', 'error', case when not v_ok then coalesce(j->>'message', 'Green API ' || (r->>'status') || ': ' || left(r->>'body', 200)) end);
  elsif w->>'provider' = 'cloud_api' then
    r := app.http_call('POST', 'https://graph.facebook.com/v21.0/' || v_inst || '/messages', jsonb_build_object('Authorization', 'Bearer ' || v_tok), 'application/json',
           jsonb_build_object('messaging_product', 'whatsapp', 'to', v_to, 'type', 'text', 'text', jsonb_build_object('preview_url', true, 'body', x.body))::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j#>>'{messages,0,id}' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j#>>'{messages,0,id}', 'error', case when not v_ok then coalesce(j#>>'{error,message}', 'Cloud API ' || (r->>'status')) end);
  end if;
  return jsonb_build_object('ok', false, 'wait', true);
end $$;

-- Email: the website's worker takes it to the studio's mailbox (SMTP) and sends it from there.
create or replace function app.deliver_email(x public.messages)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare st public.studios; e jsonb; v_pass text; v_host text; v_user text; v_port int; r jsonb; j jsonb; v_ok boolean;
begin
  select * into st from public.studios where id = x.studio_id;
  e := app.default_email_settings() || coalesce(st.settings->'email', '{}'::jsonb);
  v_host := lower(nullif(trim(coalesce(e->>'host', '')), ''));
  v_user := nullif(trim(coalesce(e->>'username', '')), '');
  select value into v_pass from public.studio_secrets where studio_id = x.studio_id and key = 'smtp_password';
  if v_host is null or v_user is null or v_pass is null then return jsonb_build_object('ok', false, 'wait', true); end if;
  v_port := coalesce(nullif(e->>'port', '')::int, case when e->>'security' = 'SSL' then 465 else 587 end);
  r := app.http_call('POST', (app.app_links(x.studio_id)->>'site') || '/mail/send', '{}', 'application/json', jsonb_strip_nulls(jsonb_build_object(
    'host', v_host, 'port', v_port, 'secure', case when v_port = 465 then 'ssl' else 'starttls' end,
    'user', v_user, 'pass', v_pass, 'from', v_user, 'from_name', coalesce(nullif(trim(e->>'sender_name'), ''), st.name),
    'reply_to', nullif(lower(trim(coalesce(st.email, ''))), lower(v_user)), 'to', x.to_address, 'to_name', x.to_name,
    'subject', coalesce(nullif(x.subject, ''), st.name), 'text', x.body, 'html', x.html))::text, 25000);
  j := app.try_json(r->>'body');
  v_ok := (r->>'status')::int = 200 and coalesce((j->>'ok')::boolean, false);
  return jsonb_build_object('ok', v_ok, 'id', j->>'id', 'error', case when not v_ok then coalesce(j->>'error', 'Mail relay ' || (r->>'status')) end);
end $$;

-- Runs every minute. Messages the website made (receipts, welcomes, plans), and anything sent by hand (tests, bulk,
-- one client), always go; the other automatic ones only when the owner chose "all" (YDL sends them meanwhile).
create or replace function app.run_message_sender(p_limit int default 30)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare x public.messages; r jsonb; v_n int := 0; v_t0 timestamptz := clock_timestamp();
begin
  update public.messages m set status = 'skipped', attempts = greatest(m.attempts, 3),
    error = 'Not sent: YDL sends this one while it is in use. To send these from this app, choose "All automatic messages" in WhatsApp settings.'
  where m.status = 'queued' and m.channel in ('whatsapp', 'email') and m.scope is null
    and m.source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry', 'after_expiry', 'irregular', 'enquiry', 'bill', 'paid_balance')
    and coalesce(app.whatsapp_setting(m.studio_id, 'send_scope') #>> '{}', 'website') = 'website';
  update public.messages set status = 'skipped', attempts = greatest(attempts, 3),
    error = 'Not sent: it waited more than 2 days. Resend it from Messages History if it is still needed.'
  where status = 'queued' and channel in ('whatsapp', 'email') and send_after < now() - interval '2 days';
  if not app.http_ready() then return 0; end if;
  for x in select m.* from public.messages m
           where m.status = 'queued' and m.channel in ('whatsapp', 'email') and m.send_after <= now() and app.channel_ready(m.studio_id, m.channel)
           order by m.send_after, m.created_at limit least(greatest(coalesce(p_limit, 30), 1), 200)
           for update of m skip locked loop
    exit when clock_timestamp() - v_t0 > interval '40 seconds';
    begin
      r := case x.channel when 'whatsapp' then app.deliver_whatsapp(x) else app.deliver_email(x) end;
    exception when others then r := jsonb_build_object('ok', false, 'error', left(sqlerrm, 300));
    end;
    if coalesce((r->>'wait')::boolean, false) then continue; end if;
    update public.messages set status = case when coalesce((r->>'ok')::boolean, false) then 'sent' else 'failed' end, attempts = attempts + 1,
      sent_at = now(), error = case when coalesce((r->>'ok')::boolean, false) then null else left(coalesce(r->>'error', 'Not sent'), 300) end,
      provider_id = left(r->>'id', 120)
    where id = x.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- For the dashboard: how sending stands.
create or replace function public.message_channels(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not (app.is_desk(p_studio) or app.can(p_studio, 'broadcast', 'on')) then raise exception 'Only the owner and front desk can see this'; end if;
  return app.channel_state(p_studio);
end $$;

-- ---------------------------------------------------------------------------
-- The dashboard
-- ---------------------------------------------------------------------------
create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, m.member_code, m.enquiry_code, app.source_name(b.source) as source, b.source as source_detail,
      (select s.restricted from public.online_slots s where s.id = b.slot_id) as restricted,
      (select coalesce(jsonb_agg(jsonb_build_object('channel', x.channel, 'status', x.status, 'error', x.error, 'at', coalesce(x.sent_at, x.created_at))
                                 order by x.created_at), '[]'::jsonb)
       from public.messages x where b.member_id is not null and x.member_id = b.member_id and x.source in ('bill', 'enquiry')
         and x.created_at >= b.created_at - interval '1 minute' and x.created_at <= coalesce(b.paid_at, b.lead_at, b.created_at) + interval '1 hour') as messages
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;

-- Everyone who enquired on the website: the plan they wanted, the front desk's note, and whether the welcome went out.
create or replace function public.online_enquiry_list(p_studio uuid, p_days int default 30)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select m.id, m.created_at, m.full_name as name, m.phone, m.email, m.kind, m.enquiry_code, m.member_code, m.lead_status,
      (select f.notes from public.follow_ups f where f.member_id = m.id order by f.created_at desc limit 1) as note,
      (select f.status from public.follow_ups f where f.member_id = m.id order by f.created_at desc limit 1) as follow_status,
      (select b.program_name || ' · ' || b.term_label || ' · ' || b.slot_text from public.online_bookings b where b.member_id = m.id order by b.created_at desc limit 1) as wanted,
      (select b.status from public.online_bookings b where b.member_id = m.id order by b.created_at desc limit 1) as booking_status,
      (select coalesce(jsonb_agg(jsonb_build_object('channel', x.channel, 'status', x.status, 'error', x.error, 'at', coalesce(x.sent_at, x.created_at)) order by x.created_at), '[]'::jsonb)
       from public.messages x where x.member_id = m.id and x.source = 'enquiry') as messages
    from public.members m
    where m.studio_id = p_studio and m.deleted_at is null and m.source_promotion = 'Website'
      and m.created_at > now() - make_interval(days => least(greatest(coalesce(p_days, 30), 1), 365))
    order by m.created_at desc limit 300) x);
end $$;

create or replace function public.booking_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; v_today date;
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  cfg := app.booking_settings(p_studio);
  v_today := app.today(p_studio);
  return jsonb_build_object(
    'settings', cfg, 'saved', (select s.settings ? 'booking' from public.studios s where s.id = p_studio),
    'http', app.http_ready(), 'pay', app.pay_ready(p_studio), 'channels', app.channel_state(p_studio),
    'secrets', (select coalesce(jsonb_object_agg(key, updated_at), '{}'::jsonb) from public.studio_secrets
                where studio_id = p_studio and key in ('razorpay_key_secret', 'razorpay_webhook_secret')),
    'founding', app.booking_founding(p_studio, cfg),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
        'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'), 'capacity', s.capacity, 'prices', s.prices,
        'note', s.note, 'batch_id', s.batch_id, 'batch_name', bt.name, 'active', s.active, 'restricted', s.restricted, 'list_prices', s.list_prices,
        'taken', app.slot_taken(s.id, greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today)),
                                      greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today))))
        order by s.program, s.start_time), '[]'::jsonb)
      from public.online_slots s left join public.batches bt on bt.id = s.batch_id where s.studio_id = p_studio),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', bt.id, 'name', bt.name, 'start', to_char(bt.start_time, 'HH24:MI'),
        'end', to_char(bt.end_time, 'HH24:MI')) order by bt.start_time, bt.name), '[]'::jsonb)
      from public.batches bt where bt.studio_id = p_studio and bt.active));
end $$;

create or replace function public.save_online_slots(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare o jsonb; v_ids uuid[] := '{}'; v_id uuid; v_start time; v_end time; v_cap int; v_prices jsonb; v_list jsonb; k text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change online booking'; end if;
  if p is null or jsonb_typeof(p) <> 'array' then raise exception 'The start times are not valid'; end if;
  if jsonb_array_length(p) > 120 then raise exception 'At most 120 start times'; end if;
  for o in select * from jsonb_array_elements(p) loop
    begin
      v_start := (o->>'start')::time; v_end := (o->>'end')::time; v_cap := (o->>'capacity')::int;
    exception when others then raise exception 'Check the times and seats of % %', coalesce(o->>'label', ''), coalesce(o->>'start', '');
    end;
    if v_start is null or v_end is null or v_end <= v_start then raise exception 'A start time ends before it starts (% %)', coalesce(o->>'label', ''), coalesce(o->>'start', ''); end if;
    if v_cap is null or v_cap < 1 or v_cap > 200 then raise exception 'Seats must be between 1 and 200 (% %)', coalesce(o->>'label', ''), o->>'start'; end if;
    v_prices := null;
    if jsonb_typeof(o->'prices') = 'object' then
      v_prices := '{}'::jsonb;
      for k in select jsonb_object_keys(o->'prices') loop
        if nullif(trim(o->'prices'->>k), '') is not null then
          begin
            v_prices := v_prices || jsonb_build_object(k, round((o->'prices'->>k)::numeric));
          exception when others then raise exception 'Prices must be numbers (% %)', coalesce(o->>'label', ''), o->>'start';
          end;
          if (v_prices->>k)::numeric < 1 then raise exception 'Prices must be more than 0 (% %)', coalesce(o->>'label', ''), o->>'start'; end if;
        end if;
      end loop;
      if v_prices = '{}'::jsonb then v_prices := null; end if;
    end if;
    -- The actual price (shown struck through when it is more than the price paid).
    v_list := null;
    if jsonb_typeof(o->'list_prices') = 'object' then
      v_list := '{}'::jsonb;
      for k in select jsonb_object_keys(o->'list_prices') loop
        if nullif(trim(o->'list_prices'->>k), '') is not null then
          begin
            v_list := v_list || jsonb_build_object(k, round((o->'list_prices'->>k)::numeric));
          exception when others then raise exception 'Prices must be numbers (% %)', coalesce(o->>'label', ''), o->>'start';
          end;
          if (v_list->>k)::numeric < 1 then raise exception 'Prices must be more than 0 (% %)', coalesce(o->>'label', ''), o->>'start'; end if;
        end if;
      end loop;
      if v_list = '{}'::jsonb then v_list := null; end if;
    end if;
    v_id := null;
    begin v_id := nullif(o->>'id', '')::uuid; exception when others then v_id := null; end;
    if v_id is not null and exists (select 1 from public.online_slots where id = v_id and studio_id = p_studio) then
      update public.online_slots set program = lower(trim(o->>'program')), label = left(trim(coalesce(o->>'label', '')), 40),
        start_time = v_start, end_time = v_end, capacity = v_cap, prices = v_prices,
        list_prices = case when o ? 'list_prices' then v_list else list_prices end,
        restricted = case when o ? 'restricted' then coalesce((o->>'restricted')::boolean, false) else restricted end,
        note = left(nullif(trim(coalesce(o->>'note', '')), ''), 160),
        batch_id = (select bt.id from public.batches bt where bt.id = nullif(o->>'batch_id', '')::uuid and bt.studio_id = p_studio),
        active = coalesce((o->>'active')::boolean, true)
      where id = v_id;
    else
      insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, list_prices, restricted, note, batch_id, active)
      values (p_studio, lower(trim(o->>'program')), left(trim(coalesce(o->>'label', '')), 40), v_start, v_end, v_cap, v_prices, v_list,
        coalesce((o->>'restricted')::boolean, false),
        left(nullif(trim(coalesce(o->>'note', '')), ''), 160),
        (select bt.id from public.batches bt where bt.id = nullif(o->>'batch_id', '')::uuid and bt.studio_id = p_studio),
        coalesce((o->>'active')::boolean, true))
      on conflict (studio_id, program, start_time) do update set label = excluded.label, end_time = excluded.end_time, capacity = excluded.capacity,
        prices = excluded.prices, note = excluded.note,
        list_prices = case when o ? 'list_prices' then excluded.list_prices else online_slots.list_prices end,
        restricted = case when o ? 'restricted' then excluded.restricted else online_slots.restricted end,
        batch_id = excluded.batch_id, active = excluded.active
      returning id into v_id;
    end if;
    v_ids := v_ids || v_id;
  end loop;
  update public.online_slots set active = false where studio_id = p_studio and not (id = any (v_ids));
end $$;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------
revoke all on function public.booking_request(jsonb) from public;
grant execute on function public.booking_request(jsonb) to anon, authenticated;
revoke all on function public.online_enquiry_list(uuid, int), public.message_channels(uuid) from public, anon;
grant execute on function public.online_enquiry_list(uuid, int), public.message_channels(uuid) to authenticated;
revoke all on function app.run_message_sender(int), app.http_call(text, text, jsonb, text, text, int), app.deliver_whatsapp(public.messages),
  app.deliver_email(public.messages) from public, anon, authenticated;

-- Every minute (Supabase has pg_cron; plain Postgres for tests doesn't).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-send';
      perform cron.schedule('shaan-send', '* * * * *', 'select app.run_message_sender()');
    exception when others then
      raise notice 'Sending not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;
