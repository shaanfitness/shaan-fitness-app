-- Database tests: RFID cards on the eSSL device (part 27). Runs after 31.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set s9 '''00000000-0000-4000-8000-0000000001a0'''
\set own '''00000000-0000-4000-8000-0000000001a1'''
\set dev '''00000000-0000-4000-8000-0000000001a2'''
\set ana '''00000000-0000-4000-8000-0000000001b1'''
\set bala '''00000000-0000-4000-8000-0000000001b2'''
\set chitra '''00000000-0000-4000-8000-0000000001b3'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests put back older device functions: this part's versions again.
\ir ../migrations/20261205000040_rfid_cards.sql

insert into public.studios (id, name, slug) values (:s9, 'Card Branch', 'card-branch');
insert into auth.users (id) values ('10000000-0000-4000-8000-0000000001a1');
insert into public.staff (id, studio_id, user_id, role, first_name, access_type, phone) values
  (:own, :s9, '10000000-0000-4000-8000-0000000001a1', 'owner', 'Sabir', 'owner', '+91 90000 00091');
insert into public.members (id, studio_id, kind, first_name, last_name, phone, added_by) values
  (:ana, :s9, 'member', 'Ana', 'K', '+91 90000 09101', :own),
  (:bala, :s9, 'member', 'Bala', 'S', '+91 90000 09102', :own),
  (:chitra, :s9, 'member', 'Chitra', 'R', '+91 90000 09103', :own);
insert into public.services (id, studio_id, name, sort) values ('00000000-0000-4000-8000-0000000001c1', :s9, 'Gym', 1);
insert into public.plans (id, studio_id, name, kind, tenure_value, tenure_unit, price, service_ids) values
  ('00000000-0000-4000-8000-0000000001d1', :s9, '1 Month', 'gym', 30, 'days', 1500, array['00000000-0000-4000-8000-0000000001c1']::uuid[]);
select app.today(:s9) as t \gset
-- Ana and Bala are active; Chitra's plan ended.
insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, selling_price) values
  (:s9, :ana, '00000000-0000-4000-8000-0000000001d1', 'gym', :'t'::date - 5, :'t'::date - 5, :'t'::date + 24, 1500),
  (:s9, :bala, '00000000-0000-4000-8000-0000000001d1', 'gym', :'t'::date - 5, :'t'::date - 5, :'t'::date + 24, 1500),
  (:s9, :chitra, '00000000-0000-4000-8000-0000000001d1', 'gym', :'t'::date - 40, :'t'::date - 40, :'t'::date - 11, 1500);
insert into public.biometric_devices (id, studio_id, serial, name, created_at, expiry_rule) values (:dev, :s9, 'CUBCARD0001', 'Front door', now() - interval '2 days', true);
select public.device_hello('CUBCARD0001', '{"pushver": "2.4.1"}') is not null as hello \gset

select test.eq(app.card_no(' 0012,3456 '), '123456', 'card numbers: digits, no leading zeros');
select test.eq(app.card_no('0000'), null::text, 'all zeros is no card');

-- The desk gives Ana a card with Add User: it's kept on her profile and sent to the device.
insert into public.device_commands (studio_id, device_id, member_id, command, method, biometric_code, rfid)
values (:s9, :dev, :ana, 'add', 'rfid', '9000009101', '0004567890');
select test.eq((select rfid from public.members where id = :ana), '4567890', 'the card is kept on the client');
select public.device_poll('CUBCARD0001', '{}') as poll \gset
select test.eq(:'poll' like E'%DATA UPDATE USERINFO PIN=9000009101\tName=Ana K\t%Card=4567890\t%', true, 'the device gets the card');

-- The same card for Bala is refused.
do $$
declare v_err text;
begin
  insert into public.device_commands (studio_id, device_id, member_id, command, method, biometric_code, rfid)
  values ('00000000-0000-4000-8000-0000000001a0', '00000000-0000-4000-8000-0000000001a2', '00000000-0000-4000-8000-0000000001b2', 'add', 'rfid', '9000009102', '4567890');
  raise exception 'should have been refused';
exception when others then
  get stacked diagnostics v_err = message_text;
  if v_err not like 'Card 4567890 is already given to Ana K%' then raise exception 'wrong error: %', v_err; end if;
end $$;
select test.eq((select rfid from public.members where id = :bala), null::text, 'Bala has no card');

-- A card swiped in at the device for Chitra comes to her profile; Bala's card moves to Ana's old one (the device is right).
select test.eq(public.device_upload('CUBCARD0001', 'OPERLOG',
  E'USER PIN=9000009103\tName=Chitra R\tPri=0\tPasswd=\tCard=0009988776\tGrp=1\tTZ=0000000000000000\n' ||
  E'USER PIN=9000009102\tName=Bala S\tPri=0\tPasswd=\tCard=4567890\tGrp=1\tTZ=0000000000000000\n', '90'), 'OK: 2', 'users with cards from the device');
select test.eq((select rfid from public.members where id = :chitra), '9988776', 'the device''s card is on Chitra''s profile');
select test.eq((select rfid from public.members where id = :bala), '4567890', 'the device gave Ana''s card to Bala …');
select test.eq((select rfid from public.members where id = :ana), null::text, '… so it''s off Ana''s profile');

-- A card punch checks in like a fingerprint and says how.
select test.eq(public.device_upload('CUBCARD0001', 'ATTLOG',
  '9000009102' || E'\t' || :'t' || E' 07:00:00\t0\t4\t0\t0\t0\n' ||
  '9000009101' || E'\t' || :'t' || E' 07:02:00\t0\t1\t0\t0\t0\n', '91'), 'OK: 2', 'two punches');
select test.eq((select method from public.device_punch_list where pin = '9000009102' and studio_id = :s9), 'card', 'Bala punched with the card');
select test.eq((select method from public.device_punch_list where pin = '9000009101' and studio_id = :s9), 'finger', 'Ana with a finger');
select test.eq((select result from public.device_punch_list where pin = '9000009102' and studio_id = :s9), 'check_in', 'and Bala is checked in');

-- Chitra (card only, plan ended, came this month) is blocked in the morning, and can come back with her card.
insert into public.attendance (studio_id, member_id, date, check_in, source, status) values (:s9, :chitra, :'t', now() - interval '1 hour', 'biometric', 'present');
select test.eq(app.device_access_check(:s9), 1, 'a card-only member whose plan ended is blocked');
select public.device_poll('CUBCARD0001', '{}') as poll2 \gset
select test.eq(:'poll2' like E'%DATA DELETE USERINFO PIN=9000009103%', true, 'the device removes her');
select test.eq((select summary->>'with_cards' from (select jsonb_array_elements(public.device_summary(:s9)) as summary) x), '2',
  'the device reported 2 people with cards (Bala and Chitra)');

-- Taking the card off a profile takes it off the device at the next Re-Add.
update public.members set rfid = null where id = :bala;
insert into public.device_commands (studio_id, device_id, member_id, command, method, biometric_code) values (:s9, :dev, :bala, 're_add', 'finger', '9000009102');
select public.device_poll('CUBCARD0001', '{}') as poll3 \gset
select test.eq(:'poll3' like E'%DATA UPDATE USERINFO PIN=9000009102\tName=Bala S\t%Card=\t%', true, 'Bala''s re-add carries no card');
-- Without a new card the client's own card goes again.
insert into public.device_commands (studio_id, device_id, member_id, command, method, biometric_code) values (:s9, :dev, :chitra, 'unblock', 'finger', '9000009103');
select public.device_poll('CUBCARD0001', '{}') as poll4 \gset
select test.eq(:'poll4' like E'%PIN=9000009103\tName=Chitra R\t%Card=9988776\t%', true, 'Chitra comes back with her card');
select 'part 27 rfid cards: ok';
