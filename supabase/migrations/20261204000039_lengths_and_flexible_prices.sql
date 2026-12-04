-- Shaan Fitness · part 26: plan lengths on sale, shown or hidden; a day pass, a week and flexible lengths, priced by
-- the system like a sales officer.
--
-- * Each plan length is on sale, shown but not sold ("Not available now"), or hidden. 6 and 12 months are shown, not
--   sold, for Day Club, 5AM Club and Evening (the owner, 4 Dec).
-- * Day Club, 5AM Club and Evening also sell a day pass (1 day), a week, and flexible lengths: the client chooses a
--   number of days or months, up to the longest length on sale.
-- * Prices the system sets, from each start time's own prices for the lengths on sale:
--     - a day pass is 22% of 1 month and a week 45% (each program can change both, and a start time can have its own);
--     - any other number of days sits on the line between the two lengths around it, rounded up: a longer plan never
--       costs less in total, never more than the next length up, and never less a day than the next length up (so
--       the standard lengths stay the best value);
--     - prices end in 9 (₹219, ₹949, ₹1,849).
--   The actual price (struck through) is worked out the same way from the actual prices.

create or replace function app.default_booking()
returns jsonb language sql immutable as $$
  select '{
 "enabled": true,
 "key_id": null,
 "hold_minutes": 15,
 "days_ahead": 60,
 "site_url": "https://www.shaanfitness.com",
 "founding": null,
 "programs": [
  {
   "code": "advanced",
   "name": "Advanced Training",
   "family": "coaching",
   "kind": "gym",
   "active": true,
   "format": "Group of about 8, one coach",
   "sale_from": null,
   "start_from": null,
   "summary": "Coached group training at a fixed time, six days a week.",
   "includes": [
    "Six coached sessions a week at your start time",
    "Strength, conditioning and mobility in planned blocks",
    "Your coach corrects every rep",
    "Monthly body-composition check",
    "The Shaan app"
   ],
   "terms": [
    {
     "code": "4w",
     "label": "4 weeks",
     "days": 28,
     "sessions": null,
     "extension_days": 7,
     "price": 4999,
     "general_price": null,
     "steam": "2 shared steam sessions",
     "sale": "on"
    },
    {
     "code": "12w",
     "label": "12 weeks",
     "days": 84,
     "sessions": null,
     "extension_days": 21,
     "price": 13999,
     "general_price": null,
     "steam": "6 shared steam sessions",
     "sale": "on"
    }
   ]
  },
  {
   "code": "elite",
   "name": "Elite Coaching",
   "family": "coaching",
   "kind": "pt",
   "active": true,
   "format": "One coach, two of you, side by side",
   "sale_from": null,
   "start_from": null,
   "summary": "Side-by-side personal training: your coach and a training partner.",
   "includes": [
    "12 sessions with your coach beside you",
    "Your own written plan",
    "A diet plan around the food you eat",
    "Weekly progress check",
    "The Shaan app"
   ],
   "terms": [
    {
     "code": "4w",
     "label": "4 weeks",
     "days": 28,
     "sessions": 12,
     "extension_days": 14,
     "price": 7999,
     "general_price": null,
     "steam": "4 shared steam sessions with your training partner",
     "sale": "on"
    },
    {
     "code": "12w",
     "label": "12 weeks",
     "days": 84,
     "sessions": 36,
     "extension_days": 42,
     "price": 21999,
     "general_price": null,
     "steam": "12 shared steam sessions with your training partner",
     "sale": "on"
    }
   ]
  },
  {
   "code": "vip",
   "name": "VIP Coaching",
   "family": "coaching",
   "kind": "pt",
   "active": true,
   "format": "One coach, only you",
   "sale_from": null,
   "start_from": null,
   "summary": "One-on-one personal training: the coach is yours for every session.",
   "includes": [
    "12 one-on-one sessions",
    "Fully personal programming and form correction",
    "A diet plan and weekly progress reviews",
    "Private steam sessions",
    "The Shaan app"
   ],
   "terms": [
    {
     "code": "4w",
     "label": "4 weeks",
     "days": 28,
     "sessions": 12,
     "extension_days": 14,
     "price": 14999,
     "general_price": null,
     "steam": "8 private steam sessions",
     "sale": "on"
    },
    {
     "code": "12w",
     "label": "12 weeks",
     "days": 84,
     "sessions": 36,
     "extension_days": 42,
     "price": 41999,
     "general_price": null,
     "steam": "24 private steam sessions",
     "sale": "on"
    }
   ]
  },
  {
   "code": "club5am",
   "name": "5AM Club",
   "family": "general",
   "kind": "gym",
   "active": true,
   "format": "45-minute session at 5:00 AM",
   "sale_from": null,
   "start_from": "2027-01-01",
   "summary": "Train before the day starts, with a trainer on the floor.",
   "includes": [
    "Full equipment, cardio, AC and showers",
    "A trainer on the floor",
    "Biometric entry at your start time",
    "Monthly body-composition check"
   ],
   "terms": [
    {
     "code": "1d",
     "label": "1 day",
     "days": 1,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1w",
     "label": "1 week",
     "days": 7,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1m",
     "label": "1 month",
     "days": 28,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 2999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "3m",
     "label": "3 months",
     "days": 84,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 7999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "6m",
     "label": "6 months",
     "days": 168,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 12999,
     "steam": "3 shared steam sessions",
     "sale": "shown"
    },
    {
     "code": "12m",
     "label": "12 months",
     "days": 336,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 20999,
     "steam": "12 shared steam sessions, one a month",
     "sale": "shown"
    }
   ],
   "flexible": true,
   "pricing": {
    "day": 0.22,
    "week": 0.45
   }
  },
  {
   "code": "dayclub",
   "name": "Day Club",
   "family": "general",
   "kind": "gym",
   "active": true,
   "format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM",
   "sale_from": null,
   "start_from": null,
   "summary": "Not a crowded gym. A coached studio, at a daytime price.",
   "includes": [
    "Full equipment, cardio, AC and showers",
    "A trainer on the floor",
    "Biometric entry at your start time",
    "Monthly progress check-in"
   ],
   "terms": [
    {
     "code": "1d",
     "label": "1 day",
     "days": 1,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1w",
     "label": "1 week",
     "days": 7,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1m",
     "label": "1 month",
     "days": 28,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 2999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "3m",
     "label": "3 months",
     "days": 84,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 7999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "6m",
     "label": "6 months",
     "days": 168,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 12999,
     "steam": "3 shared steam sessions",
     "sale": "shown"
    },
    {
     "code": "12m",
     "label": "12 months",
     "days": 336,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 20999,
     "steam": "12 shared steam sessions, one a month",
     "sale": "shown"
    }
   ],
   "flexible": true,
   "pricing": {
    "day": 0.22,
    "week": 0.45
   }
  },
  {
   "code": "evening",
   "name": "Evening",
   "family": "general",
   "kind": "gym",
   "active": false,
   "format": "90-minute sessions starting 5:00, 5:30 or 6:00 PM",
   "sale_from": null,
   "start_from": "2027-01-01",
   "summary": "After work, at a fixed start time, never crowded.",
   "includes": [
    "Full equipment, cardio, AC and showers",
    "A trainer on the floor",
    "Biometric entry at your start time",
    "Monthly body-composition check"
   ],
   "terms": [
    {
     "code": "1d",
     "label": "1 day",
     "days": 1,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1w",
     "label": "1 week",
     "days": 7,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": null,
     "steam": null,
     "auto": true,
     "sale": "on"
    },
    {
     "code": "1m",
     "label": "1 month",
     "days": 28,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 2999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "3m",
     "label": "3 months",
     "days": 84,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 7999,
     "steam": null,
     "sale": "on"
    },
    {
     "code": "6m",
     "label": "6 months",
     "days": 168,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 12999,
     "steam": "3 shared steam sessions",
     "sale": "shown"
    },
    {
     "code": "12m",
     "label": "12 months",
     "days": 336,
     "sessions": null,
     "extension_days": 0,
     "price": null,
     "general_price": 20999,
     "steam": "12 shared steam sessions, one a month",
     "sale": "shown"
    }
   ],
   "flexible": true,
   "pricing": {
    "day": 0.22,
    "week": 0.45
   }
  }
 ]
}'::jsonb;
$$;

