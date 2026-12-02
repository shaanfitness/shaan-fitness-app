-- Part 15: "Day Club", not "SF Day Club".
-- The program's name everywhere it is kept: what the website sells, the owner's saved settings, the plans bookings are
-- billed on, and bookings already made (so their receipts read the same).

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
      {"code": "dayclub", "name": "Day Club", "family": "general", "kind": "gym", "active": true, "format": "90-minute sessions, a start every 30 minutes, 10 AM to 7:30 PM", "sale_from": "2026-12-08", "start_from": "2027-01-01", "summary": "Not a crowded gym. A coached studio, at a daytime price.", "includes": ["Full equipment, cardio, AC and showers", "A trainer on the floor", "Biometric entry at your start time", "Monthly progress check-in"],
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

update public.studios st set settings = jsonb_set(st.settings, '{booking,programs}', (
    select jsonb_agg(case when p->>'code' = 'dayclub' and p->>'name' = 'SF Day Club' then p || '{"name": "Day Club"}'::jsonb else p end order by ord)
    from jsonb_array_elements(st.settings->'booking'->'programs') with ordinality t(p, ord)))
where jsonb_typeof(st.settings->'booking'->'programs') = 'array';

update public.plans set name = regexp_replace(name, '^SF Day Club', 'Day Club')
where plan_code like 'WEB-DAYCLUB-%' and name like 'SF Day Club%';

update public.online_bookings set program_name = 'Day Club' where program_name = 'SF Day Club';
