# Development

How to set up, run, test and change this repository, and how to bring a new developer in safely.

## 1. What you need

| Tool | Version | For |
|---|---|---|
| Node.js | 22 (`.node-version`, `.nvmrc`) | The app, the build, the local API |
| PostgreSQL server binaries | 16 (`/usr/lib/postgresql/16/bin`, or set `PGBIN`) | The local database and the database tests |
| `psql` | 16 | Running SQL by hand |
| Python | 3.11 or newer, with `pip install playwright` and `python -m playwright install chromium` | Browser tests, screenshots, content and import scripts |
| Git, GitHub account | | Pull requests |

Linux or macOS. On Windows use WSL. You don't need the Supabase CLI, a Supabase account or any secret to develop: everything runs against a local database with made-up data.

## 2. First run

```bash
git clone https://github.com/shaanfitness/shaan-fitness-app.git
cd shaan-fitness-app
npm ci
scripts/local-stack.sh start
```

`local-stack.sh start` creates a throwaway Postgres on port 54329 in `.local-stack/`, loads the Supabase stand-ins (`supabase/tests/00_supabase_stubs.sql`), every migration, the seed, the YDL centre settings, test plans, demo data (`scripts/local-api/demo-data.sql`), health-check fixtures and a Razorpay stand-in, then starts the local API on port 54321.

The local API (`scripts/local-api/server.mjs`) is a small stand-in for Supabase's REST and Auth. It runs each request as the `authenticated` role with the caller's user id, exactly as Supabase does, so row-level security decides what each login sees. It is never deployed.

Start the app against it:

```bash
VITE_SUPABASE_URL=http://127.0.0.1:54321 VITE_SUPABASE_ANON_KEY=$(cat .local-stack/anon-key) npx vite --port 5173
```

Open http://localhost:5173. Local logins (the local API accepts any password for these):

| Login | Email |
|---|---|
| Owner | the studio email in `supabase/seed.sql` |
| Front desk | `desk@example.com` |
| Coach | `coach@example.com`, `coach2@example.com` |
| Doctor | `doctor@example.com` |
| Client | `member@example.com` |

Stop everything with `scripts/local-stack.sh stop`. A fresh `start` rebuilds the database from scratch.

If you add a migration while the stack is running, apply it by hand and reload the API's schema cache:

```bash
psql -h 127.0.0.1 -p 54329 -U postgres -d postgres -v ON_ERROR_STOP=1 -f supabase/migrations/<new>.sql
psql -h 127.0.0.1 -p 54329 -U postgres -d postgres -c "notify pgrst, 'reload schema'"
```

The local database has no `http` extension and no `pg_cron`; anything that would call a provider returns "not connected" or uses its test stand-in.

## 3. Everyday commands

| Command | Does |
|---|---|
| `npx tsc -b` | Type-checks everything (strict, no unused code) |
| `npm run build` | Type-check, production build, server-side build and pre-rendering of the website pages into `dist/` |
| `npx vite preview` | Serves the production build on :4173 |
| `npm run lint` | oxlint (React hooks rules, TypeScript, correctness) |
| `scripts/test-db.sh` | Every migration on a fresh Postgres, then every database test, then a fresh database with the YDL setup loaded twice (about 13 minutes) |
| `python3 scripts/e2e-<name>.py http://localhost:5173 /tmp/shots-<name>` | One browser click-through against a fresh local stack |
| `python3 scripts/screenshots.py http://localhost:5173 shots` | Screenshots of every page for each role, phone and laptop sizes |
| `python3 scripts/db-catalogue.py` | Rewrites the table catalogue in `docs/DATABASE.md` from the local database |
| `scripts/build-update-sql.sh <BASE> supabase/update.sql` | Builds the paste-in update for the live database (see [DEPLOYMENT.md](DEPLOYMENT.md)) |

## 4. Tests

There are four kinds. Run the ones that cover what you changed, and the full database suite before any change to migrations is merged.

