-- Part 56: direct messages (Chat in the client app, Messages for the team).
-- One-to-one conversations between people in the gym, kept by community profile key (no record ids reach members):
-- * members and the team message each other freely (care chat with coaches, the desk, the doctor);
-- * members message each other too (App Settings › Members can message each other, on unless turned off). A message
--   from a member the other doesn't follow arrives as a request: they accept by replying or tapping Accept, or delete
--   or block it. Until then the sender can send 3 messages;
-- * either side can block; a reported message goes to the front desk's notifications;
-- * members get an app notification for a new message (at most one per conversation every 30 minutes while unread).

create table if not exists public.dm_threads (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  a text not null,                       -- the two people's profile keys, a < b
  b text not null,
  started_by text not null,
  accepted boolean not null default false,
  last_at timestamptz not null default now(),
  last_text text,
  last_by text,
  a_read_at timestamptz,
  b_read_at timestamptz,
  a_hidden_at timestamptz,
  b_hidden_at timestamptz,
  a_blocked boolean not null default false,   -- a blocked b
  b_blocked boolean not null default false,   -- b blocked a
  a_notified_at timestamptz,
  b_notified_at timestamptz,
  created_at timestamptz not null default now(),
  unique (studio_id, a, b),
  check (a < b)
);
create index if not exists dm_threads_a_idx on public.dm_threads (studio_id, a, last_at desc);
create index if not exists dm_threads_b_idx on public.dm_threads (studio_id, b, last_at desc);
alter table public.dm_threads enable row level security;
revoke all on public.dm_threads from anon, authenticated;

