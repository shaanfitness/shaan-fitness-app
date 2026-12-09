-- Shaan Fitness · database update (up to 20261209000055_desk_time_move)
-- Paste everything into Supabase → SQL Editor → New query, then click Run.
-- Safe to run more than once: parts the database already has are skipped.
begin;

do $guard$ begin
  if to_regclass('app.schema_migrations') is null then raise exception 'This database is not set up yet. Run setup-all.sql instead.'; end if;
  if not exists (select 1 from app.schema_migrations where version = '20261209000054_justdial') then
    raise exception 'This update needs % first. Ask Claude for the right update file.', '20261209000054_justdial'; end if;
end $guard$;

-- ===== 20261209000055_desk_time_move =====
do $bu20261209000055$ begin
  if exists (select 1 from app.schema_migrations where version = '20261209000055_desk_time_move') then raise notice 'already has 20261209000055_desk_time_move'; return; end if;
  execute $u20261209000055$
-- Part 41 (9 Dec 2026): the front desk moves a client to another start time.
--
-- Clients move themselves only between times that cost the same as theirs (part 29). Every other move goes through the
-- desk: Client profile › Start time › Move. The desk sees every start time of the client's program, with the seats left
-- for the rest of their plan, its price for the plan's length and the difference from the client's time. A difference
-- is collected with Quick Billing; nothing is billed by itself. The seat, batch, door window, reminders and the device's
-- time period follow the move. The client gets an app notice and a WhatsApp. Each move is kept in time_changes, with
-- who made it.

alter table public.time_changes add column if not exists changed_by uuid references public.staff(id) on delete set null;
alter table public.time_changes add column if not exists note text;
alter table public.time_changes add column if not exists price_from numeric;
alter table public.time_changes add column if not exists price_to numeric;

-- The length a plan was sold for, as a term of a program's booking settings (as app.time_options_for finds it).
create or replace function app.plan_term(p_studio uuid, p_program text, p_start date, p_end date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb := app.booking_settings(p_studio); prog jsonb; t jsonb; v_days int := p_end - p_start + 1;
begin
  select p into prog from jsonb_array_elements(case when jsonb_typeof(cfg->'programs') = 'array' then cfg->'programs' else '[]'::jsonb end) p
  where p->>'code' = p_program limit 1;
  if prog is null then return null; end if;
  select x into t from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) x
  where (x->>'days')::int = v_days limit 1;
  return coalesce(app.booking_term(prog, t->>'code'), app.booking_term(prog, 'd' || v_days), app.booking_term(prog, '1m'),
                  (select x from jsonb_array_elements(case when jsonb_typeof(prog->'terms') = 'array' then prog->'terms' else '[]'::jsonb end) x limit 1));
end $$;
revoke all on function app.plan_term(uuid, text, date, date) from public, anon, authenticated;

-- The client's plan whose start time the desk sets: running first, then one starting later; one with a time first.
create or replace function app.desk_timed_plan(p_member uuid)
returns public.subscriptions language sql stable security definer set search_path = '' as $$
  select s.* from public.subscriptions s
  where s.member_id = p_member and s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind <> 'trial'
    and app.subscription_state(s) in ('active', 'pending', 'frozen')
  order by (app.subscription_state(s) = 'active') desc, (s.batch_id is not null) desc, s.start_date, s.end_date desc limit 1;
$$;
revoke all on function app.desk_timed_plan(uuid) from public, anon, authenticated;

