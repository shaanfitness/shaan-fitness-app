# Architecture

This is the system as it exists in the repository on 25 December 2026 (database up to migration `20261225000105_push`, part 86). Every path below is real; check it in the code before you rely on a detail, because the code wins over this page.

## 1. The big picture

```
                    ┌──────────────────────────── one React build (src/) ────────────────────────────┐
 visitors ───────▶  │ website pages (src/site)      client app /app      dashboard /dashboard …       │
 clients            │ coach app /coach              doctor app /doctor   door page /door/:code        │
 team               └───────────────┬────────────────────────────────────────────┬─────────────────────┘
                                    │ supabase-js (auth, tables, RPCs, storage)   │ fetch to the worker
                                    ▼                                             ▼
 ┌──────────────────────────── Supabase project lntcpgoazfddrcgferme ─┐   ┌── Cloudflare Pages ───────────────┐
 │ Auth (email + password; mobile number login through an RPC)        │   │ dist/ static files + 24 HTML pages │
 │ Postgres: schemas public (API) and app (internal)                  │◀──│ public/_worker.js (edge worker):   │
 │   137 tables, all with row-level security, 32 views,               │──▶│  /iclock      the door device      │
 │   ~330 public functions (the API), ~450 internal functions         │   │  /razorpay/*  payments             │
 │ pg_cron: 19 jobs (sends, reminders, door windows, reports)         │   │  /justdial/lead                    │
 │ http extension: outbound calls, through the worker's relays        │   │  /mail/send /wa/relay /push/*      │
 │ Storage: community-media, member-files, progress-photos,           │   │  /assistant/chat /food/barcode/*   │
 │          studio-media                                              │   │  short links, /net, app shell      │
 └────────────────────────────────────────────────────────────────────┘   └────────────────────────────────────┘
        ▲ eSSL biometric device (ADMS push) ── HTTPS to www.shaanfitness.com/iclock, or plain HTTP to device.shaanfitness.com
        ▲ Razorpay, Justdial webhooks ── to the worker, which hands them to database functions
```

There is no separate application server. Business logic lives in the database (functions, triggers, row-level security and scheduled jobs). The browser calls those functions directly with the user's session. The worker handles the few jobs a database can't do well: speaking SMTP, encrypting Web Push, answering the door device's HTTP dialect, receiving webhooks, and calling the AI model.

## 2. One build, many apps

`src/main.tsx` boots React with TanStack Query (30 s stale time, no refetch on focus), i18next, the theme, toasts, haptics and the service worker. `src/Root.tsx` makes the first split:

- If the address is a website page (`src/site/content.ts` → `pageForPath`), it renders that page straight away. The page matches the pre-rendered HTML, so it hydrates without a flash.
- Anything else lazy-loads `src/App.tsx`: sign-in, the client app, the coach and doctor apps and the dashboard. A visitor reading the website never downloads the app.

`src/App.tsx` holds every route:

| Area | Routes | Who |
|---|---|---|
| Public | `/receipt/:token`, `/booking/receipt/:token`, `/privacy`, `/terms`, `/refund-policy`, `/shipping-policy`, `/reset-password`, `/set-password/:token`, `/door/:code` | Anyone (each checks its own token or code) |
| Sign-in | `/login`, `/join`, `/workouts`, `/forgot-password` | Signed out |
| Client app | `/app` and 54 pages under it (plan, program, train, library, community, reels, challenges, 66 Days, store, wallet, chat, health check, upgrade, recipe maker, online, tools, …) | Clients |
| Coach app | `/coach`, `/coach/clients`, `/coach/clients/:id`, `/coach/programs`, `/coach/programs/new`, `/coach/programs/:id` | Coaches (owner too, for clients and programs) |
| Doctor app | `/doctor` | Doctors |
| Dashboard | `/dashboard` and the 168 entries of the page map `P` (enquiries, members, plans, registers, analysis, batches, classes, trainers, staff, payroll, centre settings, app settings, workouts, diets, messaging, community, wallet, store, online booking, App Premium, online training, …) and `/clients/:id/:tab` | Owner and front desk; some pages also coaches |
| Print | `/print/*` | Staff |

Each person lands on their own place after sign-in (`homeFor` in `src/auth.tsx`): owner and front desk → `/dashboard`, coach → `/coach`, doctor → `/doctor`, client → `/app`.

### Roles and page rights

