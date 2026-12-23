-- Database tests: the Fitness Center and App Permission switches (part 83). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- Earlier tests run older parts again; part 83 runs after them on the live database too. Twice: it runs again safely.
\ir ../migrations/20261223000100_switches.sql
\ir ../migrations/20261223000100_switches.sql
begin;
create temp table t_s (k text primary key, v text);
grant all on t_s to anon, authenticated;
insert into t_s select 'm', id::text from public.members where studio_id = :studio and deleted_at is null and kind = 'member' and active order by created_at limit 1;
create or replace function pg_temp.set_center(k text, v jsonb) returns void language sql as $$
  update public.studios set settings = jsonb_set(settings, array['center', k], v) where id = '00000000-0000-4000-8000-000000000001' $$;
create or replace function pg_temp.set_app(k text, v jsonb) returns void language sql as $$
  update public.studios set settings = jsonb_set(settings, array['app', k], v) where id = '00000000-0000-4000-8000-000000000001' $$;

-- 1. Send Message On Enquiry / Birthday / Expiry off: those automatic messages aren't sent.
insert into public.messages (studio_id, channel, member_id, to_address, body, source, dedupe_key)
select :studio, 'whatsapp', (select v::uuid from t_s where k = 'm'), '9999999999', 'x', s, 'test-sw-' || s
from unnest(array['enquiry', 'birthday', 'before_expiry', 'bill']) s;
select pg_temp.set_center('sms_on_enquiry', 'false'); select pg_temp.set_center('sms_on_birthday', 'false');
select test.eq(app.skip_switched_off_messages() >= 2, true, 'enquiry and birthday messages switched off');
select test.eq((select string_agg(source || ':' || status, ',' order by source) from public.messages where dedupe_key like 'test-sw-%'),
  'before_expiry:queued,bill:queued,birthday:skipped,enquiry:skipped', 'expiry and bills still go');
select test.eq((select error from public.messages where dedupe_key = 'test-sw-enquiry') like '%Send Message On Enquiry%', true, 'with the reason');

-- 2. Block Membership Upgrade after N days.
insert into t_s select 'sub', s.id::text from public.subscriptions s where s.studio_id = :studio and s.deleted_at is null and s.cancelled_at is null and s.status = 'live'
  and app.subscription_state(s) = 'active' order by s.start_date limit 1;
update public.subscriptions set start_date = least(start_date, app.today(:studio) - 5) where id = (select v::uuid from t_s where k = 'sub');
select pg_temp.set_center('upgrade_block_days', '2');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails($$select public.upgrade_subscription(jsonb_build_object('subscription_id', (select v from t_s where k = 'sub'), 'plan_id', gen_random_uuid()))$$,
  '%only in the first 2 days%', 'an upgrade after the first days is blocked');
reset role;
select pg_temp.set_center('upgrade_block_days', '0');
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.fails($$select public.upgrade_subscription(jsonb_build_object('subscription_id', (select v from t_s where k = 'sub'), 'plan_id', gen_random_uuid()))$$,
  '%Choose the membership%', '0: upgrades as before');
reset role;

-- 3. The door: an expired client is kept out only when both switches say so; the app lets them in when allowed.
insert into t_s select 'old', m.id::text from public.members m where m.studio_id = :studio and m.deleted_at is null
  and exists (select 1 from public.subscriptions s where s.member_id = m.id and s.status = 'live' and s.deleted_at is null and s.cancelled_at is null)
  and not exists (select 1 from public.subscriptions s where s.member_id = m.id and s.status = 'live' and s.deleted_at is null and s.cancelled_at is null
                    and app.subscription_state(s) in ('active', 'frozen')) limit 1;
