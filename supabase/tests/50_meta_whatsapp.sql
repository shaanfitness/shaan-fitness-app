-- Database tests: part 47 (Meta's official WhatsApp with approved templates). Runs after 49. Meta itself is stood in
-- for by a stub of app.wa_http that keeps what would be sent; the real one is put back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000061_meta_whatsapp.sql
create temp table t_w (k text primary key, v text);
create temp table t_calls (n serial, method text, url text, body text);
grant all on t_w, t_calls to anon, authenticated;
grant usage on sequence t_calls_n_seq to anon, authenticated;
create or replace function app.wa_http(p_studio uuid, p_method text, p_url text, p_headers jsonb, p_type text, p_body text, p_timeout_ms int default 15000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into pg_temp.t_calls (method, url, body) values (p_method, p_url, p_body);
  if p_method = 'GET' then
    return jsonb_build_object('status', 200, 'body', '{"data": [{"name": "sf_receipt_v1", "status": "APPROVED", "category": "UTILITY", "language": "en", "id": "9"},
      {"name": "someone_elses", "status": "APPROVED", "language": "en", "id": "8"}]}');
  elsif p_url like '%/message_templates' then
    return jsonb_build_object('status', 200, 'body', jsonb_build_object('id', '1', 'status', 'PENDING', 'category', (p_body::jsonb)->>'category')::text);
  end if;
  return jsonb_build_object('status', 200, 'body', '{"messages": [{"id": "wamid.TEST"}]}');
end $$;

update public.studios set settings = jsonb_set(settings, '{whatsapp}', coalesce(settings->'whatsapp', '{}') || '{"provider": "cloud_api", "instance_id": "1234567890", "waba_id": null}')
where id = :studio;
insert into public.studio_secrets (studio_id, key, value) values (:studio, 'whatsapp_token', 'EAAtest') on conflict (studio_id, key) do update set value = excluded.value;
delete from app.wa_templates where studio_id = :studio;
insert into t_w select 'mid', m.id::text from public.members m where m.phone = '9703188981';

-- Which template each message goes as -------------------------------------------------------------------------------------
create function pg_temp.msg(p_body text, p_key text, p_member boolean default false) returns public.messages language sql as $$
  select jsonb_populate_record(null::public.messages, jsonb_build_object('id', gen_random_uuid(), 'studio_id', '00000000-0000-4000-8000-000000000001',
    'channel', 'whatsapp', 'member_id', case when p_member then (select v from pg_temp.t_w where k = 'mid') end, 'to_name', 'Anitha', 'to_address', '919703188981',
    'body', p_body, 'source', 'session', 'status', 'queued', 'attempts', 0, 'send_after', now(), 'created_at', now(), 'dedupe_key', p_key)) $$;
select test.eq(app.wa_template_for(pg_temp.msg(E'Hi Anitha, welcome to Shaan Fitness.\n\nPayment received: Rs. 999 for Day Club (1 month).\nStarts Mon 14 Dec 2026, 11:30 AM.\nReceipt SFG-R/00045/25-26: https://www.shaanfitness.com/booking/receipt/tok1\n\nApp: x\nWe will call you.', 'bill:x')),
  '{"name": "sf_receipt_v1", "params": ["Anitha", "999", "Day Club (1 month)", "Mon 14 Dec 2026, 11:30 AM", "SFG-R/00045/25-26", "https://www.shaanfitness.com/booking/receipt/tok1"]}'::jsonb,
  'a receipt: amount, plan, start, receipt number and link');
select test.eq(app.wa_template_for(pg_temp.msg('Hi Anitha, your session today starts at 11:30 AM (in about 30 minutes). Scan the door QR between 11:15 and 11:45 AM. See you soon!', 'start:x:2026-12-10'))->'params',
  '["Anitha", "11:30 AM", "Scan the door QR between 11:15 and 11:45 AM."]', 'the start reminder');
select test.eq(app.wa_template_for(pg_temp.msg('Hi Anitha, your session ends at 1:00 PM (in about 10 minutes). Time to finish.', 'session:x'))->'params',
  '["Anitha", "1:00 PM", "10"]', 'the end reminder');
select test.eq(app.wa_template_for(pg_temp.msg('Hi Anitha, your start time at Shaan Fitness is now 10:00 AM (it was 11:30 AM). Your reminders and the door QR follow your new time.', 'time-move:x'))->'params',
  '["Anitha", "10:00 AM (it was 11:30 AM)"]', 'a new start time');
select test.eq(app.wa_template_for(pg_temp.msg('Hi Anitha, here is your Shaan Fitness app link. It works once, for 3 days: https://www.shaanfitness.com/set-password/abcDEF123', 'pwlink:x'))->'params'->>1,
  'https://www.shaanfitness.com/set-password/abcDEF123', 'the app link');
select test.eq(app.wa_template_for(pg_temp.msg(E'Hi Anitha, here is the plan our consultation picked for you at Shaan Fitness:\n\nAdvanced Training: coached group.\n\nSee the live times and prices and book your seat: https://www.shaanfitness.com/book?plan=advanced\nQuestions?', 'plan:x:20261209'))->'params',
  '["Anitha", "Advanced Training: coached group", "https://www.shaanfitness.com/book?plan=advanced"]', 'the plan the consultation picked');
select test.eq(app.wa_template_for(pg_temp.msg('anything', 'absent:x:2026-12-01:7'))->>'name', 'sf_miss_you_long_v1', 'we miss you, 7 days');
select test.eq(app.wa_template_for(pg_temp.msg('Happy birthday!', 'birthday:x')) is null, true, 'a birthday wish goes as plain text');
select test.eq(app.wa_param(E'Line one\n\nline   two\t!'), 'Line one line two !', 'variables are one line');

-- Not approved yet: the message waits (nothing is sent to Meta); a code doesn't wait --------------------------------------------
select test.eq((app.deliver_whatsapp(pg_temp.msg('Hi Anitha, your session ends at 1:00 PM (in about 10 minutes).', 'session:x'))->>'wait')::boolean, true,
  'waits for Meta''s approval');
select test.eq((select count(*) from t_calls)::int, 0, 'without calling Meta');
select test.eq(app.wa_template_for(pg_temp.msg('482913 is your Shaan Fitness code. It works for 10 minutes.', null, false)), '{"name": "sf_code_v1", "code": "482913"}',
  'a code goes as the code template');
select test.eq((select (r->>'wait')::boolean is false and app.provider_fault(r->>'error')
                from (select app.deliver_whatsapp(pg_temp.msg('482913 is your Shaan Fitness code.', null, false)) as r) x), true,
  'a code isn''t sent before approval, and counts as the gym''s side not ready (the client goes on)');

-- The owner sends the templates to Meta ---------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails(format($$select public.wa_templates_create(%L)$$, :studio), 'Business Account ID', 'the account ID is needed first');
reset role;
update public.studios set settings = jsonb_set(settings, '{whatsapp,waba_id}', '"5550001"') where id = :studio;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_w select 'created', public.wa_templates_create(:studio)::text;
select test.eq(((select v::jsonb from t_w where k = 'created')->>'sent')::int, 10, 'ten sent for review (the receipt one Meta already has, approved)');
select test.eq((select string_agg(x->>'status', ',' order by x->>'name') from jsonb_array_elements((select v::jsonb from t_w where k = 'created')->'templates') x
                where x->>'name' in ('sf_receipt_v1', 'sf_code_v1')), 'PENDING,APPROVED', 'statuses as Meta gave them');
reset role;
select test.eq((select body::jsonb->>'category' || '|' || (body::jsonb#>>'{components,2,buttons,0,otp_type}') from t_calls where body like '%sf_code_v1%'),
  'AUTHENTICATION|COPY_CODE', 'the code template has a Copy code button');
select test.eq((select count(*) from app.wa_templates where studio_id = :studio and name = 'someone_elses')::int, 0, 'other templates in the account are left alone');

-- Approved: the receipt goes as its template ---------------------------------------------------------------------------------------
delete from t_calls;
select test.eq((app.deliver_whatsapp(pg_temp.msg(E'Hi Anitha, welcome to Shaan Fitness.\n\nPayment received: Rs. 999 for Day Club (1 month).\nStarts Mon 14 Dec 2026, 11:30 AM.\nReceipt R1: https://www.shaanfitness.com/booking/receipt/tok1\n\nBye', 'bill:x'))->>'id'),
  'wamid.TEST', 'sent');
select test.eq((select body::jsonb#>>'{template,name}' || '|' || (body::jsonb#>>'{template,components,0,parameters,1,text}') || '|' || (body::jsonb->>'to') from t_calls),
  'sf_receipt_v1|999|919703188981', 'as the receipt template, with its values');
select test.eq((select url from t_calls), 'https://graph.facebook.com/v25.0/1234567890/messages', 'to the gym''s phone number on Meta');
delete from t_calls;
select app.deliver_whatsapp(pg_temp.msg('Happy birthday, Anitha!', 'birthday:x'));
select test.eq((select body::jsonb->>'type' from t_calls), 'text', 'a message without a template goes as text');

-- Put things back --------------------------------------------------------------------------------------------------------------------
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
update public.studios set settings = jsonb_set(settings, '{whatsapp}', coalesce(settings->'whatsapp', '{}') || '{"provider": "none", "instance_id": null, "waba_id": null}')
where id = :studio;
delete from public.studio_secrets where studio_id = :studio and key = 'whatsapp_token';
delete from app.wa_templates where studio_id = :studio;
select set_config('request.jwt.claim.sub', '', false);
