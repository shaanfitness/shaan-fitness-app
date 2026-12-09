-- Part 47 (9 Dec 2026): Meta's official WhatsApp (Cloud API) with approved message templates.
--
-- Outside the 24 hours after a client last wrote to the gym, Meta delivers only templates it has approved. Each of the
-- app's automatic WhatsApp messages now goes as its own template, filled in from the message the app wrote:
--   codes (authentication, with a Copy code button), receipts for online payments, the plan the consultation picked,
--   the welcome after a website enquiry, the app link and "your app is ready", the session start and end reminders, a
--   new start time, and "we miss you" (3 and 7 days).
-- Anything else (a message typed by the desk, birthdays and expiry reminders while YDL sends them) goes as plain text,
-- which Meta delivers inside the 24-hour window.
--
-- WhatsApp › QR Manager › Meta: the Phone number ID, the WhatsApp Business Account ID and a permanent access token (in
-- the dashboard, never in chat). "Send the templates to Meta" creates them in the account; Meta reviews them (minutes to
-- a day). Until a template is approved its messages wait in the queue (codes are skipped so nobody is stopped).

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Settings: the WhatsApp Business Account ID
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.default_whatsapp_settings()
returns jsonb language sql immutable as $$ select '{
  "provider": "none", "instance_id": null, "number": null, "send_scope": "website", "api_url": null, "waba_id": null,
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

-- A template Meta hasn't approved is a fault of the gym's side (codes are then skipped, not refused).
create or replace function app.provider_fault(p_error text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_error, '') = ''
      or p_error ~* '(\m466\M|quota|\m401\M|\m403\M|unauthori|not ?authori|forbidden|timed? ?out|no answer|\m50[0-9]\M|not connected|not set|http extension|not approved|template)';
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. The templates
-- ---------------------------------------------------------------------------------------------------------------------
create table if not exists app.wa_templates (
  studio_id uuid not null references public.studios(id) on delete cascade,
  name text not null,
  status text not null default 'NOT_SENT',     -- NOT_SENT, PENDING, APPROVED, REJECTED, PAUSED, DISABLED, ERROR
  category text,
  meta_id text,
  reason text,
  updated_at timestamptz not null default now(),
  primary key (studio_id, name)
);

