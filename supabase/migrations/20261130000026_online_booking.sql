-- Part 13: booking and paying online.
-- A visitor answers a few questions on the website, is shown the program that fits and why, picks a start time with
-- live seats and pays with Razorpay. Paying makes them a member with a subscription and a paid receipt, queues the
-- receipt on WhatsApp and email (they go out once a sender is connected) and tells the front desk.
--
-- What the studio sells online (programs, plan lengths, prices) is in Settings › Online booking (studios.settings->'booking').
-- The start times, their seats and their prices are rows in online_slots. Seats are counted live: members on the slot's
-- batch, paid online bookings and seats held for someone paying right now. A seat is held for 15 minutes while they pay.
--
-- Razorpay: the Key Id is kept in the settings (it is public); the Key Secret and the webhook secret are write-only
-- (studio_secrets). Orders are made and payments looked up through Razorpay's API with the http extension. A payment
-- is accepted when its checkout signature matches, when Razorpay's signed webhook says so, or when the 5-minute check
-- finds it at Razorpay; whichever comes first makes the member, and the others change nothing.

-- ---------------------------------------------------------------------------
-- Extensions: pgcrypto (signatures) and http (Razorpay's API). Supabase has both. The local test database has no http,
-- so every call to Razorpay goes through app.razorpay(), which the tests replace.
-- ---------------------------------------------------------------------------
do $$ begin
  create schema if not exists extensions;
  create extension if not exists pgcrypto with schema extensions;
exception when others then raise notice 'pgcrypto: %', sqlerrm;
end $$;
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'http') then
    create extension if not exists http with schema extensions;
  end if;
exception when others then raise notice 'http: %', sqlerrm;
end $$;

create or replace function app.ext_schema(p_ext text)
returns text language sql stable set search_path = '' as $$
  select n.nspname::text from pg_catalog.pg_extension e join pg_catalog.pg_namespace n on n.oid = e.extnamespace where e.extname = p_ext;
$$;

create or replace function app.http_ready()
returns boolean language sql stable set search_path = '' as $$ select app.ext_schema('http') is not null $$;

-- HMAC-SHA256 of a text, in hex (Razorpay's signatures).
create or replace function app.hmac_hex(p_data text, p_key text)
returns text language plpgsql stable security definer set search_path = '' as $$
declare s text := app.ext_schema('pgcrypto'); v text;
begin
  if s is null then raise exception 'pgcrypto is not installed'; end if;
  execute format('select encode(%I.hmac(convert_to($1, ''UTF8''), convert_to($2, ''UTF8''), ''sha256''), ''hex'')', s) into v using p_data, p_key;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- Secrets and notifications this part adds
-- ---------------------------------------------------------------------------
alter table public.studio_secrets drop constraint if exists studio_secrets_key_check;
alter table public.studio_secrets add constraint studio_secrets_key_check
  check (key in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key', 'razorpay_key_secret', 'razorpay_webhook_secret'));

create or replace function public.set_studio_secret(p_studio uuid, p_key text, p_value text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change this'; end if;
  if p_key not in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key', 'razorpay_key_secret', 'razorpay_webhook_secret') then
    raise exception 'Unknown setting';
  end if;
  if p_key = 'razorpay_key_secret' and coalesce(p_value, '') <> '' and (length(trim(p_value)) < 16 or trim(p_value) ~ '\s') then
    raise exception 'That doesn''t look like a Razorpay Key Secret. Copy it again from Razorpay › Account & Settings › API Keys.';
  end if;
  if coalesce(trim(p_value), '') = '' then
    delete from public.studio_secrets where studio_id = p_studio and key = p_key;
  else
    insert into public.studio_secrets (studio_id, key, value) values (p_studio, p_key, trim(p_value))
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = now();
  end if;
end $$;
revoke all on function public.set_studio_secret(uuid, text, text) from public, anon;
grant execute on function public.set_studio_secret(uuid, text, text) to authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking'));

-- ---------------------------------------------------------------------------
-- What is sold online (Final Plan 2027). A month is 28 days. Coaching prices are for the program; general prices are
-- set by the start time (online_slots.prices), with the general price shown struck through.
-- ---------------------------------------------------------------------------
create or replace function app.default_booking()
returns jsonb language sql immutable as $$
  select '{
    "enabled": true, "key_id": null, "hold_minutes": 15, "days_ahead": 60, "site_url": "https://www.shaanfitness.com",
    "founding": {"program": "dayclub", "from": "2026-12-08", "to": "2026-12-31", "limit": 50},
    "programs": [
      {"code": "advanced", "name": "Advanced Training", "family": "coaching", "kind": "gym", "active": true,
       "format": "Group of about 8, one coach", "sale_from": null, "start_from": null,
       "summary": "Coached group training at a fixed time, six days a week.",
       "includes": ["Six coached sessions a week at your start time", "Strength, conditioning and mobility in planned blocks", "Your coach corrects every rep", "Monthly body-composition check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": null, "extension_days": 7, "price": 4999, "general_price": null, "steam": "2 shared steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": null, "extension_days": 21, "price": 13999, "general_price": null, "steam": "6 shared steam sessions"}]},
      {"code": "elite", "name": "Elite Coaching", "family": "coaching", "kind": "pt", "active": true,
       "format": "One coach, two of you, side by side", "sale_from": null, "start_from": null,
       "summary": "Side-by-side personal training: your coach and a training partner.",
       "includes": ["12 sessions with your coach beside you", "Your own written plan", "A diet plan around the food you eat", "Weekly progress check", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 7999, "general_price": null, "steam": "4 shared steam sessions with your training partner"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 21999, "general_price": null, "steam": "12 shared steam sessions with your training partner"}]},
      {"code": "vip", "name": "VIP Coaching", "family": "coaching", "kind": "pt", "active": true,
       "format": "One coach, only you", "sale_from": null, "start_from": null,
       "summary": "One-on-one personal training: the coach is yours for every session.",
       "includes": ["12 one-on-one sessions", "Fully personal programming and form correction", "A diet plan and weekly progress reviews", "Private steam sessions", "The Shaan app"],
       "terms": [
         {"code": "4w", "label": "4 weeks", "days": 28, "sessions": 12, "extension_days": 14, "price": 14999, "general_price": null, "steam": "8 private steam sessions"},
         {"code": "12w", "label": "12 weeks", "days": 84, "sessions": 36, "extension_days": 42, "price": 41999, "general_price": null, "steam": "24 private steam sessions"}]},
      {"code": "club5am", "name": "5AM Club", "family": "general", "kind": "gym", "active": true,
       "format": "45-minute session at 5:00 AM", "sale_from": null, "start_from": "2027-01-01",
       "summary": "Train before the day starts, with a trainer on the floor.",
       "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}]},
      {"code": "dayclub", "name": "SF Day Club", "family": "general", "kind": "gym", "active": true,
       "format": "90-minute sessions, a start every 30 minutes, 10 AM to 5 PM", "sale_from": "2026-12-08", "start_from": "2027-01-01",
       "summary": "Not a crowded gym. A coached studio, at a daytime price.",
       "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly progress check-in"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}]},
      {"code": "evening", "name": "Evening", "family": "general", "kind": "gym", "active": true,
       "format": "90-minute sessions starting 5:00, 5:30 or 6:00 PM", "sale_from": null, "start_from": "2027-01-01",
       "summary": "After work, at a fixed start time, never crowded.",
       "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly body-composition check"],
       "terms": [
         {"code": "1m", "label": "1 month", "days": 28, "sessions": null, "extension_days": 0, "price": null, "general_price": 2999, "steam": null},
         {"code": "3m", "label": "3 months", "days": 84, "sessions": null, "extension_days": 0, "price": null, "general_price": 7999, "steam": null},
         {"code": "6m", "label": "6 months", "days": 168, "sessions": null, "extension_days": 0, "price": null, "general_price": 12999, "steam": "3 shared steam sessions"},
         {"code": "12m", "label": "12 months", "days": 336, "sessions": null, "extension_days": 0, "price": null, "general_price": 20999, "steam": "12 shared steam sessions, one a month"}]}
    ]
  }'::jsonb;
