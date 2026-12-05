-- Shaan Fitness · part 28b (5 Dec 2026): "Send a test event" is recorded like every other event, so the Meta ads card
-- shows it in its list and its counts, with Meta's answer (before, the test was sent but never shown there).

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