-- The app's templates: name, category, body (Meta's {{n}} variables), an example for each variable, and what it's for.
create or replace function app.wa_catalog()
returns jsonb language sql immutable as $$ select '[
  {"name": "sf_code_v1", "category": "AUTHENTICATION", "for": "Codes: booking, sign-in and forgot password", "body": "{{1}} is your verification code.", "example": ["482913"]},
  {"name": "sf_receipt_v1", "category": "UTILITY", "for": "Receipt after paying online",
   "body": "Hi {{1}}, welcome to Shaan Fitness. Payment received: Rs. {{2}} for {{3}}. Your plan starts on {{4}}. Receipt {{5}}: {{6}} We will call you to confirm your first session.",
   "example": ["Ravi", "999", "Day Club (1 month)", "Mon 14 Dec 2026, 11:30 AM", "SFG-R/00045/25-26", "https://www.shaanfitness.com/booking/receipt/abc123"]},
  {"name": "sf_plan_pick_v1", "category": "UTILITY", "for": "The plan the website consultation picked",
   "body": "Hi {{1}}, here is the plan our consultation picked for you at Shaan Fitness: {{2}}. See the live times and prices and book your seat: {{3}} Questions? Reply here and a coach will help.",
   "example": ["Ravi", "Advanced Training: coached group of about 8", "https://www.shaanfitness.com/book?plan=advanced"]},
  {"name": "sf_welcome_v1", "category": "MARKETING", "for": "Welcome after a website enquiry",
   "body": "Hi {{1}}, thank you for your interest in Shaan Fitness. Our team will call you soon. You can also see the plans and start times and book online at https://www.shaanfitness.com/book",
   "example": ["Ravi"]},
  {"name": "sf_app_link_v1", "category": "UTILITY", "for": "App password link from the desk",
   "body": "Hi {{1}}, here is your Shaan Fitness app link. Open it, choose your password, and sign in with your mobile number. It works once, for 3 days: {{2}} See you in the app!",
   "example": ["Ravi", "https://www.shaanfitness.com/set-password/abc123"]},
  {"name": "sf_app_ready_v1", "category": "UTILITY", "for": "App ready (the desk set a password)",
   "body": "Hi {{1}}, your Shaan Fitness app is ready. Sign in at {{2}} with your mobile number and the password the front desk gave you.",
   "example": ["Ravi", "https://www.shaanfitness.com/login"]},
  {"name": "sf_session_start_v1", "category": "UTILITY", "for": "Before the session starts",
   "body": "Hi {{1}}, a reminder from Shaan Fitness: your session today starts at {{2}}. {{3}} See you soon!", "example": ["Ravi", "11:30 AM", "Scan the door QR between 11:15 and 11:45 AM."]},
  {"name": "sf_session_end_v1", "category": "UTILITY", "for": "Session ends soon",
   "body": "Hi {{1}}, your session ends at {{2}}, in about {{3}} minutes. Time to finish your last sets and cool down. See you next time!", "example": ["Ravi", "1:00 PM", "10"]},
  {"name": "sf_time_changed_v1", "category": "UTILITY", "for": "Start time changed by the desk",
   "body": "Hi {{1}}, your start time at Shaan Fitness is now {{2}}. Your reminders and the door QR follow your new time. See you then!", "example": ["Ravi", "10:00 AM (it was 11:30 AM)"]},
  {"name": "sf_miss_you_v1", "category": "MARKETING", "for": "We miss you (3 training days missed)",
   "body": "Hi {{1}}, we have missed you at Shaan Fitness. Your next session is waiting, and every visit counts. If something is holding you back, just reply here. We are with you.", "example": ["Ravi"]},
  {"name": "sf_miss_you_long_v1", "category": "MARKETING", "for": "We miss you (7 training days missed)",
   "body": "Hi {{1}}, it has been a while since we saw you at Shaan Fitness, and we hope you are well. Your coach is ready to help you get back on track, at your pace. If something is holding you back, just reply here. We are with you.",
   "example": ["Ravi"]}
]'::jsonb $$;

-- A template variable as Meta takes it: one line, no tabs, no long runs of spaces, at most 1,000 characters.
create or replace function app.wa_param(p text)
returns text language sql immutable set search_path = '' as $$
  select coalesce(nullif(left(btrim(regexp_replace(regexp_replace(coalesce(p, ''), '[\r\n\t]+', ' ', 'g'), ' {2,}', ' ', 'g')), 1000), ''), '-');
$$;