- `src/auth.tsx` loads the signed-in user's roles from `staff` (owner, front_desk, coach, doctor) and `members` (client). One person can hold several records; the highest wins: owner > front_desk > coach > doctor > member.
- `src/access.tsx` maps every dashboard page to a right (`PAGE_RIGHT`) taken from `src/lib/access-control.json`, which copies YDL's "Staff Accounts Access Control" sheet. The owner edits each team member's rights in the dashboard. The same rights are checked in the database by `app.can(studio, key, sub)`, so hiding a page is a convenience, not the protection.
- `src/nav.ts` builds the dashboard menu (Enquiry, Members, Analysis, Memberships, Batches & Classes, Accounts, Notification & WhatsApp, Trainers, Fitness Center, Online Training, Staff, Attendance Reports, App Settings, Help videos, More options) and hides what a login can't open.

### Switches

The owner can turn whole features on and off without a deploy. They live in `studios.settings.app` (for example `is_online_training`, `show_other_home_page`, `is_show_batchInfo`), are read by `src/lib/switches.ts` and change the client app's home and menus. Business rules (renewal reminder days, freeze rules, invoice numbering, codes, GST, timings, the door's command) are also settings keys, listed in [DATABASE.md](DATABASE.md).

## 3. The website (`src/site/`)

- **Pages**: `content.ts` (`PATHS`) and `pages.tsx` define 24 pages: home, membership plans, gym timings, coaches, transformations, about, contact, IREFs certification, book, Day Club, events and five event pages, personal and group training, weight loss, and the guide pages from `guides.ts` (semi-private, strength, athletic training, fitness after 40, the fitness assessment). `events.ts` holds the events' content.
- **Pre-rendering**: `npm run build` runs `vite build`, then `vite build --ssr src/site/ssr.tsx`, then `scripts/prerender.mjs`. That script reads the gym's live public summary (`rpc/site_info`, with the public key) and writes each page as finished HTML with its title, description, Open Graph tags and structured data, plus `app.html`, `404.html`, `sitemap.xml` and `robots.txt`. If the database can't be reached, the pages are still written without the live details and the build carries on.
- **Hero**: `hero/` draws the 3D logo with three.js (`HomeHero.tsx`, `emblem.ts`, `gpu.ts`, `sequence.ts`). Pre-rendered film frames are in `public/hero/`; `tools/film/` has the Blender source. Every device plays the animation.
- **Booking**: `book/` is the online booking flow, one question per card: pick the program and start time, the account pop-up, the Razorpay checkout or a request when payment can't start, the receipt and its PDF. Funnel steps are recorded with `rpc/booking_track`.
- **Assistant**: `Assistant.tsx` sends visitors' questions to the worker's `/assistant/chat`, which answers from the gym's facts: with Claude when the Cloudflare secret `ANTHROPIC_API_KEY` is set, else with Workers AI when the `AI` binding is added, else from the facts alone and keeps 30 days of history in `app.assistant_chats`.
- **Tracking**: `pixel.ts` loads the Meta pixel; the database also sends server events (Conversions API) from `meta_events`.
- **Look**: tokens in `src/styles.css` and `src/site/site.css`; fonts are Archivo, Manrope and Instrument Serif (self-hosted via Fontsource).

## 4. The client app (`src/screens/member/`)

Phone-first and installable. Main areas:

