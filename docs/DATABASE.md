# Database

The whole backend is one Supabase Postgres database (project `lntcpgoazfddrcgferme`). Schema, rules, business logic, scheduled jobs and access control all live in `supabase/migrations/`, applied in file-name order. There is no other source of truth: if it isn't in a migration, it isn't part of the system.

## 1. Schemas

| Schema | What | Who can use it |
|---|---|---|
| `public` | The API: tables (all with row-level security), views and the functions the app calls | `authenticated` (signed-in users) by policy; `anon` (visitors) only for about 50 public functions |
| `app` | Internal: access helpers, queues, counters, OTP codes, cron job functions, provider calls | Policies call its helpers, so signed-in users have `usage`; it is not exposed through the API and must never be added to Supabase's "Exposed schemas" |
| `auth`, `storage`, `cron`, `extensions` | Supabase's own | Supabase |

Extensions used: `pgcrypto` (hashes, HMAC signatures, bcrypt), `http` (outbound calls), `pg_cron` (scheduled jobs). Functions find the `http` extension's schema at run time (`app.ext_schema('http')`), so they work wherever Supabase installed it.

## 2. Tenancy and identity

- **Studio.** Almost every table has `studio_id` and every check is per studio, so a second gym could run on the same database. Today there is one studio, slug `shaan-fitness`. Tables without `studio_id`: `studios`, `profiles`, `push_prefs`, `challenge_programs`, `device_unknown`, `story_views` (each is scoped another way).
- **Logins.** Supabase Auth users (`auth.users`) have a `profiles` row. A login becomes a role by being linked from a record:
  - `staff.user_id` with `staff.role` in the enum `public.staff_role`: `owner`, `front_desk`, `coach`, `doctor`;
  - `members.user_id` for a client.
  One person can have several records (for example a coach who is also a client); the app shows the highest role and the database checks each action against the record it needs.
- **Mobile number login.** `public.login_for_mobile` finds the email for a mobile number after checking the password (bcrypt), at most 10 tries per 15 minutes (`app.login_tries`). Team logins are made and reset by `public.staff_set_password` (part 85).

## 3. Access control

Three layers, all in the database:

