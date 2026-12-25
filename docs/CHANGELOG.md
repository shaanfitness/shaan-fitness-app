# Changelog

Significant changes to the system, newest first. Each database part names its migration in `supabase/migrations/`. Smaller fixes are in the git history.

How to add an entry: one line per significant change, under today's date, saying what changed for the people who use it and, for architecture, what changed in the system. Name the migration if there is one.

## December 2026

### 25 December (Phase 0: protect what exists)
- **CI** (`ci.yml`): type check, lint, build, unit checks, the database suite, migrations on Supabase's own Postgres, the pending release applied/undone/applied, browser tests, gitleaks, `npm audit`. One required check, "CI passed".
- **Backups** (`backup.yml`, `restore.yml`, `scripts/backup/`): daily encrypted backups of the database and files, each restored into a separate Supabase and verified; recovery into a new project; staging rehearsal of the next release on real data. Found and fixed: a plain Supabase restore would have opened 333 functions to visitors (49 intended) and lost our auth triggers, storage policies and jobs.
- **Database workflow** made manual-only, gated on a verified backup and a typed version; it publishes nothing.
- **Rehearsing a release before merging** (`backup.yml`, `scripts/backup/update_from_commit.py`): Run workflow on main with `rehearse_commit` takes only `supabase/update.sql` from a pull request's head commit and runs it on the restored copy of real data; owner only, from main only, full SHA only; the backup secrets stay limited to main. Pull requests rehearse their head commit's update the same way on made-up data.
- **Recovery and release docs corrected** (late 25 Dec): backups are downloadable by anyone signed in to GitHub while the repository is public, so the passphrase rules are spelt out; the `backup` environment is limited to `main`; copies outside GitHub (with a code ZIP) and recovery without GitHub; GitHub's 60-day pause of scheduled runs; never a `SUPABASE_DB_URL` secret or a `production` environment; releases are rehearsed on real data before merging; never upload a backup to a release.
- **Down scripts** (`supabase/rollback/`) for every unreleased migration, proved exact in CI. `supabase/live-version.txt` records what the live database has.
- **Security guard test** (`92_security_guard.sql`): row-level security everywhere, search paths, invoker views, no readable secrets, the reviewed list of 49 functions visitors may call.
- **Part 87** (`20261225000106_privacy_and_keys`, its own pull request, not yet applied): Justdial key into `studio_secrets`; front desk no longer reads medical answers or medical documents unless the owner records a reason.
- Dependency patches: react-router 7.18.8, fflate 0.8.4 (high-severity advisories).
- Part 86 found already applied on the live database (by a paste of the SQL page).
- **Developer documentation** (this folder): README, architecture, development, database (with a generated table catalogue, `scripts/db-catalogue.py`), deployment, security, integrations, the SFOS roadmap and this changelog. `.gitignore` now also excludes `.env` files and database dumps.
- **Part 86, phone notifications** (`20261225000105_push`): Web Push for clients, the front desk and coaches without app-store apps. New tables `push_subscriptions`, `push_prefs`, queue `app.push_outbox`, job `shaan-push`; worker routes `/push/send` and `/push/keys` (RFC 8291 encryption, VAPID); service worker v3 shows and opens notifications.

### 24 December
- **Part 85, team logins and the door** (`…104_team_logins`): `staff_set_password` gives a working login at once; the team can sign in with their mobile number (`login_for_mobile`, rate-limited); hand-entered staff times merge with device times; the door's default command is `AC_UNLOCK` and the desk is alerted when the door doesn't confirm.
- **Part 84, speed and online training** (`…102_member_facts`, `…103_online_training`): `member_facts` keeps each client's status and current plan up to date for fast lists; generated plans are fixed before they are saved; online training packages, clients and weekly check-ins.

### 23 December
- **Part 83** (`…100_switches`, `…101_ydl_history`): every Fitness Center and App Permission switch takes effect; YDL's history registers come over as they were.
- **Part 82** (`…098_speed`, `…099_plan_days`): a faster dashboard and app, a shorter way in for clients, safe generated plans, and the coach can move a sent workout's days.

### 22 December
- **Parts 74–81**: coach programs as personal multi-week copies run by rules (`…090`, `…091`, `…095`); a client's trainer is always a trainer record (`…092`); at-risk client alerts with a daily check (`…093`); the Growth dashboard design (`…094`); the messages work and YDL codes on the team (`…096`); clients abroad can give their details (`…097`); dashboard designs (`…089`).

### 21 December
- **Parts 68–72**: deposits to hold a seat (`…084`); the business report with a Monday email (`…085`); the whole YDL follow-up history and full client profiles (`…086`–`…088`). Every client form asks one question at a time.

