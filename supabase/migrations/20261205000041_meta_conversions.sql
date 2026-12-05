-- Shaan Fitness · part 28: Meta ads measurement (5 Dec 2026): the Meta Pixel on the website and the Conversions API.
--
-- * The owner saves the dataset (pixel) ID and the Conversions API access token in Dashboard › Online booking › Meta ads.
--   The token is kept like the Razorpay secret: never shown again, never sent to the browser.
-- * The website pages carry the Meta Pixel (dataset 1841105727172656, in the page head as Meta asks): page views, and
--   "ViewContent" when someone looks at a program's times. The app (signed-in clients, the team) doesn't.
-- * The database sends the conversions itself, from what really happened (no duplicates with the pixel):
--     InitiateCheckout  a seat held while paying          (value: the amount)
--     Purchase          a booking paid                     (value: the amount paid)
--     Schedule          a start time asked for (request)
--     Lead              a website enquiry or call-back form
--   With each: the email and mobile (SHA-256, as Meta asks; never plain), first and last name (SHA-256), city and country
--   (SHA-256), the mobile as external ID (SHA-256), the visitor's IP and browser, and Meta's own browser and click IDs
--   (_fbp, _fbc) when the visitor has them.
-- * A sender runs every minute (pg_cron), through the website's relay to graph.facebook.com like WhatsApp's calls.
--   Events older than 7 days are not sent (Meta doesn't take them). The dashboard shows each event and Meta's answer.

-- Settings -------------------------------------------------------------------------------------------------------------
create or replace function app.meta_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select '{"dataset_id": null, "capi": false, "test_code": null, "version": "v25.0"}'::jsonb
         || coalesce((select s.settings->'meta' from public.studios s where s.id = p_studio), '{}'::jsonb);
$$;
revoke all on function app.meta_settings(uuid) from public, anon, authenticated;

alter table public.studio_secrets drop constraint if exists studio_secrets_key_check;
alter table public.studio_secrets add constraint studio_secrets_key_check
  check (key in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key', 'razorpay_key_secret',
                 'razorpay_webhook_secret', 'meta_capi_token'));

