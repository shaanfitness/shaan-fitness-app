-- Down script for part 86 (20261225000105_push): removes phone notifications completely.
-- EMERGENCY USE ONLY, after a backup, and only if part 86 itself causes a problem. Every phone that turned
-- notifications on is forgotten (people turn them on again after a fixed release). Run the part 87 down script
-- first if part 87 is applied. Tested in CI (scripts/ci/check_rollback.py).
begin;
do $$
begin
  if to_regclass('cron.job') is not null then
    perform cron.unschedule(jobid) from cron.job where jobname = 'shaan-push';
  end if;
end $$;
drop trigger if exists notifications_push on public.notifications;
drop trigger if exists staff_alerts_push on public.staff_alerts;
drop trigger if exists coach_notices_push on public.coach_notices;
drop trigger if exists dm_messages_push on public.dm_messages;
drop function if exists app.push_on_notification();
drop function if exists app.push_on_alert();
drop function if exists app.push_on_coach_notice();
drop function if exists app.push_on_dm();
drop function if exists public.push_test();
drop function if exists app.push_flush(int, int);
drop function if exists app.push_queue(uuid, uuid[], text, text, text, text, text, boolean);
drop function if exists public.push_prefs_save(text[]);
drop function if exists public.push_unsubscribe(text);
drop function if exists public.push_subscribe(jsonb);
drop function if exists public.push_config();
drop function if exists app.push_my_studio();
drop function if exists app.push_keys(uuid);
drop function if exists app.push_http(uuid, text, text, int);
drop table if exists app.push_outbox;
drop table if exists public.push_prefs;
drop table if exists public.push_subscriptions;
-- studio_secrets keeps the notification keys and still accepts their names (harmless).
delete from app.schema_migrations where version = '20261225000105_push';
commit;
