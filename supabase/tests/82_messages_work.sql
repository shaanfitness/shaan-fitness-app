-- Database tests: the messages work (part 80): the receipt link on a bill, which messages this app sends, sending by
-- hand when WhatsApp can't, YDL codes on the team. Its own branch; everything is removed at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set s8 '''00000000-0000-4000-8000-000000008200'''
\set owner8 '''00000000-0000-4000-8000-000000008201'''
\set desk8 '''00000000-0000-4000-8000-000000008202'''
\set coach8 '''00000000-0000-4000-8000-000000008203'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000096_messages_work.sql
\ir ../migrations/20261222000096_messages_work.sql

insert into public.studios (id, name, slug, mobile) values (:s8, 'Part 80 Branch', 'part-80-branch', '9000008200');
insert into auth.users (id) values ('10000000-0000-4000-8000-000000008201'), ('10000000-0000-4000-8000-000000008202'), ('10000000-0000-4000-8000-000000008203');
insert into public.staff (id, studio_id, user_id, role, first_name, access_type, staff_code) values
  (:owner8, :s8, '10000000-0000-4000-8000-000000008201', 'owner', 'Owner', 'owner', null),
  (:desk8, :s8, '10000000-0000-4000-8000-000000008202', 'front_desk', 'Desk', 'front_desk_exec', 'YDL-4973706'),
  (:coach8, :s8, '10000000-0000-4000-8000-000000008203', 'coach', 'Coach', null, 'SFT-31345');
insert into public.plans (id, studio_id, name, kind, tenure_value, tenure_unit, price) values
  ('00000000-0000-4000-8000-0000000082d1', :s8, 'Gym 1 Month', 'gym', 1, 'months', 2000);
insert into public.members (id, studio_id, kind, first_name, last_name, phone, email, gender, member_code) values
  ('00000000-0000-4000-8000-0000000082f1', :s8, 'member', 'Sita', 'Rao', '9000008201', 'sita80@example.com', 'female', 'SF-370422154');