create or replace function public.set_studio_secret(p_studio uuid, p_key text, p_value text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change this'; end if;
  if p_key not in ('smtp_password', 'otp_vendor_api_key', 'whatsapp_token', 'sms_api_key', 'email_api_key', 'razorpay_key_secret',
                   'razorpay_webhook_secret', 'meta_capi_token') then
    raise exception 'Unknown setting';
  end if;
  if p_key = 'razorpay_key_secret' and coalesce(p_value, '') <> '' and (length(trim(p_value)) < 16 or trim(p_value) ~ '\s') then
    raise exception 'That doesn''t look like a Razorpay Key Secret. Copy it again from Razorpay › Account & Settings › API Keys.';
  end if;
  if p_key = 'meta_capi_token' and coalesce(p_value, '') <> '' and (trim(p_value) !~ '^EA[A-Za-z0-9]{60,}$') then
    raise exception 'That doesn''t look like a Conversions API access token (it starts with EA). Generate it again in Events Manager › your dataset › Settings › Conversions API.';
  end if;
  if coalesce(trim(p_value), '') = '' then
    delete from public.studio_secrets where studio_id = p_studio and key = p_key;
  else
    insert into public.studio_secrets (studio_id, key, value) values (p_studio, p_key, trim(p_value))
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = now();
  end if;
end $$;
revoke all on function public.set_studio_secret(uuid, text, text) from public, anon;
grant execute on function public.set_studio_secret(uuid, text, text) to authenticated;

-- The events --------------------------------------------------------------------------------------------------------------
create table if not exists public.meta_events (
  id bigserial primary key,
  studio_id uuid not null references public.studios(id) on delete cascade,
  event_name text not null,
  event_id text not null,
  booking_id uuid references public.online_bookings(id) on delete set null,
  payload jsonb not null,                       -- the event as sent: customer details already hashed
  status text not null default 'queued' check (status in ('queued', 'sent', 'failed', 'skipped')),
  tries int not null default 0,
  result text,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  unique (studio_id, event_id)
);
create index if not exists meta_events_queue_idx on public.meta_events (studio_id, status, id);
alter table public.meta_events enable row level security;
drop policy if exists meta_events_owner on public.meta_events;
create policy meta_events_owner on public.meta_events for select to authenticated using (app.is_owner(studio_id));
grant select on public.meta_events to authenticated;

create or replace function app.sha(p text)
returns text language sql immutable set search_path = '' as $$
  select case when nullif(trim(coalesce(p, '')), '') is null then null else encode(sha256(convert_to(p, 'UTF8')), 'hex') end;
$$;

-- The visitor's IP and browser, from the request that made the booking (Supabase passes them on).
create or replace function app.request_client()
returns jsonb language plpgsql stable set search_path = '' as $$
declare h jsonb; v_ip text;
begin
  begin h := nullif(current_setting('request.headers', true), '')::jsonb; exception when others then h := null; end;
  if h is null then return '{}'::jsonb; end if;
  v_ip := trim(split_part(coalesce(h->>'cf-connecting-ip', h->>'x-real-ip', h->>'x-forwarded-for', ''), ',', 1));
  return jsonb_strip_nulls(jsonb_build_object(
    'ip', case when v_ip ~ '^[0-9a-fA-F:.]{3,45}$' then v_ip end,
    'ua', left(nullif(h->>'user-agent', ''), 400)));
end $$;

-- Who the event is about, as Meta asks: hashed, except the IP, browser and Meta's own IDs.
create or replace function app.meta_user(p_studio uuid, p_name text, p_phone text, p_email text, p_source jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_phone text := right(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'), 10); v_words text[];
  v_city text;
begin
  v_words := regexp_split_to_array(lower(trim(regexp_replace(coalesce(p_name, ''), '[^[:alpha:] ]', '', 'g'))), '\s+');
  select lower(regexp_replace(coalesce(s.city, ''), '[^[:alpha:]]', '', 'g')) into v_city from public.studios s where s.id = p_studio;
  return jsonb_strip_nulls(jsonb_build_object(
    'em', case when coalesce(p_email, '') ~ '@' and p_email !~* '@mobile\.shaanfitness\.com$' then jsonb_build_array(app.sha(lower(trim(p_email)))) end,
    'ph', case when length(v_phone) = 10 then jsonb_build_array(app.sha('91' || v_phone)) end,
    'external_id', case when length(v_phone) = 10 then jsonb_build_array(app.sha(v_phone)) end,
    'fn', case when coalesce(v_words[1], '') <> '' then jsonb_build_array(app.sha(v_words[1])) end,
    'ln', case when array_length(v_words, 1) > 1 then jsonb_build_array(app.sha(v_words[array_length(v_words, 1)])) end,
    'ct', case when coalesce(v_city, '') <> '' then jsonb_build_array(app.sha(v_city)) end,
    'country', jsonb_build_array(app.sha('in')),
    'client_ip_address', nullif(p_source->>'ip', ''),
    'client_user_agent', nullif(p_source->>'ua', ''),
    'fbp', case when coalesce(p_source->>'fbp', '') ~ '^fb\.[0-9]\.[0-9]+\.[0-9]+$' then p_source->>'fbp' end,
    'fbc', case when coalesce(p_source->>'fbc', '') ~ '^fb\.[0-9]\.[0-9]+\.[A-Za-z0-9_-]+$' then p_source->>'fbc' end));
end $$;

-- Queue one event (only while the Conversions API is on; the same event never twice).
create or replace function app.meta_queue(p_studio uuid, p_name text, p_event_id text, p_time timestamptz, p_user jsonb,
                                          p_custom jsonb, p_url text, p_booking uuid default null)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare m jsonb := app.meta_settings(p_studio);
begin
  if not coalesce((m->>'capi')::boolean, false) or nullif(m->>'dataset_id', '') is null then return; end if;
  insert into public.meta_events (studio_id, event_name, event_id, booking_id, payload)
  values (p_studio, p_name, p_event_id, p_booking, jsonb_strip_nulls(jsonb_build_object(
    'event_name', p_name, 'event_time', extract(epoch from coalesce(p_time, now()))::bigint, 'event_id', p_event_id,
    'action_source', 'website', 'event_source_url', p_url, 'user_data', p_user, 'custom_data', p_custom)))
  on conflict (studio_id, event_id) do nothing;
exception when others then
  raise warning 'Meta event % not queued: %', p_event_id, sqlerrm;   -- never stop a booking over ads measurement
end $$;

-- The booking's source keeps Meta's browser and click IDs from the website (no other change).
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
    'landing', left(nullif(regexp_replace(trim(p->>'landing'), '[^A-Za-z0-9/._-]', '', 'g'), ''), 80),
    -- Meta's browser and click IDs, for the Conversions API (part 28).
    'fbp', case when coalesce(p->>'fbp', '') ~ '^fb\.[0-9]\.[0-9]{10,16}\.[0-9]{1,24}$' then p->>'fbp' end,
    'fbc', case when coalesce(p->>'fbc', '') ~ '^fb\.[0-9]\.[0-9]{10,16}\.[A-Za-z0-9_-]{10,255}$' then p->>'fbc' end)), '{}'::jsonb) end;
