-- Part 86: phone notifications (Web Push), without the store apps.
-- Each person turns them on for each phone or computer (Settings › Notifications on this phone). The browser gives a
-- subscription (an address at Google, Apple, Mozilla or Microsoft, and the keys to encrypt for that phone); it's kept
-- here. What reaches them:
-- * clients: everything that lands in their app notifications (the gym's notices, new chat messages, online training,
--   welcome and plan news);
-- * the owner and front desk: the bell's alerts (the door that didn't open comes at once and stays on the screen);
-- * coaches: "For you" (bookings, cancellations, online check-ins) and new chat messages.
-- Messages wait in an outbox; every minute they go to the website (POST /push/send), which encrypts and signs each one
-- (the database has no cryptography for it) and posts it to the push service. The gym's notification keys (VAPID) are
-- made once by the website and kept with the studio's other secrets.

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  studio_id uuid references public.studios(id) on delete cascade,
  endpoint text not null unique check (endpoint ~ '^https://' and length(endpoint) <= 1000),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{80,100}$'),
  auth text not null check (auth ~ '^[A-Za-z0-9_-]{16,30}$'),
  device text check (device is null or length(device) <= 120),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  last_ok_at timestamptz,
  fails int not null default 0
);
create index if not exists push_subscriptions_user_idx on public.push_subscriptions (user_id);
alter table public.push_subscriptions enable row level security;
drop policy if exists push_subscriptions_own on public.push_subscriptions;
create policy push_subscriptions_own on public.push_subscriptions for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.push_subscriptions from anon;
grant select on public.push_subscriptions to authenticated;

-- What each person doesn't want on their phone (kinds: app, chat, alert, door, coach).
create table if not exists public.push_prefs (
  user_id uuid primary key,
  off text[] not null default '{}',
  updated_at timestamptz not null default now()
);
alter table public.push_prefs enable row level security;
drop policy if exists push_prefs_own on public.push_prefs;
create policy push_prefs_own on public.push_prefs for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.push_prefs from anon;
grant select on public.push_prefs to authenticated;

create table if not exists app.push_outbox (
  id bigserial primary key,
  studio_id uuid not null,
  user_id uuid not null,
  kind text not null,
  title text not null,
  body text,
  url text,
  tag text,
  urgent boolean not null default false,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  result text
);
create index if not exists push_outbox_wait_idx on app.push_outbox (created_at) where sent_at is null;
revoke all on app.push_outbox from public, anon, authenticated;

-- The gym's notification keys sit with its other secrets.
do $do$
declare c record; v_keys text[];
begin
  for c in select conname, pg_get_constraintdef(oid) def from pg_constraint where conrelid = 'public.studio_secrets'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%key%' loop
    select array_agg(distinct m[1]) into v_keys from regexp_matches(c.def, '''([a-z0-9_]+)''', 'g') m;
    if not ('push_vapid_private' = any (v_keys)) then
      execute format('alter table public.studio_secrets drop constraint %I', c.conname);
      execute format('alter table public.studio_secrets add constraint %I check (key = any (%L::text[]))', c.conname,
        array(select distinct k from unnest(v_keys || array['push_vapid_public', 'push_vapid_private']) k order by 1));
    end if;
  end loop;
end $do$;

-- The website's address for the relay, as for WhatsApp and email.
create or replace function app.push_http(p_studio uuid, p_path text, p_body text, p_timeout_ms int default 12000)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_site text := app.app_links(p_studio)->>'site';
begin
  if coalesce(v_site, '') !~ '^https://[A-Za-z0-9.-]+$' then raise exception 'The website address (Fitness Center Settings › Links) is needed for phone notifications'; end if;
  return app.http_full('POST', v_site || p_path, '{}', 'application/json', p_body, p_timeout_ms);
end $$;
revoke all on function app.push_http(uuid, text, text, int) from public, anon, authenticated;

