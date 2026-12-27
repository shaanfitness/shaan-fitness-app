-- Database tests: referral partners (part 88). Runs after 21_booking_funnel.sql on the same database.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
\set youga_user '''10000000-0000-4000-8000-000000000093'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261227000107_partner_referrals.sql
\ir ../migrations/20261227000107_partner_referrals.sql
begin;
insert into auth.users (id, email) values (:youga_user, 'youga@example.com') on conflict do nothing;

-- Before Youga is a partner: someone opens the link and asks for their plan (the link went out first) ------------------
set role anon;
select public.booking_track(jsonb_build_object('session', 'sess-youga-000001', 'event', 'open', 'source', jsonb_build_object('staff', 'youga', 'utm_source', 'youga', 'utm_medium', 'referral')));
select public.booking_track(jsonb_build_object('session', 'sess-youga-000002', 'event', 'open', 'source', jsonb_build_object('staff', 'youga')));
select public.booking_track(jsonb_build_object('session', 'sess-other-000003', 'event', 'open', 'source', jsonb_build_object('utm_source', 'instagram')));
select public.booking_plan_lead(jsonb_build_object('name', 'Early Bird', 'phone', '9703177700', 'recommended', 'advanced', 'session', 'sess-youga-000001',
  'source', jsonb_build_object('staff', 'youga', 'utm_source', 'youga', 'utm_medium', 'referral')));
reset role;
select test.eq((select referred_by_member_id from public.members where phone = '9703177700'), null, 'no partner yet: nobody''s referral');

-- The owner adds Youga; the front desk can't ------------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :desk, false);
select test.fails($$select public.referral_partner_save('00000000-0000-4000-8000-000000000001', null, 'Youga', '9703177799', 'influencer', 'youga')$$, 'Only the owner', 'the front desk can''t add partners');
select set_config('request.jwt.claim.sub', :owner, false);
select public.referral_partner_save(:studio, null, '  Youga  Kakinada ', '+91 97031 77799', 'influencer', 'Youga') as y \gset
select test.eq((:'y'::jsonb)->>'code' || '|' || ((:'y'::jsonb)->>'kind') || '|' || ((:'y'::jsonb)->>'added'), 'youga|influencer|1',
  'Youga is a partner (an influencer), and the person who came through the link earlier is added');
select test.fails($$select public.referral_partner_save('00000000-0000-4000-8000-000000000001', null, 'Copy', '9703177798', 'influencer', 'youga')$$, 'Another partner already uses', 'one code, one partner');
select test.fails($$select public.referral_partner_save('00000000-0000-4000-8000-000000000001', null, 'Bad', '9703177798', 'influencer', 'no spaces!')$$, '2 to 24 small letters', 'a code that works in a link');
select test.fails($$select public.referral_partner_save('00000000-0000-4000-8000-000000000001', null, 'Bad', '12345', 'influencer', 'badphone')$$, '10-digit mobile', 'a real mobile number');
select test.fails($$select public.referral_partner_save('00000000-0000-4000-8000-000000000001', null, 'Team', '9703177798', 'other', (select ref_code from public.staff where ref_code is not null and studio_id = '00000000-0000-4000-8000-000000000001' limit 1))$$,
  'A team member''s booking link already uses', 'never a team member''s code');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select test.eq((select kind || '|' || full_name from public.members where phone = '9703177799'), 'enquiry|Youga Kakinada', 'Youga''s client account, made from the mobile number');
update public.members set user_id = :youga_user where phone = '9703177799';   -- Youga signs in to the app
select test.eq((select referred_by_member_id = (select id from public.members where phone = '9703177799') and referral_partner_id is not null from public.members where phone = '9703177700'),
  true, 'the earlier lead is now Youga''s referral');

-- Which links are Youga's -----------------------------------------------------------------------------------------------------
select test.eq(app.partner_of(:studio, '{"staff": "youga"}') is not null, true, '?ref=youga is Youga''s link');
select test.eq(app.partner_of(:studio, '{"utm_source": "youga", "utm_medium": "referral"}') is not null, true, 'so is a referral link tagged youga');
select test.eq(app.partner_of(:studio, '{"utm_source": "youga", "utm_medium": "paid"}'), null, 'but not an ad tagged youga');
select test.eq(app.partner_of(:studio, '{"staff": "nobody"}'), null, 'an unknown code is nobody''s');

-- Their WhatsApp number for their plan, through Youga's link: Elite Coaching suggested, still Youga's ------------------------
set role anon;
select test.eq(public.booking_plan_lead(jsonb_build_object('name', 'Lakshmi Devi', 'phone', '97031 77701', 'recommended', 'elite', 'session', 'sess-partner-0001',
  'source', jsonb_build_object('staff', 'youga')))->>'ok', 'true', 'a visitor from Youga''s link asks for their plan');
reset role;
select test.eq((select referral_from || '|' || referral_from_type || '|' || referred_to from public.referral_overview where phone = '9703177701'),
  'Youga Kakinada|Member|Lakshmi Devi', 'Client Referrals lists them under Youga');

-- First come, first kept ------------------------------------------------------------------------------------------------------
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date, created_at)
values (:studio, 'enquiry', 'Known', '9703177702', 'Walk In', current_date - 30, now() - interval '30 days');
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date, third_party_referral)
values (:studio, 'enquiry', 'Referred', '9703177703', 'Website', current_date, 'Ravi');
set role anon;
select public.booking_plan_lead('{"name": "Known", "phone": "9703177702", "recommended": "advanced", "source": {"staff": "youga"}}');
select public.booking_plan_lead('{"name": "Referred", "phone": "9703177703", "recommended": "advanced", "source": {"staff": "youga"}}');
select public.booking_plan_lead('{"name": "Ad", "phone": "9703177704", "recommended": "advanced", "source": {"utm_source": "instagram", "utm_medium": "paid"}}');
select public.booking_plan_lead('{"name": "Youga", "phone": "9703177799", "recommended": "advanced", "source": {"staff": "youga"}}');
reset role;
select test.eq((select referral_partner_id from public.members where phone = '9703177702'), null, 'someone the studio knew before is not a new referral');
select test.eq((select third_party_referral || '|' || (referral_partner_id is null) from public.members where phone = '9703177703'), 'Ravi|true', 'someone already referred keeps their referrer');
select test.eq((select referral_partner_id from public.members where phone = '9703177704'), null, 'an ad''s visitor is nobody''s referral');
select test.eq((select referral_partner_id from public.members where phone = '9703177799'), null, 'Youga is never Youga''s own referral');

-- A booking that gets its client (an enquiry for the desk, or paid) ---------------------------------------------------------
insert into public.members (studio_id, kind, first_name, last_name, phone, source_promotion, enquiry_date)
values (:studio, 'member', 'Booker', 'Rao', '9703177705', 'Website', current_date);
update public.online_bookings set member_id = null, source = '{"staff": "youga"}'
where id = (select id from public.online_bookings where studio_id = :studio order by created_at limit 1);
update public.online_bookings set member_id = (select id from public.members where phone = '9703177705')
where id = (select id from public.online_bookings where studio_id = :studio order by created_at limit 1);
select test.eq((select referral_partner_id is not null from public.members where phone = '9703177705'), true, 'a booking through Youga''s link makes its client Youga''s referral');
-- Booker joins: a plan with part paid, then the rest.
insert into public.subscriptions (studio_id, member_id, plan_id, kind, invoice_date, start_date, base_end_date, base_price, selling_price)
select :studio, m.id, (select id from public.plans where studio_id = :studio order by created_at limit 1), 'gym', current_date, current_date + 8, current_date + 91, 13999, 13999
from public.members m where m.phone = '9703177705';
insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status)
select :studio, s.member_id, s.id, 'payment', 'subscription', current_date, 5000, 'Cash', 'paid' from public.subscriptions s join public.members m on m.id = s.member_id where m.phone = '9703177705';
select test.eq(app.referral_status((select id from public.members where phone = '9703177705'))->>'status', 'joined', 'a plan with money still due: joined');
insert into public.payments (studio_id, member_id, subscription_id, kind, purpose, receipt_date, amount, mode, status)
select :studio, s.member_id, s.id, 'payment', 'subscription', current_date, app.sub_balance(s.id), 'Cash', 'paid' from public.subscriptions s join public.members m on m.id = s.member_id where m.phone = '9703177705';
select test.eq(app.referral_status((select id from public.members where phone = '9703177705'))->>'status', 'paid', 'paid in full: paid');

select s.total_amount as booker_total from public.subscriptions s join public.members m on m.id = s.member_id where m.phone = '9703177705' \gset
-- The partner list (owner and front desk) -------------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :desk, false);
select test.eq((select x->>'came' || '|' || (x->>'pending') || '|' || (x->>'joined') || '|' || (x->>'paid') || '|' || (x->>'has_login')
  from jsonb_array_elements(public.referral_partners_list(:studio)) x where x->>'code' = 'youga'), '3|2|0|1|true', 'Youga: 3 came, 2 pending, 1 paid; Youga can sign in');

-- Youga's dashboard in the app: counts and referrals, no personal details -------------------------------------------------
select set_config('request.jwt.claim.sub', :youga_user, false);
select public.my_partner_referrals() as d \gset
select test.eq((:'d'::jsonb)->>'kind' || '|' || ((:'d'::jsonb)->>'code') || '|' || ((:'d'::jsonb)->>'opened'), 'influencer|youga|2', 'Youga''s dashboard: an influencer''s, 2 people opened the link');
select test.eq((select string_agg(x->>'name' || ':' || (x->>'status'), ',' order by (x->>'n')::int) from jsonb_array_elements((:'d'::jsonb)->'referrals') x),
  'Early B.:pending,Lakshmi D.:pending,Booker R.:paid', 'each referral: first name and initial, and where they stand');
select test.eq((:'d'::jsonb)::text ~ '97031|@|photo', false, 'no mobile, email or photo anywhere');
select test.eq((select (x->>'paid')::numeric from jsonb_array_elements((:'d'::jsonb)->'referrals') x where x->>'name' = 'Booker R.'),
  :'booker_total'::numeric, 'what they paid (the plan in full)');
select set_config('request.jwt.claim.sub', :owner, false);
select test.eq(public.my_partner_referrals(), null, 'not a partner: no partner dashboard');
-- Paused, Youga's dashboard and link rest.
select public.referral_partner_save(:studio, (select id from public.referral_partners where code = 'youga'), null, null, 'influencer', null, false);
reset role;
select test.eq(app.partner_of(:studio, '{"staff": "youga"}'), null, 'a paused partner''s link records nobody');

-- Professions and profiles -------------------------------------------------------------------------------------------
\set doc_user '''10000000-0000-4000-8000-000000000094'''
insert into auth.users (id, email) values (:doc_user, 'doctor@example.com') on conflict do nothing;
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select test.fails($$select public.referral_partner_save('00000000-0000-4000-8000-000000000001', null, 'Bad Kind', '9703177790', 'astrologer', 'badkind')$$, 'Choose the partner''s type', 'only the professions we know');
select public.referral_partner_save(:studio, null, 'Ramesh Varma', '9703177791', 'doctor', 'drramesh', true,
  '{"specialty": "  Orthopaedics ", "practice": "Varma Clinic", "registration": "APMC 12345", "salary": "secret", "about": "Knees and backs."}') as doc \gset
reset role;
select test.eq((select kind || '|' || (profile->>'specialty') || '|' || (profile->>'practice') || '|' || coalesce(profile->>'salary', 'none') from public.referral_partners where code = 'drramesh'),
  'doctor|Orthopaedics|Varma Clinic|none', 'a doctor with a specialty and a clinic; nothing outside the profile''s fields');
update public.members set user_id = :doc_user where phone = '9703177791';
-- The doctor refers a patient from the app, who agrees to share how regularly they train; and one who doesn't.
set role authenticated;
select set_config('request.jwt.claim.sub', :doc_user, false);
select test.eq(public.partner_refer('{"name": "Sita Lakshmi", "phone": "97031 77792", "note": "Post knee arthroscopy, cleared for exercise. No deep squats.", "share_progress": true}')->>'ok', 'true', 'the doctor refers a patient');
select public.partner_refer('{"name": "Ravi Teja", "phone": "9703177793"}');
select test.fails($$select public.partner_refer('{"name": "Me", "phone": "9703177791"}')$$, 'your own number', 'not their own number');
select test.fails($$select public.partner_refer('{"name": "Nobody", "phone": "123"}')$$, '10-digit mobile', 'a real mobile number');
-- Someone the studio already knew: the doctor is thanked all the same, and isn't told.
select test.eq(public.partner_refer('{"name": "Known Person", "phone": "9703177702"}')->>'ok', 'true', 'an existing client: thanked, not told');
select public.partner_profile_save('{"specialty": "Orthopaedics and sports injuries", "practice": "Varma Clinic", "city": "Kakinada", "phone": "999"}') as prof \gset
select test.eq((:'prof'::jsonb)->>'specialty' || '|' || ((:'prof'::jsonb)->>'city') || '|' || coalesce((:'prof'::jsonb)->>'phone', 'none'), 'Orthopaedics and sports injuries|Kakinada|none',
  'the doctor keeps their profile up to date (its fields only)');
reset role;
select test.eq((select m.kind || '|' || m.referred_by_member_id::text = 'enquiry|' || (select id from public.members where phone = '9703177791')::text from public.members m where m.phone = '9703177792'),
  true, 'the patient is an enquiry, the doctor''s referral');
select test.eq((select count(*) from public.follow_ups f join public.members m on m.id = f.member_id
  where m.phone = '9703177792' and f.type = 'Referral' and f.notes like 'Referred by Ramesh Varma (doctor): Sita Lakshmi. What the coach should know: Post knee arthroscopy%'), 1::bigint,
  'the front desk gets a follow-up with what the coach should know');
select test.eq((select referral_partner_id from public.members where phone = '9703177702'), null, 'the client the studio already knew stays as they were');
-- Sita trains three times; the doctor sees it because she agreed. Ravi didn't agree: no training shown.
insert into public.attendance (studio_id, member_id, date, source, status)
select :studio, m.id, app.today(:studio) - d, 'manual', 'present' from public.members m, generate_series(1, 3) d where m.phone = '9703177792';
insert into public.attendance (studio_id, member_id, date, source, status)
select :studio, m.id, app.today(:studio) - 2, 'manual', 'present' from public.members m where m.phone = '9703177793';
set role authenticated;
select set_config('request.jwt.claim.sub', :doc_user, false);
select public.my_partner_referrals() as dd \gset
select test.eq((select x->>'sessions_30' || '|' || (x->>'direct') || '|' || (x->>'note') from jsonb_array_elements((:'dd'::jsonb)->'referrals') x where x->>'name' = 'Sita L.'),
  '3|true|Post knee arthroscopy, cleared for exercise. No deep squats.', 'Sita agreed: the doctor sees she trained 3 times in 30 days, and their note');
select test.eq((select coalesce(x->>'sessions_30', 'hidden') from jsonb_array_elements((:'dd'::jsonb)->'referrals') x where x->>'name' = 'Ravi T.'), 'hidden', 'Ravi didn''t agree: nothing about his training');
select test.eq((select count(*) from jsonb_array_elements((:'dd'::jsonb)->'referrals')), 2::bigint, 'the doctor''s list: their two patients, not the client we already knew');
select test.eq((:'dd'::jsonb)->'profile'->>'city', 'Kakinada', 'and their profile');
select test.eq((:'dd'::jsonb)::text ~ '97031|@example', false, 'no mobile or email anywhere');
reset role;
select set_config('request.jwt.claim.sub', '', false);
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select test.fails($$select public.partner_refer('{"name": "X", "phone": "9703177799"}')$$, 'for Shaan Fitness referral partners', 'only partners refer from the app');
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- Not callable from the website ---------------------------------------------------------------------------------------------
select test.eq(has_function_privilege('anon', 'app.credit_partner(uuid, jsonb, timestamptz, uuid)', 'execute'), false, 'visitors can''t credit a partner themselves');
select test.eq(has_function_privilege('authenticated', 'app.credit_partner(uuid, jsonb, timestamptz, uuid)', 'execute'), false, 'nor can signed-in people');
select test.eq(has_function_privilege('anon', 'public.referral_partners_list(uuid)', 'execute'), false, 'visitors can''t list partners');
select test.eq(has_function_privilege('anon', 'public.my_partner_referrals()', 'execute'), false, 'nor see a dashboard');
select test.eq(has_function_privilege('anon', 'public.partner_refer(jsonb)', 'execute'), false, 'nor refer anyone');
rollback;