### 20 December
- **Parts 65–67**: Justdial leads under any field names (`…081`); joining confirmed with a code from the gym's mailbox (`…082`); the website assistant (`…083`).

### 18 December
- **Parts 63–64**: numbers never clash; finding a client by mobile uses an index; the full YDL import in parts small enough for the SQL editor (`…079`, `…080`).

### 13 December
- **Parts 58–62**: the 5AM Club tab (`…072`); the worldwide app with App Premium priced by country (`…073`); the 66-Day Hybrid Challenge (`…074`–`…078`).

### 12 December
- **Parts 56–57**: direct messages between clients and the team (`…070`); reels (`…071`). Exercise steps in Telugu.

### 11 December
- **Parts 54–55**: door QR at the exit checks clients out; separate entrance and exit QR codes (`…068`, `…069`).

### 10 December
- **Parts 48–53**: the coach studio (`…062`); the device log (`…063`); 19 training styles from the equipment available (`…064`); the health check for every client and the app's three levels (`…065`); App Premium as its own product (`…066`); help when a bank stops a payment (`…067`). HSTS and `upgrade-insecure-requests` on every page.

### 9 December
- **Parts 32–47**: exercise library, train now, packaged foods by barcode (`…046`–`…048`); diets made from the client's details (`…049`); clients aren't stopped when WhatsApp can't send (`…050`); fingerprint entry by time and the device's own time periods (`…051`–`…053`); Justdial leads (`…054`); the desk moves a client's start time (`…055`); the set logger, food checks, training days, saved meals, follows (`…056`–`…060`); Meta's official WhatsApp with templates (`…061`).

### 8 December
- **Parts 29–31**: start times with reminders and the door only around them (`…043`); the community like Instagram (`…044`); clients' own plans and fixes (`…045`).

### 5 December
- **Parts 27–28**: RFID cards on the device (`…040`); the Meta Pixel and Conversions API (`…041`, `…042`). Door QR location pop-ups.

### 4 December
- **Parts 22–26**: receipt signatures and PDF (`…035`); the client's app login after paying online (`…036`); receipts in the app, desk-set passwords, WhatsApp by QR (`…037`); the door QR and session reminders (`…038`); plan lengths and flexible prices (`…039`). `update.sql` holds only what the live database lacks.
- The fingerprint device sends punches to this app instead of YDL from this day.

### 3 December
- **Parts 16–21**: Day Club's timetable and the message sender (`…029`); Razorpay through the website, so a payment that can't start becomes a request (`…031`); no founding offer (`…033`); a seat is held only while paying (`…034`). Policy pages for Razorpay's website check.

### 1–2 December
- **Parts 14–15**: the booking funnel and where visitors came from (`…027`); "Day Club" naming (`…028`).

## November 2026

- **30 Nov — Part 13, booking and paying online** (`…026_online_booking`): a consultation that recommends the plan, live seats, Razorpay.
- **21 Nov** (`…024_ydl_parity`, `…025_device_push`): matching YDL's behaviour from a live walk-through; the eSSL device talks to the app directly (ADMS push via the worker).
- **20–27 Nov**: the website back to the 24 October look with the 3 November 3D logo; IREFs certification page with its official logos; events.
- **15 Nov — Part 11** (`…023_site_offers`): the website's plans come from the dashboard.

## October 2026

- **24 Oct — Part 10** (`…022_site_leads`): the new public website and its lead forms.
- **8–16 Oct — Parts 1–21** (`20261008000001_foundation` … `20261016000021_ydl_import`): the foundation, built as a page-for-page replica of YDL: studios, roles and row-level security, memberships and money, batches and attendance, follow-ups, expenses, client lists, billing, registers, classes and appointments, the team with access control and payroll, the website and logins, Fitness Center and App Settings, YDL's twenty analysis reports, workouts and diets, notifications and messaging, community and challenges, wallet and store, the member app, health tracking, the coach app, and moving data from YDL.

## Architecture milestones

| When | Change |
|---|---|
| Oct 2026 | All business logic in Postgres functions with row-level security; one React app for every role. |
| Oct 2026 | Hosting on Netlify (`netlify.toml`), later moved to Cloudflare Pages with an edge worker (`public/_worker.js`). |
| Nov 2026 | Website pages pre-rendered at build time from the live database (`scripts/prerender.mjs`). |
| Nov 2026 | The door device integrated through the worker (`/iclock`), replacing YDL's eTime server. |
| Dec 2026 | Outbound calls (Razorpay, WhatsApp, email, push) relayed through the worker, because the database can't speak SMTP or reliably reach some providers over TLS. |
| Dec 2026 | Database releases as one-transaction, skip-if-applied `update.sql` files pasted by the owner. |
| Dec 2026 | `member_facts` cache for lists (part 84). |
| Dec 2026 | Web Push from the database through the worker (part 86). |