-- The stored settings: the same changes, once (a program the owner already changed keeps what they chose).
create or replace function app.lengths_upgrade(p jsonb)
returns jsonb language plpgsql immutable as $$
declare v_terms jsonb;
begin
  if p->>'family' <> 'general' or jsonb_typeof(p->'terms') <> 'array' or p ? 'flexible' then return p; end if;
  select jsonb_agg(case when t ? 'sale' then t when t->>'code' in ('6m', '12m') then t || '{"sale": "shown"}' else t || '{"sale": "on"}' end order by o)
    into v_terms from jsonb_array_elements(p->'terms') with ordinality x(t, o);
  if not exists (select 1 from jsonb_array_elements(v_terms) t where t->>'code' = '1w') then
    v_terms := '[{"code": "1w", "label": "1 week", "days": 7, "sessions": null, "extension_days": 0, "price": null, "general_price": null, "steam": null, "auto": true, "sale": "on"}]'::jsonb || v_terms;
  end if;
  if not exists (select 1 from jsonb_array_elements(v_terms) t where t->>'code' = '1d') then
    v_terms := '[{"code": "1d", "label": "1 day", "days": 1, "sessions": null, "extension_days": 0, "price": null, "general_price": null, "steam": null, "auto": true, "sale": "on"}]'::jsonb || v_terms;
  end if;
  return p || jsonb_build_object('terms', v_terms, 'flexible', true, 'pricing', '{"day": 0.22, "week": 0.45}'::jsonb);
