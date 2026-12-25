-- Security guard: rules every migration must keep. A change that breaks one fails CI until it is fixed, or, for the
-- list of functions visitors may call, until the list below is updated in the same pull request (so a reviewer sees it).
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
reset role;

-- 1. Every table the app can reach has row-level security.
select test.eq((select coalesce(string_agg(c.relname, ', '), '') from pg_class c join pg_namespace n on n.oid = c.relnamespace
                where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity), '', 'every public table has row-level security');

-- 2. Every security-definer function pins its search path (no hijacking through a user's own schema).
select test.eq((select coalesce(string_agg(n.nspname || '.' || p.proname, ', '), '') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                where n.nspname in ('public', 'app') and p.prosecdef
                  and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')), '',
               'every security-definer function sets search_path');

-- 3. Views run with the caller's rights, so row-level security applies inside them.
select test.eq((select coalesce(string_agg(c.relname, ', '), '') from pg_class c join pg_namespace n on n.oid = c.relnamespace
                where n.nspname = 'public' and c.relkind = 'v' and not coalesce('security_invoker=true' = any (c.reloptions), false)), '',
               'every public view is security_invoker');

-- 4. Secrets: no login can read studio_secrets; visitors can't use the internal schema.
select test.eq(has_table_privilege('authenticated', 'public.studio_secrets', 'select') or has_table_privilege('anon', 'public.studio_secrets', 'select'),
               false, 'nobody signs in to read studio_secrets');
select test.eq(has_schema_privilege('anon', 'app', 'usage'), false, 'visitors can''t use the app schema');

-- 5. The settings every client can read hold no secret-looking values.
select test.eq((with recursive t(path, v) as (
                  select k, s.settings -> k from public.studios s, jsonb_object_keys(s.settings) k
                  union all
                  select t.path || '.' || k, t.v -> k from t, jsonb_object_keys(case when jsonb_typeof(t.v) = 'object' then t.v else '{}' end) k)
                select coalesce(string_agg(distinct path, ', '), '') from t
                where jsonb_typeof(v) = 'string' and path ~* '(^|\.)(key|secret|password|passwd|token|api_key|private_key|access_key)$'), '',
               'no secret-looking keys in studios.settings');

-- 6. The exact list of functions a visitor (anon) may call. Each one checks its caller or only does public things.
--    Adding a function here is a security decision: say why in the pull request.
create temp table anon_ok(sig text primary key);
insert into anon_ok values
  ('app_offer(p_slug text, p_country text)'), ('app_signup(p jsonb)'), ('assistant_begin(p jsonb)'), ('assistant_config(p_slug text)'),
  ('assistant_end(p jsonb)'), ('at_risk_check_now(p_studio uuid)'), ('at_risk_clients(p_studio uuid)'),
  ('at_risk_handle(p_id uuid, p_action text, p_note text, p_days integer)'), ('bill_receipt(p_token text)'),
  ('booking_availability(p jsonb)'), ('booking_catalog(p_slug text)'), ('booking_check(p_token text)'), ('booking_confirm(p jsonb)'),
  ('booking_failed(p jsonb)'), ('booking_otp_state(p_slug text)'), ('booking_pay_later(p jsonb)'), ('booking_plan_lead(p jsonb)'),
  ('booking_receipt(p_token text)'), ('booking_release(p jsonb)'), ('booking_request(p jsonb)'), ('booking_set_password(p jsonb)'),
  ('booking_start(p jsonb)'), ('booking_track(p jsonb)'), ('coach_library(p_studio uuid)'), ('coach_library_archive(p_id uuid)'),
  ('coach_library_save(p_studio uuid, p jsonb)'), ('dashboard_growth(p_studio uuid)'),
  ('dashboard_growth_set(p_studio uuid, p_target numeric, p_breakeven numeric)'), ('device_hello(p_serial text, p_query jsonb)'),
  ('device_poll(p_serial text, p_query jsonb)'), ('device_report(p_serial text, p_body text)'), ('device_summary(p_studio uuid)'),
  ('device_upload(p_serial text, p_table text, p_body text, p_stamp text)'), ('door_info(p_code text)'), ('email_confirm_finish(p jsonb)'),
  ('email_confirm_start(p jsonb)'), ('justdial_lead(p_key text, p jsonb)'), ('login_for_mobile(p_login text, p_password text)'),
  ('login_link_check(p_token text)'), ('login_link_set_password(p jsonb)'), ('otp_send(p jsonb)'), ('otp_verify(p jsonb)'),
  ('password_reset_finish(p jsonb)'), ('password_reset_start(p jsonb)'), ('razorpay_webhook(p_body text, p_signature text)'),
  ('site_enquiry(p jsonb)'), ('site_info(p_slug text)'), ('site_signup_finish(p jsonb)'), ('site_signup_start(p jsonb)');
select test.eq((select coalesce(string_agg(sig, ', ' order by sig), '') from (
                  select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' sig
                  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')) f
                where sig not in (select sig from anon_ok)), '',
               'visitors can call only the reviewed list of functions');
-- The team functions on that list refuse a visitor themselves.
set role anon;
select test.fails($$select public.at_risk_clients('00000000-0000-4000-8000-000000000001')$$, '%team%', 'at_risk_clients refuses a visitor');
select test.fails($$select public.dashboard_growth_set('00000000-0000-4000-8000-000000000001', 1, 1)$$, '%owner%', 'dashboard_growth_set refuses a visitor');
select test.fails($$select public.coach_library_save('00000000-0000-4000-8000-000000000001', '{}')$$, '%coach%', 'coach_library_save refuses a visitor');
reset role;
drop table anon_ok;

-- 7. Health and medical tables: no visitor access at all.
select test.eq((select coalesce(string_agg(t, ', '), '') from unnest(array['member_medical', 'member_health', 'client_briefs', 'member_documents',
                'measurements', 'measurement_photos', 'daily_logs', 'payments', 'member_billing', 'dm_messages']) t
                where has_table_privilege('anon', 'public.' || t, 'select')), '', 'visitors have no select on health, money or chat tables');
