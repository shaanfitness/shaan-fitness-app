-- Part 57: reels. A reel is a community post with one short video (made small on the phone before it's uploaded: up to
-- 60 seconds, 720p), with a still picture to show while it loads. Likes, comments, approval by the desk and reports work
-- as for any post. The feed shows reels among the photos; the Reels tab plays them one after another, full screen.

-- A reel: the video and its still, both already in the gym's community-media folder.
create or replace function public.social_reel(p_studio uuid, p_body text, p_video jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio); v jsonb; v_id uuid; v_status text; v_dur numeric;
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if p_video is null or jsonb_typeof(p_video) <> 'object' or coalesce(p_video->>'path', '') = '' then raise exception 'Choose a video'; end if;
  if split_part(p_video->>'path', '/', 1) <> p_studio::text or (p_video ? 'poster' and split_part(coalesce(p_video->>'poster', ''), '/', 1) <> p_studio::text) then
    raise exception 'That video is not this gym''s';
  end if;
  v_dur := coalesce((p_video->>'duration')::numeric, 0);
  if v_dur > 61 then raise exception 'A reel is at most 60 seconds'; end if;
  if coalesce((p_video->>'size')::bigint, 0) > 40 * 1024 * 1024 then raise exception 'That video is too big. Choose a shorter one.'; end if;
  if length(coalesce(p_body, '')) > 2200 then raise exception 'A caption is at most 2,200 characters'; end if;
  v := jsonb_strip_nulls(jsonb_build_object('kind', 'video', 'path', p_video->>'path', 'poster', nullif(p_video->>'poster', ''),
    'w', (p_video->>'w')::int, 'h', (p_video->>'h')::int, 'duration', round(v_dur, 1)));
  insert into public.community_posts (studio_id, author_member_id, author_staff_id, body, media_path, media_type, media)
  values (p_studio, (me->>'member')::uuid, (me->>'staff')::uuid, nullif(trim(p_body), ''), v->>'path', 'video', jsonb_build_array(v))
  returning id, status into v_id, v_status;
  return jsonb_build_object('id', v_id, 'status', v_status);
end $$;
revoke all on function public.social_reel(uuid, text, jsonb) from public, anon;
grant execute on function public.social_reel(uuid, text, jsonb) to authenticated;

-- The reels, newest first (approved ones, and your own while they wait), as the feed shows posts.
create or replace function public.social_reels(p_studio uuid, p_before timestamptz default null, p_limit int default 12)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.in_studio(p_studio) then raise exception 'Not a member of this gym'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'at') desc) from (
    select jsonb_build_object('id', p.id, 'author', app.person(p_studio, p.author_member_id, p.author_staff_id), 'body', p.body,
      'media', coalesce(p.media, jsonb_build_array(jsonb_build_object('kind', 'video', 'path', p.media_path))),
      'likes', (select count(*) from public.post_claps c where c.post_id = p.id),
      'liked', exists (select 1 from public.post_claps c where c.post_id = p.id and c.user_id = (select auth.uid())),
      'comments', (select count(*) from public.post_comments c where c.post_id = p.id and c.deleted_at is null),
      'status', p.status, 'at', p.created_at) x
    from public.community_posts p
    where p.studio_id = p_studio and p.deleted_at is null and p.challenge_id is null and p.media_type = 'video'
      and (p.status = 'active' or app.is_self(p.author_member_id) or (p.author_staff_id is not null and p.author_staff_id = app.my_staff_id(p_studio)))
      and (p_before is null or p.created_at < p_before)
    order by p.created_at desc
    limit least(greatest(coalesce(p_limit, 12), 1), 60)) y), '[]'::jsonb);
end $$;
revoke all on function public.social_reels(uuid, timestamptz, int) from public, anon;
grant execute on function public.social_reels(uuid, timestamptz, int) to authenticated;