$$;

create or replace function app.booking_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select app.default_booking() || coalesce(s.settings->'booking', '{}'::jsonb) from public.studios s where s.id = p_studio;
$$;

create or replace function app.booking_studio(p_slug text)
returns uuid language sql stable security definer set search_path = '' as $$
  select id from public.studios where active order by (slug = p_slug) desc nulls last, created_at limit 1;
$$;

create or replace function app.booking_program(cfg jsonb, p_code text)
returns jsonb language sql immutable as $$
  select p from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) p
  where p->>'code' = p_code and coalesce((p->>'active')::boolean, true) limit 1;
$$;

create or replace function app.booking_term(prog jsonb, p_code text)
returns jsonb language sql immutable as $$
  select t from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
  where t->>'code' = p_code limit 1;
$$;

-- "5:00 AM", "10:30 AM"
create or replace function app.clock_text(t time)
returns text language sql immutable as $$ select to_char(t, 'FMHH12:MI AM') $$;

-- ---------------------------------------------------------------------------
-- Start times
-- ---------------------------------------------------------------------------
create table if not exists public.online_slots (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  program text not null check (program ~ '^[a-z0-9_]{2,20}$'),
  label text not null check (length(trim(label)) between 1 and 40),
  start_time time not null,
  end_time time not null,
  capacity int not null check (capacity between 1 and 200),
  prices jsonb,                          -- {"1m": 1499, …} for general programs; null = the program's price
  note text check (note is null or length(note) <= 160),
  batch_id uuid references public.batches(id) on delete set null,   -- members sold on this batch at the desk take seats too
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_time > start_time),
  check (prices is null or jsonb_typeof(prices) = 'object'),
  unique (studio_id, program, start_time)
);
create index if not exists online_slots_studio_idx on public.online_slots (studio_id, program, active);
alter table public.online_slots enable row level security;
drop policy if exists online_slots_read on public.online_slots;
create policy online_slots_read on public.online_slots for select to authenticated using (app.is_staff(studio_id));
revoke all on public.online_slots from anon, authenticated;
grant select on public.online_slots to authenticated;

