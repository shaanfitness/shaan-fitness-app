-- Shaan Fitness · part 24: the receipt in the app, the front desk sets passwords, the gym's WhatsApp linked by QR in the
-- dashboard, codes (OTP) for the mobile number and email, password reset by code, and the client's details.
--
-- * After choosing their password on the receipt, the app opens on that receipt (download, print, or go to the app).
-- * The front desk can set a client's app password (client profile › App login), as well as send a password link.
-- * WhatsApp: the owner links the gym's own WhatsApp number by scanning a QR shown in the dashboard (Green API), as with
--   YDL. Messages go through the website (which only forwards to the WhatsApp services), and straight to the service if
--   the website doesn't answer, as Razorpay's calls do.
-- * Codes: once WhatsApp is connected, a booking needs the mobile number confirmed with a 6-digit code on WhatsApp.
--   The email can be confirmed with a code by email (optional). Codes are never kept in Messages History.
-- * Forgot password: a code on WhatsApp (and by email, when connected), for clients and the team alike. Supabase's own
--   reset email only reaches the Supabase account's team (2 an hour) unless the project has its own mail server.
-- * Clients give their details (photo, date of birth, address, emergency contact) before using the gym (door check-in).

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Messages: the new kinds
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.messages drop constraint if exists messages_source_check;
alter table public.messages add constraint messages_source_check check (source in ('birthday', 'balance_due', 'on_expiry', 'before_expiry',
  'after_expiry', 'irregular', 'enquiry', 'bill', 'paid_balance', 'bulk', 'test', 'single', 'account', 'session', 'door'));