$$;

-- Bookings: the visitor's IP and browser kept with the booking's source; checkout, request and purchase events.
create or replace function app.booking_client()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.source := coalesce(new.source, '{}'::jsonb) || app.request_client();
  return new;
exception when others then return new;
end $$;
drop trigger if exists online_bookings_client on public.online_bookings;
create trigger online_bookings_client before insert on public.online_bookings for each row execute function app.booking_client();

create or replace function app.booking_meta()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_site text := app.app_links(new.studio_id)->>'site'; v_url text; v_custom jsonb; v_user jsonb;
begin
  v_url := v_site || case when coalesce(new.page, '') ~ '^/[A-Za-z0-9/_-]{0,80}$' then new.page else '/book' end;
  v_custom := jsonb_build_object('currency', 'INR', 'value', new.amount, 'content_name', new.program_name || ' · ' || new.term_label,
    'content_ids', jsonb_build_array(new.program || '-' || new.term), 'content_type', 'product', 'content_category', new.program, 'num_items', 1);
  v_user := app.meta_user(new.studio_id, new.name, new.phone, new.email, coalesce(new.source, '{}'::jsonb));
  if tg_op = 'INSERT' then
    if new.status = 'held' then
      perform app.meta_queue(new.studio_id, 'InitiateCheckout', 'checkout-' || new.id, new.created_at, v_user, v_custom, v_url, new.id);
    elsif new.status = 'requested' then
      perform app.meta_queue(new.studio_id, 'Schedule', 'schedule-' || new.id, new.created_at, v_user, v_custom - 'value' - 'currency', v_url, new.id);
    end if;
  elsif new.status = 'paid' and old.status is distinct from 'paid' then
    perform app.meta_queue(new.studio_id, 'Purchase', 'purchase-' || new.id, coalesce(new.paid_at, now()), v_user,
      v_custom || jsonb_strip_nulls(jsonb_build_object('order_id', coalesce(new.receipt_no, new.id::text))), v_url, new.id);
  end if;
  return null;
exception when others then
  return null;
end $$;
drop trigger if exists online_bookings_meta on public.online_bookings;
create trigger online_bookings_meta after insert or update of status on public.online_bookings for each row execute function app.booking_meta();

