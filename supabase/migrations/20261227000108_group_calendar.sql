-- Part 89 (27 Dec 2026): group calendars for coached groups (Advanced Training).
--
-- A coached group runs in groups of 12 weeks (its longest whole-4-weeks length on sale), the first on a set Monday, with
-- a week (or more) between groups: Mon 4 Jan to Sun 28 Mar 2027, then Mon 5 Apr to Sun 27 Jun, and so on.
-- * 12 weeks start only on a group's first day, and the next one can always be pre-booked (past the usual window).
-- * 4 weeks start only at a 4-week block of a group: 4 Jan, 1 Feb, 1 Mar; then 5 Apr, 3 May, 31 May.
-- * Any other length (1 day, 1 week, own length) starts once the first group has begun, and finishes by the end of the
--   group it starts in, or within the weeks between groups.
-- * Before the first group starts: 12 weeks or 4 weeks, both from its first day.
-- The website offers only these dates; booking_start and booking_request refuse any other (a check on new bookings).
-- Settings: programs[].group = {"first": "2027-01-04", "gap_weeks": 1}, in Online booking. A coached group can also
-- sell 1 day, 1 week and own lengths, priced by the system from 4 and 12 weeks: a longer stay never costs more a day.
-- Advanced Training gets its calendar and those lengths: 1 day ₹799, 1 week ₹1,999, own lengths in between.

-- The calendar of a program: its first group, its length (the longest whole-4-weeks length on sale), the 4-week block
-- and the cycle (the group and the weeks after it). Null for a program without one.
create or replace function app.group_info(prog jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(prog->'group') = 'object' and nullif(prog->'group'->>'first', '') is not null and l.len is not null then
    jsonb_build_object('first', (prog->'group'->>'first')::date, 'len', l.len, 'block', 28,
      'cycle', l.len + 7 * coalesce(nullif(prog->'group'->>'gap_weeks', '')::int, 1)) end
  from (select max((t->>'days')::int) as len from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) t
        where coalesce(t->>'sale', 'on') = 'on' and not coalesce((t->>'auto')::boolean, false) and (t->>'days')::int >= 28 and (t->>'days')::int % 28 = 0) l
$$;

-- The first day of the first group starting on or after p_from.
create or replace function app.group_next_start(g jsonb, p_from date)
returns date language sql immutable as $$
  select case when g is null then null
    when p_from <= (g->>'first')::date then (g->>'first')::date
    else (g->>'first')::date + (g->>'cycle')::int * ceil((p_from - (g->>'first')::date)::numeric / (g->>'cycle')::int)::int end
$$;

-- Why a start date isn't open for a length of a program with a calendar, or null when it is.
create or replace function app.group_start_problem(prog jsonb, term jsonb, p_start date, p_today date)
returns text language plpgsql immutable as $$
declare g jsonb := app.group_info(prog); v_first date; v_len int; v_cycle int; v_days int := (term->>'days')::int; v_k int; v_s date; v_off int; v_end date;
begin
  if g is null or term is null or p_start is null then return null; end if;
  v_first := (g->>'first')::date; v_len := (g->>'len')::int; v_cycle := (g->>'cycle')::int;
  if v_days = v_len or (v_days % 28 = 0 and v_days >= 28 and not coalesce((term->>'flexible')::boolean, false)) then
    -- A group (12 weeks) on a group's first day; whole 4 weeks at a block.
    if p_start < v_first then return format('%s start on %s.', term->>'label', to_char(v_first, 'FMDay FMDD Mon')); end if;
    v_k := (p_start - v_first) / v_cycle; v_s := v_first + v_k * v_cycle; v_off := p_start - v_s;
    if v_days = v_len then
      if v_off <> 0 then return format('%s start on a group''s first day: %s.', term->>'label', to_char(app.group_next_start(g, p_start), 'FMDay FMDD Mon')); end if;
    elsif v_off % 28 <> 0 or v_off + v_days > v_len then
      return format('%s start at the beginning of a 4-week block of the group, like %s.', term->>'label',
        to_char(case when v_off < v_len - v_days + 1 then v_s + 28 * ceil(v_off / 28.0)::int else app.group_next_start(g, p_start) end, 'FMDay FMDD Mon'));
    end if;
    return null;
  end if;
  -- Any other length: once the first group has begun, inside one group or the weeks between groups.
  if p_today < v_first or p_start < v_first then
    return format('Until the group starts on %s, book 12 weeks or 4 weeks from that day.', to_char(v_first, 'FMDay FMDD Mon'));
  end if;
  v_k := (p_start - v_first) / v_cycle; v_s := v_first + v_k * v_cycle;
  v_end := case when p_start - v_s < v_len then v_s + v_len - 1 else v_s + v_cycle - 1 end;
  if p_start + v_days - 1 > v_end then
    return format('%s from %s would run past %s, when this group ends. Pick a shorter length or another start.', term->>'label',
      to_char(p_start, 'FMDD Mon'), to_char(v_end, 'FMDay FMDD Mon'));
  end if;
  return null;