create or replace function public.desk_times(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members; s public.subscriptions; cur public.online_slots; b public.batches; v_today date; v_from date;
        v_end date; t jsonb; v_cur_price numeric;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the owner and the front desk can move start times'; end if;
  s := app.desk_timed_plan(m.id);
  if s.id is null then return jsonb_build_object('plan', null); end if;
  v_today := app.today(m.studio_id);
  v_from := greatest(v_today, s.start_date);
  v_end := coalesce(s.base_end_date, s.end_date);
  if s.batch_id is not null then
    select * into b from public.batches where id = s.batch_id;
    select * into cur from public.online_slots where batch_id = s.batch_id order by active desc, created_at limit 1;
  end if;
  if cur.id is not null then
    t := app.plan_term(m.studio_id, cur.program, s.start_date, v_end);
    v_cur_price := case when t is null then null else app.slot_price(cur.prices, t) end;
  end if;
  return jsonb_build_object(
    'plan', jsonb_build_object('id', s.id, 'name', (select p.name from public.plans p where p.id = s.plan_id), 'starts', s.start_date, 'ends', s.end_date,
                               'term', t->>'label', 'state', app.subscription_state(s)),
    'current', case when b.id is null then null else jsonb_build_object(
      'slot', cur.id, 'name', b.name, 'start', to_char(b.start_time, 'HH24:MI'), 'end', to_char(b.end_time, 'HH24:MI'), 'price', v_cur_price) end,
    'trained_today', exists (select 1 from public.attendance a where a.member_id = m.id and a.date = v_today and a.status = 'present'),
    'options', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', o.id, 'program', o.program, 'program_name', pr.name, 'label', o.label,
          'start', to_char(o.start_time, 'HH24:MI'), 'end', to_char(o.end_time, 'HH24:MI'),
          'current', o.id = cur.id, 'filled', o.restricted,
          'left', case when o.id = cur.id then null else greatest(o.capacity - app.slot_taken(o.id, v_from, s.end_date), 0) end,
          'price', op.price, 'same', o.id = any (coalesce(s.time_options, '{}')) or (v_cur_price is not null and op.price = v_cur_price),
          'diff', case when v_cur_price is null or op.price is null then null else op.price - v_cur_price end)
        order by pr.ord, o.start_time)
      from public.online_slots o
      left join lateral (select p->>'name' as name, ord from jsonb_array_elements(app.booking_settings(m.studio_id)->'programs') with ordinality x(p, ord)
                         where p->>'code' = o.program limit 1) pr on true
      left join lateral (select case when tt is null then null else app.slot_price(o.prices, tt) end as price
                         from (select coalesce(case when o.program = cur.program then t end,
                                               app.plan_term(m.studio_id, o.program, s.start_date, v_end)) as tt) z) op on true
      where o.studio_id = m.studio_id and (o.active or o.id = cur.id) and (cur.id is null or o.program = cur.program)), '[]'::jsonb),
    'history', coalesce((
      select jsonb_agg(jsonb_build_object('at', c.created_at, 'from', c.from_text, 'to', c.to_text, 'by', st.full_name, 'note', c.note,
                                          'price_from', c.price_from, 'price_to', c.price_to) order by c.created_at desc)
      from (select * from public.time_changes where member_id = m.id order by created_at desc limit 5) c
      left join public.staff st on st.id = c.changed_by), '[]'::jsonb));
end $$;
revoke all on function public.desk_times(uuid) from public, anon;
grant execute on function public.desk_times(uuid) to authenticated;