create or replace function app.site_lead_meta()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.meta_queue(new.studio_id, 'Lead', 'lead-' || new.id, new.created_at,
    app.meta_user(new.studio_id, new.name, new.phone, null, app.request_client()),
    jsonb_strip_nulls(jsonb_build_object('content_name', nullif(new.interest, ''), 'content_category', 'enquiry')),
    (app.app_links(new.studio_id)->>'site') || case when coalesce(new.page, '') ~ '^/[A-Za-z0-9/_-]{0,80}$' then new.page else '/' end);
  return null;
exception when others then
  return null;
end $$;
drop trigger if exists site_leads_meta on public.site_leads;
create trigger site_leads_meta after insert on public.site_leads for each row execute function app.site_lead_meta();

-- Sending ------------------------------------------------------------------------------------------------------------
create or replace function app.meta_post(p_studio uuid, p_data jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m jsonb := app.meta_settings(p_studio); v_token text; r jsonb; j jsonb;
begin
  select value into v_token from public.studio_secrets where studio_id = p_studio and key = 'meta_capi_token';
  if v_token is null or nullif(m->>'dataset_id', '') is null then
    return jsonb_build_object('ok', false, 'error', 'Save the dataset ID and the access token first');
  end if;
  r := app.wa_http(p_studio, 'POST', 'https://graph.facebook.com/' || (m->>'version') || '/' || (m->>'dataset_id') || '/events?access_token=' || v_token,
         '{}'::jsonb, 'application/json',
         jsonb_strip_nulls(jsonb_build_object('data', p_data, 'test_event_code', nullif(m->>'test_code', '')))::text, 15000);
  j := app.try_json(r->>'body');
  if (r->>'status')::int = 200 and j ? 'events_received' then
    return jsonb_build_object('ok', true, 'received', (j->>'events_received')::int, 'trace', j->>'fbtrace_id');
  end if;
  return jsonb_build_object('ok', false, 'status', (r->>'status')::int,
    'error', left(coalesce(j->'error'->>'error_user_msg', j->'error'->>'message', nullif(r->>'body', ''), 'No answer from Meta'), 300));
exception when others then
  return jsonb_build_object('ok', false, 'error', left(sqlerrm, 300));
end $$;
revoke all on function app.meta_post(uuid, jsonb) from public, anon, authenticated;

create or replace function app.run_meta_events()
returns int language plpgsql volatile security definer set search_path = '' as $$
declare s record; v_ids bigint[]; v_data jsonb; r jsonb; v_sent int := 0;
begin
  -- Too old for Meta, and the record kept for 90 days.
  update public.meta_events set status = 'skipped', result = 'Older than 7 days: Meta no longer takes it'
  where status = 'queued' and created_at < now() - interval '7 days';
  delete from public.meta_events where created_at < now() - interval '90 days';
  for s in select distinct e.studio_id from public.meta_events e where e.status = 'queued' loop
    if not coalesce((app.meta_settings(s.studio_id)->>'capi')::boolean, false)
       or not exists (select 1 from public.studio_secrets where studio_id = s.studio_id and key = 'meta_capi_token') then
      continue;
    end if;
    select array_agg(id order by id), jsonb_agg(payload order by id) into v_ids, v_data
    from (select id, payload from public.meta_events where studio_id = s.studio_id and status = 'queued' order by id limit 200) x;
    r := app.meta_post(s.studio_id, v_data);
    if coalesce((r->>'ok')::boolean, false) then
      update public.meta_events set status = 'sent', sent_at = now(), tries = tries + 1, result = 'Received by Meta'
      where id = any (v_ids);
      v_sent := v_sent + coalesce(array_length(v_ids, 1), 0);
    else
      update public.meta_events set tries = tries + 1, result = r->>'error',
        status = case when tries + 1 >= 5 then 'failed' else 'queued' end
      where id = any (v_ids);
    end if;
  end loop;
  return v_sent;
end $$;
revoke all on function app.run_meta_events() from public, anon, authenticated;

-- The dashboard ---------------------------------------------------------------------------------------------------------
create or replace function public.meta_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see Meta ads settings'; end if;
  return jsonb_build_object(
    'settings', app.meta_settings(p_studio),
    'token_saved_at', (select updated_at from public.studio_secrets where studio_id = p_studio and key = 'meta_capi_token'),
    'counts', (select jsonb_build_object(
        'queued', count(*) filter (where status = 'queued'), 'sent', count(*) filter (where status = 'sent' and created_at > now() - interval '30 days'),
        'failed', count(*) filter (where status = 'failed' and created_at > now() - interval '30 days'))
      from public.meta_events where studio_id = p_studio),
    'recent', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'event', e.event_name, 'at', e.created_at, 'status', e.status,
        'result', e.result, 'value', e.payload->'custom_data'->'value', 'what', e.payload->'custom_data'->>'content_name') order by e.id desc), '[]'::jsonb)
      from (select * from public.meta_events where studio_id = p_studio order by id desc limit 15) e));