-- The Final Plan 2027 timetable, for a studio that has no start times yet.
create or replace function app.seed_online_slots(p_studio uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  if exists (select 1 from public.online_slots where studio_id = p_studio) then return 0; end if;
  insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, note)
  select p_studio, x.program, x.label, x.s::time, x.e::time, x.cap, x.prices::jsonb, x.note
  from (values
    ('club5am', '5AM Club', '05:00', '05:45', 14, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', null),
    ('dayclub', 'Day Club', '10:00', '11:30', 6, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('dayclub', 'Day Club', '10:30', '12:00', 6, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', null),
    ('dayclub', 'Day Club', '11:00', '12:30', 6, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', null),
    ('dayclub', 'Day Club', '11:30', '13:00', 6, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', null),
    ('dayclub', 'Day Club', '14:00', '15:30', 6, '{"1m": 999, "3m": 2699, "6m": 4999, "12m": 8999}', null),
    ('dayclub', 'Day Club', '14:30', '16:00', 6, '{"1m": 1199, "3m": 3199, "6m": 5999, "12m": 10499}', null),
    ('dayclub', 'Day Club', '15:00', '16:30', 6, '{"1m": 1299, "3m": 3499, "6m": 6499, "12m": 11499}', null),
    ('dayclub', 'Day Club', '15:30', '17:00', 6, '{"1m": 1499, "3m": 3999, "6m": 7499, "12m": 12999}', null),
    ('evening', 'Evening', '17:00', '18:30', 6, '{"1m": 1999, "3m": 4999, "6m": 8999, "12m": 14999}', null),
    ('evening', 'Evening', '17:30', '19:00', 6, '{"1m": 2499, "3m": 6499, "6m": 10999, "12m": 17999}', null),
    ('evening', 'Evening', '18:00', '19:30', 6, '{"1m": 2999, "3m": 7999, "6m": 12999, "12m": 20999}', 'One shared steam session a month included'),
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

-- ---------------------------------------------------------------------------
-- Bookings: one row from "Pay" until it is paid (or the hold runs out). The plan, slot and price are copied in,
-- so a later price change never changes what someone was shown.
-- ---------------------------------------------------------------------------
create table if not exists public.online_bookings (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  token text not null unique default replace(gen_random_uuid()::text, '-', ''),   -- the receipt link
  slot_id uuid references public.online_slots(id) on delete set null,
  program text not null,
  term text not null,
  program_name text not null,
  term_label text not null,
  slot_text text not null,
  plan jsonb not null default '{}'::jsonb,       -- what they were shown: format, sessions, extension, steam, includes
  start_date date not null,
  end_date date not null,
  amount numeric(12,2) not null check (amount > 0),
  general_price numeric(12,2),
  founding boolean not null default false,
  name text not null,
  phone text not null,
  email text,
  consult jsonb not null default '{}'::jsonb,    -- their answers and the summary
  recommended text,
  page text,
  status text not null default 'held' check (status in ('requested', 'held', 'paid', 'expired', 'replaced', 'failed')),
  hold_until timestamptz,
  rzp_order_id text unique,
  rzp_payment_id text unique,
  rzp_signature text,
  rzp_method text,
  paid_via text check (paid_via in ('checkout', 'webhook', 'check', 'sweep')),
  paid_at timestamptz,
  captured_at timestamptz,
  over_capacity boolean not null default false,
  member_id uuid references public.members(id) on delete set null,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  payment_id uuid references public.payments(id) on delete set null,
  batch_id uuid references public.batches(id) on delete set null,
  invoice_no text,
  receipt_no text,
  lead_at timestamptz,                           -- when the front desk was asked to call (unpaid)
  last_checked_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date >= start_date)
);
create index if not exists online_bookings_studio_idx on public.online_bookings (studio_id, created_at desc);
create index if not exists online_bookings_slot_idx on public.online_bookings (slot_id, status, start_date);
create index if not exists online_bookings_phone_idx on public.online_bookings (phone, created_at desc);
create index if not exists online_bookings_open_idx on public.online_bookings (status, hold_until) where status = 'held';
alter table public.online_bookings enable row level security;
drop policy if exists online_bookings_read on public.online_bookings;
create policy online_bookings_read on public.online_bookings for select to authenticated using (app.is_desk(studio_id));
revoke all on public.online_bookings from anon, authenticated;
grant select on public.online_bookings to authenticated;
drop trigger if exists online_bookings_touch on public.online_bookings;
create trigger online_bookings_touch before update on public.online_bookings for each row execute function app.touch_updated_at();
drop trigger if exists online_slots_touch on public.online_slots;
create trigger online_slots_touch before update on public.online_slots for each row execute function app.touch_updated_at();

-- ---------------------------------------------------------------------------
-- Prices, dates and seats
-- ---------------------------------------------------------------------------
create or replace function app.slot_price(p_prices jsonb, term jsonb)
returns numeric language sql immutable as $$
  select coalesce(nullif(p_prices->>(term->>'code'), '')::numeric, nullif(term->>'price', '')::numeric);
$$;

-- The first and last start dates, and whether the program is on sale yet. Sundays are closed.
create or replace function app.booking_window(p_studio uuid, prog jsonb, cfg jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_min date; v_max date;
begin
  v_min := greatest(v_today + 1, coalesce(nullif(prog->>'start_from', '')::date, v_today + 1));
  if extract(isodow from v_min) = 7 then v_min := v_min + 1; end if;
  v_max := v_min + least(greatest(coalesce((cfg->>'days_ahead')::int, 60), 7), 180);
  return jsonb_build_object('min', v_min, 'max', v_max,
    'open', nullif(prog->>'sale_from', '') is null or v_today >= (prog->>'sale_from')::date,
    'opens', nullif(prog->>'sale_from', ''));
end $$;

-- Seats taken in a slot on its busiest day between p_from and p_to: members on its batch (sold at the desk or online),
-- paid online bookings that aren't on that batch, and seats held right now for someone paying.
create or replace function app.slot_taken(p_slot uuid, p_from date, p_to date, p_except uuid default null)
returns int language sql stable security definer set search_path = '' as $$
  with sl as (select * from public.online_slots where id = p_slot),
  occ as (
    select s.start_date as a, s.end_date as b
    from public.subscriptions s, sl
    where sl.batch_id is not null and s.batch_id = sl.batch_id and s.deleted_at is null and s.cancelled_at is null
      and s.status = 'live' and s.kind <> 'trial' and s.start_date <= p_to and s.end_date >= p_from
    union all
    select b.start_date, b.end_date
    from public.online_bookings b, sl
    where b.slot_id = sl.id and b.id is distinct from p_except and b.start_date <= p_to and b.end_date >= p_from
      and ((b.status = 'paid' and (sl.batch_id is null or b.batch_id is distinct from sl.batch_id)
            and not exists (select 1 from public.subscriptions x where x.id = b.subscription_id and (x.deleted_at is not null or x.cancelled_at is not null)))
        or (b.status = 'held' and b.hold_until > now()))
  )
  select coalesce(max((select count(*) from occ o where o.a <= d.d and o.b >= d.d)), 0)::int
  from (select p_from as d union select a from occ where a > p_from) d;
$$;

-- The founding-member offer (Day Club pre-sale): open between its dates while places are left.
create or replace function app.booking_founding(p_studio uuid, cfg jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare f jsonb := cfg->'founding'; v_today date := app.today(p_studio); v_taken int; v_limit int;
begin
  if f is null or jsonb_typeof(f) <> 'object' or nullif(f->>'program', '') is null then return jsonb_build_object('active', false); end if;
  v_limit := coalesce((f->>'limit')::int, 0);
  select count(*) into v_taken from public.online_bookings b
  where b.studio_id = p_studio and b.founding and (b.status = 'paid' or (b.status = 'held' and b.hold_until > now()));
  return jsonb_build_object('program', f->>'program', 'limit', v_limit, 'left', greatest(v_limit - v_taken, 0),
    'from', f->>'from', 'to', f->>'to',
    'active', v_today between coalesce(nullif(f->>'from', '')::date, v_today) and coalesce(nullif(f->>'to', '')::date, v_today) and v_taken < v_limit);
end $$;

create or replace function app.pay_ready(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.http_ready()
     and coalesce(app.booking_settings(p_studio)->>'key_id', '') ~ '^rzp_(test|live)_[A-Za-z0-9]+$'
     and exists (select 1 from public.studio_secrets where studio_id = p_studio and key = 'razorpay_key_secret');
$$;

-- One call to Razorpay's API (https://api.razorpay.com/v1). Returns {status, body}.
create or replace function app.razorpay(p_studio uuid, p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare s text := app.ext_schema('http'); v_key text; v_secret text; v_status int; v_content text;
begin
  if s is null then raise exception 'Online payments need the http extension (Supabase › Database › Extensions › http)'; end if;
  v_key := nullif(trim(app.booking_settings(p_studio)->>'key_id'), '');
  select value into v_secret from public.studio_secrets where studio_id = p_studio and key = 'razorpay_key_secret';
  if v_key is null or v_secret is null then raise exception 'Online payments are not set up yet'; end if;
  perform set_config('http.timeout_msec', '2500', true);
  begin execute format('select %I.http_set_curlopt(''CURLOPT_TIMEOUT_MS'', ''2500'')', s); exception when others then null; end;
  execute format('select r.status, r.content from %1$I.http(($1::%1$I.http_method, $2, array[%1$I.http_header(''Authorization'', $3)], ''application/json'', $4)::%1$I.http_request) r', s)
    into v_status, v_content
    using upper(p_method), 'https://api.razorpay.com/v1' || p_path,
          'Basic ' || replace(encode(convert_to(v_key || ':' || v_secret, 'UTF8'), 'base64'), E'\n', ''),
          case when p_body is null then null else p_body::text end;
  return jsonb_build_object('status', v_status, 'body', case when v_content ~ '^\s*[\[{]' then v_content::jsonb else to_jsonb(left(v_content, 300)) end);
end $$;

-- ---------------------------------------------------------------------------
-- For the website (no account needed)
-- ---------------------------------------------------------------------------
-- Everything the booking screens need before any date is picked: programs, lengths, start times, the offer.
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
    'programs', (select coalesce(jsonb_agg(p || jsonb_build_object('window', app.booking_window(v_studio, p, cfg)) order by ord), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) with ordinality t(p, ord)
                 where coalesce((p->>'active')::boolean, true)),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
                       'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'),
                       'note', s.note, 'capacity', s.capacity, 'prices', s.prices) order by s.program, s.start_time), '[]'::jsonb)
              from public.online_slots s where s.studio_id = v_studio and s.active));
end $$;

-- The start date asked for, checked; or the first one there is.
create or replace function app.booking_start_date(p_studio uuid, prog jsonb, cfg jsonb, p_start text)
returns date language plpgsql stable security definer set search_path = '' as $$
declare w jsonb := app.booking_window(p_studio, prog, cfg); v date;
begin
  if nullif(trim(coalesce(p_start, '')), '') is null then return (w->>'min')::date; end if;
  begin v := p_start::date; exception when others then raise exception 'Pick a start date.'; end;
  if v < (w->>'min')::date or v > (w->>'max')::date then
    raise exception 'Pick a start date between % and %.', to_char((w->>'min')::date, 'FMDD Mon'), to_char((w->>'max')::date, 'FMDD Mon YYYY');
  end if;
  if extract(isodow from v) = 7 then raise exception 'We are closed on Sundays. Pick another start date.'; end if;
  return v;
end $$;

-- Live seats and prices for one program, plan length and start date.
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
        'price', app.slot_price(s.prices, v_term), 'general_price', nullif(v_term->>'general_price', '')::numeric)
        order by s.start_time), '[]'::jsonb)
      from public.online_slots s
      where s.studio_id = v_studio and s.program = v_prog->>'code' and s.active and app.slot_price(s.prices, v_term) is not null));
