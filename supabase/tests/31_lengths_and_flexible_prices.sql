-- Database tests: plan lengths on sale, shown or hidden; the day pass, the week and flexible lengths, priced by the
-- system (part 26). Runs after 30.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests put back older booking functions: this part's versions again.
\ir ../migrations/20261204000039_lengths_and_flexible_prices.sql
update public.online_bookings set created_at = created_at - interval '1 hour';
-- Earlier tests saved their own programs: back to the defaults.
update public.studios set settings = settings #- '{booking,programs}' where id = :studio;
-- The code check is part 24's test; here bookings go straight through.
update public.studios set settings = jsonb_set(settings, '{booking}', coalesce(settings->'booking', '{}'::jsonb) || '{"mobile_otp": false}') where id = :studio;

create temp table t_p (k text primary key, v jsonb);
grant all on t_p to anon, authenticated;

do $$
declare p jsonb; t jsonb; c text;
begin
  -- The defaults: Day Club sells 1 day, 1 week, 1 and 3 months; 6 and 12 months are shown, not sold; flexible lengths on.
  p := app.booking_program(app.default_booking(), 'dayclub');
  select string_agg((x->>'code') || ':' || (x->>'sale'), ',' order by o) into c from jsonb_array_elements(p->'terms') with ordinality y(x, o);
  assert c = '1d:on,1w:on,1m:on,3m:on,6m:shown,12m:shown', 'Day Club lengths: ' || c;
  assert (p->>'flexible')::boolean and (p->'pricing'->>'day')::numeric = 0.22, 'Day Club flexible';
  -- Coaching programs are unchanged.
  p := app.booking_program(app.default_booking(), 'advanced');
  assert not exists (select 1 from jsonb_array_elements(p->'terms') x where x->>'code' in ('1d', '1w')), 'no day pass for coaching';
  assert not coalesce((p->>'flexible')::boolean, false), 'no flexible coaching';

  -- Stored settings from before: upgraded once; a program the owner already set up keeps what they chose.
  p := app.lengths_upgrade('{"code":"x","family":"general","terms":[{"code":"1m","days":28},{"code":"6m","days":168},{"code":"12m","days":336}]}');
  select string_agg((x->>'code') || ':' || (x->>'sale'), ',' order by o) into c from jsonb_array_elements(p->'terms') with ordinality y(x, o);
  assert c = '1d:on,1w:on,1m:on,6m:shown,12m:shown', 'upgraded: ' || c;
  assert app.lengths_upgrade(p || '{"flexible": false}') = p || '{"flexible": false}', 'upgrade only once';

  -- Prices the system sets, from a start time with 1 month ₹999 and 3 months ₹2,699.
  p := app.booking_program(app.default_booking(), 'dayclub');
  t := '{"1m": 999, "3m": 2699}';
  assert app.slot_price(t, app.booking_term(p, '1d')) = 219, '1 day ' || app.slot_price(t, app.booking_term(p, '1d'));
  assert app.slot_price(t, app.booking_term(p, '1w')) = 449, '1 week ' || app.slot_price(t, app.booking_term(p, '1w'));
  assert app.slot_price(t, app.booking_term(p, 'd3')) = 299, '3 days ' || app.slot_price(t, app.booking_term(p, 'd3'));
  assert app.slot_price(t, app.booking_term(p, 'd14')) = 639, '14 days ' || app.slot_price(t, app.booking_term(p, 'd14'));
  assert app.slot_price(t, app.booking_term(p, 'm1')) = 999, '1 month ' || app.slot_price(t, app.booking_term(p, 'm1'));
  assert app.slot_price(t, app.booking_term(p, 'm2')) = 1849, '2 months ' || app.slot_price(t, app.booking_term(p, 'm2'));
  assert app.slot_price(t, app.booking_term(p, 'd84')) = 2699, '84 days ' || app.slot_price(t, app.booking_term(p, 'd84'));
  -- A longer plan never costs less, never more than the next standard length, and never less a day than it.
  assert (select bool_and(a.v <= b.v) from
           (select d, app.slot_price(t, app.booking_term(p, 'd' || d)) v from generate_series(2, 83) d) a
           join (select d, app.slot_price(t, app.booking_term(p, 'd' || d)) v from generate_series(3, 84) d) b on b.d = a.d + 1), 'prices rise';
  assert (select bool_and(v <= nv and v / d >= nv / nd) from (
           select d, app.slot_price(t, app.booking_term(p, 'd' || d)) v,
                  case when d <= 7 then 7 when d <= 28 then 28 else 84 end nd,
                  case when d <= 7 then 449 when d <= 28 then 999 else 2699 end nv
           from generate_series(2, 84) d) x), 'standard lengths stay the best value';
  assert (select bool_and(app.slot_price(t, app.booking_term(p, 'd' || d)) % 10 = 9) from generate_series(2, 84) d), 'prices end in 9';
  -- Not offered: 1 day as a flexible length, past the longest length on sale, nonsense codes.
  assert app.booking_term(p, 'd1') is null and app.booking_term(p, 'd85') is null and app.booking_term(p, 'm4') is null
     and app.booking_term(p, 'x9') is null, 'flexible limits';
  assert app.booking_term(p, 'd17')->>'label' = '17 days' and app.booking_term(p, 'm2')->>'label' = '2 months'
     and (app.booking_term(p, 'm2')->>'days')::int = 56, 'flexible labels';
  -- A start time's own day pass price wins, and the week can't cost less than the day.
  assert app.slot_price('{"1m": 999, "1d": 150}', app.booking_term(p, '1d')) = 150, 'own day price';
  assert app.slot_price('{"1m": 999, "1d": 150}', app.booking_term(p, 'd4')) = 299, '4 days ' || app.slot_price('{"1m": 999, "1d": 150}', app.booking_term(p, 'd4'));
  -- The actual price is worked out the same way; with none, nothing is struck through.
  assert app.slot_list_price('{"1m": 1499, "3m": 3999}', app.booking_term(p, '1w')) = 679, 'actual week';
  assert app.slot_list_price(null, app.booking_term(p || jsonb_build_object('terms', (select jsonb_agg(y - 'general_price') from jsonb_array_elements(p->'terms') y)), '1w')) is null,
    'no actual price';
  -- A start time with no prices at all: nothing to sell.
  assert app.slot_price('{}', app.booking_term(p, '1d')) is null, 'no prices';