-- The gym's notification keys, made once.
create or replace function app.push_keys(p_studio uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_pub text; v_priv text; r jsonb; j jsonb;
begin
  select max(value) filter (where key = 'push_vapid_public'), max(value) filter (where key = 'push_vapid_private') into v_pub, v_priv
  from public.studio_secrets where studio_id = p_studio and key in ('push_vapid_public', 'push_vapid_private');
  if v_pub is null or v_priv is null then
    r := app.push_http(p_studio, '/push/keys', '{}', 15000);
    j := app.try_json(r->>'body');
    if (r->>'status')::int <> 200 or coalesce(j->>'public', '') !~ '^[A-Za-z0-9_-]{86,88}$' or coalesce(j->>'private', '') !~ '^[A-Za-z0-9_-]{42,44}$' then
      raise exception 'Phone notifications aren''t ready: the website didn''t make the keys (%).', coalesce(r->>'status', '?');
    end if;
    v_pub := j->>'public'; v_priv := j->>'private';
    insert into public.studio_secrets (studio_id, key, value) values (p_studio, 'push_vapid_public', v_pub), (p_studio, 'push_vapid_private', v_priv)
    on conflict (studio_id, key) do update set value = excluded.value, updated_at = now();
  end if;
  return jsonb_build_object('public', v_pub, 'private', v_priv);
end $$;
revoke all on function app.push_keys(uuid) from public, anon, authenticated;

create or replace function app.push_my_studio()
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select s.studio_id from public.staff s where s.user_id = (select auth.uid()) and s.active and s.deleted_at is null order by s.created_at limit 1),
    (select m.studio_id from public.members m where m.user_id = (select auth.uid()) and m.deleted_at is null order by m.created_at limit 1));
$$;
revoke all on function app.push_my_studio() from public, anon, authenticated;

-- For the app: the gym's public key (the browser needs it to subscribe), whether this person has a phone on, and what
-- they turned off.
create or replace function public.push_config()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.push_my_studio();
begin
  if (select auth.uid()) is null or v_studio is null then raise exception 'Sign in first'; end if;
  return jsonb_build_object('public_key', app.push_keys(v_studio)->>'public',
    'devices', (select count(*) from public.push_subscriptions where user_id = (select auth.uid())),
    'off', coalesce((select to_jsonb(off) from public.push_prefs where user_id = (select auth.uid())), '[]'::jsonb));
end $$;

create or replace function public.push_subscribe(p jsonb)
returns uuid language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid; v_studio uuid := app.push_my_studio();
begin
  if (select auth.uid()) is null or v_studio is null then raise exception 'Sign in first'; end if;
  if coalesce(p->>'endpoint', '') !~ '^https://' then raise exception 'This browser gave no notification address'; end if;
  -- The phone belongs to whoever is signed in on it now.
  insert into public.push_subscriptions (user_id, studio_id, endpoint, p256dh, auth, device)
  values ((select auth.uid()), v_studio, p->>'endpoint', p->'keys'->>'p256dh', p->'keys'->>'auth', left(nullif(trim(coalesce(p->>'device', '')), ''), 120))
  on conflict (endpoint) do update set user_id = excluded.user_id, studio_id = excluded.studio_id, p256dh = excluded.p256dh, auth = excluded.auth,
    device = coalesce(excluded.device, push_subscriptions.device), last_seen_at = now(), fails = 0
  returning id into v_id;
  -- Ten phones and computers a person at most: the oldest goes.
  delete from public.push_subscriptions x where x.user_id = (select auth.uid()) and x.id in (
    select y.id from public.push_subscriptions y where y.user_id = (select auth.uid()) order by y.last_seen_at desc offset 10);
  return v_id;
end $$;

create or replace function public.push_unsubscribe(p_endpoint text)
returns void language sql volatile security definer set search_path = '' as $$
  delete from public.push_subscriptions where endpoint = p_endpoint and user_id = (select auth.uid());
$$;

create or replace function public.push_prefs_save(p_off text[])
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then raise exception 'Sign in first'; end if;
  insert into public.push_prefs (user_id, off) values ((select auth.uid()),
    array(select distinct k from unnest(coalesce(p_off, '{}')) k where k in ('app', 'chat', 'alert', 'door', 'coach')))
  on conflict (user_id) do update set off = excluded.off, updated_at = now();
end $$;

