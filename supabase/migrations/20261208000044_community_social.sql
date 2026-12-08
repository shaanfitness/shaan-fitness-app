-- Shaan Fitness · part 30: the community, like Instagram, inside the gym.
--
-- * Posts can carry up to 10 photos (swiped through). Comments, likes (the existing claps) and reporting a post.
-- * Stories: a photo with a line of text that lasts 24 hours, seen in a row of circles at the top; seen ones go grey.
-- * Each person has a community profile: a picture, a short line about them, their posts in a grid, and their training
--   this month (days at the gym, challenges joined) from the app. Other members still see a first name and an initial.
-- * Members' posts and stories follow the gym's approval setting (App Settings › Community: auto-approve); the team's
--   go up at once. Anyone can report a post; the desk gets a notification.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Photos, profiles, comments, stories
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.community_posts add column if not exists media jsonb;   -- [{"path", "w", "h"}], up to 10; media_path is the first
alter table public.members add column if not exists community_avatar text;
alter table public.members add column if not exists community_bio text;
alter table public.staff add column if not exists community_avatar text;
alter table public.members drop constraint if exists members_community_bio_check;
alter table public.members add constraint members_community_bio_check check (community_bio is null or length(community_bio) <= 150);

create table if not exists public.post_comments (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  post_id uuid not null references public.community_posts(id) on delete cascade,
  author_member_id uuid references public.members(id) on delete cascade,
  author_staff_id uuid references public.staff(id) on delete set null,
  body text not null check (length(trim(body)) between 1 and 1000),
  created_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index if not exists post_comments_post_idx on public.post_comments (post_id, created_at) where deleted_at is null;
alter table public.post_comments enable row level security;
revoke all on public.post_comments from anon, authenticated;

create table if not exists public.stories (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  author_member_id uuid references public.members(id) on delete cascade,
  author_staff_id uuid references public.staff(id) on delete set null,
  media_path text not null,
  w int, h int,
  caption text check (caption is null or length(caption) <= 200),
  status text not null default 'pending' check (status in ('pending', 'active', 'declined')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '24 hours',
  deleted_at timestamptz,
  check (author_member_id is not null or author_staff_id is not null)
);
create index if not exists stories_studio_idx on public.stories (studio_id, expires_at desc) where deleted_at is null;
alter table public.stories enable row level security;
revoke all on public.stories from anon, authenticated;

create table if not exists public.story_views (
  story_id uuid not null references public.stories(id) on delete cascade,
  user_id uuid not null,
  viewed_at timestamptz not null default now(),
  primary key (story_id, user_id)
);
alter table public.story_views enable row level security;
revoke all on public.story_views from anon, authenticated;

create table if not exists public.post_reports (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  post_id uuid not null references public.community_posts(id) on delete cascade,
  user_id uuid not null,
  reason text,
  created_at timestamptz not null default now(),
  unique (post_id, user_id)
);
alter table public.post_reports enable row level security;
revoke all on public.post_reports from anon, authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time'));

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Who is posting
-- ---------------------------------------------------------------------------------------------------------------------
-- The signed-in person in this gym: a team member (staff id) or a member (member id).
create or replace function app.me_in(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case
    when app.my_staff_id(p_studio) is not null then jsonb_build_object('staff', app.my_staff_id(p_studio))
    else (select jsonb_build_object('member', m.id) from public.members m where m.studio_id = p_studio and m.user_id = (select auth.uid()) and m.deleted_at is null
          order by m.created_at limit 1) end;
$$;

-- A stable key for a person's community profile (no record ids are shown to other members).
create or replace function app.person_key(p_member uuid, p_staff uuid)
returns text language sql immutable as $$
  select case when p_staff is not null then 's' || left(md5('staff:' || p_staff::text), 16) else 'm' || left(md5('member:' || p_member::text), 16) end;
$$;

create or replace function app.person(p_studio uuid, p_member uuid, p_staff uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when p_staff is not null then
      (select jsonb_build_object('key', app.person_key(null, st.id), 'name', st.full_name, 'avatar', st.community_avatar, 'staff', true,
         'mine', st.user_id = (select auth.uid())) from public.staff st where st.id = p_staff)
    else
      (select jsonb_build_object('key', app.person_key(m.id, null), 'name', case when app.is_staff(p_studio) then m.full_name else app.public_name(m) end,
         'avatar', m.community_avatar, 'staff', false, 'mine', m.user_id = (select auth.uid())) from public.members m where m.id = p_member) end;
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. The feed
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.social_feed(p_studio uuid, p_before timestamptz default null, p_limit int default 20, p_person text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.in_studio(p_studio) then raise exception 'Not a member of this gym'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'at') desc) from (
    select jsonb_build_object('id', p.id, 'author', app.person(p_studio, p.author_member_id, p.author_staff_id), 'body', p.body,
      'media', coalesce(p.media, case when p.media_path is not null and p.media_type = 'image' then jsonb_build_array(jsonb_build_object('path', p.media_path)) else '[]'::jsonb end),
      'likes', (select count(*) from public.post_claps c where c.post_id = p.id),
      'liked', exists (select 1 from public.post_claps c where c.post_id = p.id and c.user_id = (select auth.uid())),
      'comments', (select count(*) from public.post_comments c where c.post_id = p.id and c.deleted_at is null),
      'status', p.status, 'at', p.created_at) x
    from public.community_posts p
    where p.studio_id = p_studio and p.deleted_at is null and p.challenge_id is null
      and (p.status = 'active' or app.is_self(p.author_member_id) or (p.author_staff_id is not null and p.author_staff_id = app.my_staff_id(p_studio)))
      and (p_before is null or p.created_at < p_before)
      and (p_person is null or app.person_key(p.author_member_id, p.author_staff_id) = p_person)
    order by p.created_at desc
    limit least(greatest(coalesce(p_limit, 20), 1), 60)) y), '[]'::jsonb);
end $$;
revoke all on function public.social_feed(uuid, timestamptz, int, text) from public, anon;
grant execute on function public.social_feed(uuid, timestamptz, int, text) to authenticated;

-- A new post with up to 10 photos.
create or replace function public.social_post(p_studio uuid, p_body text, p_media jsonb default '[]')
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio); v_media jsonb := coalesce(p_media, '[]'::jsonb); v_id uuid; v_status text; e jsonb;
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if jsonb_typeof(v_media) <> 'array' or jsonb_array_length(v_media) > 10 then raise exception 'Up to 10 photos in a post'; end if;
  for e in select * from jsonb_array_elements(v_media) loop
    if split_part(coalesce(e->>'path', ''), '/', 1) <> p_studio::text then raise exception 'That picture is not this gym''s'; end if;
  end loop;
  if nullif(trim(coalesce(p_body, '')), '') is null and jsonb_array_length(v_media) = 0 then raise exception 'Add a photo or write something'; end if;
  if length(coalesce(p_body, '')) > 2200 then raise exception 'A post is at most 2,200 characters'; end if;
  insert into public.community_posts (studio_id, author_member_id, author_staff_id, body, media_path, media_type, media)
  values (p_studio, (me->>'member')::uuid, (me->>'staff')::uuid, nullif(trim(p_body), ''),
          v_media->0->>'path', case when jsonb_array_length(v_media) > 0 then 'image' end, case when jsonb_array_length(v_media) > 0 then v_media end)
  returning id, status into v_id, v_status;
  return jsonb_build_object('id', v_id, 'status', v_status);
