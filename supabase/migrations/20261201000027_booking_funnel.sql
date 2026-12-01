-- Part 14: Day Club all day; the booking funnel, where visitors came from, and "send me my plan".
-- Day Club now runs 13 start times, 10:00 AM to 6:00 PM, 10 seats each. The 5:00, 5:30 and 6:00 PM evening times are
-- Day Club times (the Evening program is switched off; its bookings are kept). 4:00 and 4:30 PM are new and priced like
-- 3:30 PM until the owner sets their own.
-- The website records each booking step per browser session (no names), and where the visitor came from (campaign
-- tags, the site that sent them), so the dashboard shows where people drop off and which campaigns bring paying
-- members. A visitor can have the plan the consultation recommended sent to their WhatsApp, which also asks the
-- front desk to call them.

-- ---------------------------------------------------------------------------
-- Day Club, 10 AM to 7:30 PM
-- ---------------------------------------------------------------------------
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
      {"code": "dayclub", "name": "SF Day Club", "family": "general", "kind": "gym", "active": true, "format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM", "sale_from": "2026-12-08", "start_from": "2027-01-01", "summary": "Not a crowded gym. A coached studio, at a daytime price.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly progress check-in"],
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
declare v_n int;
begin
  if exists (select 1 from public.online_slots where studio_id = p_studio) then return 0; end if;
  insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, note)
  select p_studio, x.program, x.label, x.s::time, x.e::time, x.cap, x.prices::jsonb, x.note
  from (values
    ('club5am', '5AM Club', '05:00', '05:45', 14, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', null),
    ('dayclub', 'Day Club', '10:00', '11:30', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '10:30', '12:00', 10, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', null),
    ('dayclub', 'Day Club', '11:00', '12:30', 10, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', null),
    ('dayclub', 'Day Club', '11:30', '13:00', 10, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', null),
    ('dayclub', 'Day Club', '14:00', '15:30', 10, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', null),
    ('dayclub', 'Day Club', '14:30', '16:00', 10, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', null),
    ('dayclub', 'Day Club', '15:00', '16:30', 10, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', null),
    ('dayclub', 'Day Club', '15:30', '17:00', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '16:00', '17:30', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '16:30', '18:00', 10, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '17:00', '18:30', 10, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', null),
    ('dayclub', 'Day Club', '17:30', '19:00', 10, '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', null),
    ('dayclub', 'Day Club', '18:00', '19:30', 10, '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', 'One shared steam session a month included'),
    ('advanced', 'Morning group', '06:15', '07:15', 8, null, null),
    ('advanced', 'Morning group', '07:30', '08:30', 8, null, null),
    ('advanced', 'Morning group', '08:45', '09:45', 8, null, null),
    ('advanced', 'Night group', '19:30', '20:30', 8, null, null),
    ('elite', 'Early morning', '05:00', '07:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Morning', '07:00', '10:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Late morning', '10:00', '13:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Afternoon', '14:00', '17:00', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Evening', '17:00', '19:30', 4, null, 'Your coach fixes the exact time with you'),
    ('elite', 'Night', '19:30', '21:00', 4, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Early morning', '05:00', '07:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Morning', '07:00', '10:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Late morning', '10:00', '13:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Afternoon', '14:00', '17:00', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Evening', '17:00', '19:30', 2, null, 'Your coach fixes the exact time with you'),
    ('vip', 'Night', '19:30', '21:00', 2, null, 'Your coach fixes the exact time with you')
  ) as x(program, label, s, e, cap, prices, note);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

do $$
declare s record; v_prices jsonb;
begin
  for s in select id from public.studios loop
    -- The evening start times become Day Club start times (same rows, so their bookings and seats carry over).
    update public.online_slots o set program = 'dayclub', label = 'Day Club'
    where o.studio_id = s.id and o.program = 'evening'
      and not exists (select 1 from public.online_slots d where d.studio_id = s.id and d.program = 'dayclub' and d.start_time = o.start_time);
    update public.online_slots set active = false where studio_id = s.id and program = 'evening';
    -- 4:00 and 4:30 PM, priced like 3:30 PM.
    if exists (select 1 from public.online_slots where studio_id = s.id and program = 'dayclub') then
      select prices into v_prices from public.online_slots where studio_id = s.id and program = 'dayclub' and start_time = '15:30';
      insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices)
      values (s.id, 'dayclub', 'Day Club', '16:00', '17:30', 10, coalesce(v_prices, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}')),
             (s.id, 'dayclub', 'Day Club', '16:30', '18:00', 10, coalesce(v_prices, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}'))
      on conflict (studio_id, program, start_time) do nothing;
      -- 10 members per start time.
      update public.online_slots set capacity = 10 where studio_id = s.id and program = 'dayclub';
    end if;
  end loop;
  -- Settings saved from the dashboard: Evening off, Day Club's new hours.
  update public.studios st set settings = jsonb_set(st.settings, '{booking,programs}', (
      select jsonb_agg(case when p->>'code' = 'evening' then p || '{"active": false}'::jsonb
                            when p->>'code' = 'dayclub' then p || '{"format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM"}'::jsonb
                            else p end order by ord)
      from jsonb_array_elements(st.settings->'booking'->'programs') with ordinality t(p, ord)))
  where jsonb_typeof(st.settings->'booking'->'programs') = 'array';
end $$;

-- ---------------------------------------------------------------------------
-- Where visitors came from, and the steps they took
-- ---------------------------------------------------------------------------
alter table public.online_bookings add column if not exists source jsonb;
alter table public.online_bookings add column if not exists session text;

-- Campaign tags and the referring site, kept short and to known keys.
create or replace function app.clean_source(p jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(p) = 'object' then nullif(jsonb_strip_nulls(jsonb_build_object(
    'utm_source', left(nullif(regexp_replace(lower(trim(p->>'utm_source')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_medium', left(nullif(regexp_replace(lower(trim(p->>'utm_medium')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_campaign', left(nullif(regexp_replace(trim(p->>'utm_campaign'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_content', left(nullif(regexp_replace(trim(p->>'utm_content'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_term', left(nullif(regexp_replace(trim(p->>'utm_term'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'gclid', case when nullif(p->>'gclid', '') is not null then true end,
    'fbclid', case when nullif(p->>'fbclid', '') is not null then true end,
    'ref', left(nullif(regexp_replace(lower(trim(p->>'ref')), '[^a-z0-9.-]', '', 'g'), ''), 80),
    'landing', left(nullif(regexp_replace(trim(p->>'landing'), '[^A-Za-z0-9/._-]', '', 'g'), ''), 80))), '{}'::jsonb) end;
$$;

-- One name per source for the dashboard: the campaign's source, else the ad click, else the referring site, else direct.
create or replace function app.source_name(p jsonb)
returns text language sql immutable as $$
  select coalesce(
    nullif(p->>'utm_source', ''),
    case when (p->>'gclid')::boolean then 'google ads' when (p->>'fbclid')::boolean then 'facebook / instagram' end,
    case when p->>'ref' ~ '(^|\.)(instagram|facebook|fb|whatsapp|wa)\.(com|me)$' then regexp_replace(p->>'ref', '^(l\.|lm\.|m\.|www\.)', '')
         when p->>'ref' ~ '(^|\.)google\.' then 'google'
         when nullif(p->>'ref', '') is not null then regexp_replace(p->>'ref', '^www\.', '') end,
    'direct');
$$;

create or replace function app.clean_session(p text)
returns text language sql immutable as $$ select case when p ~ '^[A-Za-z0-9_-]{16,64}$' then p end $$;

create table if not exists public.booking_events (
  id bigserial primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  session text not null,
  event text not null check (event in ('open', 'consult', 'plan', 'times', 'slot', 'details', 'pay', 'paid', 'lead')),
  program text,
  amount numeric(12,2),
  source jsonb,
  created_at timestamptz not null default now()
);
create index if not exists booking_events_studio_idx on public.booking_events (studio_id, created_at desc);
create index if not exists booking_events_session_idx on public.booking_events (session, event);
alter table public.booking_events enable row level security;
drop policy if exists booking_events_read on public.booking_events;
create policy booking_events_read on public.booking_events for select to authenticated using (app.is_desk(studio_id));
revoke all on public.booking_events from anon, authenticated;
grant select on public.booking_events to authenticated;

-- One step, once per session (a step repeated within 30 minutes is the same step).
create or replace function app.track_event(p_studio uuid, p_session text, p_event text, p_program text, p_amount numeric, p_source jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_studio is null or app.clean_session(p_session) is null then return; end if;
  if exists (select 1 from public.booking_events where session = p_session and event = p_event and program is not distinct from p_program
             and created_at > now() - interval '30 minutes') then return; end if;
  if (select count(*) from public.booking_events where session = p_session) >= 80 then return; end if;
  insert into public.booking_events (studio_id, session, event, program, amount, source)
  values (p_studio, p_session, p_event, left(p_program, 20), p_amount, app.clean_source(p_source));
end $$;

-- From the website: a step of the booking (no names or numbers, only the step, the program and the campaign).
--   p: studio?, session, event, program?, source?
create or replace function public.booking_track(p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio');
begin
  if coalesce(p->>'event', '') not in ('open', 'consult', 'plan', 'times', 'slot', 'details') then return; end if;
  if nullif(p->>'program', '') is not null and p->>'program' !~ '^[a-z0-9_]{2,20}$' then return; end if;
  if (select count(*) from public.booking_events where created_at > now() - interval '1 hour') >= 20000 then return; end if;
  perform app.track_event(v_studio, p->>'session', p->>'event', nullif(p->>'program', ''), null, p->'source');
end $$;

-- ---------------------------------------------------------------------------
-- "Send me my plan": the recommended program on WhatsApp, and a call from the front desk
--   p: studio?, name, phone, recommended, consult {summary}, session?, source?, website (robots)
-- ---------------------------------------------------------------------------
create or replace function public.booking_plan_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_summary text; v_url text; v_text text; v_source jsonb := app.clean_source(p->'source');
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
  perform app.queue_message(m, 'whatsapp', 'enquiry', v_text, null, 'plan:' || m.id || ':' || to_char(now(), 'YYYYMMDD'));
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
-- The changed website calls (from part 13, with the source and session kept)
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
                       'note', s.note, 'capacity', s.capacity, 'prices', s.prices) order by s.program, s.start_time), '[]'::jsonb)
              from public.online_slots s where s.studio_id = v_studio and s.active));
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
    v_start, v_end, v_price, nullif(v_term->>'general_price', '')::numeric,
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

create or replace function app.booking_finalize(p_id uuid, p_payment text, p_signature text, p_via text, p_method text default null)
returns public.online_bookings language plpgsql security definer set search_path = '' as $$
declare
  b public.online_bookings; sl public.online_slots; st public.studios; m public.members; cfg jsonb; v_prog jsonb; v_term jsonb;
  v_plan uuid; v_sub public.subscriptions; v_pay public.payments; v_rate numeric := 0; v_net numeric; v_total numeric; v_taken int;
  v_url text; v_text text; v_first text; v_last text; v_summary text;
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
    || 'We will call you to confirm your first session. Please arrive 10 minutes early.';
  perform app.queue_message(m, 'whatsapp', 'bill', v_text, null, 'bill:' || v_sub.id);
  if b.email is not null then
    insert into public.messages (studio_id, channel, member_id, to_name, to_address, subject, body, source, dedupe_key)
    values (b.studio_id, 'email', m.id, m.full_name, b.email, 'Your ' || st.name || ' receipt ' || coalesce(b.receipt_no, ''), v_text, 'bill', 'online:' || b.id)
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

create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, m.member_code, m.enquiry_code, app.source_name(b.source) as source, b.source as source_detail
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;

-- ---------------------------------------------------------------------------
-- The dashboard's funnel: for the last N days, how many browser sessions reached each step, the money that came in,
-- and the same by where they came from.
-- ---------------------------------------------------------------------------
create or replace function public.booking_funnel(p_studio uuid, p_days int default 30)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_from timestamptz := now() - make_interval(days => least(greatest(coalesce(p_days, 30), 1), 365));
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return jsonb_build_object(
    'days', least(greatest(coalesce(p_days, 30), 1), 365),
    'steps', (select coalesce(jsonb_object_agg(event, n), '{}'::jsonb) from (
        select event, count(distinct session) as n from public.booking_events
        where studio_id = p_studio and created_at >= v_from group by event) x),
    'paid', (select jsonb_build_object('count', count(*), 'revenue', coalesce(sum(amount), 0)) from public.online_bookings
             where studio_id = p_studio and status = 'paid' and paid_at >= v_from),
    'requests', (select count(*) from public.online_bookings where studio_id = p_studio and status = 'requested' and created_at >= v_from),
    'abandoned', (select count(*) from public.online_bookings where studio_id = p_studio and status = 'expired' and created_at >= v_from),
    'by_program', (select coalesce(jsonb_agg(x order by x.revenue desc), '[]'::jsonb) from (
        select program_name as name, count(*) as bookings, sum(amount) as revenue from public.online_bookings
        where studio_id = p_studio and status = 'paid' and paid_at >= v_from group by program_name) x),
    'sources', (select coalesce(jsonb_agg(x order by x.revenue desc, x.visits desc), '[]'::jsonb) from (
        select src as source, max(visits) as visits, max(bookings) as bookings, max(revenue) as revenue from (
          select app.source_name(e.source) as src, count(distinct e.session) as visits, 0 as bookings, 0::numeric as revenue
          from public.booking_events e where e.studio_id = p_studio and e.created_at >= v_from and e.event = 'open' group by 1
          union all
          select app.source_name(b.source), 0, count(*), sum(b.amount)
          from public.online_bookings b where b.studio_id = p_studio and b.status = 'paid' and b.paid_at >= v_from group by 1) u
        group by src limit 30) x));
end $$;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------
revoke all on function public.booking_track(jsonb), public.booking_plan_lead(jsonb) from public;
grant execute on function public.booking_track(jsonb), public.booking_plan_lead(jsonb) to anon, authenticated;
revoke all on function public.booking_funnel(uuid, int) from public, anon;
grant execute on function public.booking_funnel(uuid, int) to authenticated;
revoke all on function public.booking_catalog(text), public.booking_start(jsonb) from public;
grant execute on function public.booking_catalog(text), public.booking_start(jsonb) to anon, authenticated;
revoke all on function public.online_booking_list(uuid, text, int) from public, anon;
grant execute on function public.online_booking_list(uuid, text, int) to authenticated;
