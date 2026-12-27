-- Database tests: online training in billing, and how the client trains (part 90). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000002'''
\set coach '''00000000-0000-4000-8000-0000000000a2'''
\set group_plan '''00000000-0000-4000-8000-0000000000b1'''
\set ouser '''10000000-0000-4000-8000-000000000095'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261227000109_online_billing.sql
\ir ../migrations/20261227000109_online_billing.sql
begin;
-- Prices as they are, without GST (an earlier test may have turned it on); section 4 checks GST on.
update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{gst}', '{"enabled": false, "rate": 0}'::jsonb) where id = :studio;
select id as pk4 from public.online_packages where studio_id = :studio and weeks = 4 \gset
select id as pk12 from public.online_packages where studio_id = :studio and weeks = 12 \gset
select id as pl4 from public.plans where online_package_id = :'pk4' \gset
select id as pl12 from public.plans where online_package_id = :'pk12' \gset

-- 1. Every online package is a plan in billing, kept in step both ways --------------------------------------------------
select test.eq((select count(*) from public.plans where studio_id = :studio and online_package_id is not null), 2::bigint, 'both packages are plans (run twice: still two)');
select test.eq((select name || '|' || tenure_value || ' ' || tenure_unit || '|' || price || '|' || active || '|' || kind || '|' || show_in_app from public.plans where id = :'pl4'),
  'Online Coaching · 4 weeks|28 days|0.00|true|gym|false', 'same name, 4 weeks, no price until the package has one, not among the studio''s plans in the app');
select test.eq((select string_agg(s.name, ',') from public.plans p join public.services s on s.id = any (p.service_ids) where p.id = :'pl4'), 'Online Training', 'in the Online Training category');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
update public.online_packages set prices = '{"INR": 4999, "USD": 79}' where id = :'pk4';
update public.online_packages set prices = '{"INR": 13999}' where id = :'pk12';
reset role;
select test.eq((select price::text from public.plans where id = :'pl4'), '4999.00', 'priced: the plan has the package''s rupee price');
set role authenticated;
update public.plans set price = 5499 where id = :'pl4';
reset role;
select test.eq((select prices from public.online_packages where id = :'pk4'), '{"INR": 5499, "USD": 79}'::jsonb, 'the plan''s price changed in Membership Plans: the package follows, dollars kept');
set role authenticated;
insert into public.online_packages (studio_id, name, weeks, prices, sort) values (:studio, 'Online Coaching · 8 weeks', 8, '{"INR": 9999}', 3);
update public.online_packages set active = false where name = 'Online Coaching · 8 weeks';
reset role;
select test.eq((select tenure_value || '|' || price || '|' || active from public.plans where name = 'Online Coaching · 8 weeks'), '56|9999.00|false', 'a new package is a new plan; off together');
select test.eq((select count(*) from public.plans where studio_id = :studio and online_package_id is not null), 3::bigint, 'one plan each');

-- 2. The desk bills an online plan: online training starts, with the coach and the bill's dates ----------------------
insert into auth.users (id, email) values (:ouser, 'online-client@example.com') on conflict do nothing;
insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, user_id)
values (:studio, 'enquiry', 'Riya', 'Online', '9703100095', 'Other', current_date, :ouser);
select id as mid from public.members where phone = '9703100095' \gset
select app.member_has_access(:'mid') as access_before \gset
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select (public.sell_subscriptions(jsonb_build_object('member_id', :'mid', 'paid_amount', 5499, 'mode', 'UPI',
  'items', jsonb_build_array(jsonb_build_object('plan_id', :'pl4', 'start_date', app.today(:studio), 'trainer_id', :coach)))))[1] as sub1 \gset
reset role;
select test.eq((select status || '|' || (subscription_id = :'sub1')::text || '|' || (coach_id = :coach)::text || '|' || method || '|' || amount || '|' || (end_date - start_date)
  from public.online_clients where member_id = :'mid'), 'active|true|true|bill|5499.00|27', 'online training running from the bill: its coach, 4 weeks, the amount');