-- Put a notification in the outbox for these people (those with a phone on, who haven't turned this kind off).
create or replace function app.push_queue(p_studio uuid, p_users uuid[], p_kind text, p_title text, p_body text, p_url text, p_tag text, p_urgent boolean default false)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_n int;
begin
  insert into app.push_outbox (studio_id, user_id, kind, title, body, url, tag, urgent)
  select p_studio, u, p_kind, left(coalesce(nullif(trim(p_title), ''), 'Shaan Fitness'), 120), left(p_body, 400), coalesce(p_url, '/'), left(p_tag, 60), coalesce(p_urgent, false)
  from (select distinct unnest(p_users) u) x
  where u is not null
    and exists (select 1 from public.push_subscriptions s where s.user_id = x.u)
    and not exists (select 1 from public.push_prefs f where f.user_id = x.u and p_kind = any (f.off));
  get diagnostics v_n = row_count;
  if v_n > 0 and coalesce(p_urgent, false) then
    begin perform app.push_flush(50, 6000); exception when others then raise notice 'push now: %', sqlerrm; end;
  end if;
  return v_n;
end $$;
revoke all on function app.push_queue(uuid, uuid[], text, text, text, text, text, boolean) from public, anon, authenticated;

-- Send what's waiting: up to p_max messages, in batches of 100 per studio.
create or replace function app.push_flush(p_max int default 300, p_timeout_ms int default 12000)
returns int language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid; v_keys jsonb; v_rows bigint[]; v_msgs jsonb; v_map jsonb; r jsonb; v_res jsonb; v_sent int := 0; i int; v_st int;
begin
  update app.push_outbox set sent_at = now(), result = 'expired' where sent_at is null and created_at < now() - interval '1 day';
  for v_studio in select distinct o.studio_id from app.push_outbox o where o.sent_at is null loop
    exit when v_sent >= p_max;
    select array_agg(o.id order by o.urgent desc, o.id) into v_rows from (
      select o.id, o.urgent from app.push_outbox o where o.studio_id = v_studio and o.sent_at is null order by o.urgent desc, o.id limit 60 for update skip locked) o;
    continue when v_rows is null;
    select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth, 'urgency', case when o.urgent then 'high' else 'normal' end,
             'ttl', case when o.urgent then 600 else 86400 end, 'topic', case when o.tag ~ '^[A-Za-z0-9_-]{1,32}$' then o.tag end,
             'payload', jsonb_build_object('title', o.title, 'body', coalesce(o.body, ''), 'url', o.url, 'tag', o.tag, 'urgent', o.urgent, 'kind', o.kind)) order by o.id, s.id), '[]'::jsonb),
           coalesce(jsonb_agg(jsonb_build_object('o', o.id, 's', s.id) order by o.id, s.id), '[]'::jsonb)
      into v_msgs, v_map
    from (select * from app.push_outbox where id = any (v_rows)) o join public.push_subscriptions s on s.user_id = o.user_id;
    if jsonb_array_length(v_msgs) = 0 then
      update app.push_outbox set sent_at = now(), result = 'no phone' where id = any (v_rows);
      continue;
    end if;
    begin
      v_keys := app.push_keys(v_studio);
      r := app.push_http(v_studio, '/push/send', jsonb_build_object('vapid', jsonb_build_object('public', v_keys->>'public', 'private', v_keys->>'private',
             'subject', coalesce(app.app_links(v_studio)->>'site', 'https://www.shaanfitness.com')), 'messages', v_msgs)::text, p_timeout_ms);
      v_res := app.try_json(r->>'body')->'results';
    exception when others then
      update app.push_outbox set result = left('not sent: ' || sqlerrm, 300) where id = any (v_rows);
      raise notice 'push: %', sqlerrm;
      continue;
    end;
    if (r->>'status')::int <> 200 or jsonb_typeof(v_res) <> 'array' then
      update app.push_outbox set result = left('website answered ' || coalesce(r->>'status', '?'), 300) where id = any (v_rows);
      continue;
    end if;
    for i in 0 .. jsonb_array_length(v_map) - 1 loop
      v_st := coalesce((v_res->i->>'status')::int, 0);
      if v_st between 200 and 299 then
        update public.push_subscriptions set last_ok_at = now(), fails = 0 where id = (v_map->i->>'s')::uuid;
        v_sent := v_sent + 1;
      elsif v_st in (404, 410) then
        delete from public.push_subscriptions where id = (v_map->i->>'s')::uuid;   -- the phone turned them off or the app was removed
      else
        update public.push_subscriptions set fails = fails + 1 where id = (v_map->i->>'s')::uuid;
      end if;
    end loop;
    delete from public.push_subscriptions where fails >= 8;
    update app.push_outbox o set sent_at = now(), result = (
      select string_agg(coalesce(v_res->((e.n - 1)::int)->>'status', '?'), ' ')
      from jsonb_array_elements(v_map) with ordinality e(x, n) where (e.x->>'o')::bigint = o.id)
    where o.id = any (v_rows);
  end loop;
  delete from app.push_outbox where sent_at < now() - interval '14 days';
  return v_sent;
end $$;
revoke all on function app.push_flush(int, int) from public, anon, authenticated;

