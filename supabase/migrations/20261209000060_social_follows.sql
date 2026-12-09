-- Part 46 (9 Dec 2026): follow people in the gym's community. Profiles show followers and following and a Follow
-- button; the community has "Everyone" and "Following" (the people you follow, and you). Follows are kept by profile key,
-- so no record ids reach other members.

create table if not exists public.social_follows (
  studio_id uuid not null references public.studios(id) on delete cascade,
  follower text not null,
  followee text not null,
  created_at timestamptz not null default now(),
  primary key (studio_id, follower, followee),
  check (follower <> followee)
);
create index if not exists social_follows_followee_idx on public.social_follows (studio_id, followee);
alter table public.social_follows enable row level security;
revoke all on public.social_follows from anon, authenticated;

create or replace function app.my_person_key(p_studio uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when me ? 'staff' then app.person_key(null, (me->>'staff')::uuid) when me ? 'member' then app.person_key((me->>'member')::uuid, null) end
  from (select app.me_in(p_studio) as me) x;
$$;
revoke all on function app.my_person_key(uuid) from public, anon, authenticated;

-- A profile key of someone in this gym (a member who hasn't left, or a team member).
create or replace function app.person_exists(p_studio uuid, p_key text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when left(p_key, 1) = 's' then exists (select 1 from public.staff st where st.studio_id = p_studio and app.person_key(null, st.id) = p_key)
              else exists (select 1 from public.members m where m.studio_id = p_studio and m.deleted_at is null and app.person_key(m.id, null) = p_key) end;
$$;
revoke all on function app.person_exists(uuid, text) from public, anon, authenticated;

create or replace function public.social_follow(p_studio uuid, p_person text, p_on boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio);
begin
  if v_me is null then raise exception 'Not a member of this gym'; end if;
  if p_person is null or p_person = v_me then raise exception 'You can''t follow yourself'; end if;
  if not app.person_exists(p_studio, p_person) then raise exception 'Profile not found'; end if;
  if p_on then
    insert into public.social_follows (studio_id, follower, followee) values (p_studio, v_me, p_person) on conflict do nothing;
  else
    delete from public.social_follows where studio_id = p_studio and follower = v_me and followee = p_person;
  end if;
  return jsonb_build_object('followed', p_on, 'followers', (select count(*) from public.social_follows where studio_id = p_studio and followee = p_person));
end $$;
revoke all on function public.social_follow(uuid, text, boolean) from public, anon;
grant execute on function public.social_follow(uuid, text, boolean) to authenticated;

-- The "Following" feed: the posts of the people you follow, and yours (as social_feed shows them).
create or replace function public.social_following_feed(p_studio uuid, p_before timestamptz default null, p_limit int default 20)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio);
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
      and (app.person_key(p.author_member_id, p.author_staff_id) = v_me
           or exists (select 1 from public.social_follows f where f.studio_id = p_studio and f.follower = v_me
                        and f.followee = app.person_key(p.author_member_id, p.author_staff_id)))
    order by p.created_at desc
    limit least(greatest(coalesce(p_limit, 20), 1), 60)) y), '[]'::jsonb);
end $$;
revoke all on function public.social_following_feed(uuid, timestamptz, int) from public, anon;
grant execute on function public.social_following_feed(uuid, timestamptz, int) to authenticated;

-- Profiles: followers, following, and whether you follow them.
create or replace function public.social_follow_counts(p_studio uuid, p_person text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio); v_key text := coalesce(p_person, v_me);
begin
  if v_me is null then raise exception 'Not a member of this gym'; end if;
  return jsonb_build_object(
    'followers', (select count(*) from public.social_follows where studio_id = p_studio and followee = v_key),
    'following', (select count(*) from public.social_follows where studio_id = p_studio and follower = v_key),
    'followed', exists (select 1 from public.social_follows where studio_id = p_studio and follower = v_me and followee = v_key));
end $$;
revoke all on function public.social_follow_counts(uuid, text) from public, anon;
grant execute on function public.social_follow_counts(uuid, text) to authenticated;