end $$;

-- What the browser needs to open Razorpay's checkout for a booking.
create or replace function app.booking_pay_payload(b public.online_bookings)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('mode', 'pay', 'token', b.token, 'key', app.booking_settings(b.studio_id)->>'key_id', 'order_id', b.rzp_order_id,
    'amount', round(b.amount * 100)::bigint, 'currency', 'INR', 'name', st.name,
    'description', left(b.program_name || ' · ' || b.term_label || ' · ' || b.slot_text, 250),
    'prefill', jsonb_build_object('name', b.name, 'email', coalesce(b.email, ''), 'contact', '+91' || b.phone),
    'hold_until', b.hold_until)
  from public.studios st where st.id = b.studio_id;
$$;

-- "Pay": checks everything again (live seats included), holds the seat and makes a Razorpay order. Without Razorpay set
-- up, the booking goes to the front desk as a request to call.
--   p: studio?, slot_id, term, start, name, phone, email?, consult {answers, summary}, recommended?, page?, agree, website (robots)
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
    amount, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, nullif(v_term->>'general_price', '')::numeric,
    (v_found->>'active')::boolean and v_found->>'program' = v_prog->>'code',
    v_name, v_phone, v_email, v_consult, left(nullif(trim(coalesce(p->>'recommended', '')), ''), 20), left(nullif(trim(coalesce(p->>'page', '')), ''), 80),
    case when app.pay_ready(v_studio) then 'held' else 'requested' end, now() + make_interval(mins => v_hold))
  returning * into b;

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

