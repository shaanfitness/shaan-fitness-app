# Security

How access, secrets, client data and backups are protected today, what is still open, and what to do when something goes wrong. Facts here were checked against the code and a database built from the migrations on 25 December 2026.

## 1. Principles

1. **The database is the gatekeeper.** Screens hide what a role can't use, but every read and write is checked again in Postgres (row-level security and the checks inside each function). Assume anyone can call any public function with any arguments.
2. **Least access.** Each role sees what its work needs. Health and money data have the narrowest rules.
3. **No secrets in code, chat, email or issues.** Only public values (the project URL, the anon key, the Razorpay key id, the push public key) appear in the code.
4. **Nothing personal in the repository.** Code, schema, made-up test data and structure only.
5. **Back up before every database change**, and be able to restore.

## 2. Who can see what

| Data | Owner | Front desk | Coach | Doctor | Client | Visitor (anon) |
|---|---|---|---|---|---|---|
| Studio details, public settings | ✓ | ✓ | ✓ | ✓ | read (see finding F3) | public summary only (`site_info`) |
| Company, bank, owner contacts (`studio_private`) | ✓ | – | – | – | – | – |
| Provider secrets (`studio_secrets`) | write only; sees which keys are set | – | – | – | – | – |
| Clients and enquiries | ✓ | ✓ | their clients (and pages their rights allow) | assigned clients | own record | – |
| Subscriptions, payments, receipts | ✓ (edit) | ✓ (record) | by rights | – | own | own receipt by its link token |
| Billing identity (GST, PAN, Aadhaar last 4) | ✓ | ✓ | – | – | own | – |
| Health (`member_health`, progress photos) | ✓ | – | care team | care team | own | – |
| Coach's brief (`client_briefs`) | via the coach's tools | – | their clients, care team | care team | own | – |
| Medical answers (`member_medical`), medical documents | ✓ | records the first answers, can't read them (part 87; the owner can allow reading with a written reason) | care team | care team | own | – |
| Other documents (ID, KYC) | ✓ | ✓ | care team | care team | own | – |
| Workouts, diets, programs | ✓ | ✓ | their clients | – | own | – |
| Chats | their threads | their threads | their threads | their threads | their threads | – |
| Team, payroll, targets | ✓ | by rights | own attendance | own attendance | – | – |
| Activity log | ✓ | – | – | – | – | – |

"By rights" means the per-person access sheet the owner edits (`src/lib/access-control.json`, checked by `app.can`).

Enforcement facts:

- All 137 public tables have row-level security enabled, with 232 policies.
- All 32 public views are `security_invoker`, so the caller's row-level security applies inside them.
- All 309 `security definer` functions in `public` set `search_path = ''`.
- Visitors (`anon`) can execute 49 public functions: the website, booking, sign-up, sign-in and password reset, OTP, the door device, the Razorpay webhook and Justdial leads. A few team functions are also executable by `anon` but refuse without a team login inside (for example `at_risk_clients`, `dashboard_growth_set`, `coach_library_save`).
- The `app` schema isn't exposed through the API. It must never be added to Supabase → Settings → API → Exposed schemas: signed-in users can execute most `app` functions because policies need them.

## 3. Logins