1. **Row-level security on every public table.** Policies use helper functions in `app`:

   | Helper | True when the caller is… |
   |---|---|
   | `app.is_owner(studio)` | the studio's owner |
   | `app.is_desk(studio)`, `app.desk_studios()` | owner or front desk |
   | `app.is_staff(studio)` | any team member |
   | `app.has_role(studio, roles[])` | one of the given roles |
   | `app.in_studio(studio)` | anyone in the studio, clients included |
   | `app.owner_studios()` | the studios they own |
   | `app.my_member_ids()` | the client records that are theirs |
   | `app.my_care_members()`, `app.in_care_team(member, roles)` | a coach or doctor in that client's care team (`care_team`) |
   | `app.trains_member(member)` | the client's trainer |
   | `app.can(studio, key, sub)` | a team member whose access rights (YDL's access sheet, `src/lib/access-control.json`) allow that page and action |

2. **Functions check before they act.** Writes and sensitive reads go through `public` functions marked `security definer` with `set search_path = ''`. Each one checks the caller (`app.is_owner`, `app.can`, …) and raises a plain-language error otherwise (for example "Only the owner can change the target"). All 309 security definer functions in `public` pin their search path.
3. **Secrets are out of reach.** `studio_secrets` has no grants to `anon` or `authenticated`; only security definer functions read it, and the dashboard can write a secret but never read it back. `studio_private` (company, bank, owner and manager contacts) is owner-only.

Health data (`member_health`, `client_briefs`, `member_medical`) is limited to the owner, the client's care team and the client. See [SECURITY.md](SECURITY.md) for the access matrix and the open review items.

## 4. Function conventions

- Name: `public.<area>_<verb>` for the API (`online_enrol`, `staff_set_password`, `push_subscribe`), `app.<thing>` for internals, `app.run_*` for cron jobs.
- Arguments start with `p_`. Several take one `p jsonb` so a screen can send a card's answers as they are.
- Errors are sentences a person can act on; the app shows the message as it is.
- Every change a person makes is written to `activity_log` by the function that makes it.
- `app.today(studio)` is the studio's date in its time zone (cached per transaction). Never use `current_date` for business dates.
- Running numbers (bills, receipts, member and staff codes) come from `app.counters`, formatted by the studio's settings.

## 5. Settings

`studios.settings` (JSON) holds the studio's rules and switches, edited from the dashboard. Top-level keys today:

`about_to_expire_days`, `app` (feature switches for the client app), `batch_code`, `biometric`, `booking` (online booking, Razorpay key id), `center`, `door` (the open command, `AC_UNLOCK` by default), `email` (SMTP host and user; the password is a secret), `enquiry_code`, `extensions`, `freeze`, `gst`, `invoice`, `irregular_after_days`, `justdial`, `measurements`, `member_code`, `otp`, `payroll`, `plan_code`, `receipt`, `renewal_reminders`, `sms`, `staff_code`, `themes`, `timings`, `trainer_code`, `trials`, `unused_sessions`, `website`, `working_days`.

Defaults come from functions such as `app.booking_settings(studio)` and `app.default_email_settings()`, so a missing key never breaks a screen.

Secrets live in `studio_secrets` (one row per studio and key). Allowed keys: `email_api_key`, `meta_capi_token`, `otp_vendor_api_key`, `push_vapid_private`, `push_vapid_public`, `razorpay_key_secret`, `razorpay_webhook_secret`, `sms_api_key`, `smtp_password`, `whatsapp_token`.

## 6. Relationships at a glance

```
studios ─┬─ staff ──────────── staff_attendance, staff_payroll, payroll_entries, leave_requests, staff_targets
         │     └── care_team ──┐
         ├─ members ───────────┴── subscriptions ── payments, freezes, extensions, subscription_changes, bill_links
         │     │                        └── plans ── services
         │     ├── attendance ── batches ── batch_members
         │     ├── follow_ups, referrals, member_facts, client_risk
         │     ├── member_health, member_medical, client_briefs, measurements, measurement_photos
         │     ├── member_workouts ── workout_plans ── workout_plan_items ── exercises
         │     ├── member_diets ── diet_plans ── diet_plan_items ── foods
         │     ├── program_runs ── program_sessions        (program_library: the coach's templates)
         │     ├── online_clients ── online_packages, online_checkins
         │     ├── online_bookings ── online_slots
         │     ├── dm_threads ── dm_messages, notifications, messages (outbox)
         │     └── device_users ── biometric_devices ── device_commands, device_operations, device_punches
         └─ settings JSON, studio_secrets, studio_private, list_items, activity_log, staff_alerts, coach_notices
```

The catalogue below lists every table's foreign keys in the "Links to" column.

## 7. Table catalogue

Generated from a database built from the migrations by `python3 scripts/db-catalogue.py` (with `scripts/local-stack.sh start` running). Run it after every migration that adds or drops a table, and give each new table a domain and purpose in the script.

<!-- catalogue:start (written by scripts/db-catalogue.py; don't edit by hand) -->

Built from 114 migrations, up to `20270102000120_care_apps`. Public schema: 144 tables, 32 views, 355 functions (the API); `app` schema: 10 tables (plus `app.schema_migrations` on real databases), 484 internal functions. 217 triggers, 239 row-level security policies. Tables without row-level security: none.

### Studio, settings and team

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `studios` | The gym (multi-studio ready). `settings` JSON holds every business rule and switch (center, app, booking, door, invoice, …). | 27 | 2 |  |
| `studio_private` | Owner-only company details: billing, PAN, bank, owner and manager contacts. | 9 | 1 | studios |
| `studio_secrets` | Provider secrets (Razorpay, SMTP, WhatsApp, Meta, push keys). No grants to app roles: read only inside security-definer functions. | 4 | 0 | studios |
| `profiles` | One row per login (auth user): name, language, look, privacy acceptance. | 10 | 1 | auth.users |
| `staff` | Owner, front desk, coaches and doctors. `role`, `access_type`, `user_id` (login), YDL codes. | 46 | 4 | auth.users, studios |
| `staff_attendance` | Team check-in and check-out (device, door QR, app or by hand). | 9 | 4 | staff, studios |
| `staff_targets` | Monthly targets and commission tiers per team member. | 10 | 4 | staff, studios |
| `staff_payroll` | Each team member's pay settings. | 7 | 1 | staff, studios |
| `payroll_entries` | Monthly payroll lines (calculator and register). | 23 | 2 | expenses, staff, studios |
| `leave_requests` | Team leave requests and decisions. | 14 | 2 | staff, studios |
| `list_items` | Editable dropdown lists (sources, reasons, designations, …). | 8 | 2 | studios |
| `rules` | The gym's rules shown in the app. | 7 | 2 | staff, studios |
| `holidays` | Gym holidays. | 13 | 2 | staff, studios |
| `equipment` | Equipment inventory. | 8 | 1 | staff, studios |
| `notices` | Notices shown to clients in the app. | 9 | 2 | staff, studios |
| `gallery_images` | App gallery. | 8 | 2 | staff, studios |
| `app_actions` | Home-screen actions and quick actions of the client app. | 14 | 2 | staff, studios |
| `app_banners` | Client app banners. | 15 | 2 | staff, studios |
| `help_videos` | Tutorial and help videos for the team. | 9 | 2 | studios |
| `activity_log` | Who changed what (owner-readable audit trail). | 8 | 1 |  |
| `staff_alerts` | The desk's bell: leads, bookings, requests, door failures, clients at risk. | 11 | 1 | members, staff, studios |
| `coach_notices` | A coach's "For you" list (bookings, cancellations, freezes, online check-ins). | 10 | 2 | members, staff, studios |
| `notifications` | A client's in-app notifications (also pushed to their phone). | 8 | 3 | members, staff, studios |

### Clients and CRM

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `members` | Clients and enquiries (`kind`), contact details, codes, trainer, rep, app login (`user_id`), country. | 71 | 4 | auth.users, referral_partners, staff, studios |
| `member_facts` | Kept-up-to-date facts per client (status, current plan, check-ins, follow-ups) for fast lists (part 84). | 20 | 1 | members |
| `member_billing` | A client's billing identity (company, GST, PAN, Aadhaar last 4). Sensitive. | 7 | 3 | members, studios |
| `member_documents` | Uploaded client documents (storage bucket member-files). | 8 | 3 | members, staff, studios |
| `follow_ups` | Calls and tasks for enquiries and clients, with outcomes. | 22 | 4 | members, staff, studios, subscriptions |
| `referrals` | Who referred whom. | 8 | 1 | members, studios |
| `site_leads` | Leads from website forms. | 10 | 0 | members, studios |
| `justdial_leads` | Leads received from Justdial. | 14 | 0 | members, studios |
| `booking_events` | The website booking funnel (steps, sources). | 8 | 1 | studios |
| `meta_events` | Events queued for Meta's Conversions API. | 11 | 1 | online_bookings, studios |
| `client_risk` | Clients at risk of leaving (daily check, part 77). | 17 | 0 | members, staff, studios, subscriptions |
| `transformations` | Before/after transformation posts. | 14 | 2 | members, staff, studios |
| `app_feedback` | Feedback clients send from the app. | 6 | 1 | members, studios |
| `ydl_history` | YDL's history registers kept as they were (deleted, cancelled, transferred bills, trials, feedback). | 9 | 1 | members, studios |
| `member_nudges` | One-time prompts already shown to a client. | 6 | 0 | members, studios |

### Plans, billing and money

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `services` | What the gym sells (Day Club, coaching programs, …). | 10 | 3 | studios |
| `plans` | Plans with price, length, sessions and kind. | 43 | 4 | online_packages, staff, studios |
| `subscriptions` | A client's plan: dates, price, sessions, status. | 55 | 3 | batches, combo_offers, coupons, members, plans, staff, studios |
| `subscription_changes` | Transfers, upgrades, downgrades and cancellations. | 16 | 2 | members, payments, staff, studios, subscriptions |
| `payments` | Receipts against subscriptions (method, amount, signer). | 20 | 3 | members, staff, studios, subscriptions |
| `receipt_changes` | Edits to receipts (old and new values). | 7 | 1 | payments, staff, studios |
| `bill_links` | Tokens for a client's public receipt link. | 4 | 0 | studios, subscriptions |
| `freezes` | Plan freezes. | 15 | 3 | auth.users, members, payments, staff, studios, subscriptions |
| `extensions` | Plan extensions (days, fee, approval). | 12 | 3 | auth.users, members, payments, staff, studios, subscriptions |
| `coupons` | Discount coupons. | 25 | 2 | members, plans, services, staff, studios |
| `combo_offers` | Combo offers (two plans together). | 8 | 2 | staff, studios |
| `courses` | Courses sold separately. | 8 | 2 | studios |
| `course_orders` | Course purchases. | 8 | 2 | courses, members, studios |
| `expenses` | Gym expenses. | 14 | 1 | staff, studios, vendors |
| `vendors` | Vendors for expenses. | 10 | 1 | studios |
| `online_bookings` | Website bookings and their Razorpay orders, deposits and balances. | 50 | 1 | batches, members, online_slots, payments, staff, studios, subscriptions |
| `online_slots` | Start times sold online (program, capacity, prices). | 15 | 1 | batches, studios |
| `app_premium` | App Premium purchases (worldwide app), with their Razorpay order and payment. | 24 | 1 | members, staff, studios |
| `wallet_categories` | Wallet categories (points). | 9 | 2 | staff, studios |
| `wallet_activities` | Activities that earn wallet points. | 13 | 2 | staff, studios, wallet_categories |
| `wallet_transactions` | Wallet points in and out. | 19 | 3 | members, staff, studios, wallet_activities |
| `stores` | The in-app store's shop details (name, GST, charges). | 32 | 2 | staff, studios |
| `store_categories` | Store categories. | 7 | 2 | stores, studios |
| `products` | Store products. | 15 | 2 | store_categories, stores, studios |
| `store_orders` | Store orders. | 24 | 1 | members, staff, stores, studios |
| `store_order_items` | Store order lines. | 10 | 1 | products, store_orders, studios |
| `sms_recharges` | SMS credit recharges. | 9 | 2 | staff, studios |

### Schedule, classes and attendance

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `batches` | Batches (start times) with trainers and services. | 20 | 4 | studios |
| `batch_members` | Who is in which batch. | 4 | 2 | batches, members, studios |
| `attendance` | Client check-ins and check-outs (device, QR, desk). | 18 | 4 | batches, members, staff, studios, subscriptions |
| `attendance_deletions` | Deleted check-ins, with reason and who. | 14 | 1 | batches, members, staff, studios, subscriptions |
| `time_changes` | A client's start-time moves, with any price difference. | 13 | 1 | members, online_slots, staff, studios, subscriptions |
| `programs` | Group programs and classes (YDL "programs"). | 16 | 5 | staff, studios |
| `program_attendance` | Who joined a live program, and when they joined and left. | 7 | 2 | members, programs, studios |
| `class_sessions` | A batch's class on a date: title, times, trainers. | 9 | 1 | batches, staff, studios |
| `class_bookings` | Class bookings and waiting list. | 19 | 1 | attendance, batches, members, staff, studios, subscriptions |
| `class_feedback` | Feedback on classes. | 9 | 3 | batches, class_bookings, members, studios |
| `appointments` | Appointments with coaches. | 18 | 3 | batches, members, staff, studios |
| `door_requests` | Clients asking the desk to let them in. | 9 | 1 | members, staff, studios |

### Biometric device and door

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `biometric_devices` | The eSSL device(s): serial, last seen, settings. | 18 | 2 | studios |
| `device_users` | People on the device (PIN, card, fingers, time zone, blocked). | 13 | 1 | biometric_devices, studios |
| `device_commands` | Commands queued for the device (add, block, unblock, sync). | 21 | 2 | biometric_devices, members, staff, studios |
| `device_operations` | One-off operations (open the door, restart) and their answers. | 13 | 2 | biometric_devices, staff, studios |
| `device_punches` | Punches the device sends (matched to clients or staff). | 11 | 1 | biometric_devices, members, staff, studios |
| `device_events` | The device's own log (exit button, menu, settings). | 8 | 1 | biometric_devices, studios |
| `device_time_periods` | Which device time zone each batch uses (entry windows). | 6 | 1 | batches, staff, studios |
| `device_unknown` | Devices that called in but aren't registered. | 4 | 1 |  |

### Training, coaching and nutrition

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `exercises` | The exercise library (studio's and general). | 12 | 2 | staff, studios |
| `exercise_exclusions` | Library exercises hidden by the studio. | 3 | 2 | exercises, studios |
| `workout_plans` | Workout plans (library and personal). | 18 | 4 | members, staff, studios |
| `workout_plan_items` | Exercises in a workout plan. | 21 | 2 | exercises, studios, workout_plans |
| `member_workouts` | A workout plan assigned to a client, with dates. | 14 | 1 | members, staff, studios, workout_plans |
| `workout_logs` | Workouts a client marks done. | 9 | 2 | members, studios, workout_plan_items |
| `workout_sessions` | Train-now sessions a client ran. | 11 | 1 | members, studios |
| `set_logs` | Every logged set (kg × reps, seconds). | 15 | 1 | members, program_sessions, studios, workout_plan_items, workout_sessions |
| `diet_plans` | Diet plans (library and personal). | 18 | 4 | members, staff, studios |
| `diet_plan_items` | Meals and foods in a diet plan. | 19 | 2 | diet_plans, foods, recipes, studios |
| `member_diets` | A diet assigned to a client, with dates. | 11 | 1 | diet_plans, members, staff, studios |
| `member_diet_profiles` | A client's diet-maker answers and targets. | 15 | 1 | members, studios |
| `foods` | Food library (general and studio, barcode products). | 26 | 2 | members, staff, studios |
| `food_logs` | Food a client logs. | 17 | 2 | diet_plan_items, foods, members, recipes, studios |
| `saved_meals` | A client's saved meals. | 6 | 1 | members, studios |
| `recipes` | Recipes (gym's and clients'). | 22 | 5 | members, staff, studios |
| `daily_logs` | A client's daily numbers (water, steps, sleep, mood, glucose). | 10 | 2 | members, studios |
| `diary_entries` | A client's diary. | 7 | 2 | members, studios |
| `measurements` | Body measurements. | 10 | 2 | members, staff, studios |
| `measurement_photos` | Progress photos (bucket progress-photos). | 6 | 2 | measurements, members, studios |
| `member_goals` | A client's daily targets (water, steps, sleep, calories, macros). | 11 | 2 | members, studios |
| `client_briefs` | The coach's brief: assessment, injuries, conditions, labs, habits. Health data. | 18 | 1 | members, staff, studios |
| `care_team` | Which coaches, doctors, physiotherapists and dietitians look after a client. | 6 | 2 | members, staff, studios |
| `care_limits` | Moves a client must avoid for now, set by a doctor or physiotherapist; the workout makers obey. Health data. | 11 | 1 | members, staff, studios |
| `pain_reports` | Where and how much a client said it hurts, who read it and the answer. Health data. | 13 | 1 | members, staff, studios |
| `care_tasks` | Home exercises and habits given to a client by their care team. | 12 | 1 | members, staff, studios |
| `care_task_logs` | The days a client ticked off a care task. | 5 | 1 | care_tasks, members |
| `care_visits` | Visit notes. Private ones are read only by the client's care team. Health data. | 11 | 1 | members, staff, studios |
| `program_library` | The coach's own multi-week programs. | 11 | 0 | staff, studios |
| `program_runs` | A client's personal copy of a program, with progress and decisions. | 21 | 0 | members, program_library, staff, studios |
| `program_sessions` | Sessions within a program run. | 14 | 0 | members, program_runs, studios |
| `program_notes` | Notes between coach and client on a program. | 10 | 0 | program_runs, staff, studios |
| `online_packages` | Online training packages (prices by currency). | 13 | 2 | studios |
| `online_clients` | Clients on online training (coach, dates, payment). | 23 | 1 | members, online_packages, staff, studios, subscriptions |
| `online_checkins` | Weekly online check-ins and the coach's answers. | 19 | 1 | members, online_clients, staff, studios |

### Health

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `member_health` | Height, conditions, injuries, medicines, PAR-Q and the doctor's decision. Owner, care team and the client only. | 13 | 3 | members, staff, studios |
| `member_medical` | Medical question answers from the client details form. Readable by the front desk too (see SECURITY.md). | 7 | 1 | members, staff, studios |

### Community, challenges and messages

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `community_posts` | Posts and reels. | 14 | 4 | challenges, members, staff, studios |
| `post_claps` | Likes. | 4 | 2 | community_posts, studios |
| `post_comments` | Comments. | 8 | 0 | community_posts, members, staff, studios |
| `post_reports` | Reported posts. | 6 | 0 | community_posts, studios |
| `stories` | 24-hour stories. | 12 | 0 | members, staff, studios |
| `story_views` | Who saw a story. | 3 | 0 | stories |
| `social_follows` | Follows between community profiles. | 4 | 0 | studios |
| `challenges` | Challenges. | 15 | 2 | staff, studios |
| `challenge_tasks` | Challenge tasks. | 11 | 2 | challenges, studios |
| `challenge_teams` | Challenge teams. | 7 | 2 | challenges, staff, studios |
| `challenge_participants` | Challenge participants. | 7 | 2 | challenge_teams, challenges, members, staff, studios |
| `challenge_entries` | Challenge entries and points. | 11 | 2 | challenge_tasks, challenges, members, staff, studios |
| `challenge_programs` | Built-in challenge programs (66 Days). | 7 | 0 |  |
| `challenge_runs` | A client's 66 Days run (habits, days done). | 17 | 0 | members, studios |
| `dm_threads` | Chat threads between two people (client, team). | 18 | 0 | studios |
| `dm_messages` | Chat messages. | 7 | 0 | dm_threads, studios |
| `messages` | Outgoing WhatsApp, SMS and email (the outbox and its history). | 24 | 1 | members, message_campaigns, staff, studios |
| `message_campaigns` | Bulk message campaigns. | 10 | 1 | staff, studios |
| `push_subscriptions` | Phones and browsers with notifications on (Web Push, part 86). | 11 | 1 | studios |
| `push_prefs` | Kinds of notification each person turned off. | 3 | 1 |  |

### Not yet described

| Table | Purpose | Columns | Policies | Links to |
|---|---|---|---|---|
| `partner_referrals` |  | 7 | 1 | members, referral_partners, studios |
| `referral_partners` |  | 11 | 1 | members, staff, studios |

### Internal tables (schema `app`, no access from the app's logins)

| Table | Purpose |
|---|---|
| `app.assistant_chats` | Website assistant questions and answers (kept 30 days). |
| `app.channel_faults` | Why WhatsApp/email last failed, per channel. |
| `app.client_logins` | App logins the system made for clients (after an online booking or by the desk). |
| `app.counters` | Running numbers (bills, receipts, codes). |
| `app.login_tries` | Mobile sign-in attempts, for the 10-per-15-minutes limit. |
| `app.otp_codes` | One-time codes (booking, password reset): 6 digits, 10 minutes, 5 tries, stored hashed. |
| `app.push_outbox` | Notifications waiting to be sent to phones. |
| `app.rzp_mock_log` | Local stand-in for Razorpay (tests only). |
| `app.rzp_mock_payments` | Local stand-in for Razorpay (tests only). |
| `app.schema_migrations` | Which migrations ran (created by the update scripts). |
| `app.wa_templates` | Meta WhatsApp message templates and their approval. |

### Views

Read models the screens use: `app_feedback_overview`, `appointment_overview`, `batch_overview`, `change_overview`, `checkin_overview`, `class_booking_overview`, `class_feedback_overview`, `coupon_overview`, `course_order_overview`, `deleted_session_overview`, `device_command_list`, `device_punch_list`, `extension_overview`, `follow_up_overview`, `freeze_overview`, `leave_overview`, `member_overview`, `payment_overview`, `payroll_entry_overview`, `program_attendance_overview`, `program_overview`, `receipt_log_overview`, `referral_overview`, `session_overview`, `staff_attendance_overview`, `staff_overview`, `store_order_overview`, `subscription_overview`, `target_overview`, `transformation_overview`, `wallet_balances`, `wallet_overview`. All of them are `security_invoker`, so the caller's row-level security applies.

### Scheduled jobs (pg_cron, as the migrations schedule them)

| Job | Schedule (UTC; India is UTC+5:30) | Runs |
|---|---|---|
| `shaan-absent` | `30 3 * * *` | `app.run_absence_messages()` |
| `shaan-at-risk` | `45 3 * * *` | `app.run_risk_check()` |
| `shaan-bookings` | `*/5 * * * *` | `app.run_booking_sweep()` |
| `shaan-device-offline` | `*/15 * * * *` | `app.device_offline_alerts()` |
| `shaan-entry-times` | `* * * * *` | `app.device_entry_tick()` |
| `shaan-habits66` | `*/15 * * * *` | `app.run_habit_reminders()` |
| `shaan-member-facts` | `2 * * * *` | `app.refresh_stale_member_facts()` |
| `shaan-messages` | `0 * * * *` | `app.run_message_schedule()` |
| `shaan-meta-events` | `* * * * *` | `app.run_meta_events()` |
| `shaan-online-daily` | `12 3 * * *` | `app.online_daily()` |
| `shaan-online-pending` | `*/15 * * * *` | `app.online_check_pending()` |
| `shaan-plan-expiry` | `20 * * * *` | `app.expire_coach_plans()` |
| `shaan-premium` | `*/10 * * * *` | `app.run_premium_sweep()` |
| `shaan-push` | `* * * * *` | `app.push_flush()` |
| `shaan-send` | `* * * * *` | `app.run_message_sender()` |
| `shaan-session-end` | `* * * * *` | `app.run_session_reminders()` |
| `shaan-session-start` | `* * * * *` | `app.run_start_reminders()` |
| `shaan-wa-templates` | `7 * * * *` | `app.wa_templates_tick()` |
| `shaan-weekly-report` | `30 1 * * 1` | `app.run_business_report_emails()` |

### Storage buckets

| Bucket | Public |
|---|---|
| `community-media` | no (signed access by policy) |
| `member-files` | no (signed access by policy) |
| `progress-photos` | no (signed access by policy) |
| `studio-media` | yes |

<!-- catalogue:end -->

## 8. Migrations

### Writing one

- File: `supabase/migrations/YYYYMMDDhhmmss_short_name.sql`, one per part of work, numbered after the last one. Start with a comment block that says what the part does and why, in plain words.
- It must be safe to run twice: `create table if not exists`, `create or replace function`, `drop policy if exists` before `create policy`, `on conflict do nothing` for seed rows, `cron.unschedule` before `cron.schedule`, and guarded `alter table … add column if not exists`.
- Never edit a migration that is live. Change things with a new one.
- Don't use the dollar-quote tag `$u<version>$` inside a migration: `scripts/build-update-sql.sh` wraps each migration in it (the script refuses if it finds one).
- Add a test `supabase/tests/NN_<name>.sql` that runs the migration twice (`\ir ../migrations/<file>.sql` two times) and checks who can and can't do each new thing. Tests raise an exception on failure.
- Supabase-only features (`http`, `pg_cron`, `auth.uid()`) are stubbed for local tests by `supabase/tests/00_supabase_stubs.sql`; calls to providers go through one function each (`app.razorpay`, `app.push_http`, …) so a test can replace it.

### How a migration reaches the live database today

The live database is updated by hand, by the owner, in Supabase's SQL editor:

1. A developer runs `scripts/build-update-sql.sh <BASE> supabase/update.sql`, where BASE is a migration the live database already has. The file holds every newer migration, each inside a block that skips it if `app.schema_migrations` already lists it, all in **one transaction**, behind a guard that refuses to run if BASE is missing. Running it twice changes nothing.
2. The update is rehearsed on a copy of a live-like database (all tests pass, the update runs on the copy, then runs again and changes nothing).
3. The owner pastes it into Supabase → SQL Editor and runs it. It ends by printing the latest version. Supabase's editor refuses files of about 1 MB, which is why BASE keeps the file small.

`scripts/build-setup-sql.sh` builds `supabase/setup-all.sql` for a brand-new, empty database (every migration and the seed, in one transaction). It refuses to run on a database that is already set up.

`app.schema_migrations (version, applied_at)` is the record of what ran, used by both files and by `scripts/apply-migrations.sh`.

The GitHub workflow that could apply migrations automatically exists but is **not active**. [DEPLOYMENT.md](DEPLOYMENT.md#4-the-database-workflow) explains it and the checklist that must be finished before anyone switches it on.

### Checking the live version without a password

Any function the latest part added answers `401` (exists, needs a login) instead of `404` (missing) to a POST at `https://lntcpgoazfddrcgferme.supabase.co/rest/v1/rpc/<function>` with the public anon key. For example, after part 86, `push_config` must not be `404`.

## 9. Backups and recovery

There are no down-migrations. Recovery is either a forward fix (a new migration) or a restore.

| Situation | What to do |
|---|---|
| Before every update paste | Take a backup first (below). Note the time. |
| An update fails part-way | Nothing changed: the update is one transaction. Read the error, fix the migration, rebuild `update.sql`, run again. |
| An update ran but a feature misbehaves | Fix forward with a new migration. Turn the feature's switch off in the meantime if it has one. |
| Data was damaged | Restore. On a paid Supabase plan: Database → Backups (daily, kept 7 days on Pro) or point-in-time recovery if the add-on is on. On the Free plan there are no automatic backups: restore from your own dump. A restore replaces the whole database, so anything written since the backup is lost; export what you need first. |

How to take a backup:

- **Supabase plan with backups:** Database → Backups shows the last daily backup. Daily backups can lose up to a day of writes, so for an update also take a dump.
- **A dump (any plan):** on the owner's own computer, with the database connection string from Supabase → Connect (the password is never sent to anyone):
  ```bash
  pg_dump "$SUPABASE_DB_URL" --format=custom --no-owner --file "shaan-$(date +%Y%m%d-%H%M).dump"
  ```
  Keep dumps off the repository and encrypted at rest; they hold client health and money data. Never upload a dump as a GitHub Actions artifact: the repository is public.
- **Restore test:** at least once a quarter, restore a dump into a scratch database (`pg_restore --no-owner -d <scratch>`) and run the counts in section 10.

## 10. Useful checks

```sql
select max(version) from app.schema_migrations;                     -- live version
select jobname, schedule, active from cron.job order by 1;           -- scheduled jobs
select status, count(*) from public.messages group by 1;             -- outbox
select count(*) from app.push_outbox where sent_at is null;          -- pushes waiting
select relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;   -- must return nothing
```
