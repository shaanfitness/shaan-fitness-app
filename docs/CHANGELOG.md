# Changelog

Significant changes to the system, newest first. Each database part names its migration in `supabase/migrations/`. Smaller fixes are in the git history.

How to add an entry: one line per significant change, under today's date, saying what changed for the people who use it and, for architecture, what changed in the system. Name the migration if there is one.

## January 2027

### 2 January
- **An app for each profession** (part 96, `20270102000120_care_apps`): Doctor (`/care/doctor`: one person at a time, a short story of each, the training decision), Physio (`/care/physio`: everyone's pain on one body, limits, home exercises, a movement passport), Dietitian (`/care/dietitian`: a plate for each client, the coach's diet maker, a cook's note in Telugu or English). All three sign in as `staff.role = 'doctor'`; `staff.employee_type` says which (`src/lib/careKind.ts`, `app.care_kind_of`). The owner opens every app from Apps (`/apps`), and a client's page has Care team to choose who looks after them. New tables `care_limits`, `pain_reports`, `care_tasks`, `care_task_logs`, `care_visits`. Only a doctor or the owner can record the health decision.
- **Limits lock the makers**: a limit from a doctor or physiotherapist reaches `unsafe()` as an injury with `limit` (`src/lib/coaching.ts`, `AVOID`), so the coach's workout and program makers and the client's own makers leave those moves out until it's lifted.
- **My care** in the client app (`/app/care`, English and Telugu): say where it hurts on a body, see that someone read it and what they answered, tick home exercises, read notes. Chest pain shows the 108 number first.
- **The partner app** (`/partner`): Home, Share, People and You, in its own style, for influencers, clinics and companies. `/app/partner` goes there.
- **One set of 18 styles for every app** (`src/looks/look.ts`, `LookPicker.tsx`): 12 new ones written by `scripts/make-looks.py`, which refuses a colour pair under 4.5. Each has a dashboard (`DayScene.tsx`) that draws the day as columns, bubbles, planets or a departure board. The choice is kept apart for the team's app (`sf.look`) and the client and partner apps (`sf.look.client`).
- **The client app's looks, Dawn and Night** (`src/looks/client.css`, `Backdrop.tsx`): pale glass over mint and peach, or near-black with a cyan glow, on every page of the client app. Off until a client picks one in Profile › Look (kept on their phone, `sf.look.client`), or the owner sets what everyone starts with in Settings › Default look › Client app (`studios.settings.client_look`). `MemberShell` wears the look while it's open, so the website never does. No database change.
- **The client's print** (`src/lib/print.ts`, `src/components/Print.tsx`): one line for each day they trained (a check-in, or a workout ticked off at home), 72 to a print, its shape from their client id and its spacing from their rest days. It leads the home in Dawn and Night (`SpotHome.tsx`), with one next step and their week, and shows on the coach's page for the client.
- **Coach home**: what my clients just did (check-ins, workouts, food and weigh-ins, from the records themselves), and the workouts and diets that end this week (`src/screens/coach/Feed.tsx`, `src/db/feed.ts`).
- **Dashboard looks, starting with Glass** (`src/looks/`): the top of the dashboard can be dressed differently, chosen with the Look button and kept on that phone or computer (`sf.look`). Glass shows the day's start times over the sea, the next person to call, the month's money and free coaching seats, all from numbers the dashboard already had (no database change). The owner starts on Glass; everyone else stays on Classic until they pick. A look draws its background in AppShell's `#page-backdrop` and re-colours the page through the theme tokens. Test: `scripts/e2e-looks.py`.
- **The looks are on every staff page**, not only the dashboard: pages, menus, pop-ups, the coach app. The colours moved to `src/looks/skins.css` on `<html data-look>` (the theme sets it while the staff app is open), each look draws its background in `Backdrop.tsx`, and Look is in the top bar, the phone's Menu and Settings. The website and the client app never wear one. `scripts/audit-looks.py` opens every menu page in each look and reports words that are hard to read.
- **Pulse and Muggu**, two more looks on the same numbers (`src/looks/day.ts`): Pulse draws the day as a ring with a dot for each person; Muggu draws it as a rangoli, with a small one for each of the last seven days.

## December 2026

### 25 December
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
