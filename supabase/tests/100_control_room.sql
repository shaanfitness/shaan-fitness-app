-- Database tests: the Control Room — Shaan Fitness provides this software to other gyms, as YDL does (part 95).
-- Runs after 99. Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261231000114_control_room.sql
\ir ../migrations/20261231000114_control_room.sql

begin;
insert into public.platform_admins (user_id) values (:owner) on conflict do nothing;
select count(*) + 1 as ngyms from public.studios \gset

-- 1. Only the Control Room team ---------------------------------------------------------------------------------------
set role anon;
select test.fails('select public.cr_overview()', 'permission denied%', 'the public can''t open it');
set role authenticated;
select set_config('request.jwt.claim.sub', :desk, false);
select test.fails('select public.cr_overview()', 'Only the Control Room team%', 'the front desk can''t');
select test.fails('select public.cr_plan_save(''{"name": "Free"}'')', 'Only the Control Room team%', 'nor make a plan');
select test.eq(public.platform_me()->>'admin', 'false', 'the desk isn''t on it');
select set_config('request.jwt.claim.sub', :owner, false);
select test.eq(public.platform_me()->>'admin', 'true', 'Sabir is');

-- 2. A plan: only real modules and limits are kept ---------------------------------------------------------------------
select public.cr_plan_save('{"name": "Starter", "price_month": 1499, "price_year": 14990, "trial_days": 14,
  "modules": ["classes", "messaging", "bogus", "classes"], "limits": {"staff": 3, "members": "lots", "rooms": 2}}') as plan \gset
select test.eq((:'plan'::jsonb)->'modules', '["classes", "messaging"]'::jsonb, 'unknown modules dropped, no repeats');
select test.eq((:'plan'::jsonb)->'limits', '{"staff": 3}'::jsonb, 'only number limits it knows');
select test.fails('select public.cr_plan_save(''{"name": " "}'')', 'Give the plan a name.%', 'a plan needs a name');

-- 3. A new gym: the gym, its owner with a login, a 14-day trial ------------------------------------------------------
select public.cr_studio_create(jsonb_build_object('name', 'Iron Den', 'city', 'Rajahmundry', 'owner_first_name', 'Ravi',
  'owner_phone', '97031 00001', 'password', 'iron-den-2027', 'plan_id', (:'plan'::jsonb)->>'id')) as gym \gset
select (:'gym'::jsonb)->>'studio_id' as g \gset
select test.eq((:'gym'::jsonb)->>'slug', 'iron-den-rajahmundry', 'its address name');
select test.eq((:'gym'::jsonb)->>'mobile', '9703100001', 'the owner signs in with their mobile number');
select test.eq((:'gym'::jsonb)->'state'->>'status', 'trial', 'on trial');
select test.eq(((:'gym'::jsonb)->'state'->>'days_left')::int, 14, 'for the plan''s 14 days');
select test.fails('select public.cr_studio_create(''{"name": "No Owner"}'')', 'Add the owner''s first name.%', 'a gym needs its owner');
select test.fails('select public.cr_studio_create(''{"name": "Bad", "owner_first_name": "A", "owner_phone": "12345"}'')', 'Enter a 10-digit%', 'a real mobile number');
reset role;
select user_id as gowner from public.staff where studio_id = :'g' and role = 'owner' \gset
select test.eq((select email from auth.users where id = :'gowner'), '9703100001@mobile.shaanfitness.com', 'the login exists');
select test.eq((select count(*) from public.list_items where studio_id = :'g') > 0, true, 'the new gym gets the starting lists');
insert into auth.users (id, email) values ('10000000-0000-4000-8000-000000000195', 'iron-client@example.com'), ('10000000-0000-4000-8000-000000000196', 'iron-desk@example.com');
insert into public.members (studio_id, kind, first_name, phone, user_id) values (:'g', 'member', 'Iron Client', '9703100002', '10000000-0000-4000-8000-000000000195');
insert into public.staff (studio_id, role, access_type, first_name, phone, user_id) values (:'g', 'front_desk', 'front_desk_exec', 'Iron Desk', '9703100003', '10000000-0000-4000-8000-000000000196');
\set gmember '''10000000-0000-4000-8000-000000000195'''
\set gdesk '''10000000-0000-4000-8000-000000000196'''

-- 3b. Paid during the trial: the paid months start today, not at the trial's end ----------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select public.cr_studio_create(jsonb_build_object('name', 'Trial Payer', 'owner_first_name', 'Tara', 'owner_email', 'tara@example.com',
  'plan_id', (:'plan'::jsonb)->>'id')) as tp \gset