- **Home** (`Home.tsx`, `TodayRings.tsx`): today's plan, check-in, rings, prompts (one at a time), the push prompt.
- **Training**: `Plan.tsx`, `Program.tsx` (the coach's personal multi-week program), `Train.tsx` (train now, with set logging), `Library.tsx` (exercise library in English and Telugu), `OwnPlans.tsx`.
- **Food**: `DietMaker.tsx` (diet maker with health rules), `RecipeMaker.tsx`, food logging and barcode scanning (the worker's `/food/barcode/*` reads Open Food Facts).
- **Health**: `HealthCheck.tsx` (the health check the coach uses to keep plans safe), `Health.tsx`, `Details.tsx`.
- **Community**: `Community.tsx`, `Reels.tsx`, `Social.tsx`, challenges and the 66 Days challenge (`Challenge66.tsx`, `Challenges66.tsx`).
- **Money and shop**: memberships, receipts, wallet, store (`Shop.tsx`), `Upgrade.tsx` (App Premium), `Online.tsx` (online training packages, check-ins).
- **Messages**: chat with the coach and the desk, notifications.

The client's start time and batch appear in `Times.tsx`. Every client-facing interaction is a card or pop-up that asks one thing at a time.

## 5. The dashboard (`src/screens/staff/`)

A page-for-page replica of YDL's admin, extended. Key screens: `Dashboard.tsx` (several designs, `DashboardDesigns.tsx`), `Enquiries.tsx`, `ClientList.tsx` and `ClientProfile.tsx` (tabs for plan, payments, attendance, health, training, notes), `Subscriptions.tsx`, `QuickBilling.tsx`, `PaymentDetails.tsx`, `Plans.tsx`, `Offers.tsx`, `Batches.tsx`, `Classes.tsx`, `Appointments.tsx`, `AttendanceReports.tsx`, `People.tsx` (trainers and staff, logins, passwords), `Payroll.tsx`, `Center.tsx` and `CenterSettings.tsx`, `AppContent.tsx`, `WebsiteSettings.tsx`, `OnlineBooking.tsx`, `OnlineTraining.tsx`, `AppPremium.tsx`, `Growth.tsx`, `Alerts.tsx`, `MoveFromYdl.tsx` and `Imports.tsx`, `registers.tsx` (the YDL registers), `analysis/` (business report, money, people), `messages/` (WhatsApp, SMS, email), `training/` (workouts, diets, client tracking), `community/`, `more/` (wallet, store, client money).

Lists that used to be slow read `member_facts`, a table the database keeps up to date with triggers and an hourly refresh (part 84).

## 6. The coach and doctor apps

- `src/screens/coach/Home.tsx`: the coach's day and their "For you" notices (`coach_notices`).
- `Clients.tsx`: each client's brief, plans and plan checks. `src/lib/planCheck.ts` checks a workout or diet against the client's health check; plans with warnings are fixed automatically before they are saved (part 84).
- `Programs.tsx` and `Program.tsx`: the coach's program library and each client's personal copy (`program_library`, `program_runs`, `program_sessions`). `src/lib/coachEngine.ts` and `src/lib/programs.ts` build and progress them.
- `src/screens/doctor/Home.tsx`: assigned clients' health, decisions.

## 7. The data layer in the browser

- `src/lib/supabase.ts` creates the one Supabase client; `src/lib/supabaseConfig.ts` reads `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` and falls back to the live project's public values.
- `src/db/*.ts`: one file per area wraps every table read and RPC (`billing.ts`, `clients.ts`, `coach.ts`, `online.ts`, `team.ts`, …). Screens call these through TanStack Query; nothing else talks to the database.
- `src/lib/rest.ts` (`publicRpc`): the website's public calls go straight to the REST endpoint with the anon key, so a visitor doesn't download the database client.

## 8. The edge worker (`public/_worker.js`)

Cloudflare Pages "advanced mode": one worker in front of every request. `public/_routes.json` keeps `/assets/*` and `/hero/*` away from it.

| Route | Does |
|---|---|
| `/iclock/*` | Speaks the eSSL / ZKTeco ADMS push protocol for the door device and hands each request to a database function (`device_*`). Also accepts `.aspx` variants. |
| `/razorpay/webhook` | Receives Razorpay events; the database verifies the signature with the webhook secret. |
| `/razorpay/api/*` | Forwards the database's Razorpay calls to `api.razorpay.com` only (the database's own TLS call to Razorpay failed on Supabase). |
| `/justdial/lead` | Receives Justdial leads; the database accepts them only with the studio's Justdial link key (32+ characters) and limits the rate. |
| `/mail/send` | Sends email over SMTP (ports 465/587, allowed hosts only) with the mailbox login the database passes in. |
| `/wa/relay` | Forwards WhatsApp calls to Green API, UltraMsg or Meta only. |
| `/push/send`, `/push/keys` | Encrypts and sends Web Push (RFC 8291, VAPID RFC 8292) to allowed push services; makes the studio's VAPID key pair. |
| `/assistant/chat` | The website assistant: facts and limits from the database; answers with Claude (`ANTHROPIC_API_KEY`), else Workers AI (`env.AI`), else without AI. A `GET` on the same address says which. |
| `/food/barcode/*` | Looks up a barcode on Open Food Facts, cached at the edge for a week (a miss for a day). |
| `/net` | Tells the door page the visitor's country and network (for the "turn off your VPN" message). |
| Short links, `/luckydraw` | Redirects (`/999`, `/dayclub`; the lucky draw site on GitHub Pages). |
| `shaanfitness.com` | 301 to `www.shaanfitness.com`. |
| Everything else | Static file, or the app shell (`app.html`) for an app address with no file extension. |

`tools/device-worker/worker.js` is a copy of the `/iclock` part for devices that can only speak plain HTTP (deployed by hand to `device.shaanfitness.com`). Keep the two the same.

## 9. Inside the database

Full detail in [DATABASE.md](DATABASE.md). The shape:

- **Two schemas.** `public` is the API: tables protected by row-level security, views and functions the app may call. `app` is internal: helpers (`app.is_owner`, `app.can`, `app.in_studio`, …), queues (`app.push_outbox`), counters, OTP codes and every job the cron runs. App logins have no rights on `app`.
- **Functions are the write path.** Most writes go through `security definer` functions with `set search_path = ''`, which check the caller's role and rights first, validate input and write the activity log. Simple reads use tables and views directly under row-level security.
- **Triggers keep things consistent**: 208 of them, for example member codes and receipt numbers, `member_facts`, staff alerts, notifications and pushes, the door device's user list.
- **Scheduled jobs (pg_cron)** run every minute to daily: the message sender, start and end reminders, the door's entry windows, push delivery, Meta events, booking and App Premium sweeps, online training checks, absence and at-risk checks, plan expiry, WhatsApp template status, the hourly `member_facts` refresh, and the weekly business report email.
- **Outbound calls** use the `http` extension. Email, WhatsApp, push and Razorpay calls go through the worker's relays (and straight to the service if the website doesn't answer, for WhatsApp and Razorpay).

