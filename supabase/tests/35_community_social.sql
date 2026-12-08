-- Database tests: the community like Instagram (part 30): posts with several photos, likes, comments, reports, stories
-- for 24 hours with views, and profiles. Runs after 34.
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
\set studio '''00000000-0000-4000-8000-000000000001'''
\set owner '''10000000-0000-4000-8000-000000000001'''
reset role;
select set_config('request.jwt.claim.sub', '', false);
\ir ../migrations/20261208000044_community_social.sql
create temp table t_c (k text primary key, v text);
grant all on t_c to anon, authenticated;
insert into t_c select 'u', m.user_id::text from public.members m where m.phone = '9703188981';
insert into t_c select 'name', app.public_name(m) from public.members m where m.phone = '9703188981';
insert into t_c select 'u2', m.user_id::text from public.members m where m.studio_id = :studio and m.user_id is not null and m.phone <> '9703188981' order by m.created_at limit 1;
update public.studios set settings = jsonb_set(settings, '{center}', coalesce(settings->'center', '{}') || '{"auto_approve_community": false}') where id = :studio;

-- A member's post with three photos waits for the gym; others don't see it yet --------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.fails($$select public.social_post('00000000-0000-4000-8000-000000000001', 'x', '[{"path": "11111111-1111-4111-8111-111111111111/a.webp"}]')$$, 'not this gym', 'pictures from another gym are refused');
select test.fails($$select public.social_post('00000000-0000-4000-8000-000000000001', '', '[]')$$, 'Add a photo', 'an empty post is refused');
insert into t_c select 'p1', (public.social_post(:studio, 'Leg day', jsonb_build_array(
  jsonb_build_object('path', :studio || '/a.webp', 'w', 1536, 'h', 2048), jsonb_build_object('path', :studio || '/b.webp'), jsonb_build_object('path', :studio || '/c.webp'))))->>'id';
select test.eq((public.social_feed(:studio)->0->>'status'), 'pending', 'the author sees it, waiting for approval');
select test.eq(jsonb_array_length(public.social_feed(:studio)->0->'media'), 3, 'with its three photos');
reset role;
select test.eq((select count(*) from public.staff_alerts where ref_id = (select v::uuid from t_c where k = 'p1') and kind = 'post')::int, 1, 'the desk is told');
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u2'), false);
set role authenticated;
select test.eq((select count(*) from jsonb_array_elements(public.social_feed(:studio)) x where x->>'id' = (select v from t_c where k = 'p1'))::int, 0, 'others don''t see it yet');
reset role;
select set_config('request.jwt.claim.sub', :owner, false);
set role authenticated;
select public.decide_posts(:studio, array[(select v::uuid from t_c where k = 'p1')], 'active') = 1;
reset role;

-- Likes, comments, reports -----------------------------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u2'), false);
set role authenticated;
insert into public.post_claps (post_id) values ((select v::uuid from t_c where k = 'p1'));
select test.eq((select x->>'likes' || '|' || (x->>'liked') || '|' || (x->'author'->>'name') from jsonb_array_elements(public.social_feed(:studio)) x
                where x->>'id' = (select v from t_c where k = 'p1')), '1|true|' || (select v from t_c where k = 'name'), 'approved: others see it by first name, and like it');
select test.eq(jsonb_array_length(public.post_comment((select v::uuid from t_c where k = 'p1'), 'Strong work!')), 1, 'a comment');
select public.report_post((select v::uuid from t_c where k = 'p1'), 'Not appropriate') is null;
reset role;
insert into t_c select 'c1', id::text from public.post_comments limit 1;
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.fails(format('select public.post_comment_delete(%L)', (select v from t_c where k = 'c1')), 'Only the author', 'only the comment''s author (or the desk) deletes it');
reset role;
select test.eq((select count(*) from public.post_reports)::int, 1, 'a report is kept');
select test.eq((select count(*) from public.staff_alerts where title = 'A post was reported')::int, 1, 'and the desk is told');

-- Stories ----------------------------------------------------------------------------------------------------------------------
update public.studios set settings = jsonb_set(settings, '{center,auto_approve_community}', 'true') where id = :studio;
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
insert into t_c select 's1', (public.story_add(:studio, :studio || '/s.webp', 1080, 1920, 'Morning session'))->>'id';
select public.story_seen((select v::uuid from t_c where k = 's1')) is null;
select test.eq((public.story_rings(:studio)->0->'items'->0->>'views')::int, 0, 'her own view doesn''t count');
reset role;
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u2'), false);
set role authenticated;
select test.eq((public.story_rings(:studio)->0->>'seen')::boolean, false, 'another member sees a new story');
select public.story_seen((select v::uuid from t_c where k = 's1')) is null;
select test.eq((public.story_rings(:studio)->0->>'seen')::boolean, true, 'and then it is seen');
select test.eq((public.story_rings(:studio)->0->'items'->0->'views'), 'null'::jsonb, 'others don''t see the view count');
reset role;
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.eq((public.story_rings(:studio)->0->'items'->0->>'views')::int, 1, 'she sees one view');
reset role;
update public.stories set expires_at = now() - interval '1 minute';
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u'), false);
set role authenticated;
select test.eq(jsonb_array_length(public.story_rings(:studio)), 0, 'after 24 hours it is gone');

-- The profile -------------------------------------------------------------------------------------------------------------------
select test.eq((public.save_social_profile(:studio, :studio || '/me.webp', 'Training for my first 10K')->>'bio'), 'Training for my first 10K', 'her profile line');
insert into t_c select 'key', public.social_profile(:studio)->>'key';
reset role;
select set_config('request.jwt.claim.sub', (select v from t_c where k = 'u2'), false);
set role authenticated;
select test.eq((select p->>'name' || '|' || (p->>'posts') || '|' || (p->>'likes') || '|' || (p->>'mine') from (select public.social_profile(:studio, (select v from t_c where k = 'key')) p) x),
  (select v from t_c where k = 'name') || '|1|1|false', 'others see her profile: name, posts and likes');
select test.eq(jsonb_array_length(public.social_feed(:studio, null, 20, (select v from t_c where k = 'key'))), 1, 'and her posts');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select 'community: ok';