end $$;

-- The website: hidden lengths are left out, shown ones are marked, the system's prices are filled in.
set role anon;
insert into t_p select 'cat', public.booking_catalog(null);
reset role;
do $$
declare c jsonb := (select v from t_p where k = 'cat'); p jsonb; s jsonb;
begin
  select x into p from jsonb_array_elements(c->'programs') x where x->>'code' = 'dayclub';
  assert jsonb_array_length(p->'terms') = 6, 'Day Club lengths on the website';
  assert (select x->>'sale' from jsonb_array_elements(p->'terms') x where x->>'code' = '6m') = 'shown', '6 months shown';
  assert (p->'flexible'->>'max_days')::int = 84 and (p->'flexible'->>'min_days')::int = 2, 'flexible up to 3 months: ' || coalesce(p->>'flexible', 'none');
  select x into s from jsonb_array_elements(c->'slots') x where x->>'program' = 'dayclub' and x->'prices' ? '1m' limit 1;
  assert (s->'prices'->>'1d')::numeric > 0 and (s->'prices'->>'1w')::numeric > (s->'prices'->>'1d')::numeric, 'day and week prices: ' || (s->>'prices');
  select x into p from jsonb_array_elements(c->'programs') x where x->>'code' = 'advanced';
  assert p->'flexible' = 'null'::jsonb or p->'flexible' is null, 'coaching not flexible';
end $$;

-- Booking: a flexible length goes through at the system's price; a length shown but not sold doesn't.
create temp table t_c (k text primary key, v text);
grant all on t_c to anon, authenticated;
insert into t_c select 'slot', id::text from public.online_slots where studio_id = :studio and program = 'dayclub' and start_time = '16:00';
insert into t_c select 'start', (date_trunc('week', current_date + 35)::date + 2)::text;
create or replace function pg_temp.book(p_term text, p_phone text) returns jsonb language sql as $$
  select public.booking_start(jsonb_build_object('slot_id', (select v from t_c where k = 'slot'), 'term', p_term, 'start', (select v from t_c where k = 'start'),
    'name', 'Flexi Client', 'phone', p_phone, 'email', 'flexi@example.com', 'agree', true, 'source', '{}'::jsonb)) $$;
grant execute on function pg_temp.book(text, text) to anon;
set role anon;
do $$
declare r jsonb; v_err text; a jsonb;
begin
  a := public.booking_availability(jsonb_build_object('program', 'dayclub', 'term', 'd10', 'start', (select v from t_c where k = 'start')));
  assert (select (x->>'price')::numeric from jsonb_array_elements(a->'slots') x where x->>'id' = (select v from t_c where k = 'slot')) > 0, 'availability for 10 days';
  begin
    perform pg_temp.book('6m', '9000031001');
    assert false, '6 months should not be sold';
  exception when others then
    get stacked diagnostics v_err = message_text;
    assert v_err like 'That plan length isn''t sold right now%', v_err;
  end;
  r := pg_temp.book('d10', '9000031002');
  assert r->>'token' is not null, 'flexible booking: ' || r::text;
