-- Shaan Fitness · part 93 (31 Dec 2026): Meta checkouts and purchases from the browser too, counted once.
--
-- * The website's pixel now sends InitiateCheckout when Razorpay opens and Purchase once the payment is confirmed, as
--   the database already does through the Conversions API. Both use the same event ID, so Meta counts each one once:
--   checkout-<first 32 of SHA-256 of the booking's receipt token> and purchase-<the same>. (The token itself is the
--   receipt link's key, so only its hash goes to Meta.) Bookings from before this part keep their old IDs.
-- * Events are kept even while sending to Meta is switched off or no access token is saved, so once it is, the last
--   7 days still reach Meta (Meta takes nothing older).
-- * "Send a test event": with a test event code set, it also sends a test checkout and purchase shaped like the last
--   paid online booking (value, INR, plan, order ID TEST-<receipt>). They show only in Events Manager › Test events
--   and never count for ads. Without a test code it sends the page view alone, as before.

create or replace function app.meta_queue(p_studio uuid, p_name text, p_event_id text, p_time timestamptz, p_user jsonb,
                                          p_custom jsonb, p_url text, p_booking uuid default null)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  -- Kept even while sending is off or no token is saved: once it is, the last 7 days still reach Meta.
  insert into public.meta_events (studio_id, event_name, event_id, booking_id, payload)
  values (p_studio, p_name, p_event_id, p_booking, jsonb_strip_nulls(jsonb_build_object(
    'event_name', p_name, 'event_time', extract(epoch from coalesce(p_time, now()))::bigint, 'event_id', p_event_id,
    'action_source', 'website', 'event_source_url', p_url, 'user_data', p_user, 'custom_data', p_custom)))
  on conflict (studio_id, event_id) do nothing;
exception when others then
  raise warning 'Meta event % not queued: %', p_event_id, sqlerrm;   -- never stop a booking over ads measurement
end $$;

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
      perform app.meta_queue(new.studio_id, 'InitiateCheckout', 'checkout-' || left(app.sha(new.token), 32), new.created_at, v_user, v_custom, v_url, new.id);
    elsif new.status = 'requested' then
      perform app.meta_queue(new.studio_id, 'Schedule', 'schedule-' || new.id, new.created_at, v_user, v_custom - 'value' - 'currency', v_url, new.id);
    end if;
  elsif new.status = 'paid' and old.status is distinct from 'paid' then
    perform app.meta_queue(new.studio_id, 'Purchase', 'purchase-' || left(app.sha(new.token), 32), coalesce(new.paid_at, now()), v_user,
      v_custom || jsonb_strip_nulls(jsonb_build_object('order_id', coalesce(new.receipt_no, new.id::text))), v_url, new.id);
  end if;
  return null;
exception when others then
  return null;
end $$;

create or replace function public.meta_test(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb := app.request_client(); v_at bigint := extract(epoch from clock_timestamp())::bigint;
        v_code text := nullif(app.meta_settings(p_studio)->>'test_code', ''); v_user jsonb; v_custom jsonb; v_url text;
        b record; v_events jsonb := '[]'::jsonb; e jsonb; r jsonb; ok boolean;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can test Meta ads'; end if;
  v_url := app.app_links(p_studio)->>'site';
  v_user := jsonb_strip_nulls(jsonb_build_object('client_ip_address', c->>'ip', 'client_user_agent', c->>'ua',
                                                 'external_id', jsonb_build_array(app.sha('dashboard-test'))));
  v_events := v_events || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
    'event_name', 'PageView', 'event_time', v_at, 'event_id', 'test-' || v_at, 'action_source', 'website', 'event_source_url', v_url,
    'user_data', v_user, 'custom_data', jsonb_build_object('content_name', 'Test from the dashboard'))));
  -- With a test event code only (they then show in Test events and never count for ads): a checkout and a purchase
  -- shaped like the last paid online booking, so the value, currency, plan and order ID can be checked in Events Manager.
  if v_code is not null then
    select ob.program, ob.term, ob.program_name, ob.term_label, ob.amount, ob.receipt_no into b
    from public.online_bookings ob where ob.studio_id = p_studio and ob.status = 'paid' order by ob.paid_at desc nulls last limit 1;
    v_custom := jsonb_build_object('currency', 'INR', 'value', coalesce(b.amount, 1499),
      'content_name', 'Test · ' || coalesce(b.program_name || ' · ' || b.term_label, 'Day Club · 1 month'),
      'content_ids', jsonb_build_array(coalesce(b.program || '-' || b.term, 'dayclub-m1')), 'content_type', 'product',
      'content_category', coalesce(b.program, 'dayclub'), 'num_items', 1);
    v_events := v_events
      || jsonb_build_array(jsonb_build_object('event_name', 'InitiateCheckout', 'event_time', v_at, 'event_id', 'test-checkout-' || v_at,
           'action_source', 'website', 'event_source_url', v_url || '/book', 'user_data', v_user, 'custom_data', v_custom))
      || jsonb_build_array(jsonb_build_object('event_name', 'Purchase', 'event_time', v_at, 'event_id', 'test-purchase-' || v_at,
           'action_source', 'website', 'event_source_url', v_url || '/book', 'user_data', v_user,
           'custom_data', v_custom || jsonb_build_object('order_id', 'TEST-' || coalesce(b.receipt_no, v_at::text))));
  end if;
  r := app.meta_post(p_studio, v_events);
  ok := coalesce((r->>'ok')::boolean, false);
  for e in select x from jsonb_array_elements(v_events) x loop
    insert into public.meta_events (studio_id, event_name, event_id, payload, status, tries, result, sent_at)
    values (p_studio, e->>'event_name', e->>'event_id', e, case when ok then 'sent' else 'failed' end, 1,
            case when ok then 'Received by Meta (test)' else r->>'error' end, case when ok then now() end)
    on conflict (studio_id, event_id) do nothing;
  end loop;
  return r || jsonb_build_object('test_code', v_code,
    'events', (select jsonb_agg(x->>'event_name') from jsonb_array_elements(v_events) x));
end $$;
revoke all on function public.meta_test(uuid) from public, anon;
grant execute on function public.meta_test(uuid) to authenticated;
