-- Database tests: part 46 (following people in the community). Runs after 48.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261209000060_social_follows.sql
create temp table t_s (k text primary key, v text);
grant all on t_s to anon, authenticated;
delete from public.social_follows;
insert into t_s select 'anitha', app.person_key(m.id, null) from public.members m where m.phone = '9703188981';
insert into t_s select 'anitha_u', m.user_id::text from public.members m where m.phone = '9703188981';
-- Another member with an app login (the follower).
insert into t_s select 'rohit', app.person_key(x.id, null) from (
  select m.id, m.user_id from public.members m where m.studio_id = :studio and m.deleted_at is null and m.user_id is not null and m.phone <> '9703188981'
    and not exists (select 1 from public.staff st where st.user_id = m.user_id) order by m.created_at limit 1) x;
insert into t_s select 'rohit_u', x.user_id::text from (
  select m.id, m.user_id from public.members m where m.studio_id = :studio and m.deleted_at is null and m.user_id is not null and m.phone <> '9703188981'
    and not exists (select 1 from public.staff st where st.user_id = m.user_id) order by m.created_at limit 1) x;
update public.studios set settings = jsonb_set(settings, '{center}', coalesce(settings->'center', '{}') || '{"auto_approve_community": true}') where id = :studio;

-- Rohit follows Anitha ------------------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'rohit_u'), false);
set role authenticated;
select test.fails(format($$select public.social_follow(%L, %L, true)$$, :studio, (select v from t_s where k = 'rohit')), 'yourself', 'not himself');
select test.fails(format($$select public.social_follow(%L, 'mffffffffffffffff', true)$$, :studio), 'not found', 'only real profiles');
select test.eq((public.social_follow(:studio, (select v from t_s where k = 'anitha'), true)->>'followers')::int, 1, 'Anitha has a follower');
select test.eq((public.social_follow(:studio, (select v from t_s where k = 'anitha'), true)->>'followers')::int, 1, 'following twice counts once');
select test.eq((public.social_follow_counts(:studio, (select v from t_s where k = 'anitha'))->>'followed')::boolean, true, 'her profile shows he follows her');
select test.eq((public.social_follow_counts(:studio)->>'following')::int, 1, 'his own profile: following 1');
reset role;

-- Posts: Anitha's shows in his Following feed, the owner's doesn't ------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'anitha_u'), false);
set role authenticated;
insert into t_s select 'p_anitha', public.social_post(:studio, 'Anitha follow test post', '[]')->>'id';
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
insert into t_s select 'p_owner', public.social_post(:studio, 'Owner follow test post', '[]')->>'id';
reset role;
select set_config('request.jwt.claim.sub', (select v from t_s where k = 'rohit_u'), false);
set role authenticated;
select test.eq((select count(*) from jsonb_array_elements(public.social_following_feed(:studio)) x where x->>'id' = (select v from t_s where k = 'p_anitha'))::int, 1,
  'the people he follows are in Following');
select test.eq((select count(*) from jsonb_array_elements(public.social_following_feed(:studio)) x where x->>'id' = (select v from t_s where k = 'p_owner'))::int, 0,
  'others aren''t');
select test.eq((select count(*) from jsonb_array_elements(public.social_feed(:studio)) x where x->>'id' = (select v from t_s where k = 'p_owner'))::int, 1,
  'Everyone still has everyone');
select test.eq((public.social_follow(:studio, (select v from t_s where k = 'anitha'), false)->>'followers')::int, 0, 'he unfollows');
select test.eq((select count(*) from jsonb_array_elements(public.social_following_feed(:studio)) x where x->>'id' = (select v from t_s where k = 'p_anitha'))::int, 0,
  'and her posts leave his Following');
select test.fails('select * from public.social_follows', 'permission denied', 'the table is read only through the functions');
reset role;
select test.eq((select count(*) from public.social_follows)::int, 0, 'nothing left behind');
delete from public.community_posts where id in (select v::uuid from t_s where k in ('p_anitha', 'p_owner'));
select set_config('request.jwt.claim.sub', '', false);
