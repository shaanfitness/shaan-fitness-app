-- Shaan Fitness · part 67: the website assistant ("Ask Shaan Fitness").
--
-- Visitors ask questions in a chat on the website and get an answer in seconds, in their language. The website's worker
-- writes the answer (with an AI when one is connected in Cloudflare, otherwise from the gym's own facts); the database
-- keeps the rules that cost money or touch people:
--   * the owner's switch, a daily limit for the gym and one for each person, and the owner's own notes for the assistant
--     (Dashboard › Fitness Center › Online booking › Website assistant);
--   * every question and answer for 30 days, so the owner can read what people ask and how it was answered;
--   * nothing personal is asked for or kept beyond the chat itself (no names or numbers are needed to ask).

create table if not exists app.assistant_chats (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  session text not null,
  who text not null,                 -- a daily hash of the visitor's network address (from the worker), never the address
  question text not null,
  answer text,
  engine text,                       -- which wrote the answer: claude, workers-ai or facts
  lang text,
  page text,
  created_at timestamptz not null default now(),
  answered_at timestamptz
);
create index if not exists assistant_chats_studio on app.assistant_chats (studio_id, created_at desc);
create index if not exists assistant_chats_who on app.assistant_chats (studio_id, who, created_at desc);
create index if not exists assistant_chats_session on app.assistant_chats (session, created_at desc);
revoke all on app.assistant_chats from public, anon, authenticated;

-- The owner's settings, with their defaults.
create or replace function app.assistant_settings(p_studio uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('enabled', true, 'daily', 400, 'per_person', 25, 'notes', '')
         || coalesce((select s.settings->'assistant' from public.studios s where s.id = p_studio), '{}'::jsonb);
$$;
revoke all on function app.assistant_settings(uuid) from public, anon, authenticated;

-- For the website: whether the assistant is on, and the owner's notes for it (shown to the AI, not to visitors).
create or replace function public.assistant_config(p_slug text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_studio uuid := app.booking_studio(p_slug); cfg jsonb;
begin
  if v_studio is null then return jsonb_build_object('enabled', false); end if;
  cfg := app.assistant_settings(v_studio);
  return jsonb_build_object('enabled', coalesce((cfg->>'enabled')::boolean, true), 'notes', left(coalesce(cfg->>'notes', ''), 2000));
end $$;
revoke all on function public.assistant_config(text) from public;
grant execute on function public.assistant_config(text) to anon, authenticated;

-- The worker, before answering: is the assistant on and within its limits? Keeps the question; returns its id.
-- {ok: false, reason: off | busy | limit | empty}.
create or replace function public.assistant_begin(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_studio uuid := app.booking_studio(p->>'slug'); cfg jsonb; v_id uuid;
  v_session text := left(regexp_replace(coalesce(p->>'session', ''), '[^A-Za-z0-9_-]', '', 'g'), 64);
  v_who text := left(regexp_replace(coalesce(p->>'who', ''), '[^a-f0-9]', '', 'g'), 64);
  v_q text := left(regexp_replace(trim(coalesce(p->>'question', '')), '\s+', ' ', 'g'), 600);
begin
  if v_studio is null then return jsonb_build_object('ok', false, 'reason', 'off'); end if;
  cfg := app.assistant_settings(v_studio);
  if not coalesce((cfg->>'enabled')::boolean, true) then return jsonb_build_object('ok', false, 'reason', 'off'); end if;
  if v_q = '' or length(v_session) < 8 then return jsonb_build_object('ok', false, 'reason', 'empty'); end if;
  if v_who = '' then v_who := 'none'; end if;
  perform pg_advisory_xact_lock(hashtext('assistant:' || v_studio::text));
  if (select count(*) from app.assistant_chats c where c.studio_id = v_studio and c.created_at > now() - interval '1 day')
       >= greatest(coalesce((cfg->>'daily')::int, 400), 0) then
    return jsonb_build_object('ok', false, 'reason', 'busy');
  end if;
  if (select count(*) from app.assistant_chats c where c.studio_id = v_studio and (c.who = v_who or c.session = v_session)
        and c.created_at > now() - interval '1 day') >= greatest(coalesce((cfg->>'per_person')::int, 25), 1) then
    return jsonb_build_object('ok', false, 'reason', 'limit');
  end if;
  insert into app.assistant_chats (studio_id, session, who, question, lang, page)
  values (v_studio, v_session, v_who, v_q, case when p->>'lang' in ('en', 'te') then p->>'lang' end, left(coalesce(p->>'page', ''), 120))
  returning id into v_id;
  -- Kept for 30 days.
  delete from app.assistant_chats c where c.studio_id = v_studio and c.created_at < now() - interval '30 days';
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
revoke all on function public.assistant_begin(jsonb) from public;
grant execute on function public.assistant_begin(jsonb) to anon, authenticated;

-- The worker, after answering: the answer goes with its question (once, within two minutes, same session).
create or replace function public.assistant_end(p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  update app.assistant_chats c set answer = left(coalesce(p->>'answer', ''), 3000), engine = left(coalesce(p->>'engine', ''), 40), answered_at = now()
  where c.id = case when coalesce(p->>'id', '') ~ '^[0-9a-f-]{36}$' then (p->>'id')::uuid end
    and c.session = coalesce(p->>'session', '') and c.answered_at is null and c.created_at > now() - interval '2 minutes';
end $$;
revoke all on function public.assistant_end(jsonb) from public;
grant execute on function public.assistant_end(jsonb) to anon, authenticated;

-- The owner's card: the settings, today's count, and the latest questions with their answers.
create or replace function public.assistant_admin(p_studio uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can see the website assistant'; end if;
  return jsonb_build_object(
    'settings', app.assistant_settings(p_studio),
    'today', (select count(*) from app.assistant_chats c where c.studio_id = p_studio and c.created_at >= (app.today(p_studio)::timestamp at time zone 'Asia/Kolkata')),
    'week', (select count(*) from app.assistant_chats c where c.studio_id = p_studio and c.created_at > now() - interval '7 days'),
    'people_week', (select count(distinct c.session) from app.assistant_chats c where c.studio_id = p_studio and c.created_at > now() - interval '7 days'),
    'chats', coalesce((select jsonb_agg(jsonb_build_object('at', c.created_at, 'q', c.question, 'a', c.answer, 'engine', c.engine, 'lang', c.lang,
                                                           'page', c.page, 'session', left(c.session, 6)) order by c.created_at desc)
                       from (select * from app.assistant_chats x where x.studio_id = p_studio order by x.created_at desc limit 60) c), '[]'::jsonb));
end $$;
revoke all on function public.assistant_admin(uuid) from public, anon;
grant execute on function public.assistant_admin(uuid) to authenticated;

create or replace function public.assistant_save(p_studio uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v jsonb;
begin
  if not app.is_owner(p_studio) then raise exception 'Only the owner can change the website assistant'; end if;
  v := jsonb_build_object(
    'enabled', coalesce((p->>'enabled')::boolean, true),
    'daily', least(greatest(coalesce((p->>'daily')::int, 400), 0), 5000),
    'per_person', least(greatest(coalesce((p->>'per_person')::int, 25), 1), 200),
    'notes', left(coalesce(p->>'notes', ''), 2000));
  update public.studios set settings = jsonb_set(coalesce(settings, '{}'::jsonb), '{assistant}', v) where id = p_studio;
  return v;
end $$;
revoke all on function public.assistant_save(uuid, jsonb) from public, anon;
grant execute on function public.assistant_save(uuid, jsonb) to authenticated;