end $$;

do $$ begin
  update public.studios s set settings = jsonb_set(s.settings, '{booking,programs}',
    (select jsonb_agg(app.lengths_upgrade(p) order by o) from jsonb_array_elements(s.settings->'booking'->'programs') with ordinality x(p, o)))
  where jsonb_typeof(s.settings->'booking'->'programs') = 'array';
end $$;

create or replace function app.clean_booking_programs(p jsonb)
returns jsonb language plpgsql immutable as $$
declare o jsonb; t jsonb; v_out jsonb := '[]'::jsonb; v_terms jsonb; v_codes text[] := '{}'; v_tcodes text[]; v_name text; v_code text; v_tcode text;
  v_days int; v_sessions int; v_ext int; v_price numeric; v_gp numeric; v_inc jsonb; v_sale text; v_auto boolean; v_day numeric; v_week numeric;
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
    if jsonb_array_length(o->'terms') > 8 then raise exception '% has more than 8 plan lengths', v_name; end if;
    begin
      perform nullif(o->>'sale_from', '')::date, nullif(o->>'start_from', '')::date;
    exception when others then raise exception 'Check the dates of %', v_name;
    end;
    v_terms := '[]'::jsonb; v_tcodes := '{}';
    for t in select * from jsonb_array_elements(o->'terms') loop
      v_tcode := lower(trim(coalesce(t->>'code', '')));
      if v_tcode !~ '^[a-z0-9]{1,8}$' then raise exception 'A plan length code must be 1 to 8 letters or numbers (%)', v_name; end if;
      if v_tcode ~ '^[dm][0-9]+$' then raise exception 'Plan length codes like % are kept for flexible lengths (%)', v_tcode, v_name; end if;
      v_sale := coalesce(nullif(t->>'sale', ''), 'on');
      if v_sale not in ('on', 'shown', 'off') then raise exception 'Choose on sale, shown or hidden for each plan length (%)', v_name; end if;
      v_auto := coalesce((t->>'auto')::boolean, false) and o->>'family' = 'general';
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
      if o->>'family' = 'coaching' and v_price is null and v_sale <> 'off' then raise exception 'Give % a price for %', v_name, coalesce(nullif(trim(t->>'label'), ''), v_tcode); end if;
      v_terms := v_terms || jsonb_build_array(jsonb_build_object('code', v_tcode,
        'label', coalesce(left(nullif(trim(t->>'label'), ''), 30), v_tcode), 'days', v_days, 'sessions', v_sessions, 'extension_days', v_ext,
        'price', v_price, 'general_price', v_gp, 'steam', left(nullif(trim(coalesce(t->>'steam', '')), ''), 120),
        'sale', v_sale, 'auto', v_auto));
    end loop;
    if not exists (select 1 from jsonb_array_elements(v_terms) x where x->>'sale' = 'on' and not (x->>'auto')::boolean) and coalesce((o->>'active')::boolean, true) then
      raise exception 'Keep at least one plan length of 1 month or more on sale for %, or stop selling it online', v_name;
    end if;
    begin
      v_day := coalesce(nullif(o->'pricing'->>'day', '')::numeric, 0.22); v_week := coalesce(nullif(o->'pricing'->>'week', '')::numeric, 0.45);
    exception when others then raise exception 'The day pass and week prices are a share of 1 month, like 0.22 (%)', v_name;
    end;
    if v_day not between 0.05 and 1 or v_week not between 0.1 and 1 or v_week <= v_day then
      raise exception 'A day pass costs 5%% to 100%% of a month, and a week more than a day (%)', v_name;
    end if;
    v_inc := coalesce((select jsonb_agg(left(trim(x), 120)) from jsonb_array_elements_text(case when jsonb_typeof(o->'includes') = 'array' then o->'includes' else '[]'::jsonb end) x
                       where trim(x) <> ''), '[]'::jsonb);
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', v_code, 'name', v_name, 'family', o->>'family', 'kind', o->>'kind',
      'active', coalesce((o->>'active')::boolean, true),
      'format', left(nullif(trim(coalesce(o->>'format', '')), ''), 120), 'summary', left(nullif(trim(coalesce(o->>'summary', '')), ''), 200),
      'sale_from', nullif(o->>'sale_from', ''), 'start_from', nullif(o->>'start_from', ''), 'includes', v_inc, 'terms', v_terms,
      'flexible', coalesce((o->>'flexible')::boolean, false) and o->>'family' = 'general',
      'pricing', jsonb_build_object('day', round(v_day, 3), 'week', round(v_week, 3))));
  end loop;
  return v_out;