create table if not exists public.dm_messages (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.dm_threads(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  sender text not null,
  body text not null check (length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index if not exists dm_messages_thread_idx on public.dm_messages (thread_id, created_at desc);
create index if not exists dm_messages_sender_idx on public.dm_messages (studio_id, sender, created_at desc);
alter table public.dm_messages enable row level security;
revoke all on public.dm_messages from anon, authenticated;

alter table public.staff_alerts drop constraint if exists staff_alerts_kind_check;
alter table public.staff_alerts add constraint staff_alerts_kind_check
  check (kind in ('signup', 'trial', 'callback', 'plan', 'referral', 'feedback', 'appointment', 'order', 'post', 'freeze', 'extension', 'booking', 'door', 'time', 'lead', 'food', 'health', 'message'));

-- A person by profile key, as the signed-in person may see them, and whether they can sign in to read messages.
create or replace function app.dm_person(p_studio uuid, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when left(p_key, 1) = 's' then
      (select app.person(p_studio, null, st.id) || jsonb_build_object('role', st.role::text, 'title', coalesce(nullif(st.designation, ''), nullif(st.title, '')),
         'reachable', st.user_id is not null and st.active)
       from public.staff st where st.studio_id = p_studio and app.person_key(null, st.id) = p_key limit 1)
    else
      (select app.person(p_studio, m.id, null) || jsonb_build_object('reachable', m.user_id is not null and m.deleted_at is null)
       from public.members m where m.studio_id = p_studio and m.deleted_at is null and app.person_key(m.id, null) = p_key limit 1) end;
$$;
revoke all on function app.dm_person(uuid, text) from public, anon, authenticated;

create or replace function app.dm_member_id(p_studio uuid, p_key text)
returns uuid language sql stable security definer set search_path = '' as $$
  select m.id from public.members m where left(p_key, 1) = 'm' and m.studio_id = p_studio and m.deleted_at is null and app.person_key(m.id, null) = p_key limit 1;
$$;
revoke all on function app.dm_member_id(uuid, text) from public, anon, authenticated;

-- A team login with more than one record (the owner who is also a coach) reads messages as its first record (owner,
-- then front desk, then coach), as everywhere else in the app; a message to any of its records goes there.
create or replace function app.dm_canon(p_studio uuid, p_key text)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce(case when left(p_key, 1) = 's' then (
    select app.person_key(null, p.id) from public.staff s
    join public.staff p on p.studio_id = s.studio_id and p.user_id = s.user_id and p.active
    where s.studio_id = p_studio and s.user_id is not null and app.person_key(null, s.id) = p_key
    order by case p.role when 'owner' then 0 when 'front_desk' then 1 when 'coach' then 2 else 3 end limit 1) end, p_key);
$$;
revoke all on function app.dm_canon(uuid, text) from public, anon, authenticated;

-- App Settings › Fitness Center Settings › Members can message each other (on unless the gym turns it off). Settings keep
-- only keys that have a default, so the default list gains it (the rest of the list stays as it is).
do $do$
declare v jsonb := app.default_center_settings();
begin
  if not v ? 'member_messages' then
    execute format('create or replace function app.default_center_settings() returns jsonb language sql immutable as %L',
      'select ' || quote_literal((v || '{"member_messages": true}'::jsonb)::text) || '::jsonb');
  end if;
end $do$;

-- Members may message each other unless the gym turned it off.
create or replace function app.dm_members_on(p_studio uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((app.center_setting(p_studio, 'member_messages') #>> '{}')::boolean, true);
$$;

-- One conversation as seen by me: who it's with, my read time, request and block states.
create or replace function app.dm_view(t public.dm_threads, p_me text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', t.id, 'with', app.dm_person(t.studio_id, case when t.a = p_me then t.b else t.a end),
    'last_text', t.last_text, 'last_at', t.last_at, 'last_mine', t.last_by = p_me,
    'unread', t.last_by is not null and t.last_by <> p_me and t.last_at > coalesce(case when t.a = p_me then t.a_read_at else t.b_read_at end, '-infinity'),
    'request', not t.accepted and t.started_by <> p_me, 'pending', not t.accepted and t.started_by = p_me,
    'blocked_me', case when t.a = p_me then t.b_blocked else t.a_blocked end,
    'blocked_them', case when t.a = p_me then t.a_blocked else t.b_blocked end);
$$;
revoke all on function app.dm_view(public.dm_threads, text) from public, anon, authenticated;

-- My conversations, newest first (hidden ones come back when a new message arrives).
create or replace function public.dm_inbox(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio);
begin
  if v_me is null then raise exception 'Sign in to see your messages'; end if;
  return coalesce((
    select jsonb_agg(app.dm_view(t, v_me) order by t.last_at desc)
    from (select * from public.dm_threads t
          where t.studio_id = p_studio and (t.a = v_me or t.b = v_me) and t.last_by is not null
            and t.last_at > coalesce(case when t.a = v_me then t.a_hidden_at else t.b_hidden_at end, '-infinity')
          order by t.last_at desc limit 200) t
    where app.dm_person(t.studio_id, case when t.a = v_me then t.b else t.a end) is not null), '[]');
end $$;
revoke all on function public.dm_inbox(uuid) from public, anon;
grant execute on function public.dm_inbox(uuid) to authenticated;

-- How many conversations have something new (requests included), for the badge.
create or replace function public.dm_unread(p_studio uuid)
returns int language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.dm_threads t, (select app.my_person_key(p_studio) as me) x
  where x.me is not null and t.studio_id = p_studio and (t.a = x.me or t.b = x.me) and t.last_by is not null and t.last_by <> x.me
    and t.last_at > coalesce(case when t.a = x.me then t.a_read_at else t.b_read_at end, '-infinity')
    and t.last_at > coalesce(case when t.a = x.me then t.a_hidden_at else t.b_hidden_at end, '-infinity')
    and not (case when t.a = x.me then t.a_blocked else t.b_blocked end);
$$;
revoke all on function public.dm_unread(uuid) from public, anon;
grant execute on function public.dm_unread(uuid) to authenticated;

-- Whether I may send to someone, and why not.
create or replace function app.dm_can_send(p_studio uuid, p_me text, p_to text, t public.dm_threads)
returns text language plpgsql stable security definer set search_path = '' as $$
declare p jsonb := app.dm_person(p_studio, p_to);
begin
  if p is null then return 'This person isn''t at the gym any more.'; end if;
  if not coalesce((p->>'reachable')::boolean, false) then return 'This person hasn''t signed in to the app yet.'; end if;
  if t.id is not null and (t.a_blocked or t.b_blocked) then
    return case when (t.a = p_me and t.a_blocked) or (t.b = p_me and t.b_blocked) then 'You blocked this person. Unblock them to send a message.'
                else 'You can''t message this person.' end;
  end if;
  if left(p_me, 1) = 'm' and left(p_to, 1) = 'm' and not app.dm_members_on(p_studio) then return 'Messages between members are turned off at this gym.'; end if;
  if t.id is not null and not t.accepted and t.started_by = p_me
     and (select count(*) from public.dm_messages x where x.thread_id = t.id and x.sender = p_me) >= 3 then
    return 'Wait for them to accept your message request.';
  end if;
  return null;
end $$;
revoke all on function app.dm_can_send(uuid, text, text, public.dm_threads) from public, anon, authenticated;

-- A conversation: by its id, or with a person (it may not exist yet). The latest 50 messages, or 50 before p_before.
-- Opening it marks it read.
create or replace function public.dm_thread(p_studio uuid, p_thread uuid default null, p_with text default null, p_before timestamptz default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio); t public.dm_threads; v_with text; v_person jsonb;
begin
  if v_me is null then raise exception 'Sign in to see your messages'; end if;
  if p_thread is not null then
    select * into t from public.dm_threads x where x.id = p_thread and x.studio_id = p_studio and (x.a = v_me or x.b = v_me);
    if t.id is null then raise exception 'Conversation not found'; end if;
    v_with := case when t.a = v_me then t.b else t.a end;
  else
    v_with := app.dm_canon(p_studio, p_with);
    if v_with is null or v_with = v_me then raise exception 'Choose someone to message'; end if;
    select * into t from public.dm_threads x where x.studio_id = p_studio and x.a = least(v_me, v_with) and x.b = greatest(v_me, v_with);
  end if;
  v_person := app.dm_person(p_studio, v_with);
  if v_person is null then raise exception 'This person isn''t at the gym any more.'; end if;
  if t.id is not null and p_before is null then
    update public.dm_threads x set a_read_at = case when x.a = v_me then now() else x.a_read_at end,
                                   b_read_at = case when x.b = v_me then now() else x.b_read_at end
    where x.id = t.id returning * into t;
  end if;
  return jsonb_build_object('thread', case when t.id is not null then app.dm_view(t, v_me) end, 'with', v_person,
    'cant_send', app.dm_can_send(p_studio, v_me, v_with, t),
    -- "Seen" only once a request is accepted (someone can read a request without the sender knowing).
    'read_upto', case when t.id is null or not t.accepted then null when t.a = v_me then t.b_read_at else t.a_read_at end,
    'messages', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'mine', x.sender = v_me, 'body', case when x.deleted_at is null then x.body end,
                                                             'deleted', x.deleted_at is not null, 'at', x.created_at) order by x.created_at)
                          from (select * from public.dm_messages m where t.id is not null and m.thread_id = t.id and (p_before is null or m.created_at < p_before)
                                order by m.created_at desc limit 50) x), '[]'),
    'more', t.id is not null and (select count(*) from public.dm_messages m where m.thread_id = t.id and (p_before is null or m.created_at < p_before)) > 50);
end $$;
revoke all on function public.dm_thread(uuid, uuid, text, timestamptz) from public, anon;
grant execute on function public.dm_thread(uuid, uuid, text, timestamptz) to authenticated;

-- Send a message (the conversation starts with the first one).
create or replace function public.dm_send(p_studio uuid, p_with text, p_body text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio); t public.dm_threads; v_body text := trim(coalesce(p_body, '')); v_why text;
  v_follows boolean; v_msg public.dm_messages; v_mid uuid; v_me_name text; v_new boolean := false;
begin
  if v_me is null then raise exception 'Sign in to send messages'; end if;
  p_with := app.dm_canon(p_studio, p_with);
  if p_with is null or p_with = v_me then raise exception 'Choose someone to message'; end if;
  if v_body = '' then raise exception 'Write a message first'; end if;
  if length(v_body) > 2000 then raise exception 'Keep a message under 2,000 characters'; end if;
  if (select count(*) from public.dm_messages m where m.studio_id = p_studio and m.sender = v_me and m.created_at > now() - interval '10 minutes') >= 40 then
    raise exception 'You''re sending a lot of messages. Wait a few minutes and try again.';
  end if;
  select * into t from public.dm_threads x where x.studio_id = p_studio and x.a = least(v_me, p_with) and x.b = greatest(v_me, p_with) for update;
  v_why := app.dm_can_send(p_studio, v_me, p_with, t);
  if v_why is not null then raise exception '%', v_why; end if;
  if t.id is null then
    if left(v_me, 1) = 'm' and (select count(*) from public.dm_threads x where x.studio_id = p_studio and x.started_by = v_me and x.created_at > now() - interval '1 day') >= 20 then
      raise exception 'You''ve started a lot of conversations today. Try again tomorrow.';
    end if;
    -- A request only between members, when the other doesn't follow the sender.
    v_follows := exists (select 1 from public.social_follows f where f.studio_id = p_studio and f.follower = p_with and f.followee = v_me);
    insert into public.dm_threads (studio_id, a, b, started_by, accepted)
    values (p_studio, least(v_me, p_with), greatest(v_me, p_with), v_me, not (left(v_me, 1) = 'm' and left(p_with, 1) = 'm') or v_follows)
    returning * into t;
    v_new := true;
  elsif not t.accepted and t.started_by <> v_me then
    t.accepted := true;   -- replying accepts the request
  end if;
  insert into public.dm_messages (thread_id, studio_id, sender, body) values (t.id, p_studio, v_me, v_body) returning * into v_msg;
  update public.dm_threads x set accepted = t.accepted, last_at = v_msg.created_at, last_text = left(v_body, 160), last_by = v_me,
    a_read_at = case when x.a = v_me then v_msg.created_at else x.a_read_at end, b_read_at = case when x.b = v_me then v_msg.created_at else x.b_read_at end
  where x.id = t.id returning * into t;
  -- An app notification for a member, at most one per conversation every 30 minutes while they haven't read it.
  v_mid := app.dm_member_id(p_studio, p_with);
  if v_mid is not null and coalesce(case when t.a = p_with then t.a_notified_at else t.b_notified_at end, '-infinity')
                           < greatest(coalesce(case when t.a = p_with then t.a_read_at else t.b_read_at end, '-infinity'), now() - interval '30 minutes') then
    v_me_name := app.dm_person(p_studio, v_me)->>'name';
    insert into public.notifications (studio_id, member_id, title, body)
    values (p_studio, v_mid, case when t.accepted then 'New message from ' || v_me_name else v_me_name || ' wants to send you a message' end, left(v_body, 140));
    update public.dm_threads x set a_notified_at = case when x.a = p_with then now() else x.a_notified_at end,
                                   b_notified_at = case when x.b = p_with then now() else x.b_notified_at end where x.id = t.id;
  end if;
  return jsonb_build_object('thread', t.id, 'new', v_new, 'message', jsonb_build_object('id', v_msg.id, 'mine', true, 'body', v_msg.body, 'deleted', false, 'at', v_msg.created_at));
end $$;
revoke all on function public.dm_send(uuid, text, text) from public, anon;
grant execute on function public.dm_send(uuid, text, text) to authenticated;

-- Accept a request, block or unblock, or remove a conversation from my list.
create or replace function public.dm_set(p_thread uuid, p_action text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare t public.dm_threads; v_me text;
begin
  select * into t from public.dm_threads where id = p_thread;
  if t.id is null then raise exception 'Conversation not found'; end if;
  v_me := app.my_person_key(t.studio_id);
  if v_me is null or (t.a <> v_me and t.b <> v_me) then raise exception 'Conversation not found'; end if;
  if p_action = 'accept' then
    if t.started_by = v_me then raise exception 'Only the person you wrote to can accept'; end if;
    update public.dm_threads set accepted = true where id = t.id returning * into t;
  elsif p_action in ('block', 'unblock') then
    update public.dm_threads x set a_blocked = case when x.a = v_me then p_action = 'block' else x.a_blocked end,
                                   b_blocked = case when x.b = v_me then p_action = 'block' else x.b_blocked end
    where x.id = t.id returning * into t;
  elsif p_action = 'hide' then
    update public.dm_threads x set a_hidden_at = case when x.a = v_me then now() else x.a_hidden_at end,
                                   b_hidden_at = case when x.b = v_me then now() else x.b_hidden_at end,
                                   a_read_at = case when x.a = v_me then now() else x.a_read_at end,
                                   b_read_at = case when x.b = v_me then now() else x.b_read_at end
    where x.id = t.id returning * into t;
  else
    raise exception 'Unknown action';
  end if;
  return app.dm_view(t, v_me);
end $$;
revoke all on function public.dm_set(uuid, text) from public, anon;
grant execute on function public.dm_set(uuid, text) to authenticated;

-- Delete my own message (it shows as deleted), or report someone else's to the front desk.
create or replace function public.dm_message(p_message uuid, p_action text, p_reason text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare m public.dm_messages; t public.dm_threads; v_me text; v_from jsonb; v_to jsonb;
begin
  select * into m from public.dm_messages where id = p_message;
  if m.id is null then raise exception 'Message not found'; end if;
  select * into t from public.dm_threads where id = m.thread_id;
  v_me := app.my_person_key(t.studio_id);
  if v_me is null or (t.a <> v_me and t.b <> v_me) then raise exception 'Message not found'; end if;
  if p_action = 'delete' then
    if m.sender <> v_me then raise exception 'You can delete only your own messages'; end if;
    update public.dm_messages set deleted_at = coalesce(deleted_at, now()) where id = m.id;
    if t.last_by = v_me and t.last_at = m.created_at then update public.dm_threads set last_text = 'Message deleted' where id = t.id; end if;
  elsif p_action = 'report' then
    if m.sender = v_me then raise exception 'You can''t report your own message'; end if;
    v_from := app.dm_person(t.studio_id, m.sender);
    v_to := app.dm_person(t.studio_id, v_me);
    perform app.add_alert(t.studio_id, 'message', app.dm_member_id(t.studio_id, m.sender),
      coalesce(v_to->>'name', 'Someone') || ' reported a message from ' || coalesce(v_from->>'name', 'someone'),
      '"' || left(m.body, 400) || '"' || coalesce(' Reason: ' || nullif(left(trim(p_reason), 200), '') || '.', ''), '/community', m.id);
  else
    raise exception 'Unknown action';
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.dm_message(uuid, text, text) from public, anon;
grant execute on function public.dm_message(uuid, text, text) to authenticated;

-- People I can message: the team first, then members (the people I follow and who follow me, or found by name).
create or replace function public.dm_people(p_studio uuid, p_q text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_me text := app.my_person_key(p_studio); v_q text := nullif(lower(trim(coalesce(p_q, ''))), ''); v_members boolean;
begin
  if v_me is null then raise exception 'Sign in to send messages'; end if;
  v_members := left(v_me, 1) = 's' or app.dm_members_on(p_studio);
  return coalesce((select jsonb_agg(p order by (p->>'staff')::boolean desc, p->>'name') from (
    select app.person(p_studio, null, st.id) || jsonb_build_object('role', st.role::text, 'title', coalesce(nullif(st.designation, ''), nullif(st.title, ''))) as p
    from (select distinct on (x.user_id) x.* from public.staff x
          where x.studio_id = p_studio and x.active and x.user_id is not null
          order by x.user_id, case x.role when 'owner' then 0 when 'front_desk' then 1 when 'coach' then 2 else 3 end) st
    where st.user_id <> (select auth.uid()) and (v_q is null or lower(st.full_name) like '%' || v_q || '%')
    union all
    select app.person(p_studio, m.id, null) from public.members m
    where v_members and m.studio_id = p_studio and m.deleted_at is null and m.user_id is not null and app.person_key(m.id, null) <> v_me
      and (case when v_q is not null then lower(case when left(v_me, 1) = 's' then m.full_name else app.public_name(m) end) like '%' || v_q || '%'
                else exists (select 1 from public.social_follows f where f.studio_id = p_studio
                             and ((f.follower = v_me and f.followee = app.person_key(m.id, null)) or (f.followee = v_me and f.follower = app.person_key(m.id, null)))) end)
    limit 60) x), '[]');
end $$;
revoke all on function public.dm_people(uuid, text) from public, anon;
grant execute on function public.dm_people(uuid, text) to authenticated;

-- The team opens a chat from a client's page: the client's profile key (only for the team).
create or replace function public.dm_member_key(p_studio uuid, p_member uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_staff(p_studio) then raise exception 'Only the team can open a client''s chat'; end if;
  return (select app.person_key(m.id, null) from public.members m where m.id = p_member and m.studio_id = p_studio and m.deleted_at is null);
end $$;
revoke all on function public.dm_member_key(uuid, uuid) from public, anon;
grant execute on function public.dm_member_key(uuid, uuid) to authenticated;
