# Shaan Fitness app

One codebase runs everything Shaan Fitness (Kakinada) uses with clients and the team:

- **The website**, www.shaanfitness.com: 24 pre-rendered pages, online booking with Razorpay, the website assistant.
- **The client app**, `/app`: plan, workouts, diet, check-ins, community, challenges, chat, store, online training. It installs as a phone app (PWA) and sends phone notifications.
- **The dashboard**, `/dashboard` and around 170 more pages: CRM, memberships, billing, attendance, batches, classes, team, payroll, messaging, analysis, settings. It is modelled page for page on the YDL gym software the studio used before.
- **The coach app**, `/coach`, and **the doctor app**, `/doctor`.
- **The door**: the eSSL biometric device at the entrance talks to the website's edge worker, which checks every client's plan before the door opens.

It is also the foundation of **SHAAN FITNESS OPERATING SYSTEM (SFOS)**. SFOS grows inside this same repository and database, never as a second application. See [docs/SFOS-ROADMAP.md](docs/SFOS-ROADMAP.md).

> GREAT leaders build GREAT teams. GREAT teams use GREAT systems. GREAT systems get GREAT results.

## How it fits together

```
 Browser / phone (React app + website)        eSSL door device        Razorpay, Justdial, WhatsApp, Meta
            │                                        │                              │
            ▼                                        ▼                              ▼
 Cloudflare Pages: static build (dist/) + edge worker public/_worker.js
            │   /iclock  /razorpay/webhook  /justdial/lead  /mail/send  /wa/relay  /push/send  /assistant/chat …
            ▼
 Supabase (project lntcpgoazfddrcgferme): Postgres + row-level security + Auth + Storage + pg_cron + http
            ▲
 GitHub shaanfitness/shaan-fitness-app (main) ── every push builds and deploys the site on Cloudflare Pages
```

| Layer | What it is |
|---|---|
| Frontend | React 19, TypeScript, Vite 8, Tailwind CSS 4, TanStack Query, React Router 7, i18next (English and Telugu) |
| Database and API | Supabase Postgres. The app calls about 330 database functions (RPCs) and reads tables and views directly. Row-level security decides what each login sees. |
| Edge | One Cloudflare Pages worker (`public/_worker.js`) for the device, webhooks, mail, WhatsApp, push, the assistant and short links |
| Hosting | Cloudflare Pages, built automatically from `main` |
| Scheduled work | 19 pg_cron jobs inside the database: reminders, sends, the door's time windows, reports |
| Tests | Over 90 SQL test files on a throwaway Postgres, over 45 browser click-throughs (Playwright, Python), unit checks for the coaching engines; all run by CI on every pull request |

## Who sees what

| Login | Opens on | Can see |
|---|---|---|
| Owner | Dashboard | Everything, including money, health, secrets settings and the activity log |
| Front desk | Dashboard (the pages their access rights allow) | Clients, enquiries, billing, attendance, follow-ups |
| Coach | Coach app | Their own clients, programs, plans and messages |
| Doctor | Doctor app | Their assigned clients' health |
| Client | Client app | Only their own plan, sessions, payments, health and messages |

The database enforces these rules (row-level security and checks inside every function), not just the screens. Details: [docs/SECURITY.md](docs/SECURITY.md).

## Quick start for developers

Needs Node 22, PostgreSQL 16 binaries and Python 3.11+ (for tests and content scripts).

```bash
npm ci
scripts/local-stack.sh start          # throwaway Postgres on :54329 with every migration, plus a local API on :54321
VITE_SUPABASE_URL=http://127.0.0.1:54321 VITE_SUPABASE_ANON_KEY=$(cat .local-stack/anon-key) npx vite --port 5173
# open http://localhost:5173/login — member@example.com, coach@example.com, desk@example.com (any password locally)
npx tsc -b && npm run build           # must pass before every commit
scripts/test-db.sh                    # every migration and database test on a fresh Postgres (about 13 minutes)
scripts/local-stack.sh stop
```

Full setup, conventions and the review procedure: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Repository map

