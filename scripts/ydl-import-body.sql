-- (The part of scripts/ydl-exports-to-sql.py's output that does the work; the rows above it come from YDL's exports.)
create temp table ydl_result (kind text, n int, result text, problem text);

do $import$
declare v_studio uuid := (select id from public.studios where active order by (slug = 'shaan-fitness') desc nulls last, created_at limit 1);
  x record; y record; v text; v_sub public.subscriptions; v_member uuid; v_cols text; v_base text; v_staff text; v_n int;
begin
  -- Clients are looked up by mobile: with an index that takes milliseconds (part 64 adds it; made here too if missing).
  if to_regclass('public.members_import_phone_idx') is null then
    create index members_import_phone_idx on public.members (studio_id, app.import_phone(phone)) where deleted_at is null;
  end if;
  -- Old bills take numbers from YDL's own series; part 63 makes sure a new number never lands on one of them.
  if to_regprocedure('app.code_taken(uuid, text, text)') is null then
    raise exception 'First paste the "Database update SQL" page (up to part 63) and run it, then run this file again. Nothing was changed.';
  end if;
  -- Plans the bills name that the app doesn't have: added switched off (not sold, not shown in the app), so the bills
  -- keep YDL's plan name. A YDL length of an app plan (e.g. "VIP Coaching [12 Weeks]") is a copy of that plan.
  select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into v_cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'plans' and is_generated = 'NEVER' and column_name <> 'id';
  for x in select * from ydl_plans p
           where not exists (select 1 from public.plans pl where pl.studio_id = v_studio and lower(pl.name) = lower(p.name)) loop
    v_base := trim(split_part(x.name, '[', 1));
    if strpos(x.name, '[') > 0 and exists (select 1 from public.plans pl where pl.studio_id = v_studio and pl.name ilike v_base || ' [%') then
      execute format('insert into public.plans (%1$s) select %1$s from jsonb_populate_record(null::public.plans, (select to_jsonb(pl) || '
        || 'jsonb_build_object(''name'', %2$L, ''active'', false, ''show_in_app'', false, ''plan_code'', null, ''tenure_value'', %3$s, '
        || '''tenure_unit'', ''days'', ''created_at'', now(), ''updated_at'', now()) from public.plans pl '
        || 'where pl.studio_id = %4$L and pl.name ilike %5$L order by pl.active desc, pl.created_at limit 1))',
        v_cols, x.name, x.days, v_studio, v_base || ' [%');
    else
      insert into public.plans (studio_id, name, kind, tenure_value, tenure_unit, price, active, show_in_app, description)
      values (v_studio, x.name, case when x.name ~* '(^|\W)(pt|personal)(\W|$)' then 'pt' else 'gym' end, x.days, 'days', x.price, false, false,
        'Sold in YDL; brought over with its bills.');
    end if;
    insert into ydl_result values ('plans', 0, 'added', null);
  end loop;

  -- Team names as YDL writes them ("Surname Firstname") → the person here, when one first name matches one team member.
  for x in select distinct e.value as name from ydl_rows, jsonb_each_text(r) e
           where e.key in ('client_rep', 'trainer', 'bill_rep', 'added_by', 'assigned_to') and trim(e.value) <> ''
             and app.import_staff(v_studio, e.value) is null loop
    select count(*), min(s.full_name) into v_n, v_staff from public.staff s
    where s.studio_id = v_studio and lower(s.first_name) = any (string_to_array(lower(regexp_replace(trim(x.name), '\s+', ' ', 'g')), ' '));
    if v_n = 1 then
      update ydl_rows set r = (select jsonb_object_agg(k, case when k in ('client_rep', 'trainer', 'bill_rep', 'added_by', 'assigned_to')
                                                              and val = to_jsonb(x.name) then to_jsonb(v_staff) else val end)
                               from jsonb_each(r) e(k, val))
      where r::text like '%' || x.name || '%';
    end if;
  end loop;

  for x in select * from ydl_rows
           order by array_position(array['members', 'subscriptions', 'receipts', 'follow_ups', 'freezes', 'extensions', 'attendance'], kind), n loop
    begin
      if x.kind = 'receipts' and x.r->>'invoice_no' is null then
        -- A bill YDL gave no invoice number: found by client (code, else mobile and name), plan and start date.
        v_member := app.import_find_member(v_studio, x.r);
        select s.* into v_sub from public.subscriptions s join public.plans pl on pl.id = s.plan_id
        where s.studio_id = v_studio and s.member_id = v_member and lower(pl.name) = lower(x.r->>'plan')
          and s.start_date = app.import_date(x.r, 'start_date') and s.deleted_at is null
        order by s.created_at limit 1;
        if v_sub.id is null then raise exception 'Bill not found'; end if;
        if exists (select 1 from public.payments p where p.subscription_id = v_sub.id and p.amount = app.import_num(x.r, 'amount')) then
          v := 'same';
        else
          insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_no, receipt_date, amount, mode, status, note, created_at)
          values (v_studio, v_sub.member_id, v_sub.id, 'payment', 'subscription', app.next_code(v_studio, 'receipt', app.today(v_studio)),
            (x.r->>'receipt_date')::date, app.import_num(x.r, 'amount'), upper(nullif(x.r->>'mode', '')), 'paid', x.r->>'note',
            ((x.r->>'receipt_date')::date + time '12:00') at time zone 'Asia/Kolkata');
          v := 'added';
        end if;
      elsif x.kind = 'extensions' and exists (
          select 1 from public.extensions e where e.member_id = app.import_find_member(v_studio, x.r)
            and e.days = app.import_num(x.r, 'days')::int and e.created_at::date = app.import_date(x.r, 'date')) then
        v := 'same';     -- already here (the plan's end has moved by it, so it is matched by client, days and date)
      elsif x.kind = 'attendance' then
        -- A day the client already has a check-in here (fingerprints come to the app since 4 Dec) isn't added twice.
        v_member := app.import_need_member(v_studio, x.r);
        if exists (select 1 from public.attendance a where a.member_id = v_member and a.date = app.import_date(x.r, 'date')) then
          v := 'same';
        else
          v := app.import_attendance_row(v_studio, x.r);
        end if;
      else
        v := case x.kind
          when 'members' then app.import_member_row(v_studio, x.r)
          when 'subscriptions' then app.import_subscription_row(v_studio, x.r)
          when 'receipts' then app.import_receipt_row(v_studio, x.r)
          when 'follow_ups' then app.import_follow_up_row(v_studio, x.r)
          when 'freezes' then app.import_freeze_row(v_studio, x.r)
          when 'extensions' then app.import_extension_row(v_studio, x.r) end;
        -- "We miss you" counts a new client's training days from today, not from before they were in the app.
        if x.kind = 'members' and v = 'added' then
          update public.members set absence_from = app.today(v_studio) where id = app.import_find_member(v_studio, x.r);
        end if;
      end if;
      insert into ydl_result values (x.kind, x.n, v, null);
    exception when others then
      insert into ydl_result values (x.kind, x.n, 'problem', sqlerrm);
    end;
  end loop;

  -- The line on their receipts (the Notes column of the printed receipt).
  update public.payments p set reference = 'Imported from YDL'
  where p.studio_id = v_studio and p.note = 'Imported from YDL' and p.reference is null;
end $import$;

commit;

-- What happened: added = new here, updated = was already here (blanks filled), same = already here, problem = left out (see why).
select r.kind as "what", count(*) filter (where result = 'added') as added, count(*) filter (where result = 'updated') as updated,
  count(*) filter (where result = 'same') as same, count(*) filter (where result = 'problem') as problems,
  array_to_string((array_agg(coalesce(x.r->>'name', x.r->>'invoice_no', x.r->>'member_code', x.r->>'receipt_no', '?') || ' (' || coalesce(x.r->>'_file', '')
    || ' line ' || coalesce(x.r->>'_line', '?') || '): ' || r.problem) filter (where r.result = 'problem'))[1:25], ' | ') as "problem details (first 25)"
from ydl_result r left join ydl_rows x using (kind, n)
group by r.kind
order by array_position(array['plans', 'members', 'subscriptions', 'receipts', 'follow_ups', 'freezes', 'extensions', 'attendance'], r.kind);