end $$;

-- New online bookings keep to the calendar (booking_start and booking_request both make one).
create or replace function app.online_booking_group_check()
returns trigger language plpgsql security definer set search_path = '' as $$
declare cfg jsonb := app.booking_settings(new.studio_id); prog jsonb := app.booking_program(cfg, new.program); v_problem text;
begin
  if app.group_info(prog) is null then return new; end if;
  v_problem := app.group_start_problem(prog, app.booking_term(prog, new.term), new.start_date, app.today(new.studio_id));
  if v_problem is not null then raise exception '%', v_problem; end if;
  return new;
end $$;
revoke all on function app.online_booking_group_check() from public, anon, authenticated;
drop trigger if exists online_bookings_group_check on public.online_bookings;
create trigger online_bookings_group_check before insert on public.online_bookings
  for each row execute function app.online_booking_group_check();

-- The booking window (part 32), now reaching a group's next first day.
create or replace function app.booking_window(p_studio uuid, prog jsonb, cfg jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_today date := app.today(p_studio); v_first date; v_min date; v_max date; g jsonb := app.group_info(prog); v_next date;
begin
  -- Self training (Day Club, 5AM Club) can start today while one of its times is still to come today; coaching starts
  -- tomorrow at the earliest, so the coach can plan the first session.
  v_first := case when prog->>'family' = 'general' and exists (
      select 1 from public.online_slots s where s.studio_id = p_studio and s.program = prog->>'code' and s.active and not s.restricted
        and s.start_time > app.now_time(p_studio)) then v_today else v_today + 1 end;
  v_min := greatest(v_first, coalesce(nullif(prog->>'start_from', '')::date, v_first));
  if extract(isodow from v_min) = 7 then v_min := v_min + 1; end if;
  v_max := v_min + least(greatest(coalesce((cfg->>'days_ahead')::int, 60), 7), 180);
  -- Part 89: a group's next first day can always be pre-booked, even past the usual window.
  if g is not null then
    v_next := app.group_next_start(g, v_min);
    if v_next is not null and v_next > v_max then v_max := v_next; end if;
  end if;
  return jsonb_build_object('min', v_min, 'max', v_max,
    'open', nullif(prog->>'sale_from', '') is null or v_today >= (prog->>'sale_from')::date,
    'opens', nullif(prog->>'sale_from', ''));
end $$;


-- Programs as saved from Online booking (part 39), now with group calendars and short lengths for coached groups.
create or replace function app.clean_booking_programs(p jsonb)
returns jsonb language plpgsql immutable as $$
declare o jsonb; t jsonb; v_out jsonb := '[]'::jsonb; v_terms jsonb; v_codes text[] := '{}'; v_tcodes text[]; v_name text; v_code text; v_tcode text;
  v_days int; v_sessions int; v_ext int; v_price numeric; v_gp numeric; v_inc jsonb; v_sale text; v_auto boolean; v_day numeric; v_week numeric;
  v_short boolean; v_group jsonb; v_gfirst date; v_ggap int;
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
    -- Part 89: a coached group (gym, not personal training) can also sell 1 day, 1 week and own lengths.
    v_short := o->>'family' = 'general' or (o->>'family' = 'coaching' and o->>'kind' = 'gym');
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
      v_auto := coalesce((t->>'auto')::boolean, false) and v_short;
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
      if o->>'family' = 'coaching' and v_price is null and v_sale <> 'off' and not v_auto then raise exception 'Give % a price for %', v_name, coalesce(nullif(trim(t->>'label'), ''), v_tcode); end if;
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
    -- Part 89: the group calendar (the first group's first day, a Monday, and the weeks between groups).
    v_group := null;
    if o->>'family' = 'coaching' and o->>'kind' = 'gym' and jsonb_typeof(o->'group') = 'object' and nullif(o->'group'->>'first', '') is not null then
      begin
        v_gfirst := (o->'group'->>'first')::date;
        v_ggap := coalesce(round(nullif(trim(o->'group'->>'gap_weeks'), '')::numeric)::int, 1);
      exception when others then raise exception 'Check the group dates of %', v_name;
      end;
      if extract(isodow from v_gfirst) <> 1 then raise exception 'A group starts on a Monday (%)', v_name; end if;
      if v_ggap < 0 or v_ggap > 12 then raise exception 'Between groups: 0 to 12 weeks (%)', v_name; end if;
      if not exists (select 1 from jsonb_array_elements(v_terms) x where x->>'sale' = 'on' and not (x->>'auto')::boolean and (x->>'days')::int >= 28 and (x->>'days')::int % 28 = 0) then
        raise exception 'A group needs a length of whole 4 weeks on sale (%)', v_name; end if;
      v_group := jsonb_build_object('first', v_gfirst, 'gap_weeks', v_ggap);
    end if;
    v_inc := coalesce((select jsonb_agg(left(trim(x), 120)) from jsonb_array_elements_text(case when jsonb_typeof(o->'includes') = 'array' then o->'includes' else '[]'::jsonb end) x
                       where trim(x) <> ''), '[]'::jsonb);
    v_out := v_out || jsonb_build_array(jsonb_build_object('code', v_code, 'name', v_name, 'family', o->>'family', 'kind', o->>'kind',
      'active', coalesce((o->>'active')::boolean, true),
      'format', left(nullif(trim(coalesce(o->>'format', '')), ''), 120), 'summary', left(nullif(trim(coalesce(o->>'summary', '')), ''), 200),
      'sale_from', nullif(o->>'sale_from', ''), 'start_from', nullif(o->>'start_from', ''), 'includes', v_inc, 'terms', v_terms,
      'flexible', coalesce((o->>'flexible')::boolean, false) and v_short,
      'pricing', jsonb_build_object('day', round(v_day, 3), 'week', round(v_week, 3)),
      'group', v_group));
  end loop;
  return v_out;
end $$;


-- Advanced Training: its calendar (first group Mon 4 Jan 2027, a week between groups), and 1 day, 1 week and own
-- lengths: 1 day 16% and 1 week 40% of 4 weeks (₹799 and ₹1,999 at ₹4,999), own lengths priced in between. Only
-- where Advanced Training has no calendar yet, so running this again changes nothing.
update public.studios s set settings = jsonb_set(s.settings, '{booking,programs}', (
  select jsonb_agg(case when p->>'code' = 'advanced' and p->'group' is null then
    p || jsonb_build_object('group', jsonb_build_object('first', '2027-01-04', 'gap_weeks', 1), 'flexible', true,
      'pricing', jsonb_build_object('day', 0.16, 'week', 0.4),
      'terms', jsonb_build_array(
        jsonb_build_object('code', '1d', 'label', '1 day', 'days', 1, 'sessions', 1, 'extension_days', 0, 'price', null, 'general_price', null, 'steam', null, 'sale', 'on', 'auto', true),
        jsonb_build_object('code', '1w', 'label', '1 week', 'days', 7, 'sessions', null, 'extension_days', 0, 'price', null, 'general_price', null, 'steam', null, 'sale', 'on', 'auto', true))
        || (select coalesce(jsonb_agg(t), '[]'::jsonb) from jsonb_array_elements(p->'terms') t where t->>'code' not in ('1d', '1w')))
    else p end order by o)
  from jsonb_array_elements(app.booking_settings(s.id)->'programs') with ordinality x(p, o)))
where s.settings ? 'booking' and jsonb_typeof(s.settings->'booking'->'programs') = 'array'
  and exists (select 1 from jsonb_array_elements(s.settings->'booking'->'programs') p where p->>'code' = 'advanced' and p->'group' is null);