create or replace function public.desk_move_time(p_member uuid, p_slot uuid, p_note text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; s public.subscriptions; sl public.online_slots; cur public.online_slots; v_batch uuid; v_today date;
        v_from date; v_end date; v_from_text text; t jsonb; v_price_from numeric; v_price_to numeric; v_change uuid; v_text text;
        v_when text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the owner and the front desk can move start times'; end if;
  s := app.desk_timed_plan(m.id);
  if s.id is null then raise exception '% has no running plan to give a start time to.', m.first_name; end if;
  v_today := app.today(m.studio_id);
  v_from := greatest(v_today, s.start_date);
  v_end := coalesce(s.base_end_date, s.end_date);
  if s.batch_id is not null then
    select * into cur from public.online_slots where batch_id = s.batch_id order by active desc, created_at limit 1;
  end if;
  if cur.id = p_slot then return public.desk_times(m.id); end if;
  select * into sl from public.online_slots where id = p_slot and studio_id = m.studio_id;
  if sl.id is null then raise exception 'That start time isn''t one of this gym''s.'; end if;
  if not sl.active then raise exception 'That start time is turned off. Turn it on in Online booking first.'; end if;
  if cur.id is not null and sl.program <> cur.program then
    raise exception 'That start time belongs to another program. To change the program, use Upgrade or DownGrade.';
  end if;
  perform 1 from public.online_slots where id = p_slot for update;   -- one move into a time at a time
  if app.slot_taken(p_slot, v_from, s.end_date) >= sl.capacity then
    raise exception 'That start time is full on some days of their plan. Pick another, or add seats to it in Online booking.';
  end if;
  t := app.plan_term(m.studio_id, sl.program, s.start_date, v_end);
  v_price_to := case when t is null then null else app.slot_price(sl.prices, t) end;
  v_price_from := case when t is null or cur.id is null then null else app.slot_price(cur.prices, t) end;
  v_from_text := app.clock_text(coalesce(cur.start_time, (select start_time from public.batches where id = s.batch_id)));
  v_batch := app.slot_batch(p_slot);
  update public.subscriptions
  set batch_id = v_batch,
      -- a same-price move keeps the times bought with the plan; any other move takes the new time's same-price times
      time_options = case when p_slot = any (coalesce(s.time_options, '{}')) then s.time_options else null end
  where id = s.id;
  update public.online_bookings set slot_id = p_slot, batch_id = v_batch where subscription_id = s.id and status = 'paid';
  if s.batch_id is not null and not exists (
      select 1 from public.subscriptions x where x.member_id = m.id and x.batch_id = s.batch_id and x.id <> s.id and x.deleted_at is null
        and x.cancelled_at is null and x.status = 'live' and x.end_date >= v_today) then
    delete from public.batch_members where batch_id = s.batch_id and member_id = m.id;
  end if;
  insert into public.batch_members (batch_id, member_id, studio_id) values (v_batch, m.id, m.studio_id) on conflict do nothing;
  insert into public.time_changes (studio_id, member_id, subscription_id, from_slot, to_slot, from_text, to_text, changed_by, note, price_from, price_to)
  values (m.studio_id, m.id, s.id, cur.id, sl.id, v_from_text, app.clock_text(sl.start_time), app.my_staff_id(m.studio_id),
          nullif(trim(coalesce(p_note, '')), ''), v_price_from, v_price_to)
  returning id into v_change;
  v_when := case when v_from > v_today then ' from ' || to_char(v_from, 'FMDD Mon') else '' end;
  v_text := 'Hi ' || coalesce(nullif(m.first_name, ''), 'there') || ', your start time at '
    || coalesce((select name from public.studios where id = m.studio_id), 'the gym') || ' is now ' || app.clock_text(sl.start_time) || v_when
    || coalesce(' (it was ' || v_from_text || ')', '') || '. Your reminders and the door QR follow your new time. See you then!';
  insert into public.notifications (studio_id, member_id, title, body) values (m.studio_id, m.id, 'Your start time changed', v_text);
  perform app.queue_site_message(m, 'whatsapp', 'session', v_text, null, 'time-move:' || v_change);
  return public.desk_times(m.id);
end $$;
revoke all on function public.desk_move_time(uuid, uuid, text) from public, anon;
grant execute on function public.desk_move_time(uuid, uuid, text) to authenticated;
$u20261209000055$;
  insert into app.schema_migrations (version) values ('20261209000055_desk_time_move');
end $bu20261209000055$;

commit;

select (select max(version) from app.schema_migrations) as latest,
       (select count(*) from public.plans where active) as active_plans,
       (select count(*) from public.batches where active) as active_batches,
       'Shaan Fitness database is up to date' as status;