-- The plan an online booking is billed on (one per program and length, made the first time it sells).
create or replace function app.online_plan(p_studio uuid, prog jsonb, term jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_code text := upper('WEB-' || (prog->>'code') || '-' || (term->>'code')); v_id uuid;
begin
  select id into v_id from public.plans where studio_id = p_studio and plan_code = v_code;
  if v_id is not null then return v_id; end if;
  insert into public.plans (studio_id, name, plan_code, kind, show_in_app, session_count, unlimited_sessions, tenure_value, tenure_unit,
    price, tier, includes_personal_coach, terms, active)
  values (p_studio, (prog->>'name') || ' · ' || (term->>'label') || ' (' || (term->>'days') || ' days)', v_code,
    case when prog->>'kind' = 'pt' then 'pt' else 'gym' end, false,
    nullif(term->>'sessions', '')::int, nullif(term->>'sessions', '') is null, (term->>'days')::int, 'days',
    coalesce(nullif(term->>'general_price', '')::numeric, nullif(term->>'price', '')::numeric, 0),
    case prog->>'code' when 'advanced' then 'group' when 'elite' then 'semi_private' when 'vip' then 'elite' end,
    prog->>'code' in ('elite', 'vip'),
    'Sold online. ' || coalesce(nullif(term->>'extension_days', '')::int, 0) || ' days of extension allowed for absence. Non-refundable.',
    true)
  on conflict (studio_id, plan_code) do nothing
  returning id into v_id;
  if v_id is null then select id into v_id from public.plans where studio_id = p_studio and plan_code = v_code; end if;
  return v_id;
end $$;

-- Paid: the client (found by mobile number, or new), the subscription, the paid receipt, the receipt on WhatsApp and
-- email, and the front desk's call. Running it again for a paid booking changes nothing.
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
    || coalesce(' ' || v_summary, '') || ' Call to welcome them and fix their first session.',
    v_sub.id, 'system')
  on conflict do nothing;
  perform app.add_alert(b.studio_id, 'booking', m.id, b.name || ' booked ' || b.program_name || ' online',
    b.term_label || ' from ' || to_char(b.start_date, 'FMDD Mon') || ' · ' || b.slot_text || ' · Rs. ' || app.money_text(b.amount) || ' paid',
    '/online-bookings', b.id);
  return b;
end $$;

-- Someone the front desk should call: a request (online payments not set up) or a booking they didn't finish paying.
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
  v_note := case when p_why = 'request' then 'Asked to book on the website: ' else 'Started booking on the website but didn''t finish paying: ' end
    || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || ', Rs. ' || app.money_text(b.amount) || '.'
    || coalesce(' ' || nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), ''), '')
    || case when p_why = 'request' then ' Online payments are not set up yet: call to confirm the seat and take the payment.'
            else ' Call to help them finish.' end;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, expected_amount, source)
  values (b.studio_id, m.id, 'Ready To Sign Up', now(), 'open', 'Phone', v_note, b.amount, 'system')
  on conflict do nothing;
  perform app.add_alert(b.studio_id, 'booking', m.id,
    case when p_why = 'request' then b.name || ' wants to book ' || b.program_name else b.name || ' didn''t finish booking ' || b.program_name end,
    v_note, '/online-bookings', b.id);
  update public.online_bookings set lead_at = now(), member_id = coalesce(member_id, m.id) where id = b.id;
end $$;