-- Which template a message goes as, and its variables, read from the message the app wrote: {name, params, code}.
create or replace function app.wa_template_for(x public.messages)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_first text; b text := coalesce(x.body, ''); k text := coalesce(x.dedupe_key, ''); v text[];
begin
  select nullif(trim(m.first_name), '') into v_first from public.members m where m.id = x.member_id;
  v_first := coalesce(v_first, substring(b from '^Hi ([^,\n]{1,40}),'), 'there');
  -- A code (sent at once, never stored).
  if x.member_id is null and b ~ '^[0-9]{4,8} is your ' then
    return jsonb_build_object('name', 'sf_code_v1', 'code', substring(b from '^([0-9]{4,8})'));
  end if;
  if k like 'bill:%' and b ~ 'Payment received: Rs\. ' then
    v := array[substring(b from 'Payment received: Rs\. ([^ \n]+) for '), substring(b from 'Payment received: Rs\. [^ \n]+ for ([^\n]+?)\.\n'),
               substring(b from '\nStarts ([^\n]+?)\.\n'), substring(b from '\nReceipt ([^:\n]*): https?://'), substring(b from '\nReceipt [^:\n]*: (https?://\S+)')];
    if v[1] is null or v[5] is null then return null; end if;
    return jsonb_build_object('name', 'sf_receipt_v1', 'params', jsonb_build_array(v_first, v[1], v[2], v[3], v[4], v[5]));
  end if;
  if k like 'plan:%' and b ~ 'book your seat: https?://' then
    return jsonb_build_object('name', 'sf_plan_pick_v1', 'params', jsonb_build_array(v_first,
      substring(b from 'at Shaan Fitness:\s*\n\s*([^\n]+?)\.?\s*\n'), substring(b from 'book your seat: (https?://\S+)')));
  end if;
  if k like 'enquiry:%' then return jsonb_build_object('name', 'sf_welcome_v1', 'params', jsonb_build_array(v_first)); end if;
  if k like 'pwlink:%' and b ~ 'https?://\S+/set-password/\S+' then
    return jsonb_build_object('name', 'sf_app_link_v1', 'params', jsonb_build_array(v_first, substring(b from '(https?://\S+/set-password/\S+)')));
  end if;
  if k like 'account:%' and b ~ 'Sign in at https?://' then
    return jsonb_build_object('name', 'sf_app_ready_v1', 'params', jsonb_build_array(v_first, substring(b from 'Sign in at (https?://\S+)')));
  end if;
  if k like 'start:%' and b ~ 'starts at [0-9]' then
    return jsonb_build_object('name', 'sf_session_start_v1', 'params', jsonb_build_array(v_first, substring(b from 'starts at ([0-9]{1,2}:[0-9]{2} [AP]M)'),
      coalesce(substring(b from '(Scan the door QR between [^.]+\.)'), 'Come a few minutes early to warm up.')));
  end if;
  if k like 'session:%' and b ~ 'ends at [0-9]' then
    return jsonb_build_object('name', 'sf_session_end_v1', 'params', jsonb_build_array(v_first, substring(b from 'ends at ([0-9]{1,2}:[0-9]{2} [AP]M)'),
      coalesce(substring(b from 'in about ([0-9]+) minutes'), '10')));
  end if;
  if k like 'time-move:%' and b ~ ' is now ' then
    return jsonb_build_object('name', 'sf_time_changed_v1', 'params', jsonb_build_array(v_first, substring(b from ' is now (.+?)\. Your reminders')));
  end if;
  if k like 'absent:%' then
    return jsonb_build_object('name', case when k like '%:7' then 'sf_miss_you_long_v1' else 'sf_miss_you_v1' end, 'params', jsonb_build_array(v_first));
  end if;
  return null;