end $$;
revoke all on function public.social_post(uuid, text, jsonb) from public, anon;
grant execute on function public.social_post(uuid, text, jsonb) to authenticated;

create or replace function public.social_delete_post(p_post uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare p public.community_posts;
begin
  select * into p from public.community_posts where id = p_post;
  if p.id is null then return; end if;
  if not (app.is_self(p.author_member_id) or (p.author_staff_id is not null and p.author_staff_id = app.my_staff_id(p.studio_id)) or app.is_desk(p.studio_id)) then
    raise exception 'Only the author or the front desk can delete this post';
  end if;
  update public.community_posts set deleted_at = now() where id = p_post;
end $$;
revoke all on function public.social_delete_post(uuid) from public, anon;
grant execute on function public.social_delete_post(uuid) to authenticated;

create or replace function public.report_post(p_post uuid, p_reason text default null)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare p public.community_posts;
begin
  select * into p from public.community_posts where id = p_post and deleted_at is null;
  if p.id is null or not app.in_studio(p.studio_id) then raise exception 'Post not found'; end if;
  insert into public.post_reports (studio_id, post_id, user_id, reason) values (p.studio_id, p.id, (select auth.uid()), left(nullif(trim(p_reason), ''), 300))
  on conflict (post_id, user_id) do nothing;
  if found then
    perform app.add_alert(p.studio_id, 'post', p.author_member_id, 'A post was reported', coalesce(left(nullif(trim(p_reason), ''), 300), 'No reason given')
      || '. Post: ' || left(coalesce(p.body, 'a photo'), 120), '/community', p.id);
  end if;
end $$;
revoke all on function public.report_post(uuid, text) from public, anon;
grant execute on function public.report_post(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 4. Comments
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.post_comment_list(p_post uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare p public.community_posts;
begin
  select * into p from public.community_posts where id = p_post and deleted_at is null;
  if p.id is null or not app.in_studio(p.studio_id) then raise exception 'Post not found'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'author', app.person(p.studio_id, c.author_member_id, c.author_staff_id), 'body', c.body, 'at', c.created_at,
                                                     'mine', app.is_self(c.author_member_id) or (c.author_staff_id is not null and c.author_staff_id = app.my_staff_id(p.studio_id)))
                                   order by c.created_at)
                   from public.post_comments c where c.post_id = p.id and c.deleted_at is null), '[]'::jsonb);