select test.eq(app.member_has_access((select v::uuid from t_s where k = 'old')), false, 'expired: kept out');
select pg_temp.set_center('bio_deactivate_on_expiry', 'false');
select test.eq(app.member_has_access((select v::uuid from t_s where k = 'old')), true, 'Deactivate On Expiry: No lets them in');
select pg_temp.set_center('bio_deactivate_on_expiry', 'true');
select test.eq(app.member_app_access((select v::uuid from t_s where k = 'old')), false, 'the app QR too');
select pg_temp.set_app('allow_expired_checkin', 'true');
select test.eq(app.member_app_access((select v::uuid from t_s where k = 'old')), true, 'Allow Expired Members to Check-in: the app QR lets them in');
select test.eq(app.member_has_access((select v::uuid from t_s where k = 'old')), false, 'the fingerprint still doesn''t');
select test.eq(pg_get_functiondef('public.door_check_in(jsonb)'::regprocedure) like '%member_app_access(m.id)%', true, 'the door QR asks the app rule');

-- 4. Coaches hear of a freeze.
select pg_temp.set_center('push_to_coaches', '["FREEZED"]');
insert into public.freezes (studio_id, subscription_id, member_id, start_date, days, status)
select s.studio_id, s.id, s.member_id, app.today(:studio) + 30, 5, 'requested' from public.subscriptions s where s.id = (select v::uuid from t_s where k = 'sub');
select test.eq((select count(*) > 0 from public.coach_notices where kind = 'FREEZED' and member_id = (select member_id from public.subscriptions where id = (select v::uuid from t_s where k = 'sub'))), true, 'a notice for the coaches');
select pg_temp.set_center('push_to_coaches', '[]');
insert into public.freezes (studio_id, subscription_id, member_id, start_date, days, status)
select s.studio_id, s.id, s.member_id, app.today(:studio) + 60, 3, 'requested' from public.subscriptions s where s.id = (select v::uuid from t_s where k = 'sub');
select test.eq((select count(*) from public.coach_notices where kind = 'FREEZED' and body = '3 days from ' || to_char(app.today(:studio) + 60, 'FMDD Mon') || ' (asked in the app)')::int, 0, 'not when unticked');

-- 5. Customer and Trainer Prefix Name.
select pg_temp.set_app('trainer_prefix_name', '"SFT-"');
select test.eq(left(app.next_code(:studio, 'trainer_code'), 4), 'SFT-', 'new trainer codes start with the prefix');

-- 6. Hide Pincode.
select test.eq(pg_get_functiondef('app.details_missing(public.members)'::regprocedure) like '%hide_pincode%', true, 'details follow Hide Pincode');

-- 7. Cancel/Reject/Delete PT Request Access.
insert into public.appointments (studio_id, title, appointment_date, start_time, end_time, member_id, status, handled_by)
values (:studio, 'Test PT', app.today(:studio) + 1, '10:00', '11:00', (select v::uuid from t_s where k = 'm'), 'open',
        null) returning id::text \gset ap_
select pg_temp.set_center('pt_request_cancel_only', 'true'); select pg_temp.set_center('pt_cancel_access', '["Head Trainer"]');
update public.staff set designation = 'Sales', employee_type = 'Sales' where id = '00000000-0000-4000-8000-0000000000c1';
select set_config('request.jwt.claim.sub', (select user_id::text from public.staff where id = '00000000-0000-4000-8000-0000000000c1'), false);
set role authenticated;
select test.fails(format($$update public.appointments set status = 'cancelled' where id = %L$$, :'ap_id'), '%Only Head Trainer can cancel%', 'a front desk member who isn''t ticked can''t cancel');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
update public.appointments set status = 'cancelled' where id = :'ap_id';
reset role;
select test.eq((select status from public.appointments where id = :'ap_id'), 'cancelled', 'the owner can');

-- 8. Terms after login, cardio minutes.
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000005', false);
set role authenticated;
select test.eq(public.my_terms_agreed() is null, true, 'not agreed yet');
select public.agree_terms();
select test.eq(public.my_terms_agreed() is not null, true, 'agreed');
select test.eq(jsonb_array_length(public.cardio_analysis(null, 4)), 4, 'four weeks of cardio minutes');
reset role;
rollback;
select 'switches: ok';