select test.eq((:'tp'::jsonb)->>'login', null::text, 'no password: no login yet');
select public.cr_payment_add(jsonb_build_object('studio_id', (:'tp'::jsonb)->>'studio_id', 'amount', 1499, 'months', 1)) as tpay \gset
select test.eq((:'tpay'::jsonb)->'state'->>'ends_on' || '|' || ((:'tpay'::jsonb)->'state'->>'status'), ((app.today_ist() + interval '1 month')::date)::text || '|active',
  'a month from today, and active');
reset role;
delete from public.studios where id = ((:'tp'::jsonb)->>'studio_id')::uuid;

-- 4. The new gym's owner: their subscription and their data -----------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :'gowner', false);
select public.my_subscription(:'g') as sub \gset
select test.eq((:'sub'::jsonb)->>'status' || '|' || ((:'sub'::jsonb)->>'owner') || '|' || ((:'sub'::jsonb)->>'plan'), 'trial|true|Starter', 'trial, owner, Starter');
select test.eq((:'sub'::jsonb)->'modules', '["classes", "messaging"]'::jsonb, 'the plan''s modules');
select test.eq((:'sub'::jsonb)->'usage', '{"staff": 2, "members": 1}'::jsonb, 'what they use');
select test.eq((:'sub'::jsonb)->>'platform_admin', 'false', 'not the Control Room');
select test.eq((select count(*) from public.members where studio_id = :'g')::int, 1, 'they see their client');
select test.eq((select count(*) from public.members where studio_id = :studio)::int, 0, 'and nothing of Shaan Fitness');
select test.fails('select public.cr_overview()', 'Only the Control Room team%', 'they can''t open the Control Room');
select test.fails(format('select public.my_subscription(%L)', :studio), 'Only this gym''s team%', 'nor see another gym''s subscription');

-- 5. Ended, within grace: still open, with the warning ------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
select public.cr_subscription_save(jsonb_build_object('studio_id', :'g', 'plan_id', (:'plan'::jsonb)->>'id', 'status', 'active',
  'ends_on', app.today_ist() - 3, 'grace_days', 7)) as st \gset
select test.eq((:'st'::jsonb)->>'status' || '|' || ((:'st'::jsonb)->>'locked'), 'grace|false', 'in its grace days');
select set_config('request.jwt.claim.sub', :'gowner', false);
select test.eq((select count(*) from public.members where studio_id = :'g')::int, 1, 'still works in grace');

-- 6. Past the grace: locked in the database, not only the menu ------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
select public.cr_subscription_save(jsonb_build_object('studio_id', :'g', 'plan_id', (:'plan'::jsonb)->>'id', 'status', 'active',
  'ends_on', app.today_ist() - 10, 'grace_days', 7, 'modules_on', '["analysis"]'::jsonb, 'modules_off', '["messaging"]'::jsonb)) as st \gset
select test.eq((:'st'::jsonb)->>'status' || '|' || ((:'st'::jsonb)->>'locked'), 'expired|true', 'expired and locked');
select test.eq((:'st'::jsonb)->'modules', '["analysis", "classes"]'::jsonb, 'an extra module on, one off');
select set_config('request.jwt.claim.sub', :'gowner', false);
select test.eq((select count(*) from public.members where studio_id = :'g')::int, 0, 'locked: no clients');
select test.eq(app.is_owner(:'g'), false, 'locked: no owner rights');
select test.fails(format('insert into public.members (studio_id, kind, first_name) values (%L, ''enquiry'', ''Blocked'')', :'g'), '%row-level security%', 'locked: nothing added');
select test.eq(public.my_subscription(:'g')->>'locked', 'true', 'but they can see why, and how to renew');
select test.eq((select string_agg(full_name, ',') from public.staff where studio_id = :'g'), 'Ravi', 'locked: only their own record, not the team list');
select set_config('request.jwt.claim.sub', :gdesk, false);
select test.eq((select count(*) from public.members where studio_id = :'g')::int, 0, 'locked: the desk sees nothing');
select test.eq(app.can(:'g', 'members', 'view'), false, 'locked: no rights');
select test.eq(public.my_subscription(:'g')->>'owner', 'false', 'the desk sees it is locked');
select set_config('request.jwt.claim.sub', :gmember, false);
select test.eq((select count(*) from public.members where user_id = :gmember)::int, 1, 'the client sees whose gym it is');
select test.eq((app.my_member()).id is null, true, 'locked: the client app is off too');
select test.eq((select count(*) from public.subscriptions where studio_id = :'g')::int, 0, 'and none of its records');
select test.eq(public.my_subscription(:'g'), '{"status": "expired", "locked": true, "member": true, "app_on": false}'::jsonb, 'the client sees only that it is paused');
select set_config('request.jwt.claim.sub', :owner, false);
select test.fails(format('select public.cr_subscription_save(''{"studio_id": "%s", "status": "active"}'')', :'g'), 'A trial or active subscription needs an end date.%', 'active needs an end date');

