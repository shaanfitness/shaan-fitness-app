-- Online booking, part 22: who signs the receipt, team booking links, and whether the receipt went out.
--
-- Every receipt names who authorised it. Online, that is "Website", unless the client came through a team member's
-- own booking link or QR (www.shaanfitness.com/…?ref=<their code>): then it is that team member, who also becomes
-- the bill's sales rep and the receipt's "added by", as for a sale they make at the desk. Each team member has a
-- short code for their links (their first name, made unique), shown with a QR on their Settings page, and all of
-- them on Online booking for the owner and front desk. The receipt page also says whether the receipt has gone out
-- on WhatsApp and by email.

alter table public.staff add column if not exists ref_code text;
alter table public.online_bookings add column if not exists staff_id uuid references public.staff(id) on delete set null;

-- A team member's link code: their first name in small letters (letters and digits only), with a number when
-- another team member in the studio already has it.
create or replace function app.staff_ref_code(p_studio uuid, p_first text, p_except uuid default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v_base text := left(nullif(regexp_replace(lower(coalesce(p_first, '')), '[^a-z0-9]', '', 'g'), ''), 16); v_code text; n int := 1;
begin
  v_base := coalesce(v_base, 'team');
  v_code := v_base;
  while exists (select 1 from public.staff s where s.studio_id = p_studio and lower(s.ref_code) = v_code and s.id is distinct from p_except) loop
    n := n + 1;
    v_code := v_base || n;
  end loop;
  return v_code;
end $$;

create or replace function app.staff_fill_ref_code()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.ref_code is null or btrim(new.ref_code) = '' then
    new.ref_code := app.staff_ref_code(new.studio_id, new.first_name, new.id);
  else
    new.ref_code := lower(regexp_replace(new.ref_code, '[^A-Za-z0-9-]', '', 'g'));
  end if;
  return new;
end $$;
drop trigger if exists staff_fill_ref_code on public.staff;
create trigger staff_fill_ref_code before insert or update of ref_code on public.staff
  for each row execute function app.staff_fill_ref_code();

do $$
declare r record;
begin
  for r in select id, studio_id, first_name from public.staff where ref_code is null order by created_at loop
    update public.staff set ref_code = app.staff_ref_code(r.studio_id, r.first_name, r.id) where id = r.id;
  end loop;
end $$;
create unique index if not exists staff_ref_code_uq on public.staff (studio_id, lower(ref_code)) where ref_code is not null;

create or replace function app.clean_source(p jsonb)
returns jsonb language sql immutable as $$
  select case when jsonb_typeof(p) = 'object' then nullif(jsonb_strip_nulls(jsonb_build_object(
    'utm_source', left(nullif(regexp_replace(lower(trim(p->>'utm_source')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_medium', left(nullif(regexp_replace(lower(trim(p->>'utm_medium')), '[^a-z0-9 ._/-]', '', 'g'), ''), 60),
    'utm_campaign', left(nullif(regexp_replace(trim(p->>'utm_campaign'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_content', left(nullif(regexp_replace(trim(p->>'utm_content'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'utm_term', left(nullif(regexp_replace(trim(p->>'utm_term'), '[^A-Za-z0-9 ._/+-]', '', 'g'), ''), 100),
    'gclid', case when nullif(p->>'gclid', '') is not null then true end,
    'fbclid', case when nullif(p->>'fbclid', '') is not null then true end,
    'ref', left(nullif(regexp_replace(lower(trim(p->>'ref')), '[^a-z0-9.-]', '', 'g'), ''), 80),
    'staff', left(nullif(regexp_replace(lower(trim(p->>'staff')), '[^a-z0-9-]', '', 'g'), ''), 24),
    'landing', left(nullif(regexp_replace(trim(p->>'landing'), '[^A-Za-z0-9/._-]', '', 'g'), ''), 80))), '{}'::jsonb) end;
$$;

-- The team member a booking came through (their link's code, kept with the visitor's source).
create or replace function app.booking_take_staff()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.staff_id is null and nullif(new.source->>'staff', '') is not null then
    select s.id into new.staff_id from public.staff s
    where s.studio_id = new.studio_id and s.active and lower(s.ref_code) = lower(new.source->>'staff') limit 1;
  end if;
  return new;
end $$;
drop trigger if exists booking_take_staff on public.online_bookings;
create trigger booking_take_staff before insert on public.online_bookings
  for each row execute function app.booking_take_staff();

-- Paid through a team member's link: the sale is theirs, as at the desk (bill's sales rep, receipt's added by).
create or replace function app.booking_credit_staff()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'paid' and old.status is distinct from 'paid' and new.staff_id is not null then
    update public.subscriptions set bill_rep_id = new.staff_id, client_rep_id = coalesce(client_rep_id, new.staff_id)
    where id = new.subscription_id and bill_rep_id is null;
    update public.payments set added_by = new.staff_id, bill_rep_id = coalesce(bill_rep_id, new.staff_id)
    where id = new.payment_id and added_by is null;
  end if;
  return null;
end $$;
drop trigger if exists booking_credit_staff on public.online_bookings;
create trigger booking_credit_staff after update of status on public.online_bookings
  for each row execute function app.booking_credit_staff();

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
    -- Who signs the receipt: the team member whose link or QR the client came through, else the website.
    'signed_by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website'),
    -- Whether the receipt has gone out on WhatsApp and by email, and whether those are connected at all.
    'sent', jsonb_build_object(
      'whatsapp', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'whatsapp'
                     and m.dedupe_key = 'bill:' || b.subscription_id order by m.created_at desc limit 1),
      'email', (select m.status from public.messages m where m.studio_id = b.studio_id and m.channel = 'email'
                  and m.dedupe_key = 'online:' || b.id order by m.created_at desc limit 1)),
    'channels', app.channel_state(b.studio_id),
    'studio', jsonb_build_object('name', st.name, 'branch', st.branch_name,
      'address', concat_ws(', ', nullif(st.street1, ''), nullif(st.street2, ''), nullif(st.locality, ''), nullif(st.city, ''), nullif(st.state, ''), nullif(st.pincode, '')),
      'phone', coalesce(nullif(st.settings->'website'->>'phone', ''), st.mobile), 'email', st.email, 'gstin', st.settings->'gst'->>'number'))
  from public.online_bookings b join public.studios st on st.id = b.studio_id
  where b.token = p_token and length(p_token) >= 24;
$$;

create or replace function app.receipt_email_html(p_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare b public.online_bookings; v_url text; v_rows text := ''; r text[];
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null then return null; end if;
  v_url := (app.app_links(b.studio_id)->>'site') || '/booking/receipt/' || b.token;
  foreach r slice 1 in array array[
      array['Receipt', coalesce(b.receipt_no, '-')],
      array['Paid', 'Rs. ' || to_char(round(b.amount), 'FM99,99,99,999') || coalesce(' by ' || nullif(upper(b.rzp_method), ''), ' online')],
      array['Plan', b.program_name || ' · ' || b.term_label],
      array['Time', b.slot_text],
      array['Starts', to_char(b.start_date, 'FMDy, FMDD Mon YYYY')],
      array['Ends', to_char(b.end_date, 'FMDD Mon YYYY')],
      array['Signed by', coalesce((select s.full_name from public.staff s where s.id = b.staff_id), 'Website')]] loop
    v_rows := v_rows || '<tr><td style="padding:9px 12px 9px 0;color:#5A607A;font-size:14px;width:84px;vertical-align:top;border-bottom:1px solid #E3E6EF">'
      || app.html_escape(r[1]) || '</td><td style="padding:9px 0;font-size:15px;font-weight:bold;border-bottom:1px solid #E3E6EF">' || app.html_escape(r[2]) || '</td></tr>';
  end loop;
  return app.email_html(b.studio_id, 'Payment received. Welcome, ' || split_part(b.name, ' ', 1) || '!',
    '<p style="margin:0 0 18px;font-size:15px;line-height:1.6">Thank you for joining. Here is your receipt. We will call you to confirm your first session; please arrive 10 minutes early on your start date.</p>'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' || v_rows || '</table>'
    || app.app_links_html(b.studio_id),
    'View and download your receipt', v_url);
end $$;

-- Booking links: the signed-in team member's own, or (owner and front desk) every active team member's.
create or replace function public.staff_booking_links(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := app.my_staff_id(p_studio);
begin
  if v_me is null then raise exception 'Only the team can see booking links'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name, 'role', s.role, 'code', s.ref_code, 'me', s.id = v_me)
                     order by s.id = v_me desc, s.first_name)
    from public.staff s
    where s.studio_id = p_studio and s.active and s.ref_code is not null and (s.id = v_me or app.is_desk(p_studio))), '[]'::jsonb);
end $$;

revoke all on function public.staff_booking_links(uuid) from public, anon;
grant execute on function public.staff_booking_links(uuid) to authenticated;