-- The default choice is "This app's messages".
select test.eq(app.whatsapp_setting(:s8, 'send_scope') #>> '{}', 'app', 'this app''s messages by default');
-- YDL codes are kept on the team.
\ir ../migrations/20261222000096_messages_work.sql
select test.eq((select string_agg(ydl_code, ',' order by ydl_code) from public.staff where studio_id = :s8), 'SFT-31345,YDL-4973706', 'staff and trainers keep their YDL code');

-- A bill: WhatsApp and email with the receipt link.
begin;
insert into public.subscriptions (id, studio_id, member_id, plan_id, kind, invoice_no, invoice_date, start_date, base_end_date, selling_price, bill_rep_id) values
  ('00000000-0000-4000-8000-0000000082c1', :s8, '00000000-0000-4000-8000-0000000082f1', '00000000-0000-4000-8000-0000000082d1', 'gym', 'P80/001', current_date, current_date, current_date + 30, 2000, :desk8);
insert into public.payments (studio_id, member_id, subscription_id, receipt_no, receipt_date, amount, mode) values
  (:s8, '00000000-0000-4000-8000-0000000082f1', '00000000-0000-4000-8000-0000000082c1', 'P80/R1', current_date, 1500, 'CASH');
commit;
select test.eq((select count(*) from public.bill_links where subscription_id = '00000000-0000-4000-8000-0000000082c1')::int, 1, 'the bill has a receipt link');
select test.eq((select string_agg(channel, ',' order by channel) from public.messages where member_id = '00000000-0000-4000-8000-0000000082f1' and source = 'bill'), 'email,whatsapp',
  'the bill message goes on WhatsApp and by email');
select test.eq((select body ~ ('Your receipt: https://[^ ]+/receipt/' || (select token from public.bill_links where subscription_id = '00000000-0000-4000-8000-0000000082c1'))
  from public.messages where member_id = '00000000-0000-4000-8000-0000000082f1' and source = 'bill' and channel = 'whatsapp'), true, 'the WhatsApp has the client''s own receipt link');
select test.eq((select html like '%/receipt/%See your receipt%' from public.messages where member_id = '00000000-0000-4000-8000-0000000082f1' and source = 'bill' and channel = 'email'), true,
  'the email has a button to the receipt');

-- Anyone with the link sees the bill, nothing more; a wrong or short token sees nothing.
create temp table t80 (k text primary key, v jsonb);
grant all on t80 to anon, authenticated;
select token as tok80 from public.bill_links where subscription_id = '00000000-0000-4000-8000-0000000082c1' \gset
select set_config('request.jwt.claim.sub', '', false);
set role anon;
insert into t80 select 'r', public.bill_receipt(:'tok80');
insert into t80 values ('bad', public.bill_receipt(repeat('a', 40))), ('short', public.bill_receipt('abc'));
reset role;
select test.eq((select v->'bill'->>'invoice_no' || '|' || (v->'bill'->>'member_name') || '|' || (v->'bill'->>'client_code') || '|' || (v->'bill'->>'plan_name')
  || '|' || (v->'bill'->>'paid_amount')::numeric || '|' || (v->'bill'->>'balance_amount')::numeric || '|' || (v->>'signed_by') from t80 where k = 'r'),
  'P80/001|Sita Rao|SF-370422154|Gym 1 Month|1500.00|500.00|Desk', 'the receipt shows the bill, what''s paid, the balance and who signed');
select test.eq((select jsonb_array_length(v->'receipts') || '|' || (v->'receipts'->0->>'receipt_no') from t80 where k = 'r'), '1|P80/R1', 'with its receipts');
select test.eq((select (v::text ~ '9000008201|sita80@') from t80 where k = 'r'), false, 'no phone or email of the client');
select test.eq((select count(*) from t80 where k in ('bad', 'short') and v is null)::int, 2, 'a wrong link shows nothing');
-- The desk can copy it; a client can't make one.
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000008202', false);
set role authenticated;
select test.eq(public.bill_link('00000000-0000-4000-8000-0000000082c1') like '%/receipt/%', true, 'the desk gets the same link');
reset role;
select test.eq((select count(*) from public.bill_links where subscription_id = '00000000-0000-4000-8000-0000000082c1')::int, 1, 'still one link');

-- Which messages this app sends.
update public.messages set status = 'queued', send_after = now() where studio_id = :s8;
insert into public.messages (studio_id, channel, member_id, to_address, body, source, dedupe_key) values
  (:s8, 'whatsapp', '00000000-0000-4000-8000-0000000082f1', '919000008201', 'Happy birthday', 'birthday', 'birthday:p80');
select app.run_message_sender(50);
select test.eq((select status from public.messages where dedupe_key = 'birthday:p80'), 'skipped', 'daily reminders stay with YDL by default');
select test.eq((select count(*) from public.messages where studio_id = :s8 and source = 'bill' and status = 'skipped')::int, 0, 'the bill message isn''t skipped');
update public.studios set settings = jsonb_set(settings, '{whatsapp}', coalesce(settings->'whatsapp', '{}') || '{"send_scope": "website"}') where id = :s8;
update public.messages set status = 'queued', error = null where studio_id = :s8 and source = 'bill';
select app.run_message_sender(50);
select test.eq((select count(*) from public.messages where studio_id = :s8 and source = 'bill' and status = 'skipped')::int, 2, '"Website messages only" leaves bills to YDL, as before');
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000008201', false);
set role authenticated;
select public.save_message_settings(:s8, 'whatsapp', '{"send_scope": "app"}');
select test.fails($$select public.save_message_settings('00000000-0000-4000-8000-000000008200', 'whatsapp', '{"send_scope": "nobody"}')$$, '%Choose which messages%', 'only the three choices');
reset role;
select test.eq(app.whatsapp_setting(:s8, 'send_scope') #>> '{}', 'app', 'the owner chooses this app''s messages');

-- By hand: WhatsApp refused for the gym's reason (Green API 466); the desk sends it from its own WhatsApp.
update public.messages set status = 'failed', error = 'Green API 466: quota exceeded', by_hand_at = null where studio_id = :s8 and source = 'bill' and channel = 'whatsapp';
insert into app.channel_faults (studio_id, channel, error) values (:s8, 'whatsapp', 'Green API 466: quota exceeded') on conflict (studio_id, channel) do update set last_at = now();
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000008202', false);
set role authenticated;
insert into t80 values ('h', public.messages_by_hand(:s8));
reset role;
select test.eq((select jsonb_array_length(v->'items') || '|' || (v->'items'->0->>'source') || '|' || (v->>'why' like '%Green API plan%') from t80 where k = 'h'), '1|bill|true',
  'the desk sees the bill message waiting, and why');
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000008203', false);
set role authenticated;
select test.fails($$select public.messages_by_hand('00000000-0000-4000-8000-000000008200')$$, '%Only the owner and front desk%', 'a coach can''t see the list');
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000008202', false);
select public.message_by_hand((select (v->'items'->0->>'id')::uuid from t80 where k = 'h'), 'sent');
reset role;
select test.eq((select status || '|' || (by_hand_by = :desk8)::text from public.messages where studio_id = :s8 and source = 'bill' and channel = 'whatsapp'), 'sent|true', 'marked sent by the desk');
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000008202', false);
set role authenticated;
select test.eq(jsonb_array_length(public.messages_by_hand(:s8)->'items'), 0, 'and it leaves the list');
reset role;

-- An import sends nothing.
select set_config('app.importing', 'on', false);
insert into public.subscriptions (id, studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, selling_price) values
  ('00000000-0000-4000-8000-0000000082c2', :s8, '00000000-0000-4000-8000-0000000082f1', '00000000-0000-4000-8000-0000000082d1', 'gym', current_date - 60, current_date - 60, current_date - 30, 2000);
select set_config('app.importing', '', false);
select test.eq((select count(*) from public.messages where dedupe_key = 'bill:00000000-0000-4000-8000-0000000082c2')::int, 0, 'an imported bill sends nothing');

-- Clean up.
delete from app.channel_faults where studio_id = :s8;
delete from public.messages where studio_id = :s8;
delete from public.payments where studio_id = :s8;
delete from public.subscriptions where studio_id = :s8;
delete from public.members where studio_id = :s8;
delete from public.plans where studio_id = :s8;
delete from public.staff where studio_id = :s8;
delete from public.studios where id = :s8;
delete from auth.users where id in ('10000000-0000-4000-8000-000000008201', '10000000-0000-4000-8000-000000008202', '10000000-0000-4000-8000-000000008203');
select 'messages work: ok';
