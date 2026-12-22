-- Shaan Fitness · part 80: the messages work, and YDL codes on the team.
-- 1. A bill made at the desk sends the client a link to their own receipt (www.shaanfitness.com/receipt/…), on
--    WhatsApp, and by email when "Email On Bill Generation" is on and they gave an email.
-- 2. Which automatic messages this app sends: a new choice, "This app's messages" (now the default): bills, payments
--    and enquiries made in this app go from here (YDL never knew of them); YDL keeps the daily reminders until switch
--    day. A studio that had "Website messages only" moves to it.
-- 3. When WhatsApp can't send (Green API's plan used up, the service off), the desk sees every message that's waiting
--    and sends each from its own WhatsApp with one tap, so nothing waits.
-- 4. Staff and trainers keep their YDL code (ydl_code), so their YDL photos find them.

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. YDL codes on staff and trainer records
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.staff add column if not exists ydl_code text;
create index if not exists staff_ydl_code_idx on public.staff (studio_id, ydl_code) where ydl_code is not null;
update public.staff set ydl_code = staff_code where ydl_code is null and staff_code ~ '^(YDL|SFT)-\d+$';

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Receipt links for bills
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists public.bill_links (
  subscription_id uuid primary key references public.subscriptions(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  token text not null unique check (length(token) >= 32),
  created_at timestamptz not null default now()
);
alter table public.bill_links enable row level security;
revoke all on public.bill_links from public, anon, authenticated;

-- The link for a bill (made the first time it's asked for).
create or replace function app.bill_link(p_sub uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare v_token text; v_studio uuid;
begin
  select token into v_token from public.bill_links where subscription_id = p_sub;
  if v_token is null then
    select studio_id into v_studio from public.subscriptions where id = p_sub;
    if v_studio is null then return null; end if;
    v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    insert into public.bill_links (subscription_id, studio_id, token) values (p_sub, v_studio, v_token)
    on conflict (subscription_id) do nothing;
    select token into v_token from public.bill_links where subscription_id = p_sub;
    select studio_id into v_studio from public.bill_links where subscription_id = p_sub;
  else
    select studio_id into v_studio from public.bill_links where subscription_id = p_sub;
  end if;
  return rtrim(coalesce(app.app_links(v_studio)->>'site', 'https://www.shaanfitness.com'), '/') || '/receipt/' || v_token;
end $$;
revoke all on function app.bill_link(uuid) from public, anon, authenticated;

-- The desk's copy of the link (Copy link / Send on WhatsApp on a bill).
create or replace function public.bill_link(p_sub uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid;
begin
  select studio_id into v_studio from public.subscriptions where id = p_sub;
  if v_studio is null or not app.is_staff(v_studio) then raise exception 'Only the team can share a bill'; end if;
  return app.bill_link(p_sub);
end $$;
revoke all on function public.bill_link(uuid) from public, anon;
grant execute on function public.bill_link(uuid) to authenticated;

-- The bill and its receipts, for whoever has the link (no phone or email of the client, nothing about other bills).
create or replace function public.bill_receipt(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare l public.bill_links; s public.subscriptions; st public.studios; m public.members; v_paid numeric; v_online boolean;
begin
  if coalesce(length(p_token), 0) < 32 then return null; end if;
  select * into l from public.bill_links where token = p_token;
  if l.subscription_id is null then return null; end if;
  select * into s from public.subscriptions where id = l.subscription_id;
  if s.id is null or s.deleted_at is not null then return null; end if;
  select * into st from public.studios where id = s.studio_id;
  select * into m from public.members where id = s.member_id;
  select coalesce(sum(p.amount), 0) into v_paid from public.payments p where p.subscription_id = s.id and p.status = 'paid' and p.kind = 'payment';
  v_online := coalesce(s.note, '') ilike 'Booked online%';
  return jsonb_build_object(
    'studio', jsonb_build_object('name', st.name, 'branch_name', st.branch_name, 'street1', st.street1, 'street2', st.street2, 'city', st.city,
      'state', st.state, 'pincode', st.pincode, 'mobile', st.mobile, 'email', st.email, 'gst_number', st.settings->'gst'->>'number'),
    'bill', jsonb_build_object('invoice_no', s.invoice_no, 'invoice_date', s.invoice_date, 'member_name', m.full_name,
      'client_code', coalesce(m.member_code, m.enquiry_code), 'plan_name', (select p.name from public.plans p where p.id = s.plan_id),
      'trainer_name', (select t.full_name from public.staff t where t.id = s.trainer_id),
      'start_date', s.start_date, 'end_date', s.end_date, 'selling_price', s.selling_price, 'sign_up_fee', s.sign_up_fee,
      'coupon_discount', s.coupon_discount, 'gst_rate', s.gst_rate, 'igst', s.igst, 'gst_amount', s.gst_amount, 'total_amount', s.total_amount,
      'paid_amount', v_paid, 'balance_amount', app.sub_balance(s.id), 'balance_due_date', s.balance_due_date,
      'cancelled', s.cancelled_at is not null),
    'receipts', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'receipt_no', p.receipt_no, 'receipt_date', p.receipt_date,
        'mode', p.mode, 'kind', p.kind, 'reference', p.reference, 'amount', p.amount) order by p.receipt_date, p.created_at)
      from public.payments p where p.subscription_id = s.id and p.status = 'paid'), '[]'::jsonb),
    'signed_by', coalesce((select t.full_name from public.staff t where t.id = s.bill_rep_id), case when v_online then 'Website Enrolled' end));
end $$;
revoke all on function public.bill_receipt(text) from public;
grant execute on function public.bill_receipt(text) to anon, authenticated;

-- New bill: the message with the receipt link (WhatsApp; and email when "Email On Bill Generation" is on).
create or replace function app.message_on_bill()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m public.members; v_plan text; v_text text; v_link text; v_id uuid; v_wa boolean; v_mail boolean;
begin
  if new.kind = 'trial' or new.deleted_at is not null or new.cancelled_at is not null then return null; end if;
  if app.importing() then return null; end if;
  v_wa := coalesce((app.whatsapp_setting(new.studio_id, 'on_bill') #>> '{}')::boolean, false);
  -- A bill booked and paid on the website: the website sends its own receipt by email (and on WhatsApp, in place of this one).
  v_mail := coalesce((app.center_setting(new.studio_id, 'email_on_bill') #>> '{}')::boolean, false) and coalesce(new.note, '') not ilike 'Booked online%';
  if not (v_wa or v_mail) then return null; end if;
  select * into m from public.members where id = new.member_id;
  select name into v_plan from public.plans where id = new.plan_id;
  v_link := app.bill_link(new.id);
  v_text := app.whatsapp_text('bill', m, jsonb_build_object(
    'membership', v_plan, 'total_amount', app.money_text(new.total_amount), 'start_date', to_char(new.start_date, 'DD-Mon-YYYY'),
    'end_date', to_char(new.end_date, 'DD-Mon-YYYY'), 'balance_amount', app.money_text(app.sub_balance(new.id)), 'receipt_link', coalesce(v_link, '')));
  if v_wa then perform app.queue_message(m, 'whatsapp', 'bill', v_text, null, 'bill:' || new.id); end if;
  if v_mail then
    v_id := app.queue_message(m, 'email', 'bill', v_text, 'Your receipt from ' || (select name from public.studios where id = new.studio_id), 'bill:' || new.id);
    if v_id is not null and v_link is not null then
      update public.messages set html = app.email_html(new.studio_id, 'Your receipt',
        '<p style="margin:0;font-size:15px;line-height:1.7">' || replace(replace(replace(v_text, '&', '&amp;'), '<', '&lt;'), E'\n', '<br>') || '</p>',
        'See your receipt', v_link)
      where id = v_id;
    end if;
  end if;
  return null;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Which automatic messages this app sends
-- ---------------------------------------------------------------------------------------------------------------------
update public.studios set settings = jsonb_set(settings, '{whatsapp,send_scope}', '"app"')
where settings->'whatsapp'->>'send_scope' = 'website';
create or replace function app.default_whatsapp_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "instance_id": null, "number": null, "send_scope": "app", "api_url": null, "waba_id": null,
  "birthday": true, "balance_due": true, "on_expiry": true, "before_expiry": true, "after_expiry": true, "irregular": true,
  "on_enquiry": true, "on_bill": true, "on_paid_balance": false,
  "auto_resend": true, "internationalization": true, "customized_bill": true,
  "salutation": "Dear", "before_expiry_days": 3, "after_expiry_days": 7, "irregular_days": 10,
  "birthday_template": "", "irregular_template": "", "enquiry_template": "", "customized_bill_template": "",
  "suffix_bill": "Feel free to contact us in case of any queries.",
  "suffix_before_expiry": "Renew Immediately to continue using the services.",
  "suffix_after_expiry": "Renew Immediately to continue using the services.",
  "suffix_on_expiry": "Renew Immediately to continue using the services.",
  "suffix_balance_due": "Renew Immediately to continue using the services.",
  "suffix_paid_balance": "Thank you for your payment."
}'::jsonb $$;

create or replace function public.save_message_settings(p_studio uuid, p_channel text, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_def jsonb; v_new jsonb; k text;
begin
  perform app.require(p_studio, 'broadcast', 'on', 'change the message settings');
  if p_channel = 'whatsapp' then v_def := app.default_whatsapp_settings();
  elsif p_channel = 'sms' then v_def := app.default_sms_settings();
  else raise exception 'Unknown channel'; end if;
  if ((p ? 'provider') or (p ? 'send_scope') or (p ? 'api_url')) and not app.is_owner(p_studio) then raise exception 'Only the owner can connect a message service'; end if;
  select coalesce(settings->p_channel, '{}'::jsonb) into v_new from public.studios where id = p_studio;
  for k in select jsonb_object_keys(p) loop
    if not (v_def ? k) then raise exception 'Unknown setting: %', k; end if;
    v_new := v_new || jsonb_build_object(k, p->k);
  end loop;
  if p_channel = 'whatsapp' then
    if coalesce(v_new->>'provider', 'none') not in ('none', 'ultramsg', 'greenapi', 'cloud_api') then raise exception 'Unknown WhatsApp service'; end if;
    if coalesce(v_new->>'send_scope', 'app') not in ('website', 'app', 'all') then raise exception 'Choose which messages this app sends'; end if;
    if nullif(trim(coalesce(v_new->>'api_url', '')), '') is not null
       and rtrim(trim(v_new->>'api_url'), '/') !~ '^https://([a-z0-9-]+\.)*(green-api|greenapi)\.com$' then
      raise exception 'The API URL is the one Green API shows for the instance, e.g. https://7103.api.greenapi.com';
    end if;
    if coalesce(v_new->>'salutation', 'Dear') not in ('Dear', 'Hello', 'Respected', 'Hi', 'Hey', 'Greetings') then raise exception 'Unknown salutation'; end if;
    if coalesce((v_new->>'before_expiry_days')::int, 3) not between 1 and 60 or coalesce((v_new->>'after_expiry_days')::int, 7) not between 1 and 60
       or coalesce((v_new->>'irregular_days')::int, 10) not between 3 and 90 then
      raise exception 'Days should be between 1 and 60 (irregular: 3 to 90)';
    end if;
  else
    if coalesce(v_new->>'provider', 'none') not in ('none', 'msg91', 'fast2sms', 'textlocal') then raise exception 'Unknown SMS service'; end if;
    if v_new->>'sender_id' is not null and v_new->>'sender_id' !~ '^[A-Za-z]{6}$' then raise exception 'The sender ID (header) is 6 letters, e.g. SHAANF'; end if;
    if jsonb_typeof(coalesce(v_new->'templates', '[]'::jsonb)) <> 'array' then raise exception 'Templates should be a list'; end if;
  end if;
  update public.studios set settings = jsonb_set(settings, array[p_channel], v_new) where id = p_studio;
end $$;

create or replace function app.whatsapp_text(p_kind text, m public.members, p jsonb default '{}')
returns text language plpgsql stable security definer set search_path = '' as $$
declare w jsonb; v_tpl text; v_hi text; v_text text; v_app text; v_links jsonb := app.app_links(m.studio_id); v_from numeric := app.dayclub_from(m.studio_id);
begin
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = m.studio_id;
  v_app := nullif(trim(coalesce(app.center_setting(m.studio_id, 'web_app_url') #>> '{}', '')), '');
  v_hi := (w->>'salutation') || ' ' || trim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')) || ',';
  v_tpl := nullif(trim(coalesce(w->>(p_kind || '_template'), '')), '');
  v_text := case p_kind
    when 'birthday' then coalesce(v_tpl, v_hi || ' Hope your special day brings you all that your heart desire! Happy Birthday From {fitness_center_name} Family.')
    when 'irregular' then coalesce(v_tpl, 'Hi {cust_first_name} {cust_last_name}, ' || E'\n\n' || 'It has been long time you have visited our center. ' || E'\n\n'
                                              || 'Please visit us and let us restart this wonderful journey together - {fitness_center_name}')
    -- The welcome (as YDL sends it): the app to install, the website, and how to reach the studio.
    when 'enquiry' then coalesce(v_tpl, 'Hi {cust_first_name}, welcome to {fitness_center_name}!' || E'\n\n'
                                            || 'Thank you for your interest. Our team will call you shortly.' || E'\n\n'
                                            || app.app_links_text(m.studio_id)
                                            || 'Website: {site_url}' || E'\n'
                                            || case when v_from is not null then 'Day Club, from Rs. {dayclub_from} a month: {site_url}/day-club' || E'\n' else '' end
                                            || 'Call us: {fitness_center_phone}')
    when 'bill' then case when (w->>'customized_bill')::boolean and nullif(trim(coalesce(w->>'customized_bill_template', '')), '') is not null
                          then w->>'customized_bill_template'
                          else v_hi || E'\n\n' || 'Thanks for subscribing ''{membership}'', Your Total Billing Amount is Rs. {total_amount}. '
                               || case when coalesce(p->>'receipt_link', '') <> '' then E'\n\n' || 'Your receipt: {receipt_link}' else '' end
                               || case when v_app is not null then E'\n' || 'You can see your plan and receipts in our app : ' || E'\n' || '{web_app_url}' else '' end
                               || E'\n' || coalesce(w->>'suffix_bill', '') end
    when 'before_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) is expiring in {days} Days ({end_date}). ' || coalesce(w->>'suffix_before_expiry', '')
    when 'on_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) is expiring today. ' || coalesce(w->>'suffix_on_expiry', '')
    when 'after_expiry' then v_hi || E'\n' || 'Your Membership Plan ({membership}) has expired {days} Days ago. ' || coalesce(w->>'suffix_after_expiry', '')
    when 'balance_due' then v_hi || E'\n' || 'A balance of Rs. {balance_amount} is due for your Membership Plan ({membership}). ' || coalesce(w->>'suffix_balance_due', '')
    when 'paid_balance' then v_hi || E'\n' || 'We have received Rs. {amount} for your Membership Plan ({membership}). Balance remaining: Rs. {balance_amount}. '
                                 || coalesce(w->>'suffix_paid_balance', '')
  end;
  return app.render_message(v_text, m, jsonb_build_object('site_url', v_links->>'site', 'android_app_url', coalesce(v_links->>'android', ''),
    'ios_app_url', coalesce(v_links->>'ios', ''), 'dayclub_from', app.money_text(v_from)) || coalesce(p, '{}'::jsonb));
end $$;

create or replace function app.run_message_sender(p_limit int default 30)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare x public.messages; r jsonb; v_n int := 0; v_t0 timestamptz := clock_timestamp();
begin
  -- "Website messages only": YDL sends every other automatic message. "This app's messages" (the default): bills,
  -- payments and enquiries made in this app go from here; YDL keeps the daily reminders (birthdays, renewals, balances,
  -- irregular clients) until switch day. "All": everything from here.
  update public.messages m set status = 'skipped', attempts = greatest(m.attempts, 3),
    error = case when coalesce(app.whatsapp_setting(m.studio_id, 'send_scope') #>> '{}', 'app') = 'website'
      then 'Not sent: YDL sends this one while it is in use. To send these from this app, choose "This app''s messages" or "All automatic messages" in WhatsApp settings.'
      else 'Not sent: YDL sends the daily reminders while it is in use. To send them from this app, choose "All automatic messages" in WhatsApp settings.' end
  where m.status = 'queued' and m.channel in ('whatsapp', 'email') and m.scope is null
    and ((m.source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry', 'after_expiry', 'irregular', 'enquiry', 'bill', 'paid_balance')
          and coalesce(app.whatsapp_setting(m.studio_id, 'send_scope') #>> '{}', 'app') = 'website')
      or (m.source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry', 'after_expiry', 'irregular')
          and coalesce(app.whatsapp_setting(m.studio_id, 'send_scope') #>> '{}', 'app') = 'app'));
  update public.messages set status = 'skipped', attempts = greatest(attempts, 3),
    error = 'Not sent: it waited more than 2 days. Resend it from Messages History if it is still needed.'
  where status = 'queued' and channel in ('whatsapp', 'email') and send_after < now() - interval '2 days';
  if not app.http_ready() then return 0; end if;
  for x in select m.* from public.messages m
           where m.status = 'queued' and m.channel in ('whatsapp', 'email') and m.send_after <= now() and app.channel_ready(m.studio_id, m.channel)
           order by m.send_after, m.created_at limit least(greatest(coalesce(p_limit, 30), 1), 200)
           for update of m skip locked loop
    exit when clock_timestamp() - v_t0 > interval '40 seconds';
    begin
      r := case x.channel when 'whatsapp' then app.deliver_whatsapp(x) else app.deliver_email(x) end;
    exception when others then r := jsonb_build_object('ok', false, 'error', left(sqlerrm, 300));
    end;
    if coalesce((r->>'wait')::boolean, false) then continue; end if;
    update public.messages set status = case when coalesce((r->>'ok')::boolean, false) then 'sent' else 'failed' end, attempts = attempts + 1,
      sent_at = now(), error = case when coalesce((r->>'ok')::boolean, false) then null else left(coalesce(r->>'error', 'Not sent'), 300) end,
      provider_id = left(r->>'id', 120)
    where id = x.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Sending by hand when WhatsApp can't
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.messages add column if not exists by_hand_at timestamptz;
alter table public.messages add column if not exists by_hand_by uuid references public.staff(id) on delete set null;

-- What's waiting: WhatsApp messages of the last few days that the service refused for a reason on the gym's side, or
-- that are still queued while WhatsApp is off or down. Codes never come here (they're never queued).
create or replace function public.messages_by_hand(p_studio uuid, p_days int default 3)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_ready boolean; v_down boolean; v_err text;
begin
  if not (app.is_desk(p_studio) or app.can(p_studio, 'broadcast', 'on')) then raise exception 'Only the owner and front desk can see this'; end if;
  v_ready := app.channel_ready(p_studio, 'whatsapp');
  v_down := app.channel_down(p_studio, 'whatsapp');
  select f.error into v_err from app.channel_faults f where f.studio_id = p_studio and f.channel = 'whatsapp';
  return jsonb_build_object(
    'ready', v_ready, 'down', v_down,
    'why', case when not v_ready then 'WhatsApp isn’t connected in Notification & WhatsApp › WhatsApp Settings.'
                when v_down and coalesce(v_err, '') ~* '\m466\M|quota' then 'WhatsApp is refusing messages: the Green API plan’s monthly limit is used up.'
                when v_down then 'WhatsApp is refusing messages: ' || left(coalesce(v_err, 'no answer from the service'), 160) end,
    'items', coalesce((select jsonb_agg(x order by x.created_at desc) from (
      select q.id, q.created_at, q.source, q.to_name, q.to_address, q.body, q.status, q.member_id
      from public.messages q
      where q.studio_id = p_studio and q.channel = 'whatsapp' and q.by_hand_at is null
        and q.created_at > now() - make_interval(days => least(greatest(coalesce(p_days, 3), 1), 14))
        and q.source not in ('test', 'report')
        and ((q.status = 'failed' and app.provider_fault(q.error))
          or (q.status = 'queued' and q.created_at < now() - interval '2 minutes' and (not v_ready or v_down)))
      order by q.created_at desc limit 200) x), '[]'::jsonb));
end $$;
revoke all on function public.messages_by_hand(uuid, int) from public, anon;
grant execute on function public.messages_by_hand(uuid, int) to authenticated;

-- Sent from the desk's WhatsApp (or not needed): it leaves the list and the sender never sends it again.
create or replace function public.message_by_hand(p_id uuid, p_action text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare x public.messages;
begin
  select * into x from public.messages where id = p_id for update;
  if x.id is null then raise exception 'This message is no longer there'; end if;
  if not (app.is_desk(x.studio_id) or app.can(x.studio_id, 'broadcast', 'on')) then raise exception 'Only the owner and front desk can do this'; end if;
  if p_action not in ('sent', 'skip') then raise exception 'Unknown choice'; end if;
  update public.messages set by_hand_at = now(), by_hand_by = (select s.id from public.staff s where s.studio_id = x.studio_id and s.user_id = (select auth.uid()) and s.deleted_at is null order by s.active desc limit 1),
    status = case when p_action = 'sent' then 'sent' else 'skipped' end, sent_at = case when p_action = 'sent' then now() else sent_at end,
    error = case when p_action = 'sent' then 'Sent by hand from the desk''s WhatsApp' else 'Not needed (marked at the desk)' end
  where id = x.id;
end $$;
revoke all on function public.message_by_hand(uuid, text) from public, anon;
grant execute on function public.message_by_hand(uuid, text) to authenticated;