-- A message the website's own features send (always goes, even while YDL sends the other automatic messages).
create or replace function app.queue_site_message(m public.members, p_channel text, p_source text, p_body text,
  p_subject text default null, p_dedupe text default null, p_html text default null, p_after timestamptz default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  v_id := app.queue_message(m, p_channel, p_source, p_body, p_subject, p_dedupe);
  if v_id is not null then
    update public.messages set scope = 'website', html = coalesce(p_html, html), send_after = coalesce(p_after, send_after) where id = v_id;
  end if;
  return v_id;
end $$;
revoke all on function app.queue_site_message(public.members, text, text, text, text, text, text, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. WhatsApp through the website, and the QR to link the gym's number
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.default_whatsapp_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "instance_id": null, "number": null, "send_scope": "website", "api_url": null,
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
    if coalesce(v_new->>'send_scope', 'website') not in ('website', 'all') then raise exception 'Choose which messages this app sends'; end if;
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

create or replace function app.greenapi_url(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce(nullif(rtrim(trim(coalesce(app.whatsapp_setting(p_studio, 'api_url') #>> '{}', '')), '/'), ''), 'https://api.green-api.com');
$$;

-- One call to a WhatsApp service: through the website (POST /wa/relay, which forwards only to UltraMsg, Green API and
-- Meta), and straight to the service if the website didn't answer. Returns {status, body}.
create or replace function app.wa_http(p_studio uuid, p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 15000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_site text := app.app_links(p_studio)->>'site'; r jsonb; j jsonb;
begin
  if v_site ~ '^https://[A-Za-z0-9.-]+$' then
    begin
      r := app.http_full('POST', v_site || '/wa/relay', '{}', 'application/json',
             jsonb_build_object('method', upper(p_method), 'url', p_url, 'headers', coalesce(p_headers, '{}'::jsonb), 'type', p_type, 'body', p_body)::text,
             least(p_timeout_ms, 15000));
      j := app.try_json(r->>'body');
      if (r->>'status')::int = 200 and j ? 'status' then
        return jsonb_build_object('status', (j->>'status')::int, 'body', left(coalesce(j->>'body', ''), 200000), 'via', 'website');
      end if;
    exception when others then null;
    end;
  end if;
  return app.http_call(p_method, p_url, p_headers, p_type, p_body, p_timeout_ms) || jsonb_build_object('via', 'direct');
end $$;
revoke all on function app.wa_http(uuid, text, text, jsonb, text, text, int) from public, anon, authenticated;

-- Whole answers (a QR picture is longer than the 4,000 characters kept before).
create or replace function app.http_call(p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 10000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare s text := app.ext_schema('http'); v_status int; v_content text;
begin
  if s is null then raise exception 'Sending needs the http extension (Supabase › Database › Extensions › http)'; end if;
  perform set_config('http.timeout_msec', p_timeout_ms::text, true);
  begin execute format('select %I.http_set_curlopt(''CURLOPT_TIMEOUT_MS'', %L)', s, p_timeout_ms::text); exception when others then null; end;
  execute format('select r.status, r.content from %1$I.http(($1::%1$I.http_method, $2, coalesce((select array_agg(%1$I.http_header(h.key, h.value)) '
                 || 'from jsonb_each_text($3) h), array[]::%1$I.http_header[]), $4, $5)::%1$I.http_request) r', s)
    into v_status, v_content
    using upper(p_method), p_url, coalesce(p_headers, '{}'::jsonb), p_type, p_body;
  return jsonb_build_object('status', v_status, 'body', left(coalesce(v_content, ''), 200000));
end $$;

create or replace function app.deliver_whatsapp(x public.messages)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare w jsonb; v_tok text; v_inst text; v_to text := regexp_replace(coalesce(x.to_address, ''), '\D', '', 'g'); r jsonb; j jsonb; v_ok boolean;
begin
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = x.studio_id;
  select value into v_tok from public.studio_secrets where studio_id = x.studio_id and key = 'whatsapp_token';
  v_inst := nullif(trim(coalesce(w->>'instance_id', '')), '');
  if v_tok is null or v_inst is null or coalesce(w->>'provider', 'none') = 'none' then return jsonb_build_object('ok', false, 'wait', true); end if;
  if length(v_to) = 10 then v_to := '91' || v_to; end if;
  if length(v_to) not between 11 and 15 then return jsonb_build_object('ok', false, 'error', 'Not a WhatsApp number: ' || x.to_address); end if;
  if w->>'provider' = 'ultramsg' then
    r := app.wa_http(x.studio_id, 'POST', 'https://api.ultramsg.com/' || v_inst || '/messages/chat', '{}', 'application/x-www-form-urlencoded',
           'token=' || app.urlencode(v_tok) || '&to=' || app.urlencode('+' || v_to) || '&body=' || app.urlencode(x.body), 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and coalesce(j->>'sent', '') = 'true';
    return jsonb_build_object('ok', v_ok, 'id', j->>'id', 'error', case when not v_ok then coalesce(j->>'error', j->>'message', 'UltraMsg ' || (r->>'status') || ': ' || left(r->>'body', 200)) end);
  elsif w->>'provider' = 'greenapi' then
    r := app.wa_http(x.studio_id, 'POST', app.greenapi_url(x.studio_id) || '/waInstance' || v_inst || '/sendMessage/' || v_tok, '{}', 'application/json',
           jsonb_build_object('chatId', v_to || '@c.us', 'message', x.body)::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j->>'idMessage' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j->>'idMessage', 'error', case when not v_ok then coalesce(j->>'message', 'Green API ' || (r->>'status') || ': ' || left(r->>'body', 200)) end);
  elsif w->>'provider' = 'cloud_api' then
    r := app.wa_http(x.studio_id, 'POST', 'https://graph.facebook.com/v21.0/' || v_inst || '/messages', jsonb_build_object('Authorization', 'Bearer ' || v_tok), 'application/json',
           jsonb_build_object('messaging_product', 'whatsapp', 'to', v_to, 'type', 'text', 'text', jsonb_build_object('preview_url', true, 'body', x.body))::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j#>>'{messages,0,id}' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j#>>'{messages,0,id}', 'error', case when not v_ok then coalesce(j#>>'{error,message}', 'Cloud API ' || (r->>'status')) end);
  end if;
  return jsonb_build_object('ok', false, 'wait', true);
end $$;

-- For the owner (QR Manager): is the gym's WhatsApp linked? If not, the QR to scan (Green API), refreshed every few seconds.
create or replace function public.whatsapp_link_status(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare w jsonb; v_tok text; v_inst text; v_base text; r jsonb; j jsonb; v_state text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can link the gym''s WhatsApp'; end if;
  select app.default_whatsapp_settings() || coalesce(s.settings->'whatsapp', '{}'::jsonb) into w from public.studios s where s.id = p_studio;
  select value into v_tok from public.studio_secrets where studio_id = p_studio and key = 'whatsapp_token';
  v_inst := nullif(trim(coalesce(w->>'instance_id', '')), '');
  if coalesce(w->>'provider', 'none') = 'none' or v_inst is null or v_tok is null then
    return jsonb_build_object('state', 'not_set', 'provider', w->>'provider');
  end if;
  if not app.http_ready() then return jsonb_build_object('state', 'error', 'note', 'The database''s http extension is off'); end if;
  if w->>'provider' = 'greenapi' then
    v_base := app.greenapi_url(p_studio) || '/waInstance' || v_inst;
    r := app.wa_http(p_studio, 'GET', v_base || '/getStateInstance/' || v_tok, '{}', null, null, 10000);
    j := app.try_json(r->>'body');
    v_state := j->>'stateInstance';
    if v_state = 'authorized' then return jsonb_build_object('state', 'connected', 'provider', 'greenapi'); end if;
    if v_state is null then
      return jsonb_build_object('state', 'error', 'provider', 'greenapi',
        'note', 'Green API answered ' || coalesce(r->>'status', '?') || '. Check the instance ID, token and API URL.');
    end if;
    if v_state <> 'notAuthorized' then
      return jsonb_build_object('state', 'waiting', 'provider', 'greenapi', 'note', 'Green API says: ' || v_state);
    end if;
    r := app.wa_http(p_studio, 'GET', v_base || '/qr/' || v_tok, '{}', null, null, 15000);
    j := app.try_json(r->>'body');
    if j->>'type' = 'qrCode' then return jsonb_build_object('state', 'qr', 'provider', 'greenapi', 'qr_png', j->>'message'); end if;
    if j->>'type' = 'alreadyLogged' then return jsonb_build_object('state', 'connected', 'provider', 'greenapi'); end if;
    return jsonb_build_object('state', 'waiting', 'provider', 'greenapi', 'note', coalesce(j->>'message', 'The QR is being prepared'));
  elsif w->>'provider' = 'ultramsg' then
    r := app.wa_http(p_studio, 'GET', 'https://api.ultramsg.com/' || v_inst || '/instance/status?token=' || app.urlencode(v_tok), '{}', null, null, 10000);
    j := app.try_json(r->>'body');
    v_state := coalesce(j#>>'{status,accountStatus,status}', j->>'status');
    if v_state in ('authenticated', 'ready', 'connected') then return jsonb_build_object('state', 'connected', 'provider', 'ultramsg'); end if;
    return jsonb_build_object('state', 'elsewhere', 'provider', 'ultramsg', 'note', coalesce('UltraMsg says: ' || v_state, 'UltraMsg answered ' || coalesce(r->>'status', '?')),
                              'url', 'https://user.ultramsg.com/');
  end if;
  return jsonb_build_object('state', 'official', 'provider', w->>'provider');
end $$;
revoke all on function public.whatsapp_link_status(uuid) from public, anon;
grant execute on function public.whatsapp_link_status(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Codes (OTP): 6 digits, 10 minutes, 5 tries; sent straight away and never kept in Messages History
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists app.otp_codes (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  purpose text not null check (purpose in ('booking', 'reset')),
  channel text not null check (channel in ('whatsapp', 'email')),
  address text not null,
  user_id uuid,
  code_hash text not null,
  attempts int not null default 0,
  expires_at timestamptz not null,
  verified_at timestamptz,
  used_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists otp_codes_address on app.otp_codes (address, created_at desc);
revoke all on app.otp_codes from public, anon, authenticated;

create or replace function app.otp_hash(p_id uuid, p_code text)
returns text language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(p_id::text || ':' || coalesce(p_code, ''), 'UTF8')), 'hex');
$$;

create or replace function app.mobile10(p text)
returns text language sql immutable set search_path = '' as $$
  select case when right(app.digits(p), 10) ~ '^[6-9][0-9]{9}$' and length(app.digits(p)) in (10, 11, 12) then right(app.digits(p), 10) end;
$$;

create or replace function app.mask_address(p text)
returns text language sql immutable set search_path = '' as $$
  select case when p ~ '^[0-9]{10}$' then left(p, 2) || repeat('•', 6) || right(p, 2)
              when position('@' in coalesce(p, '')) > 1 then left(p, 1) || repeat('•', greatest(position('@' in p) - 2, 1)) || substr(p, position('@' in p))
              else p end;
$$;

-- Makes a code and sends it now. Returns {sent, token, channel, to} or {sent: false, reason}.
create or replace function app.otp_issue(p_studio uuid, p_purpose text, p_channel text, p_address text, p_user uuid default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid := gen_random_uuid(); v_code text; x public.messages; r jsonb; v_name text;
begin
  if not app.channel_ready(p_studio, p_channel) or not app.http_ready() then
    return jsonb_build_object('sent', false, 'reason', p_channel || '_off');
  end if;
  if (select count(*) from app.otp_codes where address = p_address and created_at > now() - interval '10 minutes') >= 3
     or (select count(*) from app.otp_codes where address = p_address and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Too many codes asked for. Please wait a few minutes and try again.';
  end if;
  if (select count(*) from app.otp_codes where studio_id = p_studio and created_at > now() - interval '1 hour') >= 300 then
    raise exception 'Codes are paused for a few minutes. Please try again soon, or call us.';
  end if;
  v_code := lpad((('x' || substr(md5(gen_random_uuid()::text), 1, 8))::bit(32)::bigint % 1000000)::text, 6, '0');
  select name into v_name from public.studios where id = p_studio;
  insert into app.otp_codes (id, studio_id, purpose, channel, address, user_id, code_hash, expires_at)
  values (v_id, p_studio, p_purpose, p_channel, p_address, p_user, app.otp_hash(v_id, v_code), now() + interval '10 minutes');
  x.id := gen_random_uuid(); x.studio_id := p_studio; x.channel := p_channel; x.to_address := p_address; x.to_name := null;
  x.subject := coalesce(v_name, 'Shaan Fitness') || ' code ' || v_code;
  x.body := v_code || ' is your ' || coalesce(v_name, 'Shaan Fitness') || ' code. It works for 10 minutes. Don''t share it with anyone.';
  x.html := case when p_channel = 'email' then app.email_html(p_studio, 'Your code: ' || v_code,
    '<p style="margin:0;font-size:15px;line-height:1.7">Enter <b style="font-size:22px;letter-spacing:4px">' || v_code
    || '</b> to confirm. It works for 10 minutes. If you didn''t ask for it, ignore this email.</p>') end;
  begin
    r := case p_channel when 'whatsapp' then app.deliver_whatsapp(x) else app.deliver_email(x) end;
  exception when others then r := jsonb_build_object('ok', false, 'error', sqlerrm);
  end;
  if not coalesce((r->>'ok')::boolean, false) then
    delete from app.otp_codes where id = v_id;
    raise exception 'The code couldn''t be sent on %: %', case p_channel when 'whatsapp' then 'WhatsApp' else 'email' end, left(coalesce(r->>'error', 'no answer'), 160);
  end if;
  return jsonb_build_object('sent', true, 'token', v_id, 'channel', p_channel, 'to', app.mask_address(p_address));
end $$;
revoke all on function app.otp_issue(uuid, text, text, text, uuid) from public, anon, authenticated;

-- Whether bookings need the mobile number confirmed: WhatsApp connected, and not turned off (booking setting mobile_otp).
create or replace function app.otp_required(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select app.channel_ready(p_studio, 'whatsapp') and coalesce((app.booking_settings(p_studio)->>'mobile_otp')::boolean, true);
$$;

create or replace function public.booking_otp_state(p_slug text default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('mobile', app.otp_required(app.booking_studio(p_slug)), 'email', app.channel_ready(app.booking_studio(p_slug), 'email'));
$$;
revoke all on function public.booking_otp_state(text) from public;
grant execute on function public.booking_otp_state(text) to anon, authenticated;

-- Booking: send a code to the mobile number (WhatsApp) or the email.
create or replace function public.otp_send(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p->>'studio'); v_channel text := coalesce(p->>'channel', 'whatsapp'); v_to text;
begin
  if v_studio is null then raise exception 'Online booking is closed right now.'; end if;
  if v_channel = 'whatsapp' then
    v_to := app.mobile10(p->>'to');
    if v_to is null then raise exception 'Enter a 10-digit mobile number.'; end if;
  elsif v_channel = 'email' then
    v_to := nullif(lower(trim(coalesce(p->>'to', ''))), '');
    if v_to is null or length(v_to) > 120 or v_to !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Check your email address.'; end if;
  else raise exception 'Unknown channel';
  end if;
  return app.otp_issue(v_studio, 'booking', v_channel, v_to);
end $$;
revoke all on function public.otp_send(jsonb) from public;
grant execute on function public.otp_send(jsonb) to anon, authenticated;

create or replace function app.otp_check(p_token text, p_code text)
returns app.otp_codes language plpgsql volatile security definer set search_path = '' as $$
declare o app.otp_codes;
begin
  begin
    select * into o from app.otp_codes where id = nullif(p_token, '')::uuid for update;
  exception when others then o := null;
  end;
  if o.id is null then raise exception 'Ask for a new code.'; end if;
  if o.used_at is not null or o.expires_at < now() then raise exception 'That code has expired. Ask for a new one.'; end if;
  if o.attempts >= 5 then raise exception 'Too many wrong tries. Ask for a new code.'; end if;
  if app.otp_hash(o.id, trim(coalesce(p_code, ''))) <> o.code_hash then
    update app.otp_codes set attempts = attempts + 1 where id = o.id;
    raise exception 'That code is wrong. Check the latest message and try again.';
  end if;
  update app.otp_codes set verified_at = coalesce(verified_at, now()) where id = o.id returning * into o;
  return o;
end $$;
revoke all on function app.otp_check(text, text) from public, anon, authenticated;

create or replace function public.otp_verify(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare o app.otp_codes;
begin
  o := app.otp_check(p->>'token', p->>'code');
  if o.purpose <> 'booking' then raise exception 'Ask for a new code.'; end if;
  return jsonb_build_object('verified', true, 'token', o.id);
end $$;
revoke all on function public.otp_verify(jsonb) from public;
grant execute on function public.otp_verify(jsonb) to anon, authenticated;

-- Booking: the confirmed code must be for this mobile number, within the last 2 hours.
create or replace function app.otp_require(p_studio uuid, p_phone text, p_proof text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.otp_required(p_studio) then return; end if;
  if not exists (select 1 from app.otp_codes o where o.id::text = coalesce(p_proof, '') and o.purpose = 'booking' and o.channel = 'whatsapp'
                   and o.address = p_phone and o.verified_at > now() - interval '2 hours') then
    raise exception 'Confirm your mobile number with the code we send on WhatsApp.';
  end if;
end $$;
revoke all on function app.otp_require(uuid, text, text) from public, anon, authenticated;

alter table public.members add column if not exists phone_verified_at timestamptz;
alter table public.members add column if not exists email_verified_at timestamptz;

-- Paid or requested: the client's confirmed mobile number and email are marked on their record.
create or replace function app.booking_mark_verified()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.member_id is not null and (old.member_id is distinct from new.member_id or old.status is distinct from new.status) then
    update public.members m set
      phone_verified_at = coalesce(m.phone_verified_at, (select max(o.verified_at) from app.otp_codes o where o.channel = 'whatsapp'
                            and o.address = new.phone and o.verified_at > now() - interval '1 day')),
      email_verified_at = coalesce(m.email_verified_at, (select max(o.verified_at) from app.otp_codes o where o.channel = 'email'
                            and o.address = lower(coalesce(new.email, '')) and o.verified_at > now() - interval '1 day'))
    where m.id = new.member_id;
  end if;
  return null;
end $$;
drop trigger if exists booking_mark_verified on public.online_bookings;
create trigger booking_mark_verified after update of status, member_id on public.online_bookings
  for each row execute function app.booking_mark_verified();

create or replace function public.booking_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_name text; v_digits text; v_phone text; v_email text; v_consult jsonb; v_hold int;
  v_found jsonb; v_order jsonb; v_slot_text text; v_err text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time); end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then
    raise exception '% opens for booking on %.', v_prog->>'name', to_char((v_prog->>'sale_from')::date, 'FMDD Month YYYY');
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  if v_start = app.today(v_studio) and sl.start_time <= app.now_time(v_studio) then
    raise exception 'Sorry, % has already started today. Pick a later time, or start tomorrow.', app.clock_text(sl.start_time);
  end if;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if not coalesce((p->>'agree')::boolean, false) then raise exception 'Please read and accept the membership rules.'; end if;
  -- The mobile number is confirmed with a code on WhatsApp (once WhatsApp is connected); the email only if they chose to.
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
  v_consult := case when jsonb_typeof(p->'consult') = 'object' then p->'consult' else '{}'::jsonb end;
  if length(v_consult::text) > 4000 then v_consult := jsonb_build_object('summary', left(v_consult->>'summary', 600)); end if;
  v_hold := least(greatest(coalesce((cfg->>'hold_minutes')::int, 15), 5), 60);
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  -- One at a time per start time, so two people can't take the last seat together.
  perform pg_advisory_xact_lock(hashtext('booking:' || sl.id::text));
  if (select count(*) from public.online_bookings where studio_id = v_studio and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many bookings right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'You have started several bookings in the last hour. Please call or WhatsApp us and we will help.';
  end if;

  -- Pressing Pay again for the same thing gets the same order, also after closing the payment window (which gave the
  -- seat back): the seat is held again if it is still free.
  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and term = v_term->>'code' and start_date = v_start
    and status = 'held' and rzp_order_id is not null and created_at > now() - interval '30 minutes'
  order by created_at desc limit 1;
  if b.id is not null then
    if b.hold_until <= now() + interval '2 minutes' and app.slot_taken(sl.id, v_start, v_end, b.id) >= sl.capacity then
      raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
    end if;
    update public.online_bookings set name = v_name, email = coalesce(v_email, email),
      consult = case when v_consult = '{}'::jsonb then consult else v_consult end,
      hold_until = greatest(hold_until, now() + make_interval(mins => v_hold)) where id = b.id returning * into b;
    return app.booking_pay_payload(b);
  end if;
  -- Their other unpaid holds give their seats back.
  update public.online_bookings set status = 'replaced', hold_until = now()
  where studio_id = v_studio and phone = v_phone and status = 'held';

  if app.slot_taken(sl.id, v_start, v_end) >= sl.capacity then
    raise exception 'Sorry, % at % just filled up. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  end if;
  v_found := app.booking_founding(v_studio, cfg);

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, recommended, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label),
    v_start, v_end, v_price, case when app.slot_list_price(sl.list_prices, v_term) > v_price then app.slot_list_price(sl.list_prices, v_term) end,
    (v_found->>'active')::boolean and v_found->>'program' = v_prog->>'code',
    v_name, v_phone, v_email, v_consult, left(nullif(trim(coalesce(p->>'recommended', '')), ''), 20), left(nullif(trim(coalesce(p->>'page', '')), ''), 80),
    case when app.pay_ready(v_studio) then 'held' else 'requested' end, now() + make_interval(mins => v_hold),
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;

  perform app.track_event(v_studio, b.session, 'pay', b.program, b.amount, b.source);
  if b.status = 'requested' then
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;

  v_order := app.razorpay(v_studio, 'POST', '/orders', jsonb_build_object(
    'amount', round(v_price * 100)::bigint, 'currency', 'INR', 'receipt', 'SF-' || upper(left(replace(b.id::text, '-', ''), 12)),
    'notes', jsonb_build_object('booking', b.id, 'plan', b.program_name || ' ' || b.term_label, 'slot', v_slot_text, 'start', v_start::text)));
  if coalesce((v_order->>'status')::int, 0) not between 200 and 299 or nullif(v_order->'body'->>'id', '') is null then
    -- Payment couldn't start: the booking still comes in, as a request the team calls about.
    v_err := left('Payment did not start: ' || coalesce(v_order->'body'->'error'->>'description', v_order->>'error', 'Razorpay ' || coalesce(v_order->>'status', 'no answer')), 300);
    update public.online_bookings set status = 'requested', hold_until = null, last_error = v_err where id = b.id returning * into b;
    perform app.booking_lead(b.id, 'request');
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  update public.online_bookings set rzp_order_id = v_order->'body'->>'id' where id = b.id returning * into b;
  return app.booking_pay_payload(b);
end $$;

create or replace function public.booking_request(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); cfg jsonb; v_prog jsonb; v_term jsonb; sl public.online_slots; b public.online_bookings;
  v_start date; v_end date; v_price numeric; v_list numeric; v_name text; v_digits text; v_phone text; v_email text; v_why text; v_slot_text text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('mode', 'request', 'token', null); end if;   -- robots
  if v_studio is null then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  cfg := app.booking_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then raise exception 'Online booking is closed right now. Please call or WhatsApp us.'; end if;
  begin
    select * into sl from public.online_slots where id = nullif(p->>'slot_id', '')::uuid and studio_id = v_studio and active;
  exception when others then sl := null;
  end;
  if sl.id is null then raise exception 'That time is no longer offered. Please pick another.'; end if;
  v_prog := app.booking_program(cfg, sl.program);
  if v_prog is null then raise exception 'That program is not sold online right now.'; end if;
  v_term := app.booking_term(v_prog, p->>'term');
  if v_term is null then raise exception 'Choose a plan length.'; end if;
  if sl.restricted then raise exception 'Sorry, % at % is full. Please pick another time.', sl.label, app.clock_text(sl.start_time);
  elsif not (app.booking_window(v_studio, v_prog, cfg)->>'open')::boolean then v_why := 'presale';
  else raise exception 'This time can be booked and paid for right away.';
  end if;
  v_start := app.booking_start_date(v_studio, v_prog, cfg, p->>'start');
  v_end := v_start + (v_term->>'days')::int - 1;
  v_price := app.slot_price(sl.prices, v_term);
  if v_price is null or v_price <= 0 then raise exception 'That plan length is not sold for this time.'; end if;
  v_list := app.slot_list_price(sl.list_prices, v_term);

  v_name := regexp_replace(trim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
  if length(v_name) < 2 or length(v_name) > 80 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  perform app.otp_require(v_studio, v_phone, p->>'phone_proof');
  v_email := nullif(lower(trim(coalesce(p->>'email', ''))), '');
  if v_email is not null and (length(v_email) > 120 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then raise exception 'Check your email address.'; end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and status = 'requested' and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'Too many requests right now. Please try again in a few minutes, or call or WhatsApp us.';
  end if;
  v_slot_text := sl.label || ' · ' || app.clock_text(sl.start_time) || '–' || app.clock_text(sl.end_time);

  select * into b from public.online_bookings
  where studio_id = v_studio and phone = v_phone and slot_id = sl.id and status = 'requested' and created_at > now() - interval '7 days'
  order by created_at desc limit 1;
  if b.id is not null then
    update public.online_bookings set name = v_name, email = coalesce(v_email, email), term = v_term->>'code', term_label = v_term->>'label',
      start_date = v_start, end_date = v_end, amount = v_price, general_price = case when v_list > v_price then v_list end
    where id = b.id returning * into b;
    return jsonb_build_object('mode', 'request', 'token', b.token);
  end if;
  if (select count(*) from public.online_bookings where studio_id = v_studio and phone = v_phone and status = 'requested' and created_at > now() - interval '1 day') >= 3 then
    raise exception 'We have your requests. Our team will call you, or WhatsApp us.';
  end if;

  insert into public.online_bookings (studio_id, slot_id, program, term, program_name, term_label, slot_text, plan, start_date, end_date,
    amount, general_price, founding, name, phone, email, consult, page, status, hold_until, source, session)
  values (v_studio, sl.id, v_prog->>'code', v_term->>'code', v_prog->>'name', v_term->>'label', v_slot_text,
    jsonb_build_object('family', v_prog->>'family', 'kind', v_prog->>'kind', 'format', v_prog->>'format', 'includes', v_prog->'includes',
      'days', (v_term->>'days')::int, 'sessions', nullif(v_term->>'sessions', '')::int, 'extension_days', coalesce((v_term->>'extension_days')::int, 0),
      'steam', v_term->>'steam', 'note', sl.note, 'start', to_char(sl.start_time, 'HH24:MI'), 'end', to_char(sl.end_time, 'HH24:MI'), 'label', sl.label,
      'request', v_why),
    v_start, v_end, v_price, case when v_list > v_price then v_list end, false,
    v_name, v_phone, v_email, '{}'::jsonb, left(nullif(trim(coalesce(p->>'page', '')), ''), 80), 'requested', null,
    app.clean_source(p->'source'), app.clean_session(p->>'session'))
  returning * into b;
  perform app.track_event(v_studio, b.session, 'lead', b.program, b.amount, b.source);
  perform app.booking_lead(b.id, v_why);
  return jsonb_build_object('mode', 'request', 'token', b.token);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Passwords: forgot (a code on WhatsApp and by email), and set by the front desk
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.set_any_password(p_user uuid, p_password text)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app.check_password(p_password);
  update auth.users set encrypted_password = app.hash_password(p_password) where id = p_user;
  if app.auth_column('users', 'updated_at') then execute 'update auth.users set updated_at = now() where id = $1' using p_user; end if;
  update app.client_logins set password_set_at = now(), link_hash = null, link_until = null where user_id = p_user;
end $$;
revoke all on function app.set_any_password(uuid, text) from public, anon, authenticated;

-- Forgot password: whose login it is, and where a code can go (their mobile on WhatsApp, their email).
create or replace function public.password_reset_start(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_in text := trim(coalesce(p->>'login', '')); v_mobile text := app.mobile10(v_in); v_email text; v_user uuid; v_studio uuid;
  v_phone text; v_mail text; v_sent jsonb := '[]'::jsonb; v_token uuid; r jsonb;
begin
  if v_mobile is not null then
    select id into v_user from auth.users where lower(email) = app.login_email(v_mobile) limit 1;
    if v_user is null then
      select s.user_id into v_user from public.staff s where s.user_id is not null and s.active and app.same_phone(s.phone, v_mobile) limit 1;
    end if;
    if v_user is null then
      select m.user_id into v_user from public.members m where m.user_id is not null and m.deleted_at is null and app.same_phone(m.phone, v_mobile)
      order by m.created_at limit 1;
    end if;
    v_phone := v_mobile;
  else
    v_email := nullif(lower(v_in), '');
    if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Enter your mobile number or email.'; end if;
    select id into v_user from auth.users where lower(email) = v_email limit 1;
    v_mail := v_email;
  end if;
  if v_user is null then raise exception 'No account uses this mobile number or email. Check it, or ask the front desk.'; end if;
  -- The studio, and the other way to reach them.
  select s.studio_id, coalesce(v_phone, app.mobile10(s.phone)), coalesce(v_mail, nullif(lower(s.email), ''))
    into v_studio, v_phone, v_mail from public.staff s where s.user_id = v_user and s.active limit 1;
  if v_studio is null then
    select m.studio_id, coalesce(v_phone, app.mobile10(m.phone)), coalesce(v_mail, nullif(lower(m.email), ''))
      into v_studio, v_phone, v_mail from public.members m where m.user_id = v_user and m.deleted_at is null order by m.created_at limit 1;
  end if;
  if v_studio is null then select id into v_studio from public.studios where active order by created_at limit 1; end if;
  if v_mail like '%@mobile.shaanfitness.com' then v_mail := null; end if;
  -- One code, on every way that works.
  if v_phone is not null and app.channel_ready(v_studio, 'whatsapp') then
    r := app.otp_issue(v_studio, 'reset', 'whatsapp', v_phone, v_user);
    if (r->>'sent')::boolean then v_token := (r->>'token')::uuid; v_sent := v_sent || jsonb_build_array('WhatsApp ' || (r->>'to')); end if;
  end if;
  if v_token is null and v_mail is not null and app.channel_ready(v_studio, 'email') then
    r := app.otp_issue(v_studio, 'reset', 'email', v_mail, v_user);
    if (r->>'sent')::boolean then v_token := (r->>'token')::uuid; v_sent := v_sent || jsonb_build_array('email ' || (r->>'to')); end if;
  end if;
  if v_token is null then
    -- Nothing connected yet: Supabase's own reset email for a real email address, else the front desk.
    return jsonb_build_object('sent', false, 'email_link', v_email is not null and v_email not like '%@mobile.shaanfitness.com');
  end if;
  return jsonb_build_object('sent', true, 'token', v_token, 'to', v_sent);
end $$;
revoke all on function public.password_reset_start(jsonb) from public;
grant execute on function public.password_reset_start(jsonb) to anon, authenticated;

create or replace function public.password_reset_finish(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare o app.otp_codes; v_email text;
begin
  perform app.check_password(p->>'password');
  o := app.otp_check(p->>'token', p->>'code');
  if o.purpose <> 'reset' or o.user_id is null then raise exception 'Ask for a new code.'; end if;
  perform app.set_any_password(o.user_id, p->>'password');
  update app.otp_codes set used_at = now() where id = o.id;
  select email into v_email from auth.users where id = o.user_id;
  return jsonb_build_object('email', v_email);
end $$;
revoke all on function public.password_reset_finish(jsonb) from public;
grant execute on function public.password_reset_finish(jsonb) to anon, authenticated;

-- The front desk sets a client's app password (clients who sign in with their mobile number only).
create or replace function public.client_set_password(p_member uuid, p_password text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members; v_user uuid; cl app.client_logins; v_site text;
begin
  select * into m from public.members where id = p_member and deleted_at is null;
  if m.id is null or not app.is_desk(m.studio_id) then raise exception 'Only the front desk can set app passwords'; end if;
  perform app.check_password(p_password);
  if m.user_id is null and app.login_email(m.phone) is null then raise exception 'Add a 10-digit mobile number to this client first.'; end if;
  begin
    v_user := app.make_client_login(m.id, 'desk', null);
  exception when others then
    raise exception 'Couldn''t make the app login: %', sqlerrm;
  end;
  if v_user is null then raise exception 'Another client already uses this mobile number''s login.'; end if;
  select * into cl from app.client_logins where user_id = v_user;
  if cl.user_id is null then raise exception 'This client signs in with their own email. They can use "Forgot password" on the sign-in page.'; end if;
  perform app.set_any_password(v_user, p_password);
  select * into m from public.members where id = m.id;
  v_site := app.app_links(m.studio_id)->>'site';
  -- Tell them where to sign in (never the password itself).
  perform app.queue_site_message(m, 'whatsapp', 'account',
    'Hi ' || coalesce(m.first_name, m.full_name) || ', your Shaan Fitness app is ready.' || E'\n\n'
    || 'Sign in at ' || v_site || '/login with your mobile number and the password the front desk gave you.', null,
    'account:' || v_user || ':' || to_char(now(), 'YYYYMMDDHH24MI'));
  return jsonb_build_object('mobile', right(app.digits(m.phone), 10));
end $$;
revoke all on function public.client_set_password(uuid, text) from public, anon;
grant execute on function public.client_set_password(uuid, text) to authenticated;

create or replace function public.booking_set_password(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare b public.online_bookings; v_user uuid; cl app.client_logins;
begin
  select * into b from public.online_bookings where token = p->>'token' and length(coalesce(p->>'token', '')) >= 24;
  if b.id is null or b.status <> 'paid' or b.member_id is null then raise exception 'This receipt was not found.'; end if;
  if b.paid_at < now() - interval '30 days' then
    raise exception 'This receipt is more than 30 days old. Ask the front desk for a password link.';
  end if;
  perform app.check_password(p->>'password');
  begin
    v_user := app.make_client_login(b.member_id, 'booking', b.id);
  exception when others then
    raise warning 'Shaan Fitness: could not make the app login for booking %: %', b.id, sqlerrm;
    v_user := null;
  end;
  if v_user is null then raise exception 'We couldn''t set up your app login here. The front desk will send you a password link.'; end if;
  select * into cl from app.client_logins where user_id = v_user;
  if cl.user_id is null then raise exception 'You already have a login: sign in with your email.'; end if;
  if cl.password_set_at is not null then raise exception 'Your password is already set: sign in with your mobile number.'; end if;
  perform app.set_login_password(v_user, p->>'password');
  return jsonb_build_object('email', cl.login_email, 'payment_id', b.payment_id);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 5. The client's details: needed before using the gym (door check-in), for everyone's safety
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.details_missing(m public.members)
returns text[] language sql stable set search_path = '' as $$
  select array_remove(array[
    case when nullif(trim(coalesce(m.photo_url, '')), '') is null then 'photo' end,
    case when m.date_of_birth is null then 'date_of_birth' end,
    case when m.gender is null then 'gender' end,
    case when nullif(trim(coalesce(m.street1, '')), '') is null or nullif(trim(coalesce(m.city, '')), '') is null
              or coalesce(m.pincode, '') !~ '^[1-9][0-9]{5}$' then 'address' end,
    case when nullif(trim(coalesce(m.emergency_first_name, '')), '') is null or app.mobile10(m.emergency_phone) is null
              or nullif(trim(coalesce(m.emergency_relationship, '')), '') is null then 'emergency' end], null);
$$;

create or replace function app.my_member(p_member uuid default null)
returns public.members language sql stable security definer set search_path = '' as $$
  select m.* from public.members m
  where m.user_id = (select auth.uid()) and m.deleted_at is null and (p_member is null or m.id = p_member)
  order by m.created_at limit 1;
$$;

create or replace function public.my_details(p_member uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.members := app.my_member(p_member);
begin
  if m.id is null then return null; end if;
  return jsonb_build_object('member_id', m.id, 'studio_id', m.studio_id, 'first_name', m.first_name, 'last_name', m.last_name,
    'phone', m.phone, 'email', m.email, 'photo_url', m.photo_url, 'date_of_birth', m.date_of_birth, 'gender', m.gender,
    'street1', m.street1, 'street2', m.street2, 'city', m.city, 'state', m.state, 'pincode', m.pincode,
    'emergency_first_name', m.emergency_first_name, 'emergency_last_name', m.emergency_last_name, 'emergency_phone', m.emergency_phone,
    'emergency_relationship', m.emergency_relationship, 'phone_verified', m.phone_verified_at is not null,
    'has_plan', exists (select 1 from public.subscriptions s where s.member_id = m.id and s.deleted_at is null),
    'missing', to_jsonb(app.details_missing(m)));
end $$;
revoke all on function public.my_details(uuid) from public, anon;
grant execute on function public.my_details(uuid) to authenticated;

create or replace function public.save_my_details(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.members := app.my_member(nullif(p->>'member_id', '')::uuid); v_dob date; v_photo text; v_em text;
begin
  if m.id is null then raise exception 'Sign in with your own account to add your details'; end if;
  begin v_dob := nullif(p->>'date_of_birth', '')::date; exception when others then v_dob := null; end;
  if v_dob is null or v_dob > current_date - interval '10 years' or v_dob < current_date - interval '100 years' then
    raise exception 'Enter your date of birth.';
  end if;
  if coalesce(p->>'gender', '') not in ('male', 'female', 'other') then raise exception 'Choose your gender.'; end if;
  if length(trim(coalesce(p->>'street1', ''))) not between 3 and 200 then raise exception 'Enter your address.'; end if;
  if length(trim(coalesce(p->>'city', ''))) not between 2 and 80 then raise exception 'Enter your city or town.'; end if;
  if coalesce(trim(p->>'pincode'), '') !~ '^[1-9][0-9]{5}$' then raise exception 'Enter your 6-digit PIN code.'; end if;
  if length(trim(coalesce(p->>'emergency_first_name', ''))) not between 2 and 80 then raise exception 'Enter an emergency contact''s name.'; end if;
  v_em := app.mobile10(p->>'emergency_phone');
  if v_em is null then raise exception 'Enter your emergency contact''s 10-digit mobile number.'; end if;
  if v_em = app.mobile10(m.phone) then raise exception 'The emergency contact needs a different number from yours.'; end if;
  if length(trim(coalesce(p->>'emergency_relationship', ''))) not between 2 and 40 then raise exception 'Say how they are related to you.'; end if;
  v_photo := nullif(trim(coalesce(p->>'photo_url', '')), '');
  if v_photo is not null and v_photo is distinct from m.photo_url and v_photo !~ ('^' || m.studio_id || '/' || m.id || '/selfie-[0-9]+\.jpg$') then
    raise exception 'Take your photo again.';
  end if;
  if coalesce(v_photo, m.photo_url) is null then raise exception 'Add your photo, so the team knows you at the door.'; end if;
  update public.members set
    date_of_birth = v_dob, gender = p->>'gender', street1 = left(trim(p->>'street1'), 200), street2 = left(nullif(trim(coalesce(p->>'street2', '')), ''), 200),
    city = left(trim(p->>'city'), 80), state = left(nullif(trim(coalesce(p->>'state', '')), ''), 80), pincode = trim(p->>'pincode'),
    emergency_first_name = left(trim(p->>'emergency_first_name'), 80), emergency_last_name = left(nullif(trim(coalesce(p->>'emergency_last_name', '')), ''), 80),
    emergency_phone = v_em, emergency_relationship = left(trim(p->>'emergency_relationship'), 40),
    photo_url = coalesce(v_photo, photo_url)
  where id = m.id
  returning * into m;
  return jsonb_build_object('missing', to_jsonb(app.details_missing(m)));
end $$;
revoke all on function public.save_my_details(jsonb) from public, anon;
grant execute on function public.save_my_details(jsonb) to authenticated;

-- The client's own photo: <studio>/<member>/selfie-<time>.jpg in the private member files.
do $$
begin
  if to_regclass('storage.buckets') is null then return; end if;
  execute $p$ drop policy if exists member_files_selfie on storage.objects $p$;
  execute $p$ create policy member_files_selfie on storage.objects for insert to authenticated
    with check (bucket_id = 'member-files' and app.is_self((split_part(name, '/', 2))::uuid) and split_part(name, '/', 3) ~ '^selfie-[0-9]+\.jpg$') $p$;
end $$;