-- "Send me a test": a notification to this person's phones now.
create or replace function public.push_test()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_studio uuid := app.push_my_studio(); v_n int; v_sent int;
begin
  if (select auth.uid()) is null or v_studio is null then raise exception 'Sign in first'; end if;
  if (select count(*) from app.push_outbox where user_id = (select auth.uid()) and kind = 'test' and created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'Five tests in ten minutes is the most. Try again later.';
  end if;
  insert into app.push_outbox (studio_id, user_id, kind, title, body, url, tag)
  values (v_studio, (select auth.uid()), 'test', 'Notifications are on', 'This is how Shaan Fitness reaches you on this phone.', '/', 'test');
  get diagnostics v_n = row_count;
  v_sent := app.push_flush(20, 10000);
  return jsonb_build_object('sent', v_sent, 'result', (select result from app.push_outbox where user_id = (select auth.uid()) and kind = 'test' order by id desc limit 1));
end $$;
revoke all on function public.push_config(), public.push_subscribe(jsonb), public.push_unsubscribe(text), public.push_prefs_save(text[]), public.push_test() from public, anon;
grant execute on function public.push_config(), public.push_subscribe(jsonb), public.push_unsubscribe(text), public.push_prefs_save(text[]), public.push_test() to authenticated;

-- What goes out ------------------------------------------------------------------------------------------------------
-- A client's app notification.
create or replace function app.push_on_notification()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_user uuid; v_chat boolean;
begin
  select m.user_id into v_user from public.members m where m.id = new.member_id;
  if v_user is null then return null; end if;
  v_chat := new.title like 'New message from %' or new.title like '% wants to send you a message';
  perform app.push_queue(new.studio_id, array[v_user], case when v_chat then 'chat' else 'app' end, new.title, new.body,
    case when v_chat then '/app/chat' else '/app/notifications' end, case when v_chat then 'chat' else 'n' || left(replace(new.id::text, '-', ''), 12) end);
  return null;
exception when others then raise notice 'push notification: %', sqlerrm; return null;
end $$;
drop trigger if exists notifications_push on public.notifications;
create trigger notifications_push after insert on public.notifications for each row execute function app.push_on_notification();

-- The bell's alerts, for the owner and the front desk. The door that didn't open goes at once and stays on screen.
create or replace function app.push_on_alert()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_door boolean := new.kind = 'door' and new.title like 'Open the door for %';
begin
  perform app.push_queue(new.studio_id,
    array(select s.user_id from public.staff s where s.studio_id = new.studio_id and s.active and s.deleted_at is null and s.user_id is not null
          and s.role in ('owner', 'front_desk')),
    case when new.kind = 'door' then 'door' else 'alert' end, new.title, new.body, coalesce(nullif(new.link, ''), '/notifications'),
    case when v_door then 'door' else 'a' || left(replace(new.id::text, '-', ''), 12) end, v_door);
  return null;
exception when others then raise notice 'push alert: %', sqlerrm; return null;
end $$;
drop trigger if exists staff_alerts_push on public.staff_alerts;
create trigger staff_alerts_push after insert on public.staff_alerts for each row execute function app.push_on_alert();

-- A coach's "For you".
create or replace function app.push_on_coach_notice()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform app.push_queue(new.studio_id, array(select s.user_id from public.staff s where s.id = new.staff_id and s.user_id is not null),
    'coach', new.title, new.body, coalesce(nullif(new.link, ''), '/coach'), 'c' || left(replace(new.id::text, '-', ''), 12));
  return null;
exception when others then raise notice 'push coach: %', sqlerrm; return null;
end $$;
drop trigger if exists coach_notices_push on public.coach_notices;
create trigger coach_notices_push after insert on public.coach_notices for each row execute function app.push_on_coach_notice();

-- A chat message to someone on the team (clients hear of theirs through their app notifications).
create or replace function app.push_on_dm()
returns trigger language plpgsql security definer set search_path = '' as $$
declare t public.dm_threads; v_to text; v_user uuid; v_from text;
begin
  select * into t from public.dm_threads where id = new.thread_id;
  v_to := case when t.a = new.sender then t.b else t.a end;
  if left(v_to, 1) <> 's' or (case when t.a = v_to then t.a_blocked else t.b_blocked end) then return null; end if;
  select st.user_id into v_user from public.staff st
  where st.studio_id = new.studio_id and st.active and st.user_id is not null and app.person_key(null, st.id) = v_to limit 1;
  if v_user is null then return null; end if;
  v_from := coalesce(app.dm_person(new.studio_id, new.sender)->>'name', 'Someone');
  perform app.push_queue(new.studio_id, array[v_user], 'chat', v_from, left(new.body, 140), '/chat/' || new.thread_id, 'chat' || left(replace(new.thread_id::text, '-', ''), 12));
  return null;
exception when others then raise notice 'push chat: %', sqlerrm; return null;
end $$;
drop trigger if exists dm_messages_push on public.dm_messages;
create trigger dm_messages_push after insert on public.dm_messages for each row execute function app.push_on_dm();

do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    begin
      create extension if not exists pg_cron;
      perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-push';
      perform cron.schedule('shaan-push', '* * * * *', 'select app.push_flush()');
    exception when others then raise notice 'Phone notifications job not scheduled (%)', sqlerrm;
    end;
  end if;
end $$;