| Path | What's there |
|---|---|
| `src/site/` | The website: pages, booking flow (`book/`), the 3D logo hero (`hero/`), SEO, the assistant, server rendering (`ssr.tsx`) |
| `src/screens/member/` | Client app screens |
| `src/screens/staff/` | Dashboard screens (with `analysis/`, `community/`, `messages/`, `more/`, `training/`) |
| `src/screens/coach/`, `src/screens/doctor/` | Coach and doctor apps |
| `src/screens/*.tsx` | Shared screens: chat, door page, receipts, print, More |
| `src/db/` | Every database call, one file per area (billing, clients, coach, online, …) |
| `src/lib/` | Engines and helpers: plan checks, coach engine, diet maker, push, install, access control, dates |
| `src/components/` | Shared interface pieces (cards, sheets, the plan card, the push card, …) |
| `src/data/` | Exercise library (English and Telugu), 66 Days challenge, coach programs |
| `src/App.tsx`, `src/nav.ts`, `src/access.tsx`, `src/auth.tsx` | Routes, dashboard menu, page rights, login and roles |
| `src/strings.ts`, `src/strings-te.ts` | Every word on screen, English and Telugu |
| `public/` | `_worker.js` (edge worker), `_headers`, `_routes.json`, `sw.js` (offline and push), icons, hero film frames |
| `supabase/migrations/` | 105 migrations, the whole database, in order |
| `supabase/tests/` | Database tests (`00_supabase_stubs.sql` makes a plain Postgres look like Supabase) |
| `supabase/seed*.sql`, `supabase/fixtures/` | Studio seed, YDL centre settings, test fixtures |
| `supabase/update.sql`, `supabase/setup-all.sql` | Generated: bring the live database up to date / build a new one |
| `scripts/` | Local stack, database tests, browser tests (`e2e-*.py`), SQL builders, content generators, YDL import tools |
| `tools/` | The plain-HTTP device worker, the hero film (Blender), the YDL parity check |
| `docs/` | This documentation, and `docs/ydl/` (the YDL structure we replicate) |
| `.github/workflows/` | `ci.yml` (checks every change), `backup.yml` (daily verified backups), `restore.yml` (recovery into a new project), `database.yml` (manual only, switched off) |

## Documentation

| Document | Read it for |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | The whole system: website, client app, dashboard, coach app, worker, database, scheduled jobs, data flows |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Setup, local stack, tests, conventions, pull requests, onboarding a developer |
| [docs/DATABASE.md](docs/DATABASE.md) | Schemas, every table by area, access helpers, functions, migrations, backups |
| [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) | Cloudflare Pages, the worker, database releases, the database workflow and what must happen before it is switched on |
| [docs/SECURITY.md](docs/SECURITY.md) | Roles, row-level security, secrets, client data by role, findings, credentials |
| [docs/RECOVERY.md](docs/RECOVERY.md) | Backups (verified by restoring every one), and how to recover |
| [docs/GITHUB-PROTECTION.md](docs/GITHUB-PROTECTION.md) | Protecting `main`, CI as the gate, private repository decision |
| [docs/releases/](docs/releases/) | One checklist per database release: review, backup, rehearsal, founder approval |
| [docs/PHASE-0.md](docs/PHASE-0.md) | Phase 0 status: what is verified, pending, blocked or waiting for the founder |
| [docs/INTEGRATIONS.md](docs/INTEGRATIONS.md) | Razorpay, WhatsApp, email, Meta, Justdial, the door device, push, AI and the rest |
| [docs/SFOS-ROADMAP.md](docs/SFOS-ROADMAP.md) | How this app becomes Shaan Fitness OS, module by module, on the same database |
| [docs/CHANGELOG.md](docs/CHANGELOG.md) | What was built, part by part, since November 2026 |

## Rules for everyone who changes this repository

1. Preserve what works. Extend existing tables, functions and screens; never rebuild a working feature or start a parallel app.
2. No secrets in the repository, in chat or in issues. The public anon key is the only key in the code; everything else lives in `studio_secrets`, Cloudflare secrets or GitHub secrets.
3. Client health and money data stay behind row-level security and the role checks. Never widen a policy without a test that proves who can and can't read it.
4. Every database change is a new migration that can run twice safely, with a test in `supabase/tests/`.
5. `npx tsc -b` and `npm run build` pass before every commit. Run the tests for what you touched.
6. Every screen speaks English and Telugu, and asks one thing at a time (cards and pop-ups, never a long form at once).
7. Document every significant architectural change in `docs/` and `docs/CHANGELOG.md` in the same pull request.
8. Production database changes are applied only by the owner, after a verified backup and with a release checklist. See [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).
9. Every change reaches `main` through a pull request that passed CI and was reviewed by the owner.