-- Pay with Razorpay's checkout: the signature proves the payment is for this booking's order.
--   p: token, order_id, payment_id, signature
create or replace function public.booking_confirm(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; v_secret text;
begin
  select * into b from public.online_bookings where token = p->>'token';
  if b.id is null then raise exception 'We could not find that booking.'; end if;
  if b.status = 'paid' then return jsonb_build_object('status', 'paid', 'token', b.token); end if;
  if b.rzp_order_id is null or b.rzp_order_id is distinct from p->>'order_id' or nullif(p->>'payment_id', '') is null then
    raise exception 'This payment does not match the booking. If money was taken, call us with the payment ID.';
  end if;
  select value into v_secret from public.studio_secrets where studio_id = b.studio_id and key = 'razorpay_key_secret';
  if v_secret is null or app.hmac_hex(b.rzp_order_id || '|' || (p->>'payment_id'), v_secret) <> lower(coalesce(p->>'signature', '')) then
    raise exception 'We could not verify this payment yet. If money was taken it is safe: we check with Razorpay and confirm within minutes. Payment ID: %', p->>'payment_id';
  end if;
  b := app.booking_finalize(b.id, p->>'payment_id', p->>'signature', 'checkout');
  return jsonb_build_object('status', 'paid', 'token', b.token);
end $$;

-- Looks up an order at Razorpay; a payment that went through makes the booking paid. Returns the booking's status.
create or replace function app.booking_poll(p_id uuid, p_via text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; r jsonb; it jsonb;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or b.rzp_order_id is null or b.status not in ('held', 'expired', 'replaced', 'failed') then return b.status; end if;
  update public.online_bookings set last_checked_at = now() where id = b.id;
  r := app.razorpay(b.studio_id, 'GET', '/orders/' || b.rzp_order_id || '/payments');
  if coalesce((r->>'status')::int, 0) not between 200 and 299 then
    update public.online_bookings set last_error = left('Razorpay: ' || coalesce(r->'body'->'error'->>'description', r->>'status'), 300) where id = b.id;
    return b.status;
  end if;
  for it in select * from jsonb_array_elements(coalesce(r->'body'->'items', '[]'::jsonb)) loop
    if it->>'status' in ('captured', 'authorized') and (it->>'amount')::bigint = round(b.amount * 100)::bigint then
      b := app.booking_finalize(b.id, it->>'id', null, p_via, it->>'method');
      if it->>'status' = 'captured' then update public.online_bookings set captured_at = coalesce(captured_at, now()) where id = b.id; end if;
      return 'paid';
    end if;
  end loop;
  return b.status;
end $$;

-- Makes sure the money of a paid booking is captured (Razorpay refunds payments left authorized).
create or replace function app.booking_capture(p_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; r jsonb;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or b.status <> 'paid' or b.captured_at is not null or b.rzp_payment_id is null then return; end if;
  update public.online_bookings set last_checked_at = now() where id = b.id;
  r := app.razorpay(b.studio_id, 'GET', '/payments/' || b.rzp_payment_id);
  if r->'body'->>'status' = 'authorized' then
    r := app.razorpay(b.studio_id, 'POST', '/payments/' || b.rzp_payment_id || '/capture',
                      jsonb_build_object('amount', round(b.amount * 100)::bigint, 'currency', 'INR'));
  end if;
  if r->'body'->>'status' = 'captured' then
    update public.online_bookings set captured_at = now(), rzp_method = coalesce(rzp_method, r->'body'->>'method'), last_error = null where id = b.id;
  elsif r->'body'->>'status' in ('refunded', 'failed') then
    update public.online_bookings set last_error = 'Razorpay shows this payment as ' || (r->'body'->>'status') || '.' where id = b.id;
    perform app.add_alert(b.studio_id, 'booking', b.member_id, 'Check ' || b.name || '’s online payment',
      'Razorpay shows payment ' || b.rzp_payment_id || ' as ' || (r->'body'->>'status') || '. The subscription was made when it was paid.', '/online-bookings', b.id);
  else
    update public.online_bookings set last_error = left('Razorpay: ' || coalesce(r->'body'->'error'->>'description', r->>'status', 'no answer'), 300) where id = b.id;
  end if;
end $$;

-- The receipt page (by its link).
create or replace function public.booking_receipt(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'status', b.status, 'token', b.token, 'name', b.name,
    'phone', left(b.phone, 2) || repeat('•', 6) || right(b.phone, 2), 'email', b.email,
    'program', b.program, 'program_name', b.program_name, 'term', b.term, 'term_label', b.term_label, 'slot_text', b.slot_text, 'plan', b.plan,
    'start_date', b.start_date, 'end_date', b.end_date, 'amount', b.amount, 'general_price', b.general_price, 'founding', b.founding,
    'hold_until', b.hold_until, 'paid_at', b.paid_at, 'receipt_no', b.receipt_no, 'invoice_no', b.invoice_no,
    'member_code', (select m.member_code from public.members m where m.id = b.member_id),
    'payment_ref', b.rzp_payment_id, 'method', b.rzp_method, 'created_at', b.created_at,
    'studio', jsonb_build_object('name', st.name, 'branch', st.branch_name,
      'address', concat_ws(', ', nullif(st.street1, ''), nullif(st.street2, ''), nullif(st.locality, ''), nullif(st.city, ''), nullif(st.state, ''), nullif(st.pincode, '')),
      'phone', coalesce(nullif(st.settings->'website'->>'phone', ''), st.mobile), 'email', st.email, 'gstin', st.settings->'gst'->>'number'))
  from public.online_bookings b join public.studios st on st.id = b.studio_id
  where b.token = p_token and length(p_token) >= 24;
$$;

-- The receipt page asks this while a payment is still being confirmed.
create or replace function public.booking_check(p_token text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings;
begin
  select * into b from public.online_bookings where token = p_token and length(p_token) >= 24;
  if b.id is null then return null; end if;
  if b.status in ('held', 'expired', 'replaced') and b.rzp_order_id is not null and b.created_at > now() - interval '2 days'
     and (b.last_checked_at is null or b.last_checked_at < now() - interval '10 seconds') then
    begin
      perform app.booking_poll(b.id, 'check');
    exception when others then
      update public.online_bookings set last_error = left(sqlerrm, 300), last_checked_at = now() where id = b.id;
    end;
  end if;
  return public.booking_receipt(p_token);
end $$;

-- Razorpay's webhook (relayed as it came by the website's worker, so the signature can be checked on the raw body).
create or replace function public.razorpay_webhook(p_body text, p_signature text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare j jsonb; v_order text; v_pay jsonb; b public.online_bookings; v_secret text;
begin
  begin j := p_body::jsonb; exception when others then return 'ignored'; end;
  v_pay := j#>'{payload,payment,entity}';
  v_order := coalesce(v_pay->>'order_id', j#>>'{payload,order,entity,id}');
  if v_order is null then return 'ignored'; end if;
  select * into b from public.online_bookings where rzp_order_id = v_order;
  if b.id is null then return 'ignored'; end if;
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

-- Every 5 minutes: holds that ran out are checked at Razorpay (paid → member; not paid → the front desk calls them),
-- and paid bookings are checked until their money is captured.
create or replace function app.run_booking_sweep()
returns int language plpgsql security definer set search_path = '' as $$
declare r record; v_n int := 0; v_status text;
begin
  for r in select id from public.online_bookings
           where status = 'held' and hold_until < now() - interval '1 minute' order by hold_until limit 25 loop
    begin
      v_status := app.booking_poll(r.id, 'sweep');
      if v_status <> 'paid' then
        update public.online_bookings set status = 'expired' where id = r.id and status = 'held';
        perform app.booking_lead(r.id, 'abandoned');
      end if;
      v_n := v_n + 1;
    exception when others then
      update public.online_bookings set last_error = left(sqlerrm, 300), last_checked_at = now() where id = r.id;
    end;
  end loop;
  for r in select id from public.online_bookings
           where status = 'paid' and captured_at is null and rzp_payment_id is not null and paid_at > now() - interval '5 days'
             and (last_checked_at is null or last_checked_at < now() - interval '4 minutes') order by paid_at limit 25 loop
    begin
      perform app.booking_capture(r.id);
      v_n := v_n + 1;
    exception when others then
      update public.online_bookings set last_error = left(sqlerrm, 300), last_checked_at = now() where id = r.id;
    end;
  end loop;
  -- Replaced holds whose order was never paid: checked once, then left.
  for r in select id from public.online_bookings
           where status = 'replaced' and rzp_order_id is not null and last_checked_at is null and created_at < now() - interval '20 minutes' limit 25 loop
    begin perform app.booking_poll(r.id, 'sweep'); exception when others then null; end;
  end loop;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- For the dashboard
-- ---------------------------------------------------------------------------
-- Settings › Online booking: the settings, Razorpay's state (never the secrets), the start times with seats today.
create or replace function public.booking_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; v_today date;
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  cfg := app.booking_settings(p_studio);
  v_today := app.today(p_studio);
  return jsonb_build_object(
    'settings', cfg, 'saved', (select s.settings ? 'booking' from public.studios s where s.id = p_studio),
    'http', app.http_ready(), 'pay', app.pay_ready(p_studio),
    'secrets', (select coalesce(jsonb_object_agg(key, updated_at), '{}'::jsonb) from public.studio_secrets
                where studio_id = p_studio and key in ('razorpay_key_secret', 'razorpay_webhook_secret')),
    'founding', app.booking_founding(p_studio, cfg),
    'slots', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'program', s.program, 'label', s.label,
        'start', to_char(s.start_time, 'HH24:MI'), 'end', to_char(s.end_time, 'HH24:MI'), 'capacity', s.capacity, 'prices', s.prices,
        'note', s.note, 'batch_id', s.batch_id, 'batch_name', bt.name, 'active', s.active,
        'taken', app.slot_taken(s.id, greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today)),
                                      greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today))))
        order by s.program, s.start_time), '[]'::jsonb)
      from public.online_slots s left join public.batches bt on bt.id = s.batch_id where s.studio_id = p_studio),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', bt.id, 'name', bt.name, 'start', to_char(bt.start_time, 'HH24:MI'),
        'end', to_char(bt.end_time, 'HH24:MI')) order by bt.start_time, bt.name), '[]'::jsonb)
      from public.batches bt where bt.studio_id = p_studio and bt.active));