select test.eq((select kind from public.members where id = :'mid'), 'member', 'the enquiry became a member');
select test.eq((select balance_amount::text from public.subscription_overview where id = :'sub1'), '0.00', 'paid: the bill and its receipt are in billing');
select test.eq((select count(*) from public.notifications where member_id = :'mid' and title = 'Welcome to online training'), 1::bigint, 'the client is welcomed');
select test.eq((select count(*) from public.coach_notices where member_id = :'mid' and kind = 'ONLINEJOIN'), 1::bigint, 'the coach is told to make the plans');
select test.eq(app.training_mode(:'mid'), 'online', 'they train online');
select test.eq(app.member_tier(:'mid'), 'coaching', 'at the coaching level');
select test.eq(app.member_has_access(:'mid'), :'access_before'::boolean, 'an online plan doesn''t open the studio door or the fingerprint device');
select test.eq(app.risk_reasons(:'mid', app.today(:studio)), '[]'::jsonb, 'nor counts for studio attendance');
select set_config('request.jwt.claim.sub', :ouser, false);
set role authenticated;
select test.eq(public.my_app_tier()->>'mode', 'online', 'the app knows: online');
select test.eq(public.online_offer()->'mine'->>'status', 'active', 'and shows their online training');
reset role;

-- Renewed at the desk (12 weeks after the 4): the same online training runs on, to the new bill's end.
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select (public.sell_subscriptions(jsonb_build_object('member_id', :'mid',
  'items', jsonb_build_array(jsonb_build_object('plan_id', :'pl12', 'start_date', app.today(:studio) + 28)))))[1] as sub2 \gset
reset role;
select test.eq((select count(*) from public.online_clients where member_id = :'mid'), 1::bigint, 'renewed, not a second one');
select test.eq((select package_name || '|' || (end_date = app.today(:studio) + 28 + 83)::text || '|' || weeks || '|' || (subscription_id = :'sub2')::text from public.online_clients where member_id = :'mid'),
  'Online Coaching · 12 weeks|true|16|true', 'now to the 12 weeks'' end: 16 weeks in all');
select test.eq((select count(*) from public.notifications where member_id = :'mid' and title = 'Online training renewed'), 1::bigint, 'the client is told');
-- An extension on the bill moves the end.
update public.subscriptions set extension_days = 7 where id = :'sub2';
select test.eq((select end_date = app.today(:studio) + 28 + 90 from public.online_clients where member_id = :'mid'), true, 'a week''s extension on the bill: a week more online');

-- 3. They choose to train at the studio: a studio plan makes the app a studio app, and opens the door ------------------
update public.plans set active = true where id = :group_plan;   -- an earlier test may have switched it off
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select (public.sell_subscriptions(jsonb_build_object('member_id', :'mid',
  'items', jsonb_build_array(jsonb_build_object('plan_id', :group_plan, 'start_date', app.today(:studio) + 3)))))[1] as gym \gset
reset role;
select test.eq(app.training_mode(:'mid'), 'studio', 'a studio plan booked (even from a later day): the studio app');
update public.subscriptions set start_date = app.today(:studio) where id = :'gym';
select test.eq(app.member_has_access(:'mid'), true, 'the studio plan opens the door');
-- The online bill cancelled: the online training stops.
select set_config('request.jwt.claim.sub', :owner, false);
update public.subscriptions set cancelled_at = now() where id = :'sub2';
select test.eq((select status from public.online_clients where member_id = :'mid'), 'cancelled', 'bill cancelled: online training stopped');

-- 4. Bought in the app (Razorpay): the bill and receipt are made ------------------------------------------------------
insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date) values (:studio, 'enquiry', 'Arun', 'App', '9703100096', 'Other', current_date);
select id as m2 from public.members where phone = '9703100096' \gset
insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, amount, currency, rzp_order_id)
values (:studio, :'m2', :'pk4', 'Online Coaching · 4 weeks', 4, 'pending', 5499, 'INR', 'order_TEST95') returning id as oc2 \gset
select app.online_paid(:'oc2', 'pay_TEST95', 'razorpay');
select test.eq((select p.name || '|' || s.selling_price || '|' || (s.trainer_id is not null)::text || '|' || (s.base_end_date - s.start_date)
  from public.online_clients c join public.subscriptions s on s.id = c.subscription_id join public.plans p on p.id = s.plan_id where c.id = :'oc2'),
  'Online Coaching · 4 weeks|5499.00|true|27', 'a bill on the package''s plan, with the coach and the 4 weeks');
select test.eq((select string_agg(y.mode || ' ' || y.amount || ' ' || y.reference, ',') from public.payments y join public.online_clients c on c.subscription_id = y.subscription_id where c.id = :'oc2'),
  'RazorPay 5499.00 pay_TEST95', 'its receipt: Razorpay, the amount, the payment ID');
