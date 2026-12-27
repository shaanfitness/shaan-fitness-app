-- Undo part 89 (20261227000108_group_calendar): no group calendars; the booking window and saved programs as in parts 32 and 39.
-- Advanced Training's settings keep their calendar keys and short lengths (inert without part 89's code; edit in Online booking).
drop trigger if exists online_bookings_group_check on public.online_bookings;
drop function if exists app.online_booking_group_check();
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

drop function if exists app.group_start_problem(jsonb, jsonb, date, date);
drop function if exists app.group_next_start(jsonb, date);
drop function if exists app.group_info(jsonb);