end $$;

-- The programs and plan lengths, made safe to keep.
create or replace function app.clean_booking_programs(p jsonb)
returns jsonb language plpgsql immutable as $$
declare o jsonb; t jsonb; v_out jsonb := '[]'::jsonb; v_terms jsonb; v_codes text[] := '{}'; v_tcodes text[]; v_name text; v_code text; v_tcode text;
  v_days int; v_sessions int; v_ext int; v_price numeric; v_gp numeric; v_inc jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) = 0 then raise exception 'Add at least one program'; end if;
  if jsonb_array_length(p) > 10 then raise exception 'At most 10 programs'; end if;
  for o in select * from jsonb_array_elements(p) loop
    v_code := lower(trim(coalesce(o->>'code', '')));
    v_name := left(regexp_replace(trim(coalesce(o->>'name', '')), '\s+', ' ', 'g'), 60);
    if v_code !~ '^[a-z0-9_]{2,20}$' then raise exception 'A program code must be 2 to 20 letters or numbers (%)', coalesce(nullif(v_name, ''), v_code); end if;
    if v_code = any (v_codes) then raise exception 'Two programs have the code %', v_code; end if;
    v_codes := v_codes || v_code;
    if v_name = '' then raise exception 'Every program needs a name'; end if;
    if coalesce(o->>'family', '') not in ('coaching', 'general') then raise exception 'Choose coaching or general for %', v_name; end if;
    if coalesce(o->>'kind', '') not in ('gym', 'pt') then raise exception 'Choose gym or personal training for %', v_name; end if;
    if jsonb_typeof(o->'terms') <> 'array' or jsonb_array_length(o->'terms') = 0 then raise exception 'Add a plan length to %', v_name; end if;
    if jsonb_array_length(o->'terms') > 6 then raise exception '% has more than 6 plan lengths', v_name; end if;
    begin
      perform nullif(o->>'sale_from', '')::date, nullif(o->>'start_from', '')::date;
    exception when others then raise exception 'Check the dates of %', v_name;
    end;
    v_terms := '[]'::jsonb; v_tcodes := '{}';
    for t in select * from jsonb_array_elements(o->'terms') loop
      v_tcode := lower(trim(coalesce(t->>'code', '')));
      if v_tcode !~ '^[a-z0-9]{1,8}$' then raise exception 'A plan length code must be 1 to 8 letters or numbers (%)', v_name; end if;
      if v_tcode = any (v_tcodes) then raise exception '% has two plan lengths with the code %', v_name, v_tcode; end if;
      v_tcodes := v_tcodes || v_tcode;
      begin
        v_days := round(nullif(trim(t->>'days'), '')::numeric)::int;
        v_sessions := round(nullif(trim(t->>'sessions'), '')::numeric)::int;
        v_ext := coalesce(round(nullif(trim(t->>'extension_days'), '')::numeric)::int, 0);
        v_price := round(nullif(trim(t->>'price'), '')::numeric);
        v_gp := round(nullif(trim(t->>'general_price'), '')::numeric);
      exception when others then raise exception 'Days, sessions and prices must be numbers (%)', v_name;
      end;
      if v_days is null or v_days < 1 or v_days > 400 then raise exception 'Days must be between 1 and 400 (%)', v_name; end if;
      if v_sessions is not null and (v_sessions < 1 or v_sessions > 400) then raise exception 'Sessions must be between 1 and 400 (%)', v_name; end if;
      if v_ext < 0 or v_ext > 120 then raise exception 'Extension must be 0 to 120 days (%)', v_name; end if;
      if v_price is not null and (v_price < 1 or v_price > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
      if v_gp is not null and (v_gp < 1 or v_gp > 9999999) then raise exception 'That price is out of range (%)', v_name; end if;
      if o->>'family' = 'coaching' and v_price is null then raise exception 'Give % a price for %', v_name, coalesce(nullif(trim(t->>'label'), ''), v_tcode); end if;
      v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', v_tcode,
        'label', coalesce(left(nullif(trim(t->>'label'), ''), 30), v_tcode), 'days', v_days, 'sessions', v_sessions, 'extension_days', v_ext,
        'price', v_price, 'general_price', v_gp, 'steam', left(nullif(trim(coalesce(t->>'steam', '')), ''), 120)));
    end loop;
    v_inc := coalesce((select jsonb_agg(left(trim(x), 120)) from jsonb_array_elements_text(case when jsonb_typeof(o->'includes') = 'array' then o->'includes' else '[]'::jsonb end) x
                       where trim(x) <> ''), '[]'::jsonb);
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', v_code, 'name', v_name, 'family', o->>'family', 'kind', o->>'kind',
      'active', coalesce((o->>'active')::boolean, true),
      'format', left(nullif(trim(coalesce(o->>'format', '')), ''), 120), 'summary', left(nullif(trim(coalesce(o->>'summary', '')), ''), 200),
      'sale_from', nullif(o->>'sale_from', ''), 'start_from', nullif(o->>'start_from', ''), 'includes', v_inc, 'terms', v_terms));
  end loop;
  return v_out;
