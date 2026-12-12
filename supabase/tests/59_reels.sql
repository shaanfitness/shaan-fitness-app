-- Database tests: part 57, reels.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
\set ua '''10000000-0000-4000-8000-000000000591'''
\set ub '''10000000-0000-4000-8000-000000000592'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
insert into auth.users (id, phone) values (:ua, '919703150591'), (:ub, '919703150592') on conflict do nothing;
insert into public.members (studio_id, kind, first_name, last_name, phone, user_id) values
  (:studio, 'member', 'Reel', 'Maker', '9703150591', :ua), (:studio, 'member', 'Reel', 'Watcher', '9703150592', :ub);
update public.studios set settings = jsonb_set(settings, '{center,auto_approve_community}', 'false') where id = :studio;
create function pg_temp.as_(p uuid) returns void language sql as $$ select set_config('request.jwt.claim.sub', p::text, false) $$;

-- A client's reel waits for the desk; the client sees it meanwhile -----------------------------------------------------------
select pg_temp.as_(:ua); set role authenticated;
select public.social_reel(:studio, 'Deadlift PR 140 kg', jsonb_build_object('path', :studio || '/r1.mp4', 'poster', :studio || '/r1.jpg', 'w', 720, 'h', 1280,
  'duration', 24.6, 'size', 9000000)) as r1 \gset
select test.eq((:'r1'::jsonb)->>'status', 'pending', 'a client''s reel waits for approval');
select test.eq(public.social_reels(:studio)->0->'media'->0->>'kind' || '|' || (public.social_reels(:studio)->0->'media'->0->>'duration'), 'video|24.6', 'they see it in Reels with its length');
select test.eq((select count(*) from jsonb_array_elements(public.social_feed(:studio)) x where x->'media'->0->>'kind' = 'video')::int, 1, 'and in the feed');
select test.fails(format($$select public.social_reel(%L, 'Too long', jsonb_build_object('path', %L, 'duration', 95))$$, :studio, :studio || '/r2.mp4'), 'at most 60 seconds', 'longer than a minute is refused');
select test.fails(format($$select public.social_reel(%L, 'Elsewhere', jsonb_build_object('path', 'other-gym/r3.mp4', 'duration', 10))$$, :studio), 'not this gym', 'a video from another folder is refused');
select test.fails(format($$select public.social_reel(%L, 'Huge', jsonb_build_object('path', %L, 'duration', 10, 'size', 90000000))$$, :studio, :studio || '/r4.mp4'), 'too big', 'a huge file is refused');
reset role;
select pg_temp.as_(:ub); set role authenticated;
select test.eq(jsonb_array_length(public.social_reels(:studio)), 0, 'others don''t see it before approval');
reset role;
update public.community_posts set status = 'active' where id = ((:'r1'::jsonb)->>'id')::uuid;
select pg_temp.as_(:ub); set role authenticated;
select test.eq(public.social_reels(:studio)->0->>'body', 'Deadlift PR 140 kg', 'after approval everyone sees it');
insert into public.post_claps (post_id) values (((:'r1'::jsonb)->>'id')::uuid);
select test.eq(public.social_reels(:studio)->0->>'likes' || '|' || (public.social_reels(:studio)->0->>'liked'), '1|true', 'likes work as on posts');
select test.eq(jsonb_array_length(public.post_comment(((:'r1'::jsonb)->>'id')::uuid, 'Beast mode!')), 1, 'and comments');
reset role;

-- The team's reels go up at once ------------------------------------------------------------------------------------------------
select pg_temp.as_(:owner); set role authenticated;
select test.eq(public.social_reel(:studio, 'Form check: hip hinge', jsonb_build_object('path', :studio || '/r5.mp4', 'duration', 12))->>'status', 'active', 'the team''s reel is live at once');
select test.eq((select count(*) from jsonb_array_elements(public.social_reels(:studio)))::int, 2, 'two reels, newest first');
select test.eq(public.social_reels(:studio)->0->>'body', 'Form check: hip hinge', 'the newest first');
reset role;
update public.studios set settings = settings #- '{center,auto_approve_community}' where id = :studio;
select set_config('request.jwt.claim.sub', '', false);
\echo 'reels: ok'