end $$;
revoke all on function public.meta_admin(uuid) from public, anon;
grant execute on function public.meta_admin(uuid) to authenticated;

create or replace function public.save_meta_settings(p_studio uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_id text := nullif(regexp_replace(coalesce(p->>'dataset_id', ''), '\s', '', 'g'), '');
  v_code text := nullif(upper(trim(coalesce(p->>'test_code', ''))), ''); v_ver text := coalesce(nullif(trim(p->>'version'), ''), 'v25.0');
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change Meta ads settings'; end if;
  if v_id is not null and v_id !~ '^[0-9]{6,20}$' then raise exception 'The dataset ID is the number in Events Manager (Data sources › your dataset), like 1841105727172656'; end if;
  if v_code is not null and v_code !~ '^[A-Z0-9]{3,30}$' then raise exception 'The test event code is the code in Events Manager › Test events, like TEST12345'; end if;
  if v_ver !~ '^v[0-9]{2}\.0$' then raise exception 'The API version looks like v25.0'; end if;
  if coalesce((p->>'capi')::boolean, false) and v_id is null then
    raise exception 'Add the dataset ID first';
  end if;
  update public.studios set settings = coalesce(settings, '{}'::jsonb) || jsonb_build_object('meta', jsonb_build_object(
    'dataset_id', v_id, 'capi', coalesce((p->>'capi')::boolean, false),
    'test_code', v_code, 'version', v_ver))
  where id = p_studio;
end $$;
revoke all on function public.save_meta_settings(uuid, jsonb) from public, anon;
grant execute on function public.save_meta_settings(uuid, jsonb) to authenticated;

-- "Send a test event": one PageView now, with the test event code when one is saved (Events Manager › Test events).
create or replace function public.meta_test(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb := app.request_client();
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can test Meta ads'; end if;
  return app.meta_post(p_studio, jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
    'event_name', 'PageView', 'event_time', extract(epoch from now())::bigint, 'event_id', 'test-' || extract(epoch from now())::bigint,
    'action_source', 'website', 'event_source_url', app.app_links(p_studio)->>'site',
    'user_data', jsonb_strip_nulls(jsonb_build_object('client_ip_address', c->>'ip', 'client_user_agent', c->>'ua',
                                                      'external_id', jsonb_build_array(app.sha('dashboard-test'))))))))
    || jsonb_build_object('test_code', nullif(app.meta_settings(p_studio)->>'test_code', ''));
end $$;
revoke all on function public.meta_test(uuid) from public, anon;
grant execute on function public.meta_test(uuid) to authenticated;

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-meta-events';
      perform cron.schedule('shaan-meta-events', '* * * * *', 'select app.run_meta_events()');
    exception when others then
      raise notice 'Meta events not scheduled (%). Turn on pg_cron in Supabase › Database › Extensions, then run this file again.', sqlerrm;
    end;
  end if;
end $$;