end $$;

--   p: enabled, key_id, hold_minutes, days_ahead, founding {program, from, to, limit}, programs [...]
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
  update public.studios set settings = settings || jsonb_build_object('booking', cfg) where id = p_studio;
end $$;

-- The start times, all at once: rows with an id are changed, rows without one are added, and start times left out are
-- switched off (kept, so earlier bookings still show where they were).
--   p: [{id?, program, label, start, end, capacity, prices {term: price}?, note?, batch_id?, active}]
create or replace function public.save_online_slots(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare o jsonb; v_ids uuid[] := '{}'; v_id uuid; v_start time; v_end time; v_cap int; v_prices jsonb; k text;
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
    v_id := null;
    begin v_id := nullif(o->>'id', '')::uuid; exception when others then v_id := null; end;
    if v_id is not null and exists (select 1 from public.online_slots where id = v_id and studio_id = p_studio) then
      update public.online_slots set program = lower(trim(o->>'program')), label = left(trim(coalesce(o->>'label', '')), 40),
        start_time = v_start, end_time = v_end, capacity = v_cap, prices = v_prices, note = left(nullif(trim(coalesce(o->>'note', '')), ''), 160),
        batch_id = (select bt.id from public.batches bt where bt.id = nullif(o->>'batch_id', '')::uuid and bt.studio_id = p_studio),
        active = coalesce((o->>'active')::boolean, true)
      where id = v_id;
    else
      insert into public.online_slots (studio_id, program, label, start_time, end_time, capacity, prices, note, batch_id, active)
      values (p_studio, lower(trim(o->>'program')), left(trim(coalesce(o->>'label', '')), 40), v_start, v_end, v_cap, v_prices,
        left(nullif(trim(coalesce(o->>'note', '')), ''), 160),
        (select bt.id from public.batches bt where bt.id = nullif(o->>'batch_id', '')::uuid and bt.studio_id = p_studio),
        coalesce((o->>'active')::boolean, true))
      on conflict (studio_id, program, start_time) do update set label = excluded.label, end_time = excluded.end_time, capacity = excluded.capacity,
        prices = excluded.prices, note = excluded.note, batch_id = excluded.batch_id, active = excluded.active
      returning id into v_id;
    end if;
    v_ids := v_ids || v_id;
  end loop;
  update public.online_slots set active = false where studio_id = p_studio and not (id = any (v_ids));
end $$;

-- The bookings list (newest first).
create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, m.member_code, m.enquiry_code
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;

-- "Check with Razorpay" from the bookings list.
create or replace function public.booking_recheck(p_id uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or not app.is_desk(b.studio_id) then raise exception 'Booking not found'; end if;
  if b.status = 'paid' then perform app.booking_capture(b.id); return 'paid'; end if;
  return app.booking_poll(b.id, 'check');
end $$;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------
revoke all on function public.booking_catalog(text), public.booking_availability(jsonb), public.booking_start(jsonb), public.booking_confirm(jsonb),
  public.booking_receipt(text), public.booking_check(text), public.razorpay_webhook(text, text) from public;
grant execute on function public.booking_catalog(text), public.booking_availability(jsonb), public.booking_start(jsonb), public.booking_confirm(jsonb),
  public.booking_receipt(text), public.booking_check(text), public.razorpay_webhook(text, text) to anon, authenticated;
revoke all on function public.booking_admin(uuid), public.save_booking_settings(uuid, jsonb), public.save_online_slots(uuid, jsonb),
  public.online_booking_list(uuid, text, int), public.booking_recheck(uuid) from public, anon;
grant execute on function public.booking_admin(uuid), public.save_booking_settings(uuid, jsonb), public.save_online_slots(uuid, jsonb),
  public.online_booking_list(uuid, text, int), public.booking_recheck(uuid) to authenticated;

-- Every studio starts with the Final Plan 2027 timetable (and a new branch gets it when it is added).
select app.seed_online_slots(id) from public.studios;
create or replace function app.seed_slots_on_studio()
returns trigger language plpgsql security definer set search_path = '' as $$
begin perform app.seed_online_slots(new.id); return null; end $$;
drop trigger if exists studios_seed_online_slots on public.studios;
create trigger studios_seed_online_slots after insert on public.studios for each row execute function app.seed_slots_on_studio();

-- The 5-minute check (Supabase has pg_cron; plain Postgres for tests doesn't).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-bookings';
      perform cron.schedule('shaan-bookings', '*/5 * * * *', 'select app.run_booking_sweep()');
    exception when others then
      raise notice 'Booking checks not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;