end $$;
revoke all on function app.wa_template_for(public.messages) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Sending
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.deliver_whatsapp(x public.messages)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare w jsonb; v_tok text; v_inst text; v_to text := regexp_replace(coalesce(x.to_address, ''), '\D', '', 'g'); r jsonb; j jsonb; v_ok boolean;
        t jsonb; v_status text; v_payload jsonb;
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
    t := app.wa_template_for(x);
    if t is not null then
      select status into v_status from app.wa_templates where studio_id = x.studio_id and name = t->>'name';
      if coalesce(v_status, '') <> 'APPROVED' then
        -- Waits in the queue until Meta approves it (a code can't wait: it is skipped and the client goes on without one).
        return jsonb_build_object('ok', false, 'wait', t->>'name' <> 'sf_code_v1',
          'error', 'The WhatsApp template ' || (t->>'name') || ' is not approved by Meta yet (' || coalesce(v_status, 'NOT_SENT') || ')');
      end if;
      v_payload := jsonb_build_object('messaging_product', 'whatsapp', 'to', v_to, 'type', 'template', 'template', jsonb_build_object(
        'name', t->>'name', 'language', jsonb_build_object('code', 'en'),
        'components', case when t ? 'code' then jsonb_build_array(
            jsonb_build_object('type', 'body', 'parameters', jsonb_build_array(jsonb_build_object('type', 'text', 'text', t->>'code'))),
            jsonb_build_object('type', 'button', 'sub_type', 'url', 'index', '0', 'parameters', jsonb_build_array(jsonb_build_object('type', 'text', 'text', t->>'code'))))
          else jsonb_build_array(jsonb_build_object('type', 'body', 'parameters',
            (select coalesce(jsonb_agg(jsonb_build_object('type', 'text', 'text', app.wa_param(p)) order by o), '[]'::jsonb)
             from jsonb_array_elements_text(t->'params') with ordinality q(p, o)))) end));
    else
      v_payload := jsonb_build_object('messaging_product', 'whatsapp', 'to', v_to, 'type', 'text', 'text', jsonb_build_object('preview_url', true, 'body', x.body));
    end if;
    r := app.wa_http(x.studio_id, 'POST', 'https://graph.facebook.com/v25.0/' || v_inst || '/messages', jsonb_build_object('Authorization', 'Bearer ' || v_tok),
           'application/json', v_payload::text, 15000);
    j := app.try_json(r->>'body');
    v_ok := (r->>'status')::int between 200 and 299 and j#>>'{messages,0,id}' is not null;
    return jsonb_build_object('ok', v_ok, 'id', j#>>'{messages,0,id}', 'error', case when not v_ok then
      coalesce(case when j#>>'{error,code}' in ('131047', '131026') then 'Meta delivers typed messages only within 24 hours of the client''s last message to the gym. ' end, '')
      || coalesce(j#>>'{error,error_data,details}', j#>>'{error,message}', 'Cloud API ' || (r->>'status')) end);
  end if;
  return jsonb_build_object('ok', false, 'wait', true);
end $$;
revoke all on function app.deliver_whatsapp(public.messages) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Creating the templates in Meta, and their approval
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function app.wa_graph(p_studio uuid, p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_tok text; r jsonb;
begin
  select value into v_tok from public.studio_secrets where studio_id = p_studio and key = 'whatsapp_token';
  if v_tok is null then raise exception 'Save the Meta access token first (WhatsApp › QR Manager › Service token)'; end if;
  r := app.wa_http(p_studio, p_method, 'https://graph.facebook.com/v25.0/' || p_path, jsonb_build_object('Authorization', 'Bearer ' || v_tok),
         case when p_body is null then null else 'application/json' end, case when p_body is null then null else p_body::text end, 15000);
  return jsonb_build_object('status', (r->>'status')::int, 'json', app.try_json(r->>'body'));
end $$;
revoke all on function app.wa_graph(uuid, text, text, jsonb) from public, anon, authenticated;

create or replace function app.wa_waba(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select nullif(trim(s.settings->'whatsapp'->>'waba_id'), '') from public.studios s where s.id = p_studio;
$$;

-- Read the templates' approval from Meta.
create or replace function app.wa_templates_refresh(p_studio uuid)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_waba text := app.wa_waba(p_studio); r jsonb; t jsonb; v_n int := 0;
begin
  if v_waba is null then return 0; end if;
  r := app.wa_graph(p_studio, 'GET', v_waba || '/message_templates?fields=name,status,category,language,rejected_reason&limit=200');
  if (r->>'status')::int <> 200 then
    raise exception 'Meta answered %: %', r->>'status', coalesce(r#>>'{json,error,message}', 'no details');
  end if;
  for t in select * from jsonb_array_elements(coalesce(r#>'{json,data}', '[]'::jsonb)) loop
    continue when not exists (select 1 from jsonb_array_elements(app.wa_catalog()) c where c->>'name' = t->>'name');
    continue when coalesce(t->>'language', 'en') <> 'en';
    insert into app.wa_templates (studio_id, name, status, category, meta_id, reason, updated_at)
    values (p_studio, t->>'name', upper(t->>'status'), t->>'category', t->>'id', nullif(t->>'rejected_reason', 'NONE'), now())
    on conflict (studio_id, name) do update set status = excluded.status, category = excluded.category, meta_id = excluded.meta_id,
      reason = excluded.reason, updated_at = now();
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function app.wa_templates_refresh(uuid) from public, anon, authenticated;

-- The owner's list: every template, what it's for, its words and Meta's answer.
create or replace function public.wa_templates(p_studio uuid, p_refresh boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_err text;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can manage WhatsApp templates'; end if;
  if p_refresh then
    begin perform app.wa_templates_refresh(p_studio); exception when others then v_err := sqlerrm; end;
  end if;
  return jsonb_build_object('waba', app.wa_waba(p_studio) is not null, 'error', v_err, 'templates', (
    select jsonb_agg(c || jsonb_build_object('status', coalesce(t.status, 'NOT_SENT'), 'reason', t.reason, 'checked', t.updated_at) order by o)
    from jsonb_array_elements(app.wa_catalog()) with ordinality q(c, o)
    left join app.wa_templates t on t.studio_id = p_studio and t.name = c->>'name'));
end $$;
revoke all on function public.wa_templates(uuid, boolean) from public, anon;
grant execute on function public.wa_templates(uuid, boolean) to authenticated;

-- Send the templates Meta doesn't have yet (or rejected ones again, once fixed) for review.
create or replace function public.wa_templates_create(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_waba text := app.wa_waba(p_studio); c jsonb; v_status text; v_body jsonb; r jsonb; v_n int := 0;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can manage WhatsApp templates'; end if;
  if v_waba is null then raise exception 'Save the WhatsApp Business Account ID first'; end if;
  begin perform app.wa_templates_refresh(p_studio); exception when others then null; end;
  for c in select * from jsonb_array_elements(app.wa_catalog()) loop
    select status into v_status from app.wa_templates where studio_id = p_studio and name = c->>'name';
    continue when v_status in ('APPROVED', 'PENDING', 'PAUSED', 'IN_APPEAL');
    if c->>'category' = 'AUTHENTICATION' then
      v_body := jsonb_build_object('name', c->>'name', 'language', 'en', 'category', 'AUTHENTICATION', 'message_send_ttl_seconds', 600, 'components', jsonb_build_array(
        jsonb_build_object('type', 'BODY', 'add_security_recommendation', true),
        jsonb_build_object('type', 'FOOTER', 'code_expiration_minutes', 10),
        jsonb_build_object('type', 'BUTTONS', 'buttons', jsonb_build_array(jsonb_build_object('type', 'OTP', 'otp_type', 'COPY_CODE', 'text', 'Copy code')))));
    else
      v_body := jsonb_build_object('name', c->>'name', 'language', 'en', 'category', c->>'category', 'components', jsonb_build_array(
        jsonb_build_object('type', 'BODY', 'text', c->>'body', 'example', jsonb_build_object('body_text', jsonb_build_array(c->'example')))));
    end if;
    r := app.wa_graph(p_studio, 'POST', v_waba || '/message_templates', v_body);
    insert into app.wa_templates (studio_id, name, status, category, meta_id, reason, updated_at)
    values (p_studio, c->>'name',
      case when (r->>'status')::int between 200 and 299 then upper(coalesce(r#>>'{json,status}', 'PENDING')) else 'ERROR' end,
      coalesce(r#>>'{json,category}', c->>'category'), r#>>'{json,id}',
      case when (r->>'status')::int not between 200 and 299 then left(coalesce(r#>>'{json,error,error_user_msg}', r#>>'{json,error,message}', 'Meta answered ' || (r->>'status')), 300) end, now())
    on conflict (studio_id, name) do update set status = excluded.status, category = excluded.category, meta_id = coalesce(excluded.meta_id, app.wa_templates.meta_id),
      reason = excluded.reason, updated_at = now();
    v_n := v_n + 1;
  end loop;
  return public.wa_templates(p_studio) || jsonb_build_object('sent', v_n);
end $$;
revoke all on function public.wa_templates_create(uuid) from public, anon;
grant execute on function public.wa_templates_create(uuid) to authenticated;

-- Every hour: the approval of templates waiting for Meta.
create or replace function app.wa_templates_tick()
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s uuid;
begin
  for s in select distinct studio_id from app.wa_templates where status in ('PENDING', 'IN_APPEAL') loop
    begin perform app.wa_templates_refresh(s); exception when others then null; end;
  end loop;
end $$;
revoke all on function app.wa_templates_tick() from public, anon, authenticated;

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-wa-templates';
      perform cron.schedule('shaan-wa-templates', '7 * * * *', 'select app.wa_templates_tick()');
    exception when others then
      raise notice 'Template checks not scheduled (%). Press "Check approval" in WhatsApp › QR Manager instead.', sqlerrm;
    end;
  end if;
end $$;