-- 7. A payment for 12 months: from today when it had ended, then from the end date ---------------------------------------
select public.cr_payment_add(jsonb_build_object('studio_id', :'g', 'amount', 14990, 'method', 'upi', 'reference', 'UPI-REF-1', 'months', 12)) as pay \gset
select test.eq((:'pay'::jsonb)->'state'->>'ends_on', ((app.today_ist() + interval '12 months')::date)::text, 'ended: twelve months from today');
select test.eq((:'pay'::jsonb)->'state'->>'locked', 'false', 'open again');
select public.cr_payment_add(jsonb_build_object('studio_id', :'g', 'amount', 1499, 'months', 1)) as pay \gset
select test.eq((:'pay'::jsonb)->'state'->>'ends_on', ((app.today_ist() + interval '13 months')::date)::text, 'paid early: from the end date');
select public.cr_payment_add(jsonb_build_object('studio_id', :'g', 'amount', 500, 'note', 'SMS pack')) as pay \gset
select test.eq((:'pay'::jsonb)->'state'->>'ends_on', ((app.today_ist() + interval '13 months')::date)::text, 'a payment with no months keeps the date');
select test.eq(jsonb_array_length(public.cr_payments(:'g')), 3, 'three payments kept');
select set_config('request.jwt.claim.sub', :'gowner', false);
select test.eq((select count(*) from public.members where studio_id = :'g')::int, 1, 'their clients are back');
select set_config('request.jwt.claim.sub', :gmember, false);
select test.eq((app.my_member()).id is not null, true, 'and the client app');

-- 8. Suspended, then lifetime -------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
select test.eq(public.cr_subscription_save(jsonb_build_object('studio_id', :'g', 'status', 'suspended'))->>'locked', 'true', 'suspended: locked');
select test.eq(public.cr_subscription_save(jsonb_build_object('studio_id', :'g', 'status', 'lifetime'))->>'locked', 'false', 'lifetime: open');
select test.eq(public.cr_subscription_save(jsonb_build_object('studio_id', :'g', 'status', 'lifetime'))->>'all', 'true', 'lifetime with no plan: every module');

-- 9. The overview, the log, and Shaan Fitness untouched ----------------------------------------------------------------
select public.cr_overview() as ov \gset
select test.eq(jsonb_array_length(:'ov'::jsonb), :ngyms, 'every gym, with the new one');
select test.eq((select x->'owner'->>'name' || '|' || (x->>'members') || '|' || (x->>'paid_total') from jsonb_array_elements(:'ov'::jsonb) x where x->>'id' = :'g'),
  'Ravi|1|16989.00', 'owner, clients and what they paid');
select test.eq((select count(*) from jsonb_array_elements(public.cr_log_list(:'g')) x where x->>'action' in ('gym_created', 'subscription_saved', 'payment_added'))::int >= 8, true, 'every change logged');
select test.eq(public.my_subscription(:studio)->>'locked', 'false', 'Shaan Fitness is never locked');
select test.eq(app.is_owner(:studio), true, 'and Sabir is still its owner');
select set_config('request.jwt.claim.sub', :desk, false);
select test.eq(app.is_desk(:studio), true, 'its desk still works');
select test.eq(public.my_subscription(:studio) ? 'upi_id', false, 'staff don''t see the payment details');

-- 10. The provider's details --------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', :owner, false);
select test.eq(public.cr_settings_save('{"provider_name": "Shaan Fitness", "support_phone": "0000000000", "upi_id": "gym@upi", "renew_note": "Pay and send the receipt."}')->>'upi_id', 'gym@upi', 'saved');
select set_config('request.jwt.claim.sub', :'gowner', false);
select test.eq(public.my_subscription(:'g')->'provider'->>'upi_id', 'gym@upi', 'the gym owner sees where to pay');

reset role;
rollback;
select 'control room: ok';