**Database tests** (`supabase/tests/NN_*.sql`, 90 files). Plain SQL that raises an exception when a rule is broken. They act as a login with `set role authenticated` and `set_config('request.jwt.claim.sub', '<user id>', false)` (the stubs' `auth.uid()` reads it), using the fixture ids (owner user `10000000-0000-4000-8000-000000000001`, front desk `…0002`, client `…0005`, studio `00000000-0000-4000-8000-000000000001`). Most check access: what each role can and can't read or do. A new migration's test runs that migration twice (`\ir`) to prove it is safe to repeat. Search the output for `ERROR` or `FAIL`:

```bash
PGTZ=Asia/Kolkata scripts/test-db.sh > /tmp/dbt.log 2>&1; grep -nE "ERROR|FAIL" /tmp/dbt.log; tail -3 /tmp/dbt.log
```

**Browser tests** (`scripts/e2e-*.py`, 45 scripts). Playwright in Python, each against a fresh local stack and the dev server. They log in as each role and click through a feature, and print `ok` or `all good` at the end. Examples: `e2e-booking.py` (the website booking with the Razorpay stand-in), `e2e-member.py`, `e2e-coach.py`, `e2e-door.py`, `e2e-device.py` (with the device simulator), `e2e-online.py`, `e2e-push.py`, `e2e-team-login.py`, `e2e-site.py`, `e2e-worldwide.py`. Rules: restart the stack before each script; tests that touch the website intercept `**/rpc/booking_track`; `e2e-push.py` needs the full Chromium (`channel="chromium"`) with the notification permission granted, because the headless shell always denies notifications.

**Engine checks** (`scripts/check-*.ts`). Node scripts for the training and food engines: `check-programs.ts` (coach programs and progression), `check-goals.ts` (the workout maker), `check-health.ts` (food and health rules). Run with `npx esbuild <file> --bundle --platform=node --format=esm --outfile=/tmp/x.mjs && node /tmp/x.mjs`.

**Worker checks.** `node scripts/test-assistant.mjs` (the website assistant, no network), `python3 scripts/test-push-relay.py` (Web Push encryption against a reference decryptor), `node scripts/device-sim/serve-worker.mjs` (runs the worker locally for the device simulator).

## 5. Conventions

### Code

- TypeScript strict. No unused locals or parameters. No new dependency without a reason written in the pull request; prefer what is already installed.
- Screens call the database only through `src/db/*`. Add a function there, typed with `src/db/types.ts`, and use TanStack Query in the screen.
- Business rules belong in the database (a function or a trigger), so the website, the apps and the jobs all follow the same rule. The screen only shows and asks.
- Pages are lazy-loaded from `src/App.tsx`; give a new dashboard page an entry in the page map and a right in `src/access.tsx`, and a menu item in `src/nav.ts`.
- Feature switches go in `studios.settings.app` and are read through `src/lib/switches.ts`.
- Scripts that aren't part of the app (generators, import tools, test runners) are written in Python.

### Words and interface

- Every string goes in `src/strings.ts` and `src/strings-te.ts` (Telugu). Never hard-code text in a component.
- Client-facing screens are cards and pop-ups that ask one question at a time. Never a long form all at once.
- Messages to clients and leads thank them; they don't apologise.
- Copy rules for the website and app: no prices or plan menu in the home hero; no free trials, floor area, founding offer or a fixed advertised price; "premium" is only the App Premium tier's name, never a quality word; don't claim prices include tax. The hero animation plays on every device.
- Errors from the database are already plain sentences; show them as they are.

### Database

See [DATABASE.md](DATABASE.md#8-migrations): one migration per part, safe to run twice, a test that runs it twice, `security definer` + `set search_path = ''` + a role check for every function that writes, `app.today(studio)` for dates, no secrets in settings.

### Data that never goes in the repository

Client or staff personal data, exports from YDL, photos of clients, credentials of any kind, the owner's personal contact details. Import tools read their input from a folder outside the repository and the repository keeps structure only (see `docs/ydl/`). `.gitignore` excludes `.local-stack/`, `dist/`, `dist-ssr/`, `.env` files, database dumps (`*.dump`, `*.backup`), `db-status.json` and `migrate.log`. YDL working files are kept outside the repository folder altogether.

## 6. Making a change, start to finish

1. Branch from `main`: `git switch -c <short-name>`.
2. If the database changes: write the migration and its test, start a fresh local stack, run your test, then the full `scripts/test-db.sh`.
3. Build the screen and strings (English and Telugu). Try it as each role it affects.
4. Run `npx tsc -b`, `npm run build`, and the browser tests for the areas you touched. Add or update a browser test for a new flow.
5. Update `docs/` if you changed how something works, and add an entry to `docs/CHANGELOG.md`. Run `python3 scripts/db-catalogue.py` if tables changed.
6. Open a pull request (section 7).
7. After merge, Cloudflare deploys the site. If there is a migration, the owner applies it with `update.sql` ([DEPLOYMENT.md](DEPLOYMENT.md#3-releasing-a-database-change)). The site and the database must agree: when a screen needs a new function, release the database change first or make the screen cope with the function missing.

## 7. Pull requests and review

Every change by a developer other than the owner goes through a pull request into `main`. The pull request says:

- what changed and why, in plain words;
- whether there is a migration, and its file name;
- which tests were run, with their result (`tsc`, `build`, the database suite, which browser tests);
- screenshots for any visible change (phone and laptop);
- anything the owner must do after merge (paste the update, add a secret, turn a switch on).

Review checks:

- [ ] Nothing working was removed or rebuilt; the change extends what exists.
- [ ] No secret, key, password, token or personal data in the diff (also check test fixtures and screenshots).
- [ ] Every new table has row-level security and policies; every new function that writes checks the caller's role; the test proves who can't.
- [ ] Health and money data are only reachable by the roles allowed in [SECURITY.md](SECURITY.md).
- [ ] The migration runs twice without error and doesn't edit an older migration.
- [ ] Strings exist in English and Telugu.
- [ ] `npx tsc -b` and `npm run build` pass, and CI passed.
- [ ] A migration has a down script in `supabase/rollback/` and `supabase/update.sql` is rebuilt (CI checks both).
- [ ] Docs and changelog are updated.

The owner approves and merges. CI (`.github/workflows/ci.yml`) runs on every pull request: type check, lint, production build, unit checks, the whole database suite, every migration on Supabase's own Postgres, the pending release applied and rolled back exactly, ten browser click-throughs, and security checks (gitleaks secret scan, `npm audit`, no `.env` or dump files). Its final job, **CI passed**, is the check the `main` ruleset requires (docs/GITHUB-PROTECTION.md), so a failing pull request can't be merged and can't reach the live site.

## 8. Onboarding a developer

Give the least access that lets them do the job, and add more only when they need it.

| Access | Who | How |
|---|---|---|
| Read the code | Anyone (the repository is public today; see SECURITY.md for making it private) | — |
| Push branches and open pull requests | A developer working on the app | GitHub → repository → Settings → Collaborators → Add people → role **Write**. With branch protection on `main`, Write can't push to `main` directly. |
| Merge to `main` (deploys the site) | The owner, or a lead developer the owner names | Role **Maintain**, plus "Require a pull request before merging" and "Require approvals" on `main` |
| Repository settings, secrets, workflows | The owner only | Role **Admin** |
| Cloudflare Pages (deploys, build settings, Cloudflare secrets) | The owner. A lead developer may get read-only access to see builds and logs | Cloudflare → Manage Account → Members → a policy with a read-only role ("Administrator Read Only" for the whole account, or a narrower Workers/Developer Platform read-only role scoped to this project if the account offers it) |
| Supabase project | The owner. A developer only when a problem can't be reproduced locally, read-only, for a limited time | Supabase's **Read-only** role exists only on the Team and Enterprise plans, and its **Developer** role has full access to the project's data. So on the current plan, don't invite developers to Supabase: the owner runs the query a developer writes and shares the result (with names and numbers removed). Never share the database password or the service role key. |
| Production data | Nobody but the owner | A developer works on the local stack's made-up data. When real data is needed to reproduce a bug, the owner exports only the rows needed, with names and phone numbers removed. |

A new developer's first day:

1. Read the README, then ARCHITECTURE, DEVELOPMENT and SECURITY.
2. Install the tools (section 1) and run section 2. Log in as each role and look around.
3. Run `npx tsc -b`, `npm run build` and `scripts/test-db.sh` and see them pass.
4. Run two browser tests (`e2e-member.py`, `e2e-booking.py`).
5. Pick a small change, follow section 6 and open a pull request.

When a developer leaves: remove them from GitHub, Cloudflare and Supabase the same day, and rotate any secret they could have seen (see SECURITY.md).

## 9. Where things are

| You want to change | Look in |
|---|---|
| A website page or its words | `src/site/pages.tsx`, `content.ts`, `sections.tsx`, `guides.ts`, `events.ts`; titles and structured data in `seo.ts` |
| The booking flow | `src/site/book/`, the database functions `booking_*` |
| A dashboard page | `src/screens/staff/…`, its route in `src/App.tsx`, its right in `src/access.tsx`, the menu in `src/nav.ts` |
| A client app page | `src/screens/member/…`, routes under `/app` in `src/App.tsx` |
| Who may do something | The policy or the function's role check in the migration; page rights in `src/lib/access-control.json` |
| The door | `public/_worker.js` (`/iclock`), `tools/device-worker/worker.js`, migrations named `*device*`, `*door*`, `*entry_times*` |
| Messages and their timing | `messages`, `app.run_message_sender`, `app.run_message_schedule`, the WhatsApp/email/SMS pages under `src/screens/staff/messages/` |
| Phone notifications | `src/lib/push.ts`, `src/components/PushCard.tsx`, `public/sw.js`, `/push/*` in the worker, migration `20261225000105_push.sql` |
| Exercises and foods | `src/data/exercises.json` (generated by `scripts/make-exercises.py`), `scripts/make-foods.py`, `scripts/make-diet-foods.py` |