- Supabase Auth with email and password (bcrypt). Clients can also sign in with their mobile number: `login_for_mobile` checks the password and allows 10 tries per 15 minutes per login.
- Passwords are at least 8 characters; `app.check_password` applies the rules.
- Team logins are created and reset only by the owner or a team member with the staff-accounts right (`staff_set_password`).
- One-time codes (booking, password reset) are 6 digits, valid 10 minutes, 5 tries, stored as a hash, never kept in the messages history.
- Set-password links are long random tokens stored only as a SHA-256 hash, with an expiry; a used or expired link is refused.
- The app keeps the session in the browser (Supabase's default). Signing out ends it on that device.

## 4. Secrets: where each one lives

| Secret | Lives in | Set by | Read by |
|---|---|---|---|
| Razorpay key secret, webhook secret | `studio_secrets` | Owner, in the dashboard | Database functions only |
| SMTP password (Gmail app password) | `studio_secrets` | Owner | The mail function, which passes it to the worker's `/mail/send` per message over HTTPS |
| WhatsApp token, SMS and OTP vendor keys, email API key | `studio_secrets` | Owner | Database functions |
| Meta Conversions API token | `studio_secrets` | Owner | `app.run_meta_events` |
| Web Push key pair | `studio_secrets` (made once by the worker's `/push/keys`) | The system | Push functions; the public half is given to browsers |
| Anthropic API key | Cloudflare Pages secret `ANTHROPIC_API_KEY` | Owner, in Cloudflare | The worker |
| Database password, service role key | Supabase only | Owner | Nobody else. Not in GitHub, not in Cloudflare |
| Justdial link key | `studios.settings.justdial.key` (see finding F3) | Owner | Justdial, the database |

Public by design: the Supabase URL and anon key (in `src/lib/supabaseConfig.ts` and the worker), the Razorpay key id (`settings.booking.key_id`), the push public key.

The repository history was scanned on 25 December 2026 for live keys (Razorpay live keys, Anthropic, GitHub and AWS tokens, private keys, database URLs with passwords, service-role tokens): none found; the only token is the public anon key and the only Razorpay values are made-up test ids. The local clone is shallow (from 20 November 2026); scan the full history once with a tool such as gitleaks.

**If a secret is exposed** (pasted in chat, an email, a screenshot, a commit): treat it as compromised. Rotate it at the provider, enter the new one in the dashboard, and confirm the old one no longer works. A token pasted in chat earlier (the Meta CAPI token) must be replaced before it is used.

## 5. The edge worker

- Every relay forwards only to an allow-list: `/razorpay/api` → `api.razorpay.com`; `/wa/relay` → Green API, UltraMsg, Meta Graph; `/push/send` → FCM, Mozilla, Apple, Windows push hosts; `/mail/send` → SMTP on 465/587 to allowed mail hosts.
- The relays don't hold credentials: the caller sends them per request. They limit body sizes and methods. They have no rate limit of their own (finding F7).
- `/assistant/chat` accepts browser calls only from `shaanfitness.com` and Pages preview origins; the database caps the questions it answers per day (400 by default, set by the owner) and can be switched off. Visitors' network addresses are kept only as a daily hash.
- `/iclock` acts only for devices registered in the dashboard (by serial number); unknown devices are logged in `device_unknown`.
- Security headers on every page: HSTS, `upgrade-insecure-requests`, `X-Frame-Options: DENY`, `nosniff`, a strict referrer policy and a permissions policy (camera and location for this site only, no microphone).

## 6. Client health and money data

- Health information is stored in `member_health`, `client_briefs`, `member_medical`, `measurements`, `measurement_photos`, `daily_logs` and the health-check tables. Only the owner, the client's care team and the client can read them, except finding F4.
- Progress photos and client documents are in private storage buckets (`progress-photos`, `member-files`) with per-client policies; only `studio-media` (logos, banners, gallery) is public.
- Card details never touch this system: Razorpay Checkout collects them. The database keeps order and payment ids, amounts and status.
- Exports with member-level data are made only when the owner asks, sent securely, never through public links. Summaries share counts and totals.
- When a developer needs real data to fix a bug, the owner exports only those rows with names and numbers removed.

## 7. Audit

- `activity_log` records who changed what (members, payments, plans, settings, logins) with old and new values; owner-readable.
- `receipt_changes`, `attendance_deletions` and `subscription_changes` keep the history of money and attendance edits.
- `assistant_chats` (30 days), `messages` (the send history) and `device_events` record what the system itself did.
- There is no audit of reads, and no tamper protection on the log (the owner's functions can't edit it, but a database admin can). SFOS adds a dedicated audit layer ([SFOS-ROADMAP.md](SFOS-ROADMAP.md)).

## 8. Client data by role (Phase 0 review, 25 December 2026)

Read from the row-level security policies of a database built from every migration. "Their clients" for the front desk means every client, unless the owner set "only his clients" on that person; for a coach it means clients they train, are in the care team of, have a follow-up for, or have in their batch.

| Data | Owner | Front desk | Coach | Doctor | Client | Least-privilege recommendation |
|---|---|---|---|---|---|---|
| Medical questionnaire (`member_medical`) | read, change | record once; can't read (part 87) | care team: read, change | care team: read, change | own | **Done in part 87** (pending release) |
| Medical documents (`member_documents` of medical types, their files) | read | upload; can't read (part 87) | care team | care team | own | **Done in part 87** (pending release) |
| Health profile and doctor's decision (`member_health`), progress photos | read | – | care team | care team | own | Keep |
| Coach's brief (`client_briefs`) | – (through coach tools) | – | trainer, care team | care team | own | Keep |
| Body measurements, food and daily logs (weight, glucose, mood), diet profile, workout logs | read | their clients (read) | their clients | – | own | Recommend: daily logs (glucose, mood) to owner, care team and client only; measurements stay with the desk (it takes them) |
| Payments, subscriptions, receipts | read, edit | read, record | – (pages by rights only) | – | own | Keep (the desk bills) |
| Billing identity (GST, PAN, Aadhaar last 4) | read | read, edit | – | – | own | Keep; never store full Aadhaar |
| Personal details (`members`: name, phone, address, date of birth) | all clients | all, or only their own clients | their clients | care team | own | Keep; use "only his clients" for desk staff who need less |
| Attendance | read | read | their batches and care team | care team | own | Keep |
| Door device punches | read | read | – | – | – | Keep |
| Chats (`dm_*`) | own conversations only | own conversations | own conversations | own conversations | own conversations | Keep (no one reads others' chats; reported messages go to the desk) |
| Outgoing messages and campaigns (`messages`) | read | with the "broadcast" right | with the right | – | – | Keep |
| In-app notifications | all | all | – | – | own | Keep |
| Activity log | read | – | – | – | – | Keep |

## 9. Findings

| # | Finding | Risk | Status after Phase 0 |
|---|---|---|---|
| F1 | The repository is **public**: anyone can read the schema, business rules and worker. No secrets or client data in it (gitleaks scan of the history: clean apart from the public anon key). | Medium | **Founder decision** (docs/GITHUB-PROTECTION.md §3): private needs GitHub Pro, or protection and backup secrets stop working. |
| F2 | No branch protection on `main`, no CI: a direct push deploys the site. | Medium | CI built and running (`ci.yml`). **Owner to activate** the ruleset (docs/GITHUB-PROTECTION.md §2). |
| F3 | `studios.settings` (readable by every signed-in client) held the Justdial link key. | Low–medium | **Fixed in part 87** (pending release): key moved to `studio_secrets`; CI guard fails if a secret-looking key appears in the settings again. Rotate with "Make a new link" after release. |
| F4 | Front desk could read medical answers and medical documents. | Medium (privacy) | **Fixed in part 87** (pending release): off by default, owner may allow with a written reason. |
| F5 | The database workflow would have run any merged SQL on production with no approval, backup or rehearsal, and published failure logs publicly. | High if activated | **Fixed**: manual only, needs a verified backup run under 6 hours old and a typed version, publishes nothing. Still switched off. |
| F6 | **No backups at all**: the Supabase project is on the Free plan, which includes none. | High | Backup workflow built and tested (backup → encrypt → restore elsewhere → verify). **Owner to add its secrets** (docs/RECOVERY.md §4); then it runs daily. |
| F7 | Worker relays accept requests from anyone who brings their own credentials, without rate limits. | Low | Open. Recommend a shared header known only to the database, or Cloudflare rate limits. |
| F8 | History scan was partial. | Low | **Done**: gitleaks over the history (156 commits in this clone) in CI on every change; clean. |
| F9 | Old branches and `netlify.toml`. | Low | Kept until their purpose is confirmed (Phase 0 rule). |
| F10 | **The door device is trusted by its serial number alone**, and that serial is in this public repository (seed files) and in the settings clients can read. Anyone with it can poll the device's queue at `/iclock/getrequest` (which carries clients' names and PINs and the door's commands) or post fake punches. | Medium | Open. **Recommend**: a Cloudflare rule allowing `/iclock/*` only from the gym's internet address (needs checking whether that address is fixed), alerts on unknown addresses, and removing the serial from what clients can read. Needs a test at the gym. |
| F11 | A restore by Supabase's documented method gives visitors every function (333 instead of 49) and loses our auth triggers, storage policies and scheduled jobs. | High in a recovery | **Fixed** in the backup tools: they restore all of these exactly, and each backup run proves it. |
| F12 | Runtime dependencies had known high-severity advisories (react-router 7.18.4, fflate 0.8.2). | Medium | **Fixed**: patched to 7.18.8 and 0.8.4 (same minor versions); `npm audit` in CI. |
| F13 | Part 86's step that allows new secret names only read one spelling of the check. | Low | Harmless on the live database (already ran); part 87 reads both spellings and keeps part 86's names. |

## 10. Credentials inventory

No credential is in the repository or its history (gitleaks, 25 Dec). What exists, where it lives, and what to do:

| Credential | Where it lives | Exposed? | Action |
|---|---|---|---|
| Supabase anon key | code (public by design) | public by design | none |
| Supabase database password | owner only | not known to be exposed | Put it only into GitHub's `backup` environment. Reset it (Supabase → Database → Settings) if it was ever pasted anywhere, then update that secret. |
| Supabase service role key | Supabase only | never requested or used | none |
| Supabase S3 access key (for file backups) | to be created by the owner, GitHub `backup` environment only | — | Create (docs/RECOVERY.md §4) |
| Meta Conversions API token | was pasted in a chat earlier | **yes** | **Revoke/regenerate** in Meta Business → System users; enter the new one in Dashboard → Online booking → Meta ads. Check the Meta ads card shows events arriving. |
| Justdial link key | settings (client-readable) until part 87 | **yes, to signed-in clients** | After part 87: "Make a new link", send the new link to Justdial, send a test lead. |
| Razorpay key secret, webhook secret | `studio_secrets`; the owner also has `rzp-key*.csv` files in Downloads | not known to be exposed | Keep the CSVs in a password manager, not Downloads. If ever shared: regenerate at Razorpay, enter in the dashboard, run "Check Razorpay" and a test payment. |
| SMTP (Gmail app password) | not connected yet | — | When connecting: create the app password, enter it only in the dashboard. |
| WhatsApp (Green API) token | `studio_secrets` | not known | If ever shared: regenerate in Green API, re-enter, send a test message. |
| Phone notification (VAPID) keys | `studio_secrets` (made by the system) | no | none |
| Anthropic key (assistant) | Cloudflare secret, if set | — | none |
| Backup passphrase | owner's password manager and GitHub `backup` environment | — | Create (docs/RECOVERY.md §4) |
| eSSL device serial | seed files and settings (see F10) | **yes, public** | See F10 |

Claude can't see which provider credentials are currently active: `studio_secret_status` (owner only) lists which keys are set and when; the dashboard's Razorpay, Meta and WhatsApp cards show whether each works. Rotate one at a time, check its card after each.

## 11. Recommendations, in order

1. Add the backup secrets and run the first backup (F6). Today.
2. Activate the ruleset on `main` (F2).
3. Review and merge the part 87 pull request, back up, apply the update (F3, F4); then make a new Justdial link.
4. Regenerate the Meta token; check the others per §10.
5. Decide public/private and GitHub Pro (F1).
6. Restrict `/iclock` (F10) after checking the gym's internet address.
7. Protect the worker relays (F7).
8. Supabase Pro when revenue relies on the app (daily backups and point-in-time recovery on Supabase's side too).

## 12. When something goes wrong

1. **Contain.** Turn the feature's switch off (dashboard → App settings) or roll the site back in Cloudflare (DEPLOYMENT.md). For a leaked secret, rotate it at the provider first.
2. **Preserve.** Don't delete logs or rows. Note the time it started.
3. **Assess.** What data, which clients, since when. `activity_log` and the provider dashboards (Razorpay, Meta, Supabase logs) help.
4. **Recover.** Forward fix, or restore from backup (DATABASE.md). After a restore, re-enter anything recorded since.
5. **Tell.** If client personal data was exposed, the owner informs the affected clients. Under India's Digital Personal Data Protection Act, 2023 and its Rules (notified 13 November 2025, with most duties starting in phases up to about May 2027), a breach must be reported without delay to the affected people and to the Data Protection Board, followed by a detailed report to the Board within 72 hours. Follow that now, and confirm the current rules with a lawyer.
6. **Learn.** Write what happened and what changed in `docs/CHANGELOG.md`.

When a team member or developer leaves: remove their logins (dashboard → Staff → their record; GitHub; Cloudflare; Supabase) the same day, and rotate any secret they could have seen.
