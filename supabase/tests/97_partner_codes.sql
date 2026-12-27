-- Database tests: a referral code for every partner, credit however people come (part 92). Rolled back at the end.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set desk '''10000000-0000-4000-8000-000000000008'''
\set puser '''10000000-0000-4000-8000-000000000097'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261227000111_partner_codes.sql
\ir ../migrations/20261227000111_partner_codes.sql
begin;
insert into auth.users (id, email) values (:puser, 'yougasri@example.com') on conflict do nothing;

-- 1. Each partner gets a short code and a Source of Promotion label --------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :owner, false);
select public.referral_partner_save(:studio, null, 'Yougasri', '9703197700', 'influencer', 'ysri', true, '{"handle": "kakinadaautographs", "audience": "40k"}');
select public.referral_partner_save(:studio, null, 'Youga Reddy', '9703197701', 'doctor', 'yreddy');
select public.referral_partner_save(:studio, null, 'Dr. Ramesh Babu', '9703197702', 'doctor', 'drramesh97');
reset role;
select test.eq((select promo_code || '|' || source_label from public.referral_partners where code = 'ysri'), 'YOUGAFIT|@kakinadaautographs',
  'Yougasri: YOUGAFIT, and her Instagram handle as the Source of Promotion');
select test.eq((select promo_code from public.referral_partners where code = 'yreddy'), 'YOUGALIFT', 'the same name gets another word: unique');
select test.eq((select promo_code || '|' || source_label from public.referral_partners where code = 'drramesh97'), 'RAMESHFIT|Dr. Ramesh Babu', 'Dr. left out of the code; no handle: their name');
select test.eq((select count(*) from public.list_items where studio_id = :studio and list = 'source_promotion' and label = '@kakinadaautographs'), 1::bigint,
  'the handle is in the Source of Promotion list');
select id as yp, member_id as ym from public.referral_partners where code = 'ysri' \gset
update public.members set user_id = :puser where id = :'ym';

-- 2. The website: a typed code is checked, and credits like a link -----------------------------------------------------
set role anon;
select test.eq(public.booking_referral_code('{"code": " yougafit "}'), '{"ok": true, "code": "YOUGAFIT", "name": "Yougasri"}'::jsonb, 'a typed code: whose it is');
select test.eq(public.booking_referral_code('{"code": "NOPE99"}')->>'ok', 'false', 'a code nobody has');
select public.booking_start_lead('{"name": "Code Typer", "phone": "9703197710", "session": "sess-codes-000001", "source": {"staff": "yougafit"}}');
select public.booking_start_lead('{"name": "Link Clicker", "phone": "9703197711", "session": "sess-codes-000002", "source": {"staff": "ysri", "utm_source": "ysri", "utm_medium": "referral"}}');
select test.fails($$select public.referral_code_find('00000000-0000-4000-8000-000000000001', 'YOUGAFIT')$$, 'permission denied%', 'the desk''s lookup isn''t public');
reset role;
select test.eq((select string_agg(phone || ':' || referral_via || ':' || source_promotion || ':' || (referral_partner_id = :'yp')::text, ',' order by phone) from public.members where phone in ('9703197710', '9703197711')),
  '9703197710:code:@kakinadaautographs:true,9703197711:link:@kakinadaautographs:true', 'typed code and link: hers, with her handle as the Source of Promotion');

-- 3. At the studio: a walk-in or a WhatsApp chat, by her Source of Promotion, as "Referred by", or by her code ----------
set role authenticated;
select set_config('request.jwt.claim.sub', :desk, false);
select test.eq(public.referral_code_find(:studio, 'yougafit')->>'source_label', '@kakinadaautographs', 'the desk types her code: her label and record');
reset role;
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date) values (:studio, 'enquiry', 'Walk In', '9703197712', '@kakinadaautographs', current_date);
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date, referred_by_member_id) values (:studio, 'enquiry', 'WhatsApp Chat', '9703197713', 'WhatsApp', current_date, :'ym');
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date) values (:studio, 'member', 'Later Told', '9703197714', 'Walk In', current_date - 40);
update public.members set source_promotion = '@KakinadaAutographs' where phone = '9703197714';
select test.eq((select string_agg(phone || ':' || referral_via || ':' || source_promotion || ':' || (referred_by_member_id = :'ym')::text, ',' order by phone) from public.members where phone in ('9703197712', '9703197713', '9703197714')),
  '9703197712:studio:@kakinadaautographs:true,9703197713:studio:@kakinadaautographs:true,9703197714:studio:@kakinadaautographs:true',
  'picked as the source, entered as "Referred by", or told later: hers, at the studio');
-- Someone another member referred keeps that; she is never her own referral.
insert into public.members (studio_id, kind, first_name, phone, source_promotion, enquiry_date, referred_by_member_id)
select :studio, 'enquiry', 'Friend Of', '9703197715', '@kakinadaautographs', current_date, id from public.members where phone = '9703197714';
update public.members set source_promotion = '@kakinadaautographs' where id = :'ym';
select test.eq((select coalesce(referral_partner_id::text, 'none') from public.members where phone = '9703197715'), 'none', 'referred by another member: kept');
select test.eq((select coalesce(referral_partner_id::text, 'none') from public.members where id = :'ym'), 'none', 'never her own referral');

-- 4. Her dashboard: the code, and how each came ------------------------------------------------------------------------
set role authenticated;
select set_config('request.jwt.claim.sub', :puser, false);
select public.my_partner_referrals() as dash \gset
select test.eq((:'dash'::jsonb)->>'promo_code' || '|' || ((:'dash'::jsonb)->>'source_label'), 'YOUGAFIT|@kakinadaautographs', 'her code on her dashboard');
select test.eq((select string_agg(x->>'via', ',' order by x->>'via') from jsonb_array_elements((:'dash'::jsonb)->'referrals') x), 'code,link,studio,studio,studio', 'five referrals, and how each came');
select test.eq((:'dash'::jsonb)::text ~ '97031977', false, 'no mobile numbers');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((select x->>'promo_code' || '|' || (x->>'came') from jsonb_array_elements(public.referral_partners_list(:studio)) x where x->>'code' = 'ysri'), 'YOUGAFIT|5', 'the owner''s list');

-- 5. The owner changes her code and label: her referrals follow ------------------------------------------------------
select test.fails(format('select public.referral_partner_codes_save(%L, ''RAMESHFIT'', null)', :'yp'), '%already someone''s code%', 'not someone else''s code');
select test.fails(format('select public.referral_partner_codes_save(%L, ''ab'', null)', :'yp'), '%4 to 12 letters%', '4 to 12 letters or numbers');
select public.referral_partner_codes_save(:'yp', 'sri fit', '@kakinadaautographs.in');
reset role;
select test.eq((select promo_code || '|' || source_label from public.referral_partners where id = :'yp'), 'SRIFIT|@kakinadaautographs.in', 'her new code and label');
select test.eq((select count(*) from public.members where referral_partner_id = :'yp' and source_promotion = '@kakinadaautographs.in'), 5::bigint, 'her referrals show the new label');
set role anon;
select test.eq(public.booking_referral_code('{"code": "SRIFIT"}')->>'ok', 'true', 'the new code works');
select test.eq(public.booking_referral_code('{"code": "YOUGAFIT"}')->>'ok', 'false', 'the old one doesn''t');
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', :desk, false);
select test.fails(format('select public.referral_partner_codes_save(%L, ''DESKFIT'', null)', :'yp'), '%Only the owner%', 'only the owner changes codes');
reset role;
select set_config('request.jwt.claim.sub', '', false);
rollback;
select 'partner codes: ok';
