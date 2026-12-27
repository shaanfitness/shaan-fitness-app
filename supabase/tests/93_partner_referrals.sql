-- Database tests: a partner's link records each person as the partner's referral (part 88).
-- Runs after 21_booking_funnel.sql on the same database.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261227000107_partner_referrals.sql
\ir ../migrations/20261227000107_partner_referrals.sql
begin;

-- Which links are a partner's ------------------------------------------------------------------------------------------
select test.eq(app.partner_name('{"utm_source": "youga", "utm_medium": "referral"}'), 'Youga', 'a referral link names its partner');
select test.eq(app.partner_name('{"utm_source": "kakinada-foodie", "utm_medium": "referral"}'), 'Kakinada Foodie', 'in words');
select test.eq(app.partner_name('{"utm_source": "instagram", "utm_medium": "cpc"}'), null, 'an ad is not a partner');
select test.eq(app.partner_name('{"utm_source": "youga"}'), null, 'only links marked as a referral');
select test.eq(app.partner_name(null), null, 'no source, no partner');

-- Their WhatsApp number for their plan, through Youga's link ------------------------------------------------------------
set role anon;
select test.eq(public.booking_plan_lead(jsonb_build_object('name', 'Lakshmi Devi', 'phone', '97031 77701', 'recommended', 'advanced', 'session', 'sess-partner-0001',
  'source', jsonb_build_object('utm_source', 'youga', 'utm_medium', 'referral', 'utm_campaign', 'advanced-12w-jan-2027')))->>'ok', 'true', 'a visitor from Youga''s link asks for their plan');
reset role;
select test.eq((select kind || '|' || third_party_referral from public.members where phone = '9703177701'), 'enquiry|Youga', 'they are an enquiry, referred by Youga');
select test.eq((select referral_from || '|' || referral_from_type || '|' || referred_to from public.referral_overview where phone = '9703177701'),
  'Youga|Third party|Lakshmi Devi', 'Client Referrals lists them under Youga');
select test.eq((select position('Came from: youga.' in f.notes) > 0 from public.follow_ups f join public.members x on x.id = f.member_id where x.phone = '9703177701'),
  true, 'and the front desk sees where they came from');

-- First come, first kept ---------------------------------------------------------------------------------------------------
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date, created_at)
values (:studio, 'enquiry', 'Known', '9703177702', 'Walk In', current_date - 30, now() - interval '30 days');
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date, third_party_referral)
values (:studio, 'enquiry', 'Referred', '9703177703', 'Website', current_date, 'Ravi');
set role anon;
select public.booking_plan_lead('{"name": "Known", "phone": "9703177702", "recommended": "advanced", "source": {"utm_source": "youga", "utm_medium": "referral"}}');
select public.booking_plan_lead('{"name": "Referred", "phone": "9703177703", "recommended": "advanced", "source": {"utm_source": "youga", "utm_medium": "referral"}}');
select public.booking_plan_lead('{"name": "Ad", "phone": "9703177704", "recommended": "advanced", "source": {"utm_source": "instagram", "utm_medium": "paid"}}');
reset role;
select test.eq((select third_party_referral from public.members where phone = '9703177702'), null, 'someone the studio knew before today is not a new referral');
select test.eq((select third_party_referral from public.members where phone = '9703177703'), 'Ravi', 'someone already referred keeps their referrer');
select test.eq((select third_party_referral from public.members where phone = '9703177704'), null, 'an ad''s visitor is nobody''s referral');

-- A booking that gets its client (an enquiry for the desk, or paid) ---------------------------------------------------------
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date)
values (:studio, 'member', 'Booker', '9703177705', 'Website', current_date);
update public.online_bookings set member_id = null, source = '{"utm_source": "youga", "utm_medium": "referral"}'
where id = (select id from public.online_bookings where studio_id = :studio order by created_at limit 1);
update public.online_bookings set member_id = (select id from public.members where phone = '9703177705')
where id = (select id from public.online_bookings where studio_id = :studio order by created_at limit 1);
select test.eq((select third_party_referral from public.members where phone = '9703177705'), 'Youga', 'a booking through Youga''s link makes its client Youga''s referral');

-- Not callable from the website ---------------------------------------------------------------------------------------------
select test.eq(has_function_privilege('anon', 'app.credit_partner(uuid, jsonb)', 'execute'), false, 'visitors can''t credit a partner themselves');
select test.eq(has_function_privilege('authenticated', 'app.credit_partner(uuid, jsonb)', 'execute'), false, 'nor can signed-in people');
rollback;