end $$;
reset role;
do $$
declare b public.online_bookings; v_price numeric; v_plan uuid;
begin
  select * into b from public.online_bookings where phone like '%9000031002' order by created_at desc limit 1;
  v_price := app.slot_price((select prices from public.online_slots where id = b.slot_id),
                            app.booking_term(app.booking_program(app.booking_settings(b.studio_id), 'dayclub'), 'd10'));
  assert b.term = 'd10' and b.term_label = '10 days' and (b.plan->>'days')::int = 10 and b.end_date = b.start_date + 9, 'stored: ' || b.term || ' ' || b.term_label;
  assert b.amount = v_price, 'charged ' || b.amount || ', price ' || v_price;
  -- The plans made for it read well.
  v_plan := app.online_plan(b.studio_id, app.booking_program(app.booking_settings(b.studio_id), 'dayclub'),
                            app.booking_term(app.booking_program(app.booking_settings(b.studio_id), 'dayclub'), 'd10'));
  assert (select name from public.plans where id = v_plan) = 'Day Club · 10 days', 'plan name';
  v_plan := app.online_plan(b.studio_id, app.booking_program(app.booking_settings(b.studio_id), 'dayclub'),
                            app.booking_term(app.booking_program(app.booking_settings(b.studio_id), 'dayclub'), 'm2'));
  assert (select name from public.plans where id = v_plan) = 'Day Club · 2 months (56 days)', 'plan name months';
  delete from public.online_bookings where id = b.id;
end $$;

-- The dashboard: the owner switches lengths on and off; the rules hold.
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
do $$
declare cfg jsonb := (public.booking_admin('00000000-0000-4000-8000-000000000001'))->'settings'; progs jsonb; v_err text;
begin
  assert exists (select 1 from jsonb_array_elements((public.booking_admin('00000000-0000-4000-8000-000000000001'))->'slots') s
                 where s->>'program' = 'dayclub' and s->'auto_prices' ? '1d'), 'dashboard shows the system prices';
  -- 6 months back on sale, 1 day hidden.
  select jsonb_agg(case when p->>'code' = 'dayclub' then p || jsonb_build_object('terms',
           (select jsonb_agg(case t->>'code' when '6m' then t || '{"sale": "on"}' when '1d' then t || '{"sale": "off"}' else t end order by o)
            from jsonb_array_elements(p->'terms') with ordinality y(t, o))) else p end order by o)
    into progs from jsonb_array_elements(cfg->'programs') with ordinality x(p, o);
  perform public.save_booking_settings('00000000-0000-4000-8000-000000000001', jsonb_build_object('programs', progs));
  cfg := app.booking_settings('00000000-0000-4000-8000-000000000001');
  assert (select (app.term_pricing(app.booking_program(cfg, 'dayclub'))->>'max_days')::int) = 168, 'flexible now up to 6 months';
  assert (select t->>'sale' from jsonb_array_elements(app.booking_program(cfg, 'dayclub')->'terms') t where t->>'code' = '1d') = 'off', '1 day hidden';
  -- Codes kept for flexible lengths, and a program with nothing of a month or more on sale, are refused.
  begin
    perform public.save_booking_settings('00000000-0000-4000-8000-000000000001', jsonb_build_object('programs',
      (select jsonb_agg(case when p->>'code' = 'dayclub' then p || jsonb_build_object('terms', p->'terms' || '[{"code":"d5","label":"5 days","days":5}]') else p end)
       from jsonb_array_elements(progs) p)));
    assert false, 'd5 should be refused';
  exception when others then get stacked diagnostics v_err = message_text; assert v_err like 'Plan length codes like d5%', v_err;
  end;
  begin
    perform public.save_booking_settings('00000000-0000-4000-8000-000000000001', jsonb_build_object('programs',
      (select jsonb_agg(case when p->>'code' = 'dayclub' then p || jsonb_build_object('terms',
         (select jsonb_agg(case when (t->>'days')::int >= 28 then t || '{"sale": "shown"}' else t end) from jsonb_array_elements(p->'terms') t)) else p end)
       from jsonb_array_elements(progs) p)));
    assert false, 'nothing on sale should be refused';
  exception when others then get stacked diagnostics v_err = message_text; assert v_err like 'Keep at least one plan length of 1 month or more on sale%', v_err;
  end;
  -- Back to the defaults for the tests after this one.
  perform public.save_booking_settings('00000000-0000-4000-8000-000000000001', jsonb_build_object('programs', app.default_booking()->'programs'));
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
update public.studios set settings = settings #- '{booking,mobile_otp}' where id = :studio;
select 'part 26 lengths and flexible prices: ok';
