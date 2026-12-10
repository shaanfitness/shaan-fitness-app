-- Part 53: when a client's bank stops an online payment.
-- Banks (SBI and others) sometimes stop a payment to a business as a safety check. Nothing reaches the studio, but the
-- client is left unsure. Now:
--   * the website tells the database at once (and Razorpay's webhook does too); the seat stays theirs a little longer
--     so they can pay another way;
--   * the front desk gets an alert and a call task straight away, not when the hold runs out;
--   * the client can choose "Pay at the studio": the seat is kept for 24 hours and the desk calls to confirm;
--   * if they pay after all, the alert and the call task close by themselves.

alter table public.online_bookings add column if not exists failed_at timestamptz;
alter table public.online_bookings add column if not exists fail_count int not null default 0;
alter table public.online_bookings add column if not exists pay_later_at timestamptz;

-- The front desk hears of a booking that needs a call (one alert and one call task per booking).
create or replace function app.booking_lead(p_id uuid, p_why text)
returns void language plpgsql security definer set search_path = '' as $$
declare b public.online_bookings; m public.members; v_first text; v_last text; v_note text; v_reason text;
begin
  select * into b from public.online_bookings where id = p_id;
  if b.id is null or b.lead_at is not null then return; end if;
  select x.* into m from public.members x
  where x.studio_id = b.studio_id and x.deleted_at is null and app.same_phone(x.phone, b.phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := left(split_part(b.name, ' ', 1), 60);
    v_last := left(nullif(trim(substr(b.name, length(split_part(b.name, ' ', 1)) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, email, source_promotion, enquiry_date)
    values (b.studio_id, 'enquiry', v_first, v_last, b.phone, b.email, 'Website', app.today(b.studio_id))
    returning * into m;
  end if;
  v_reason := nullif(trim(regexp_replace(coalesce(b.last_error, ''), '^Payment failed:\s*', '')), '');
  v_note := case p_why when 'request' then 'Asked to book on the website: '
                       when 'restricted' then 'Asked for a by-request time on the website: '
                       when 'presale' then 'Chose a time on the website before booking opened: '
                       when 'failed' then 'Tried to pay on the website, but their bank stopped the payment' || coalesce(' (' || left(v_reason, 160) || ')', '') || ': '
                       when 'paylater' then 'Their bank stopped the online payment, so they chose to pay at the studio: '
                       else 'Started booking on the website but didn''t finish paying: ' end
    || b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', from ' || to_char(b.start_date, 'FMDD Mon YYYY')
    || ', Rs. ' || app.money_text(b.amount) || '.'
    || coalesce(' ' || nullif(left(trim(coalesce(b.consult->>'summary', '')), 600), ''), '')
    || coalesce(' Came from: ' || app.source_name(b.source) || '.', '')
    || case p_why when 'request' then ' Online payments are not set up yet: call to confirm the seat and take the payment.'
                  when 'restricted' then ' This time is by request: call to approve it (or offer another time) and take the payment.'
                  when 'presale' then ' Call or WhatsApp them when booking opens, or take the payment at the desk.'
                  when 'failed' then ' No money reached the studio; anything taken goes back to them by itself. Call now: reassure them, and help them pay by card, net banking, another UPI app or at the studio.'
                  when 'paylater' then ' Their seat is kept until ' || to_char(b.hold_until at time zone 'Asia/Kolkata', 'FMHH12:MI AM, FMDD Mon') || '. Call to confirm and take the payment at the studio.'
                  else ' Call to help them finish.' end;
  insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, expected_amount, source)
  values (b.studio_id, m.id, 'Ready To Sign Up', now(), 'open', 'Phone', v_note, b.amount, 'system')
  on conflict do nothing;
  perform app.add_alert(b.studio_id, 'booking', m.id,
    case p_why when 'request' then b.name || ' wants to book ' || b.program_name
               when 'restricted' then b.name || ' asked for ' || b.program_name || ' at ' || coalesce(b.plan->>'start', '') || ' (by request)'
               when 'presale' then b.name || ' chose ' || b.program_name || ' before booking opened'
               when 'failed' then b.name || '''s bank stopped the payment for ' || b.program_name
               when 'paylater' then b.name || ' will pay at the studio for ' || b.program_name
               else b.name || ' didn''t finish booking ' || b.program_name end,
    v_note, '/online-bookings', b.id);
  update public.online_bookings set lead_at = now(), member_id = coalesce(member_id, m.id) where id = b.id;
end $$;

-- The website: Razorpay said the payment failed. Keeps the reason, keeps the seat a little longer (up to an hour from the
-- start of the booking) so they can pay another way, and tells the desk.
create or replace function public.booking_failed(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; v_why text;
begin
  select * into b from public.online_bookings where token = p->>'token' and length(coalesce(p->>'token', '')) >= 24;
  if b.id is null or b.status <> 'held' then return jsonb_build_object('ok', false); end if;
  if b.fail_count >= 10 then return jsonb_build_object('ok', true, 'hold_until', b.hold_until); end if;
  v_why := left(regexp_replace(coalesce(nullif(trim(p->>'description'), ''), 'no reason given'), '\s+', ' ', 'g'), 200)
        || coalesce(' [' || nullif(left(regexp_replace(coalesce(p->>'reason', ''), '[^a-z_]', '', 'g'), 60), '') || ']', '');
  update public.online_bookings set fail_count = fail_count + 1, failed_at = now(),
    last_error = left('Payment failed: ' || v_why, 300),
    hold_until = greatest(hold_until, least(now() + interval '15 minutes', created_at + interval '60 minutes'))
  where id = b.id returning * into b;
  return jsonb_build_object('ok', true, 'hold_until', b.hold_until);
end $$;
revoke all on function public.booking_failed(jsonb) from public;
grant execute on function public.booking_failed(jsonb) to anon, authenticated;

-- The website: after a failed payment, "Pay at the studio". The booking stays open for Razorpay (a payment that comes
-- through late still counts), the seat is kept for 24 hours, and the desk is asked to call.
create or replace function public.booking_pay_later(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings;
begin
  select * into b from public.online_bookings where token = p->>'token' and length(coalesce(p->>'token', '')) >= 24;
  if b.id is null then raise exception 'We could not find this booking. Please call or WhatsApp us.'; end if;
  if b.status = 'paid' then return jsonb_build_object('status', 'paid', 'token', b.token); end if;
  if b.status <> 'held' or b.fail_count < 1 then raise exception 'This booking can''t be changed here. Please call or WhatsApp us.'; end if;
  if b.pay_later_at is null then
    update public.online_bookings set pay_later_at = now(), hold_until = greatest(hold_until, now() + interval '24 hours') where id = b.id returning * into b;
    if b.lead_at is null then
      perform app.booking_lead(b.id, 'paylater');
    else
      perform app.add_alert(b.studio_id, 'booking', b.member_id, b.name || ' will pay at the studio for ' || b.program_name,
        b.program_name || ' (' || b.term_label || '), ' || b.slot_text || ', Rs. ' || app.money_text(b.amount) || '. Their seat is kept until '
        || to_char(b.hold_until at time zone 'Asia/Kolkata', 'FMHH12:MI AM, FMDD Mon') || '. Call to confirm and take the payment at the studio.',
        '/online-bookings', b.id);
    end if;
  end if;
  return jsonb_build_object('status', 'pay_later', 'token', b.token, 'hold_until', b.hold_until);
end $$;
revoke all on function public.booking_pay_later(jsonb) from public;
grant execute on function public.booking_pay_later(jsonb) to anon, authenticated;

-- A failure Razorpay reports by webhook (the client may have closed the page) reaches the desk the same way.
create or replace function app.booking_failed_lead()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'held' and new.last_error like 'Payment failed:%' and new.last_error is distinct from old.last_error then
    perform app.booking_lead(new.id, 'failed');
  end if;
  return null;
end $$;
drop trigger if exists online_bookings_failed_lead on public.online_bookings;
create trigger online_bookings_failed_lead after update of last_error on public.online_bookings
  for each row execute function app.booking_failed_lead();

-- Paid after all: the desk's alert and call task for this booking close by themselves.
create or replace function app.booking_paid_close()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.staff_alerts set done_at = now() where ref_id = new.id and kind = 'booking' and done_at is null;
  update public.follow_ups set status = 'successful'
  where studio_id = new.studio_id and member_id = new.member_id and source = 'system' and status = 'open'
    and type = 'Ready To Sign Up' and created_at >= new.lead_at - interval '1 minute' and notes like '%' || new.program_name || ' (' || new.term_label || ')%';
  return null;
end $$;
drop trigger if exists online_bookings_paid_close on public.online_bookings;
create trigger online_bookings_paid_close after update of status on public.online_bookings
  for each row when (new.status = 'paid' and old.status <> 'paid' and new.lead_at is not null) execute function app.booking_paid_close();

-- The dashboard's list shows failed tries and "will pay at the studio".
create or replace function public.online_booking_list(p_studio uuid, p_status text default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_desk(p_studio) then raise exception 'Only the owner and front desk can see this'; end if;
  return (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
    select b.id, b.created_at, b.status, b.name, b.phone, b.email, b.program, b.program_name, b.term_label, b.slot_text, b.start_date, b.end_date,
      b.amount, b.general_price, b.founding, b.consult->>'summary' as summary, b.recommended, b.hold_until, b.paid_at, b.paid_via, b.captured_at,
      b.rzp_order_id, b.rzp_payment_id, b.rzp_method, b.member_id, b.subscription_id, b.invoice_no, b.receipt_no, b.over_capacity,
      b.lead_at, b.last_error, b.token, b.fail_count, b.failed_at, b.pay_later_at, m.member_code, m.enquiry_code, app.source_name(b.source) as source, b.source as source_detail,
      (select s.restricted from public.online_slots s where s.id = b.slot_id) as restricted,
      (select coalesce(jsonb_agg(jsonb_build_object('channel', x.channel, 'status', x.status, 'error', x.error, 'at', coalesce(x.sent_at, x.created_at))
                                 order by x.created_at), '[]'::jsonb)
       from public.messages x where b.member_id is not null and x.member_id = b.member_id and x.source in ('bill', 'enquiry')
         and x.created_at >= b.created_at - interval '1 minute' and x.created_at <= coalesce(b.paid_at, b.lead_at, b.created_at) + interval '1 hour') as messages
    from public.online_bookings b left join public.members m on m.id = b.member_id
    where b.studio_id = p_studio and (p_status is null or b.status = p_status)
    order by b.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x);
end $$;
