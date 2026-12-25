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
| Medical answers (`member_medical`), documents | ✓ | ✓ (finding F4) | care team | care team | own | – |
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

## 8. Findings (open)

| # | Finding | Risk | Recommended fix |
|---|---|---|---|
| F1 | The repository is **public**. Anyone can read the schema, the business rules and the worker. No secrets are in it, but it shows attackers exactly what to try. | Medium | Make it private (GitHub → Settings → General → Danger Zone → Change visibility), then check the next Cloudflare Pages build still runs (the Cloudflare GitHub app must have access to the repository). |
| F2 | No branch protection on `main` and no CI tests: a direct push deploys the site with only a type-check in the Cloudflare build. | Medium | Branch protection with required review; a CI workflow running `tsc`, `build` and `scripts/test-db.sh` on every pull request. |
| F3 | `studios.settings` is readable by every signed-in client of the studio (policy `studios_read` uses `app.in_studio`, which includes clients). It holds `justdial.key`, which lets anyone post fake leads, and the SMTP username. | Low–medium | Move the Justdial key to `studio_secrets` (add `justdial_key` to its allowed keys), and serve clients a filtered view of settings (a function returning only the keys the app needs), then narrow `studios_read` to the team. |
| F4 | `member_medical` (medical answers) and `member_documents` are readable by the front desk. The old README promised the front desk never sees health. YDL's client form includes the medical questions the desk fills in, which is why it was allowed. | Medium (privacy) | Owner decision: either keep desk access and say so in the privacy policy, or limit reading to owner and care team and let the desk write without reading back. |
| F5 | The database workflow, if its secret were added, would run any merged SQL on production with no approval, backup or rehearsal, and publish failure logs to a public branch. | High if activated | Keep it off until the checklist in [DEPLOYMENT.md](DEPLOYMENT.md#5-before-the-workflow-may-be-switched-on) is done. |
| F6 | Backups: not confirmed. If the project is on Supabase's Free plan, there are no automatic backups at all. | High | Check Supabase → Database → Backups. Take a `pg_dump` before every update and weekly; test a restore. Consider Pro with point-in-time recovery once revenue relies on it. |
| F7 | Worker relays (`/mail/send`, `/wa/relay`, `/razorpay/api`, `/push/send`) accept requests from anyone who brings their own credentials, without rate limits. They can't leak this studio's secrets, but they can be used as a free relay to those services. | Low | Require a shared header that only the database knows (stored in `studio_secrets` and a Cloudflare secret), or add Cloudflare rate-limiting rules for those paths. |
| F8 | The local clone's history scan is partial (shallow clone). | Low | Run gitleaks over the full history once. |
| F9 | Old branches (`og-look`, `website-film`) and `netlify.toml` remain. | Low | Delete the branches after checking nothing is needed; remove `netlify.toml` when Netlify is closed. |

## 9. Recommendations, in order

1. Confirm backups and take a dump now (F6).
2. Make the repository private (F1).
3. Branch protection and CI (F2).
4. Decide F4 and move the Justdial key (F3).
5. Rotate every secret that has ever been pasted in a chat or email.
6. Protect the worker relays (F7).
7. Only then, the database workflow hardening (F5).

## 10. When something goes wrong

1. **Contain.** Turn the feature's switch off (dashboard → App settings) or roll the site back in Cloudflare (DEPLOYMENT.md). For a leaked secret, rotate it at the provider first.
2. **Preserve.** Don't delete logs or rows. Note the time it started.
3. **Assess.** What data, which clients, since when. `activity_log` and the provider dashboards (Razorpay, Meta, Supabase logs) help.
4. **Recover.** Forward fix, or restore from backup (DATABASE.md). After a restore, re-enter anything recorded since.
5. **Tell.** If client personal data was exposed, the owner informs the affected clients. Under India's Digital Personal Data Protection Act, 2023 and its Rules (notified 13 November 2025, with most duties starting in phases up to about May 2027), a breach must be reported without delay to the affected people and to the Data Protection Board, followed by a detailed report to the Board within 72 hours. Follow that now, and confirm the current rules with a lawyer.
6. **Learn.** Write what happened and what changed in `docs/CHANGELOG.md`.

When a team member or developer leaves: remove their logins (dashboard → Staff → their record; GitHub; Cloudflare; Supabase) the same day, and rotate any secret they could have seen.
