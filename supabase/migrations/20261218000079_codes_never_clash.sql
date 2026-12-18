-- Part 63: a new number never clashes with one already used, and clients brought over from YDL aren't told "we miss you" for days before they came.
-- Bill and receipt numbers carry on YDL's series (SFG/00553/25-26 …). With the numbering set to restart each year and
-- a fixed "/25-26" ending, the first bill of 2027 would be SFG/00001/25-26 again: once YDL's full history is here
-- that number is taken, and the bill couldn't be saved. Now a number already in use is skipped, for every series
-- (bills, receipts, member and enquiry codes, plan, batch and team codes).

create or replace function app.code_taken(p_studio uuid, p_kind text, p_code text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case p_kind
    when 'invoice' then exists (select 1 from public.subscriptions x where x.studio_id = p_studio and x.invoice_no = p_code)
    when 'receipt' then exists (select 1 from public.payments x where x.studio_id = p_studio and x.receipt_no = p_code)
    when 'member_code' then exists (select 1 from public.members x where x.studio_id = p_studio and x.member_code = p_code)
    when 'enquiry_code' then exists (select 1 from public.members x where x.studio_id = p_studio and x.enquiry_code = p_code)
    when 'plan_code' then exists (select 1 from public.plans x where x.studio_id = p_studio and x.plan_code = p_code)
    when 'batch_code' then exists (select 1 from public.batches x where x.studio_id = p_studio and x.batch_code = p_code)
    when 'staff_code' then exists (select 1 from public.staff x where x.studio_id = p_studio and x.staff_code = p_code)
    when 'trainer_code' then exists (select 1 from public.staff x where x.studio_id = p_studio and x.staff_code = p_code)
    else false end;
$$;

create or replace function app.next_code(p_studio uuid, p_kind text, p_date date default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v_cfg jsonb; v_key text; v_d date; v_code text; v_tries int := 0;
begin
  select coalesce(s.settings->p_kind, '{}'::jsonb) into v_cfg from public.studios s where s.id = p_studio;
  v_d = coalesce(p_date, app.today(p_studio));
  v_key = p_kind || case v_cfg->>'restart'
    when 'year' then ':' || to_char(v_d, 'YYYY')
    when 'financial_year' then ':FY' || to_char(v_d - interval '3 months', 'YYYY')
    when 'month' then ':' || to_char(v_d, 'YYYY-MM')
    else '' end;
  loop
    v_code := app.format_number(v_cfg, app.next_counter(p_studio, v_key, coalesce((v_cfg->>'start')::bigint, 1)));
    exit when not app.code_taken(p_studio, p_kind, v_code);
    v_tries := v_tries + 1;
    if v_tries >= 100000 then raise exception 'No free % number left in this series: change its numbering in Settings', p_kind; end if;
  end loop;
  return v_code;
end $$;

-- Clients brought over from YDL: "We miss you" counts their training days from the day they came into the app, not
-- from before (their check-ins before that were in YDL, and fingerprints of clients the app didn't know yet weren't kept).
alter table public.members add column if not exists absence_from date;
comment on column public.members.absence_from is 'Absence messages count training days from this date (set when the client is brought over from YDL).';

-- Every morning: a client with a running plan who has missed 3 training days in a row gets "we miss you" (once for that
-- absence), and after 7 a second message, with a call for the front desk.
create or replace function app.run_absence_messages()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare r record; m public.members; cfg jsonb; v_n int := 0; v_today date; v_after date; v_missed int; v_text text; v_second boolean;
begin
  for r in select distinct on (s.member_id) s.member_id, s.studio_id, s.id as sub_id, s.start_date, b.days, b.start_time, mm.absence_from
           from public.subscriptions s
           join public.studios st on st.id = s.studio_id and st.active
           join public.members mm on mm.id = s.member_id and mm.deleted_at is null and mm.active
           left join public.batches b on b.id = s.batch_id
           where s.deleted_at is null and s.cancelled_at is null and s.status = 'live' and s.kind in ('gym', 'pt')
             and app.subscription_state(s) = 'active'
           order by s.member_id, s.end_date desc loop
    v_today := app.today(r.studio_id);
    cfg := app.door_settings(r.studio_id);
    continue when not coalesce((cfg->>'miss_you')::boolean, true);
    continue when extract(isodow from v_today) = 7 or app.is_holiday(r.studio_id, v_today);   -- the gym is closed
    -- Since they last came, or since the plan started (or since they came over from YDL).
    v_after := greatest(r.start_date - 1, coalesce((select max(a.date) from public.attendance a where a.member_id = r.member_id and a.status = 'present'), r.start_date - 1),
                        coalesce(nullif(cfg->>'miss_you_from', '')::date, v_today) - 1,
                        coalesce(r.absence_from, r.start_date) - 1);     -- a client brought over from YDL: from the day they came
    v_missed := app.missed_days(r.studio_id, r.days, v_after, v_today);
    continue when v_missed < 3;
    v_second := v_missed >= 7;
    continue when exists (select 1 from public.member_nudges n where n.member_id = r.member_id
                            and n.kind = case when v_second then 'absent7' else 'absent3' end and n.key = v_after::text);
    -- A client who already got the first message for this absence gets only the second one at 7 days, and the
    -- other way round: someone found at 7 days for the first time gets the second (it says "a while").
    insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'absent3', v_after::text) on conflict do nothing;
    if v_second then
      insert into public.member_nudges (studio_id, member_id, kind, key) values (r.studio_id, r.member_id, 'absent7', v_after::text) on conflict do nothing;
    end if;
    select * into m from public.members where id = r.member_id;
    v_text := app.miss_you_text(m, v_missed, case when r.start_time is not null then app.clock_text(r.start_time) end, v_second);
    insert into public.notifications (studio_id, member_id, title, body) values (r.studio_id, m.id, 'We miss you', v_text);
    perform app.queue_site_message(m, 'whatsapp', 'irregular', v_text, null, 'absent:' || m.id || ':' || v_after || ':' || case when v_second then '7' else '3' end);
    if v_second then
      insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, subscription_id, source)
      values (r.studio_id, m.id, 'Irregular Member', now(), 'open', 'Phone',
        'Hasn''t come in for ' || v_missed || ' training days (last came ' || coalesce(to_char(nullif(v_after, r.start_date - 1), 'FMDD Mon'), 'never, plan started ' || to_char(r.start_date, 'FMDD Mon'))
        || '). Two encouraging messages have gone. Call to check how they are and help them back.', r.sub_id, 'system');
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function app.run_absence_messages() from public, anon, authenticated;