end $$;
revoke all on function public.post_comment_list(uuid) from public, anon;
grant execute on function public.post_comment_list(uuid) to authenticated;

create or replace function public.post_comment(p_post uuid, p_body text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare p public.community_posts; me jsonb;
begin
  select * into p from public.community_posts where id = p_post and deleted_at is null and status = 'active';
  if p.id is null or not app.in_studio(p.studio_id) then raise exception 'Post not found'; end if;
  me := app.me_in(p.studio_id);
  if nullif(trim(coalesce(p_body, '')), '') is null then raise exception 'Write a comment'; end if;
  insert into public.post_comments (studio_id, post_id, author_member_id, author_staff_id, body)
  values (p.studio_id, p.id, (me->>'member')::uuid, (me->>'staff')::uuid, left(trim(p_body), 1000));
  return public.post_comment_list(p_post);
end $$;
revoke all on function public.post_comment(uuid, text) from public, anon;
grant execute on function public.post_comment(uuid, text) to authenticated;

create or replace function public.post_comment_delete(p_comment uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare c public.post_comments;
begin
  select * into c from public.post_comments where id = p_comment;
  if c.id is null then return; end if;
  if not (app.is_self(c.author_member_id) or (c.author_staff_id is not null and c.author_staff_id = app.my_staff_id(c.studio_id)) or app.is_desk(c.studio_id)) then
    raise exception 'Only the author or the front desk can delete this comment';
  end if;
  update public.post_comments set deleted_at = now() where id = c.id;
end $$;
revoke all on function public.post_comment_delete(uuid) from public, anon;
grant execute on function public.post_comment_delete(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 5. Stories
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.story_add(p_studio uuid, p_path text, p_w int default null, p_h int default null, p_caption text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio); v_id uuid; v_status text;
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if split_part(coalesce(p_path, ''), '/', 1) <> p_studio::text then raise exception 'That picture is not this gym''s'; end if;
  v_status := case when me ? 'staff' or coalesce((app.center_setting(p_studio, 'auto_approve_community') #>> '{}')::boolean, false) then 'active' else 'pending' end;
  insert into public.stories (studio_id, author_member_id, author_staff_id, media_path, w, h, caption, status)
  values (p_studio, (me->>'member')::uuid, (me->>'staff')::uuid, p_path, p_w, p_h, left(nullif(trim(p_caption), ''), 200), v_status)
  returning id into v_id;
  if v_status = 'pending' then
    perform app.add_alert(p_studio, 'post', (me->>'member')::uuid,
      (select m.full_name from public.members m where m.id = (me->>'member')::uuid) || ' added a story', coalesce(left(nullif(trim(p_caption), ''), 200), 'A photo'),
      '/community', v_id);
  end if;
  return jsonb_build_object('id', v_id, 'status', v_status);
end $$;
revoke all on function public.story_add(uuid, text, int, int, text) from public, anon;
grant execute on function public.story_add(uuid, text, int, int, text) to authenticated;

-- The stories of the last 24 hours, by person: theirs first, then the ones not seen yet.
create or replace function public.story_rings(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.in_studio(p_studio) then raise exception 'Not a member of this gym'; end if;
  return coalesce((select jsonb_agg(g order by (g->'author'->>'mine')::boolean desc, (g->>'seen')::boolean, (g->>'last') desc) from (
    select jsonb_build_object('author', app.person(p_studio, s.author_member_id, s.author_staff_id),
      'seen', bool_and(exists (select 1 from public.story_views v where v.story_id = s.id and v.user_id = (select auth.uid()))),
      'last', max(s.created_at),
      'items', jsonb_agg(jsonb_build_object('id', s.id, 'path', s.media_path, 'w', s.w, 'h', s.h, 'caption', s.caption, 'at', s.created_at, 'status', s.status,
                                            'views', case when app.is_self(s.author_member_id) or s.author_staff_id = app.my_staff_id(p_studio) or app.is_desk(p_studio)
                                                          then (select count(*) from public.story_views v where v.story_id = s.id
                                                                and v.user_id is distinct from coalesce((select m.user_id from public.members m where m.id = s.author_member_id),
                                                                                                         (select st.user_id from public.staff st where st.id = s.author_staff_id))) end) order by s.created_at)) g
    from public.stories s
    where s.studio_id = p_studio and s.deleted_at is null and s.expires_at > now()
      and (s.status = 'active' or app.is_self(s.author_member_id) or (s.author_staff_id is not null and s.author_staff_id = app.my_staff_id(p_studio)))
    group by s.author_member_id, s.author_staff_id) x), '[]'::jsonb);
end $$;
revoke all on function public.story_rings(uuid) from public, anon;
grant execute on function public.story_rings(uuid) to authenticated;

create or replace function public.story_seen(p_story uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.stories;
begin
  select * into s from public.stories where id = p_story and deleted_at is null;
  if s.id is null or not app.in_studio(s.studio_id) then return; end if;
  insert into public.story_views (story_id, user_id) values (s.id, (select auth.uid())) on conflict do nothing;
end $$;
revoke all on function public.story_seen(uuid) from public, anon;
grant execute on function public.story_seen(uuid) to authenticated;

create or replace function public.story_delete(p_story uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.stories;
begin
  select * into s from public.stories where id = p_story;
  if s.id is null then return; end if;
  if not (app.is_self(s.author_member_id) or (s.author_staff_id is not null and s.author_staff_id = app.my_staff_id(s.studio_id)) or app.is_desk(s.studio_id)) then
    raise exception 'Only the author or the front desk can delete this story';
  end if;
  update public.stories set deleted_at = now() where id = s.id;
end $$;
revoke all on function public.story_delete(uuid) from public, anon;
grant execute on function public.story_delete(uuid) to authenticated;

-- The desk approves or declines a waiting story.
create or replace function public.story_decide(p_story uuid, p_active boolean)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.stories;
begin
  select * into s from public.stories where id = p_story;
  if s.id is null then return; end if;
  if not app.is_desk(s.studio_id) then raise exception 'Only the front desk can approve stories'; end if;
  update public.stories set status = case when p_active then 'active' else 'declined' end where id = s.id;
  update public.staff_alerts set done_at = now(), done_by = app.my_staff_id(s.studio_id) where ref_id = s.id and done_at is null;
end $$;
revoke all on function public.story_decide(uuid, boolean) from public, anon;
grant execute on function public.story_decide(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- 6. Profiles
-- ---------------------------------------------------------------------------------------------------------------------
create or replace function public.social_profile(p_studio uuid, p_person text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio); v_member uuid; v_staff uuid; v_month date;
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if p_person is null then v_member := (me->>'member')::uuid; v_staff := (me->>'staff')::uuid;
  elsif left(p_person, 1) = 's' then
    select st.id into v_staff from public.staff st where st.studio_id = p_studio and app.person_key(null, st.id) = p_person;
  else
    select m.id into v_member from public.members m where m.studio_id = p_studio and m.deleted_at is null and app.person_key(m.id, null) = p_person;
  end if;
  if v_member is null and v_staff is null then return null; end if;
  v_month := date_trunc('month', app.today(p_studio))::date;
  return app.person(p_studio, v_member, v_staff) || jsonb_build_object(
    'bio', case when v_member is not null then (select community_bio from public.members where id = v_member) end,
    'title', case when v_staff is not null then (select coalesce(nullif(designation, ''), 'Coach') from public.staff where id = v_staff) end,
    'posts', (select count(*) from public.community_posts p where p.studio_id = p_studio and p.deleted_at is null and p.challenge_id is null and p.status = 'active'
                and p.author_member_id is not distinct from v_member and p.author_staff_id is not distinct from v_staff),
    'likes', (select count(*) from public.post_claps c join public.community_posts p on p.id = c.post_id where p.deleted_at is null
                and p.author_member_id is not distinct from v_member and p.author_staff_id is not distinct from v_staff),
    'days', case when v_member is not null then (select count(distinct a.date) from public.attendance a where a.member_id = v_member and a.status = 'present' and a.date >= v_month)
                 else (select count(distinct a.date) from public.staff_attendance a where a.staff_id = v_staff and a.date >= v_month) end,
    'challenges', case when v_member is not null then (select count(*) from public.challenge_participants cp where cp.member_id = v_member) else 0 end);
end $$;
revoke all on function public.social_profile(uuid, text) from public, anon;
grant execute on function public.social_profile(uuid, text) to authenticated;

create or replace function public.save_social_profile(p_studio uuid, p_avatar text default null, p_bio text default null, p_clear_avatar boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me jsonb := app.me_in(p_studio);
begin
  if me is null then raise exception 'Not a member of this gym'; end if;
  if p_avatar is not null and split_part(p_avatar, '/', 1) <> p_studio::text then raise exception 'That picture is not this gym''s'; end if;
  if length(coalesce(p_bio, '')) > 150 then raise exception 'A line of at most 150 characters'; end if;
  if me ? 'staff' then
    update public.staff set community_avatar = case when p_clear_avatar then null else coalesce(p_avatar, community_avatar) end where id = (me->>'staff')::uuid;
  else
    update public.members set community_avatar = case when p_clear_avatar then null else coalesce(p_avatar, community_avatar) end,
      community_bio = case when p_bio is null then community_bio else nullif(trim(p_bio), '') end
    where id = (me->>'member')::uuid;
  end if;
  return public.social_profile(p_studio, null);
end $$;
revoke all on function public.save_social_profile(uuid, text, text, boolean) from public, anon;
grant execute on function public.save_social_profile(uuid, text, text, boolean) to authenticated;
