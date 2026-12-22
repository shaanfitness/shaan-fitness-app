-- Database tests: a client who lives outside India can give their details (part 81). Its own branch; removed at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set s9 '''00000000-0000-4000-8000-000000008300'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261222000097_details_anywhere.sql

select test.eq(app.any_phone('07700 900123', '+44'), '+447700900123', 'a UK number written with its 0');
select test.eq(app.any_phone('+44 7700 900123', '+91'), '+447700900123', 'a number typed with its own + code');
select test.eq(app.any_phone('447700900123', '+44'), '+447700900123', 'the code typed twice is taken once');
select test.eq(app.any_phone('98765 43210', '+91'), '9876543210', 'an Indian mobile stays 10 digits');
select test.eq(app.any_phone('+91 98765 43210', '+44'), '9876543210', 'an Indian mobile with +91, whatever the code chosen');
select test.eq(app.any_phone('555 123 4567', '+1'), '+15551234567', 'a US number');
select test.eq(app.any_phone('12', '+44') is null, true, 'too short is refused');
select test.eq(app.any_phone('12345', '+91') is null, true, 'not an Indian mobile is refused');
select test.eq(app.postcode_ok('SW1A 1AA', 'United Kingdom'), true, 'a UK postcode');
select test.eq(app.postcode_ok('533003', 'India'), true, 'an Indian PIN code');
select test.eq(app.postcode_ok('533003', null), true, 'no country means India');
select test.eq(app.postcode_ok('SW1A 1AA', 'India'), false, 'a postcode isn''t an Indian PIN');
select test.eq(app.postcode_ok('!!', 'United Kingdom'), false, 'nonsense isn''t a postcode');

insert into public.studios (id, name, slug, mobile) values (:s9, 'Part 81 Branch', 'part-81-branch', '9000008300');
insert into auth.users (id) values ('10000000-0000-4000-8000-000000008301'), ('10000000-0000-4000-8000-000000008302');
insert into public.plans (id, studio_id, name, kind, tenure_value, tenure_unit, price) values ('00000000-0000-4000-8000-0000000083d1', :s9, 'Online Coaching', 'pt', 1, 'months', 5000);
insert into public.members (id, studio_id, user_id, kind, first_name, last_name, phone, country_code, email) values
  ('00000000-0000-4000-8000-0000000083f1', :s9, '10000000-0000-4000-8000-000000008301', 'member', 'Arjun', 'Rao', '9000008301', '+91', 'arjun83@example.com');
insert into public.members (id, studio_id, user_id, kind, first_name, email, phone_withheld, app_only, app_country) values
  ('00000000-0000-4000-8000-0000000083f2', :s9, '10000000-0000-4000-8000-000000008302', 'member', 'Emma', 'emma83@example.com', true, true, 'GB');
select set_config('app.importing', 'on', false);
insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, selling_price) values
  (:s9, '00000000-0000-4000-8000-0000000083f1', '00000000-0000-4000-8000-0000000083d1', 'pt', current_date, current_date, current_date + 30, 5000),
  (:s9, '00000000-0000-4000-8000-0000000083f2', '00000000-0000-4000-8000-0000000083d1', 'pt', current_date, current_date, current_date + 30, 5000);
select set_config('app.importing', '', false);
update public.members set photo_url = '00000000-0000-4000-8000-000000008300/00000000-0000-4000-8000-0000000083f1/selfie-1.jpg' where id = '00000000-0000-4000-8000-0000000083f1';

create temp table t83 (k text primary key, v jsonb);
grant all on t83 to anon, authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000008301', false);
set role authenticated;
insert into t83 values ('before', public.my_details());
select test.fails($$select public.save_my_details('{"date_of_birth": "1990-05-01", "gender": "male", "street1": "10 Downing Street", "city": "London", "country": "India", "pincode": "SW1A 2AA", "emergency_first_name": "Priya", "emergency_phone": "07700 900123", "emergency_cc": "+44", "emergency_relationship": "Spouse"}')$$,
  '%6-digit PIN%', 'with India chosen, a UK postcode is refused');
insert into t83 values ('saved', public.save_my_details('{"date_of_birth": "1990-05-01", "gender": "male", "street1": "10 Downing Street", "city": "London", "country": "United Kingdom", "pincode": "sw1a 2aa", "emergency_first_name": "Priya", "emergency_phone": "07700 900123", "emergency_cc": "+44", "emergency_relationship": "Spouse"}'));
insert into t83 values ('after', public.my_details());
select test.fails($$select public.save_my_details('{"date_of_birth": "1990-05-01", "gender": "male", "street1": "10 Downing Street", "city": "London", "country": "United Kingdom", "pincode": "SW1A 2AA", "emergency_first_name": "Priya", "emergency_phone": "9000008301", "emergency_cc": "+91", "emergency_relationship": "Spouse"}')$$,
  '%different number%', 'the emergency number can''t be their own');
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000008302', false);
insert into t83 values ('app', public.my_details());
reset role;
select test.eq((select (v->'missing') ? 'address' from t83 where k = 'before'), true, 'the address was missing');
select test.eq((select jsonb_array_length(v->'missing') from t83 where k = 'saved'), 0, 'a UK address and a UK emergency number are enough');
select test.eq((select v->>'country' || '|' || (v->>'pincode') || '|' || (v->>'emergency_phone') from t83 where k = 'after'), 'United Kingdom|SW1A 2AA|+447700900123',
  'kept as given, the number with its country code');
select test.eq((select v->>'has_plan' from t83 where k = 'app'), 'false', 'an app member is never sent to the details screen');
select test.eq(app.details_missing((select m from public.members m where id = '00000000-0000-4000-8000-0000000083f1')) = '{}', true, 'the door check sees the details as complete');

delete from public.subscriptions where studio_id = :s9;
delete from public.members where studio_id = :s9;
delete from public.plans where studio_id = :s9;
delete from public.studios where id = :s9;
delete from auth.users where id in ('10000000-0000-4000-8000-000000008301', '10000000-0000-4000-8000-000000008302');
select 'details anywhere: ok';
