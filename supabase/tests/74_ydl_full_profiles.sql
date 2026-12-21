-- Database tests: a client's whole YDL profile comes over; blanks only are filled (part 72). Runs after 73.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261221000088_ydl_full_profiles.sql
insert into public.members (studio_id, kind, first_name, phone, member_code, city, emergency_relationship)
values (:studio, 'member', 'Profile Pranav', '9641735303', 'SF-700000003', 'Kakinada', 'Brother');

select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select test.eq((public.ydl_import(:studio, 'members', jsonb_build_array(
  jsonb_build_object('member_code', 'SF-700000003', 'name', 'Profile Pranav', 'phone', '9641735303', 'kind', 'member', 'street2', 'Near the temple',
    'city', 'Rajahmundry', 'country', 'India', 'emergency_name', 'Padma', 'emergency_last_name', 'Rao', 'emergency_email', 'Padma@Example.test',
    'emergency_relationship', 'Mother', 'employment_status', 'STUDENT', 'referral', 'Ravi', 'ref_no', '12', 'primary_tag', 'Morning'),
  jsonb_build_object('member_code', 'SF-700000004', 'name', 'New Nandini', 'phone', '9641735304', 'kind', 'member', 'street2', 'Main Road', 'country', 'India',
    'emergency_relationship', 'Father', 'emergency_last_name', 'Varma', 'secondary_tag', 'Evening')
))->>'problems'), '[]', 'both rows come in');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select test.eq((select concat_ws('|', street2, city, country, emergency_first_name, emergency_last_name, emergency_email, emergency_relationship,
  employment_status, third_party_referral, ref_no, primary_tag) from public.members where member_code = 'SF-700000003'),
  'Near the temple|Kakinada|India|Padma|Rao|padma@example.test|Brother|STUDENT|Ravi|12|Morning', 'blanks filled; the city and relationship typed here stay');
select test.eq((select concat_ws('|', street2, country, emergency_relationship, emergency_last_name, secondary_tag) from public.members where member_code = 'SF-700000004'),
  'Main Road|India|Father|Varma|Evening', 'a new client gets them too');
select 'ydl full profiles: ok';