end $$;

-- What the system's prices are made from: the program's day and week shares, and the lengths on sale that have prices
-- of their own (by days). Flexible lengths go up to the longest of them.
create or replace function app.term_pricing(prog jsonb)
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'day', coalesce(nullif(prog->'pricing'->>'day', '')::numeric, 0.22),
    'week', coalesce(nullif(prog->'pricing'->>'week', '')::numeric, 0.45),
    'anchors', coalesce((select jsonb_agg(jsonb_build_object('code', t->>'code', 'days', (t->>'days')::int, 'price', t->'price', 'general', t->'general_price') order by (t->>'days')::int)
                         from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
                         where coalesce(t->>'sale', 'on') = 'on' and not coalesce((t->>'auto')::boolean, false) and (t->>'days')::int >= 28), '[]'::jsonb),
    'max_days', (select max((t->>'days')::int) from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
                 where coalesce(t->>'sale', 'on') = 'on' and not coalesce((t->>'auto')::boolean, false) and (t->>'days')::int >= 28));
$$;

-- A length by its code: the program's own (booking_start and booking_request refuse lengths not on sale), or a flexible one: d<days> ("17 days") or m<months> ("2 months").
create or replace function app.booking_term(prog jsonb, p_code text)
returns jsonb language plpgsql immutable as $$
declare t jsonb; v_n int; v_days int; v_max int;
begin
  select x into t from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) x
  where x->>'code' = p_code limit 1;
  if t is not null then
    if coalesce((t->>'auto')::boolean, false) then return t || jsonb_build_object('pricing', app.term_pricing(prog)); end if;
    return t;
  end if;
  if not coalesce((prog->>'flexible')::boolean, false) or coalesce(p_code, '') !~ '^(d[0-9]{1,3}|m[0-9]{1,2})$' then return null; end if;
  v_n := substr(p_code, 2)::int;
  v_days := case when left(p_code, 1) = 'd' then v_n else v_n * 28 end;
  v_max := (app.term_pricing(prog)->>'max_days')::int;
  if v_n < 1 or v_days < 2 or v_max is null or v_days > v_max then return null; end if;
  return jsonb_build_object('code', p_code,
    'label', case when left(p_code, 1) = 'm' then v_n || case when v_n = 1 then ' month' else ' months' end else v_days || ' days' end,
    'days', v_days, 'sessions', null, 'extension_days', 0, 'price', null, 'general_price', null, 'steam', null,
    'sale', 'on', 'auto', true, 'flexible', true, 'pricing', app.term_pricing(prog));
end $$;

-- Prices end in 9, rounded up: ₹219, ₹949, ₹1,849 (₹50 steps from ₹5,000).
create or replace function app.charm_price(x numeric)
returns numeric language sql immutable as $$
  select case when x is null then null when x < 5000 then greatest(ceil(x / 10) * 10 - 1, 9) else ceil(x / 50) * 50 - 1 end;
$$;

-- The system's price for a length with no price of its own (see the top of this part).
--   p_prices: the start time's prices (or actual prices, p_list); term: from app.booking_term, with its pricing.
create or replace function app.auto_price(p_prices jsonb, term jsonb, p_list boolean default false)
returns numeric language plpgsql immutable as $$
declare
  pr jsonb := term->'pricing'; a jsonb; ds int[] := '{}'; ps numeric[] := '{}'; v_days int := (term->>'days')::int;
  v_month numeric; v_day numeric; v_week numeric; v_p numeric; i int; v_x numeric;
