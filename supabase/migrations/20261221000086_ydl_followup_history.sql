-- Shaan Fitness · part 70: YDL's whole follow-up history comes over, not only the open ones.
--
-- * Move from YDL › Follow-ups takes closed follow-ups too. They come in as done ("Closed in YDL", with who closed it
--   and when), so a client's follow-up history here is the same as in YDL. Open ones stay open.
-- * Each follow-up keeps the date it was added in YDL, the date it was for, the comment, who it was assigned to, and
--   the expected date and amount. YDL's type names are matched to the app's ("Renewal Membership" is Membership Renewal).
-- * Running the file again adds nothing. An open YDL reminder the app has already made for the same client and type
--   within 4 days (renewals and balances the app makes by itself) isn't added a second time.

-- YDL's follow-up type names → the app's.
create or replace function app.import_follow_up_type(p text)
returns text language sql immutable set search_path = '' as $$
  select case lower(trim(coalesce(p, '')))
    when '' then 'Enquiry'
    when 'renewal membership' then 'Membership Renewal'
    when 'membership renewal' then 'Membership Renewal'
    when 're-enquiry' then 'RE-Enquiry'
    when 'reenquiry' then 'RE-Enquiry'
    when 'irregular' then 'Irregular Member'
    when 'irregular member' then 'Irregular Member'
    when 'balance due' then 'Balance due'
    when 'assign trial' then 'Assign Trial'
    when 'other' then 'Other'
    when 'enquiry' then 'Enquiry'
    else trim(p) end
$$;

-- follow_ups: type, due_at, assigned_to, notes, convertibility, expected_date, expected_amount, contact_type,
--   status (open, or closed/done/not interested/converted), created_at (when it was added), closed_by
create or replace function app.import_follow_up_row(p_studio uuid, r jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare v_member uuid := app.import_need_member(p_studio, r); v_due timestamptz; v_created timestamptz;
  v_type text := app.import_follow_up_type(app.import_text(r, 'type')); v_state text := lower(coalesce(app.import_text(r, 'status'), 'open'));
  v_status text; v_id uuid;
begin
  begin
    v_due := case when app.import_text(r, 'due_at') ~ '^\d{4}-\d{2}-\d{2}[ T]\d' then (left(replace(r->>'due_at', 'T', ' '), 16))::timestamp at time zone 'Asia/Kolkata'
                  else (app.import_date(r, 'due_at') + time '10:00') at time zone 'Asia/Kolkata' end;
    v_created := case when app.import_text(r, 'created_at') ~ '^\d{4}-\d{2}-\d{2}[ T]\d' then (left(replace(r->>'created_at', 'T', ' '), 16))::timestamp at time zone 'Asia/Kolkata'
                      when app.import_date(r, 'created_at') is not null then (app.import_date(r, 'created_at') + time '10:00') at time zone 'Asia/Kolkata' end;
  exception when others then raise exception 'due_at should be a date: %', r->>'due_at';
  end;
  if v_due is null then raise exception 'The follow-up date is missing'; end if;
  v_status := case when v_state ~ 'not ?interest' then 'not_interested'
                   when v_state ~ '(success|convert|joined|won)' then 'successful'
                   when v_state ~ '(done|close|complete|cancel)' then 'done'
                   else 'open' end;
  if exists (select 1 from public.follow_ups f where f.member_id = v_member and f.type = v_type and f.due_at = v_due) then return 'same'; end if;
  -- The app's own open reminder for the same client and type (renewals, balances): one is enough.
  if v_status = 'open' and exists (select 1 from public.follow_ups f where f.member_id = v_member and f.type = v_type and f.status = 'open'
                                   and abs(extract(epoch from (f.due_at - v_due))) < 4 * 86400) then return 'same'; end if;
  insert into public.follow_ups (studio_id, member_id, type, due_at, assigned_to, status, convertibility, expected_date, expected_amount,
                                 contact_type, notes, response, response_kind, responded_at, source, created_by, created_at)
  values (p_studio, v_member, v_type, v_due, app.import_staff(p_studio, r->>'assigned_to'), v_status, app.import_text(r, 'convertibility'),
    app.import_date(r, 'expected_date'), nullif(app.import_num(r, 'expected_amount'), 0), app.import_text(r, 'contact_type'),
    left(app.import_text(r, 'notes'), 2000),
    case when v_status <> 'open' then 'Closed in YDL' || coalesce(' by ' || app.import_text(r, 'closed_by'), '') end,
    case v_status when 'open' then null when 'successful' then 'successful' when 'not_interested' then 'not_interested' else 'open' end,
    case when v_status <> 'open' then v_due end, 'manual', app.my_staff_id(p_studio), coalesce(v_created, now()))
  on conflict do nothing
  returning id into v_id;
  return case when v_id is null then 'same' else 'added' end;
end $$;
revoke all on function app.import_follow_up_type(text), app.import_follow_up_row(uuid, jsonb) from public, anon, authenticated;
