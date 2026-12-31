-- Rollback for part 93: back to part 28's meta_queue and booking_meta, and part 28b's meta_test.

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

create or replace function public.meta_test(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb := app.request_client(); v_id text := 'test-' || extract(epoch from clock_timestamp())::bigint; e jsonb; r jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can test Meta ads'; end if;
  e := jsonb_strip_nulls(jsonb_build_object(
    'event_name', 'PageView', 'event_time', extract(epoch from now())::bigint, 'event_id', v_id,
    'action_source', 'website', 'event_source_url', app.app_links(p_studio)->>'site',
    'user_data', jsonb_strip_nulls(jsonb_build_object('client_ip_address', c->>'ip', 'client_user_agent', c->>'ua',
                                                      'external_id', jsonb_build_array(app.sha('dashboard-test')))),
    'custom_data', jsonb_build_object('content_name', 'Test from the dashboard')));
  r := app.meta_post(p_studio, jsonb_build_array(e));
  insert into public.meta_events (studio_id, event_name, event_id, payload, status, tries, result, sent_at)
  values (p_studio, 'PageView', v_id, e, case when coalesce((r->>'ok')::boolean, false) then 'sent' else 'failed' end, 1,
          case when coalesce((r->>'ok')::boolean, false) then 'Received by Meta (test)' else r->>'error' end,
          case when coalesce((r->>'ok')::boolean, false) then now() end)
  on conflict (studio_id, event_id) do nothing;
  return r || jsonb_build_object('test_code', nullif(app.meta_settings(p_studio)->>'test_code', ''));
end $$;
revoke all on function public.meta_test(uuid) from public, anon;
grant execute on function public.meta_test(uuid) to authenticated;