begin
  if pr is null or v_days is null then return null; end if;
  for a in select * from jsonb_array_elements(pr->'anchors') loop
    v_p := coalesce(nullif(p_prices->>(a->>'code'), '')::numeric, nullif(a->>(case when p_list then 'general' else 'price' end), '')::numeric);
    if v_p is not null then ds := ds || (a->>'days')::int; ps := ps || v_p; end if;
  end loop;
  if coalesce(array_length(ds, 1), 0) = 0 then return null; end if;
  v_month := ps[1] * 28.0 / ds[1];
  v_day := coalesce(nullif(p_prices->>'1d', '')::numeric, app.charm_price(v_month * (pr->>'day')::numeric));
  v_week := coalesce(nullif(p_prices->>'1w', '')::numeric, app.charm_price(v_month * (pr->>'week')::numeric));
  v_week := greatest(v_week, v_day);
  ds := array[1, 7] || ds; ps := array[v_day, v_week] || ps;
  if v_days > ds[array_length(ds, 1)] then return null; end if;
  for i in 1 .. array_length(ds, 1) loop
    if ds[i] = v_days then return ps[i]; end if;
    if i > 1 and ds[i - 1] < v_days and v_days < ds[i] then
      v_x := ps[i - 1] + (ps[i] - ps[i - 1]) * (v_days - ds[i - 1]) / (ds[i] - ds[i - 1]);
      return least(greatest(app.charm_price(v_x), ps[i - 1]), ps[i]);
    end if;
  end loop;
  return null;
end $$;

create or replace function app.slot_price(p_prices jsonb, term jsonb)
returns numeric language sql immutable as $$
  select coalesce(nullif(p_prices->>(term->>'code'), '')::numeric, nullif(term->>'price', '')::numeric,
                  case when term ? 'pricing' then app.auto_price(p_prices, term, false) end);
$$;

create or replace function app.slot_list_price(p_list jsonb, term jsonb)
returns numeric language sql immutable as $$
  select coalesce(nullif(p_list->>(term->>'code'), '')::numeric, nullif(term->>'general_price', '')::numeric,
                  case when term ? 'pricing' then app.auto_price(p_list, term, true) end);
$$;

-- A start time's prices with the system's day pass and week filled in (what the website and dashboard show).
create or replace function app.slot_prices_all(p_prices jsonb, prog jsonb, p_list boolean)
returns jsonb language sql immutable as $$
  select coalesce(p_prices, '{}'::jsonb) || coalesce((select jsonb_object_agg(t->>'code', v) from (
      select t, case when p_list then app.slot_list_price(p_prices, app.booking_term(prog, t->>'code')) else app.slot_price(p_prices, app.booking_term(prog, t->>'code')) end v
      from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
      where coalesce((t->>'auto')::boolean, false) and coalesce(t->>'sale', 'on') <> 'off' and not (coalesce(p_prices, '{}'::jsonb) ? (t->>'code'))) x
    where v is not null), '{}'::jsonb);
$$;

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
        'auto_prices', app.slot_prices_all(s.prices, app.booking_program(cfg, s.program), false) - array(select jsonb_object_keys(coalesce(s.prices, '{}'::jsonb))),
        'taken', app.slot_taken(s.id, greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today)),
                                      greatest(v_today, coalesce(nullif(app.booking_program(cfg, s.program)->>'start_from', '')::date, v_today))))
        order by s.program, s.start_time), '[]'::jsonb)
      from public.online_slots s left join public.batches bt on bt.id = s.batch_id where s.studio_id = p_studio),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', bt.id, 'name', bt.name, 'start', to_char(bt.start_time, 'HH24:MI'),
        'end', to_char(bt.end_time, 'HH24:MI')) order by bt.start_time, bt.name), '[]'::jsonb)
      from public.batches bt where bt.studio_id = p_studio and bt.active));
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
    and status = 'held' and rzp_order_id is not null and created_at > now() - interval '30 minutes'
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
  if coalesce(v_term->>'sale', 'on') <> 'on' then raise exception 'That plan length isn''t sold right now. Choose another.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time);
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
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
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

create or replace function app.online_plan(p_studio uuid, prog jsonb, term jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_code text := upper('WEB-' || (prog->>'code') || '-' || (term->>'code')); v_id uuid;
begin
  select id into v_id from public.plans where studio_id = p_studio and plan_code = v_code;
  if v_id is not null then return v_id; end if;
  insert into public.plans (studio_id, name, plan_code, kind, show_in_app, session_count, unlimited_sessions, tenure_value, tenure_unit,
    price, tier, includes_personal_coach, terms, active)
  values (p_studio, (prog->>'name') || ' · ' || (term->>'label')
      || case when (term->>'label') ~* 'day' then '' else ' (' || (term->>'days') || case when (term->>'days')::int = 1 then ' day)' else ' days)' end end, v_code,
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
