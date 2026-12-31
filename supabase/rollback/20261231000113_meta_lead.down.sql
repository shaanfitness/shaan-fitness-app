-- Rollback for part 94: part 91's booking_start_lead and part 93's meta_test.

create or replace function public.booking_start_lead(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'studio'); v_name text; v_digits text; v_phone text; m public.members;
  v_first text; v_last text; v_source jsonb := app.clean_source(p->'source'); v_from text;
begin
  if coalesce(p->>'website', '') <> '' then return jsonb_build_object('ok', true); end if;   -- robots
  if v_studio is null then raise exception 'Please call or WhatsApp us.'; end if;
  -- Only letters and spaces: the name may go into a message sent from the studio's number.
  v_name := left(trim(regexp_replace(regexp_replace(trim(coalesce(p->>'name', '')), '[^[:alpha:] .]', '', 'g'), '\s+', ' ', 'g')), 40);
  if length(regexp_replace(v_name, '[^[:alpha:]]', '', 'g')) < 2 then raise exception 'Enter your name.'; end if;
  v_digits := coalesce(app.digits(p->>'phone'), '');
  v_phone := case when length(v_digits) = 10 then v_digits
                  when length(v_digits) = 12 and left(v_digits, 2) = '91' then right(v_digits, 10)
                  when length(v_digits) = 11 and left(v_digits, 1) = '0' then right(v_digits, 10) end;
  if v_phone is null or v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
  if (select count(*) from public.booking_events where event = 'lead' and created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('ok', true);   -- a flood: the lead isn't kept, the visitor goes on
  end if;

  select x.* into m from public.members x
  where x.studio_id = v_studio and x.deleted_at is null and app.same_phone(x.phone, v_phone)
  order by (x.kind = 'member') desc, x.created_at desc limit 1;
  if m.id is null then
    v_first := split_part(v_name, ' ', 1);
    v_last := left(nullif(trim(substr(v_name, length(v_first) + 1)), ''), 60);
    insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, notes)
    values (v_studio, 'enquiry', v_first, v_last, v_phone, 'Website', app.today(v_studio), 'Started the coaching questions on the website.')
    returning * into m;
  end if;
  perform app.credit_partner(m.id, v_source);   -- part 88: a partner's link makes them the partner's referral
  v_from := app.source_name(v_source);
  -- One follow-up and one alert while it's open: call them if they don't finish or book (their plan replaces it).
  if not exists (select 1 from public.follow_ups f where f.member_id = m.id and f.status = 'open' and f.source = 'system'
                   and f.notes like 'Started the coaching questions%') then
    insert into public.follow_ups (studio_id, member_id, type, due_at, status, contact_type, notes, source)
    values (v_studio, m.id, 'Enquiry', now() + interval '2 hours', 'open', 'Phone',
      'Started the coaching questions on the website as ' || v_name || case when m.kind = 'member' then ' (already a client)' else '' end || '.'
      || coalesce(' Came from: ' || v_from || '.', '') || ' If they haven''t finished the questions or booked, call them.', 'system')
    on conflict do nothing;
    perform app.add_alert(v_studio, 'lead', m.id, v_name || ' started the coaching questions',
      'Name and WhatsApp number left at the start of the website''s coaching questions' || coalesce(' (came from ' || v_from || ')', '') || '.',
      '/clients/' || m.id, null);
  end if;
  perform app.track_event(v_studio, p->>'session', 'lead', null, null, v_source);
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.booking_start_lead(jsonb) from public;
grant execute on function public.booking_start_lead(jsonb) to anon, authenticated;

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