select test.eq((select count(*) from public.online_clients where member_id = :'m2'), 1::bigint, 'the bill didn''t start a second online training');
select test.eq((select count(*) from public.notifications where member_id = :'m2' and title = 'Welcome to online training'), 1::bigint, 'welcomed once');
-- With GST on, the bill is split so its total is what they paid.
update public.studios set settings = jsonb_set(settings, '{gst}', '{"enabled": true, "rate": 18}'::jsonb) where id = :studio;
insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date) values (:studio, 'enquiry', 'Gita', 'Tax', '9703100093', 'Other', current_date);
select id as m6 from public.members where phone = '9703100093' \gset
insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, amount, currency, rzp_order_id)
values (:studio, :'m6', :'pk4', 'Online Coaching · 4 weeks', 4, 'pending', 5499, 'INR', 'order_TEST95G') returning id as oc6 \gset
select app.online_paid(:'oc6', 'pay_TEST95G', 'razorpay');
select test.eq((select s.gst_rate || '|' || s.total_amount || '|' || o.balance_amount from public.online_clients c join public.subscriptions s on s.id = c.subscription_id
  join public.subscription_overview o on o.id = s.id where c.id = :'oc6'), '18.00|5499.00|0.00', 'GST on: the bill''s total is what they paid, nothing due');
update public.studios set settings = jsonb_set(settings, '{gst}', '{"enabled": false, "rate": 0}'::jsonb) where id = :studio;
-- Paid in dollars: the bill at the rupee price, the dollars on its note.
insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date, app_country) values (:studio, 'enquiry', 'Sam', 'Abroad', '9703100097', 'Other', current_date, 'GB');
select id as m3 from public.members where phone = '9703100097' \gset
insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, amount, currency, rzp_order_id)
values (:studio, :'m3', :'pk4', 'Online Coaching · 4 weeks', 4, 'pending', 79, 'USD', 'order_TEST95B') returning id as oc3 \gset
select app.online_paid(:'oc3', 'pay_TEST95B', 'razorpay');
select test.eq((select s.selling_price || '|' || (s.note like '%(USD 79.00)%')::text from public.online_clients c join public.subscriptions s on s.id = c.subscription_id where c.id = :'oc3'),
  '5499.00|true', 'dollars: billed at the rupee price, the dollars on the note');

-- 5. Started from Online Training at the desk: billed with how they paid ---------------------------------------------
insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date) values (:studio, 'enquiry', 'Desk', 'Started', '9703100098', 'Other', current_date);
select id as m4 from public.members where phone = '9703100098' \gset
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select public.online_enrol(jsonb_build_object('member_id', :'m4', 'package_id', :'pk12', 'method', 'cash', 'amount', 12999, 'currency', 'INR')) as oc4 \gset
reset role;
select test.eq((select s.selling_price || '|' || y.mode || ' ' || y.amount || '|' || (s.base_end_date - s.start_date)
  from public.online_clients c join public.subscriptions s on s.id = c.subscription_id join public.payments y on y.subscription_id = s.id where c.id = :'oc4'),
  '12999.00|CASH 12999.00|83', 'the agreed price, a cash receipt, 12 weeks');
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select test.eq((select x->>'invoice_no' is not null from jsonb_array_elements(public.online_board(:studio)->'clients') x where x->>'id' = :'oc4'), true, 'the board shows the bill');
reset role;

-- 6. Online training from before this part: the desk makes its bill once ------------------------------------------------
insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date) values (:studio, 'enquiry', 'Old', 'Online', '9703100099', 'Other', current_date);
select id as m5 from public.members where phone = '9703100099' \gset
insert into public.online_clients (studio_id, member_id, package_id, package_name, weeks, status, start_date, end_date, amount, currency, method, paid_at)
values (:studio, :'m5', :'pk4', 'Online Coaching · 4 weeks', 4, 'active', app.today(:studio) - 2, app.today(:studio) + 25, 4999, 'INR', 'upi', now() - interval '2 days') returning id as oc5 \gset
select set_config('request.jwt.claim.sub', :ouser, false);
set role authenticated;
select test.fails(format('select public.online_make_bill(%L)', :'oc5'), '%can''t bill%', 'a client can''t');
reset role;
select set_config('request.jwt.claim.sub', :desk, false);
set role authenticated;
select public.online_make_bill(:'oc5') as bill5 \gset
select test.fails(format('select public.online_make_bill(%L)', :'oc5'), '%already has its bill%', 'once');
reset role;
select test.eq((select (invoice_date = app.today(:studio) - 2)::text || '|' || selling_price || '|' || (select y.mode from public.payments y where y.subscription_id = s.id)
  from public.subscriptions s where s.id = :'bill5'), 'true|4999.00|UPI', 'dated the day they paid, with their UPI receipt');
select set_config('request.jwt.claim.sub', '', false);
rollback;
select 'online billing: ok';