## 10. Main flows

**Client checks in at the door**
1. The client scans a finger (or card) on the eSSL device. The device posts the punch to `/iclock/cdata`.
2. The worker calls the database's device function. The database matches the PIN to a client, checks the plan (active, not frozen, sessions left, inside their entry window) and records attendance.
3. Whether the door opens is decided by the device's own user list, which the database keeps in step: `device_commands` adds, blocks and unblocks users as plans start, end and freeze, and `shaan-entry-times` moves each client's time zone every minute.
4. The QR door page (`/door/:code`) asks the database to open the door (`device_operations`, command `AC_UNLOCK` by default). If the device doesn't answer within 18 seconds, the desk gets an alert to open the door by hand (part 85).

**Website booking with payment**
1. The visitor answers a few questions, picks a program and a start time with live seats (`online_slots`; a seat is held for 15 minutes while they pay) and confirms their account. The database creates a Razorpay order through `/razorpay/api` and keeps a row in `online_bookings` with the plan, slot and price copied in.
2. Razorpay Checkout takes the payment. The payment is accepted by whichever comes first: the checkout signature from the browser, Razorpay's signed webhook at `/razorpay/webhook`, or the 5-minute sweep (`shaan-bookings`) that asks Razorpay. The others then change nothing.
3. Being paid makes the client, the subscription and the paid receipt, tells the front desk, queues the receipt on WhatsApp and email and records the Meta purchase event. If a payment can't start, the booking arrives as a request and the team calls back; the visitor never sees an error.

**A message to a client**
1. Something queues a row in `messages` (a reminder job, a campaign, a receipt, a welcome).
2. `shaan-send` runs every minute, picks due rows and sends through the studio's chosen channel: WhatsApp (Green API, UltraMsg or Meta Cloud API via `/wa/relay`), email via `/mail/send`, or SMS. Failures are retried and the reason is kept in `app.channel_faults`.

**A phone notification**
1. A trigger on `notifications`, `staff_alerts`, `coach_notices` or `dm_messages` queues a row in `app.push_outbox` (door alerts are urgent and flush at once).
2. `shaan-push` (every minute) calls `/push/send` with batches; dead subscriptions are removed.
3. `public/sw.js` shows the notification and opens the right page when it is tapped.

## 11. Installable app and offline

- `public/manifest.webmanifest` and icons make the app installable; `src/lib/install.ts` registers `public/sw.js` in production only.
- `sw.js` keeps one offline page and handles push and notification clicks. It caches nothing else, so every visit gets the latest app and data.
- `vite.config.ts` gives every build an id, in the code and in `/build.json`, so a page left open from an older build can tell: the booking pop-up reloads onto the new build before anyone books.

## 12. Languages

Every word on screen is in `src/strings.ts` (English) and `src/strings-te.ts` (Telugu), loaded by `src/i18n.ts`; Telugu loads only when someone picks it, and the choice is kept on the device. The exercise library has its own Telugu file (`src/data/exercises-te.json`, generated by `scripts/make-exercises-te.py`). Message templates to clients are written per studio in the dashboard; `profiles.preferred_language` exists but outgoing messages don't choose a language by it yet.

## 13. Things that are not part of the running system

- `netlify.toml`: left from before hosting moved to Cloudflare Pages. It still works as a fallback recipe but nothing deploys there.
- `dev-moves.html`, `src/dev/`: a local preview page for exercise animations.
- `docs/ydl/`, `tools/ydl/`, `scripts/ydl-*.py`, `scripts/build-seed-ydl.py`: the YDL reference and import tools. They hold structure only; client data files stay outside the repository.
- `supabase/rebuild-from-wave1.sql`, `supabase/replace-starter-plans.sql`: one-off scripts from earlier parts, kept for history.
