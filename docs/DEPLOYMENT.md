# Deployment

Two things are deployed, separately: **the site** (the React build and the edge worker, on Cloudflare Pages) and **the database** (migrations, on Supabase). The site deploys itself from GitHub. The database does not: the owner applies each change by hand, after a backup.

## 1. Where everything runs

| Piece | Service | Name | Deployed by |
|---|---|---|---|
| Source code | GitHub | `shaanfitness/shaan-fitness-app`, branch `main` (public) | Pull requests merged by the owner |
| Website, apps, edge worker | Cloudflare Pages | project `shaanfitness`, domains `www.shaanfitness.com` and `shaanfitness.com` (redirects to www) | Automatically on every push to `main` |
| Plain-HTTP door address | Cloudflare Workers | `device.shaanfitness.com`, code in `tools/device-worker/worker.js` | By hand in the Cloudflare dashboard (paste the file, deploy) |
| Database, logins, files, scheduled jobs | Supabase | project `lntcpgoazfddrcgferme` | The owner pastes `supabase/update.sql` in the SQL editor |
| Lucky draw site | GitHub Pages | `shaanfitness.github.io/luckydraw` (another repository) | Not part of this repository; `/luckydraw` only redirects there |

Other branches in the repository (`og-look`, `website-film`) are old experiments; only `main` deploys.

## 2. The site: Cloudflare Pages

### How a deploy happens

1. A commit reaches `main`.
2. Cloudflare Pages clones it and runs the build command `npm run build` with Node 22 (from `.node-version`). The build:
   - type-checks (`tsc -b`) — a type error fails the deploy and the live site stays as it was;
   - builds the app into `dist/` (Vite), with a build id written into the code and `dist/build.json`;
   - builds the server renderer (`vite build --ssr src/site/ssr.tsx --outDir dist-ssr`);
   - pre-renders the 24 website pages, `app.html`, `404.html`, `sitemap.xml` and `robots.txt` (`scripts/prerender.mjs`), reading the gym's live details from the database with the public key.
3. Pages publishes `dist/`. Because `dist/_worker.js` exists (copied from `public/_worker.js`), Pages runs in "advanced mode": that worker answers every request except the paths `public/_routes.json` excludes (`/assets/*`, `/hero/*`), which are served straight from storage.
4. GitHub shows a "Cloudflare Pages" check on the commit with a link to the build log.

Other branches also get preview addresses (`https://<build>.shaanfitness.pages.dev`) unless previews are switched off in the project's settings. Previews use the same live database and the live Razorpay keys, so treat them as live: don't book, pay or send messages from them.

### Check a deploy

```bash
gh api repos/shaanfitness/shaan-fitness-app/commits/<sha>/check-runs -q '.check_runs[] | "\(.name): \(.status) \(.conclusion)"'
curl -s https://www.shaanfitness.com/build.json      # the live build id
```

### Roll back the site

Cloudflare dashboard → Workers & Pages → `shaanfitness` → Deployments → pick the last good deployment → "Rollback to this deployment". It takes effect in seconds. Then fix forward on `main` (a rollback doesn't change GitHub, and the next push deploys again). Remember the database: rolling the site back doesn't undo a database change, so the old site must still work with the new database. Migrations are written to be backward compatible for this reason (add columns and functions; don't remove or rename what a live screen still calls).

### Build and runtime settings

Build variables (Cloudflare → Pages → Settings → Variables and Secrets, "Production"). All are optional; without them the build uses the live project's public values from `src/lib/supabaseConfig.ts`.

| Variable | Used by | Meaning |
|---|---|---|
| `VITE_SUPABASE_URL` | the app, prerender | The Supabase project URL |
| `VITE_SUPABASE_ANON_KEY` | the app, prerender | The public anon key (safe to be public; it can only do what row-level security allows) |
| `SITE_URL` | prerender | The public address for canonical links and the sitemap (otherwise taken from `CF_PAGES_URL` on `main`) |
| `BUILD_ID` | vite.config.ts | Overrides the build id (normally made at build time) |
| `PRERENDER_SITE_JSON` | prerender | Path to a JSON file with the gym's details, for building without the database |
| `CF_PAGES_URL`, `CF_PAGES_BRANCH`, `URL` | prerender | Set by Cloudflare (and Netlify) automatically |

Worker settings (same page, plus Settings → Bindings):

| Name | Kind | Meaning |
|---|---|---|
| `AI` | Workers AI binding | Lets the website assistant answer with Workers AI |
| `AI_MODEL` | variable | Workers AI model name (optional) |
| `ANTHROPIC_API_KEY` | **secret** | Lets the assistant answer with Claude; takes precedence over Workers AI |
| `ANTHROPIC_MODEL` | variable | Claude model name (optional) |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` | variables | Override the database the worker talks to (tests only; production uses the values in the file) |
| `MAIL_TEST_PLAIN` | variable | Tests only: lets `/mail/send` talk to a local plain SMTP server. Never set in production. |

`public/_headers` sets security headers for every response (HSTS, `upgrade-insecure-requests`, `X-Frame-Options: DENY`, `nosniff`, `Referrer-Policy`, `Permissions-Policy`).

`netlify.toml` is left from when the site was on Netlify; nothing deploys there now.

## 3. Releasing a database change

This is how every database change reaches production. The owner applies it by hand; nothing applies it automatically.

1. **Pull request** with the migration, its test, its down script (`supabase/rollback/<version>.down.sql`) and the regenerated `supabase/update.sql` (`scripts/build-update-sql.sh "$(cat supabase/live-version.txt)" supabase/update.sql`). CI must pass: the migrations run on a fresh database and on Supabase's own Postgres, the update is applied to a database at the live version, **undone exactly by the down scripts**, and applied again. Screens that need the new functions must cope until step 6.
2. **Release checklist**: copy `docs/releases/TEMPLATE.md` to `docs/releases/<date>-<parts>.md` and fill it in as you go. It is the approval record.
3. **Rehearsal on real data, before merging**: Actions → **Backup** → Run workflow on `main` → "Rehearse the update from this commit" = the pull request's head commit (this input comes with its own pull request, "Route 1"; until it is merged, an unmerged release can't be rehearsed on real data and waits). It must say **Backup verified**: the live database was backed up, restored into a separate database, checked, and the pull request's update was run twice on that copy of real data. The backup secrets stay usable from `main` only (docs/RECOVERY.md §4). Note the run number in the checklist; download the artifact to your own storage (docs/RECOVERY.md §5).
4. **Founder approval**: the owner ticks the approval line in the checklist.
5. **Merge** (the owner approves on GitHub and merges with **Create a merge commit**). The site deploys; wait for CI and the Cloudflare deployment on `main`.
6. **Apply**: if the rehearsal backup is more than a few hours old, run Backup again first. Then Supabase → SQL Editor → New query → paste the whole `supabase/update.sql` from `main` → Run. One transaction behind a guard; if anything fails, nothing changes. It ends with `Shaan Fitness database is up to date` and the latest version.
7. **Verify**: the new functions answer `401` instead of `404` with the public key (DATABASE.md §8), and the feature works on the live site.
8. **Record**: update `supabase/live-version.txt` to the new version in a small pull request, so the next update file and CI start from the right place.

If something goes wrong after step 6: the down script of the release (step 1, tested in CI) undoes it exactly; if data is damaged, restore (docs/RECOVERY.md). Take a new backup before running a down script.

The owner is the only person who applies database changes. Nobody else needs, or should have, the database password.

## 4. The database workflow

`.github/workflows/database.yml` ("Database updates (manual)") can apply migrations with `scripts/apply-migrations.sh`. **It is switched off** and must stay off until section 5 is done and the owner approves.

What changed in Phase 0 (25 December 2026):

| | Before | Now |
|---|---|---|
| Trigger | every push to `main` touching migrations | **manual only** (Run workflow); never on push |
| Credential | repository secret `SUPABASE_DB_URL` (not set) | secret in the **Environment `production`** (not set) |
| Before applying | nothing | the run must name a **successful Backup run less than 6 hours old**, and the latest migration version must be **typed** to confirm |
| Logs | failure log tail published to a public `db-status` branch | nothing published; the log stays in the job |

### What it does when the secret is set and the checks pass

`scripts/apply-migrations.sh`:

1. If the old wave-1 test tables exist (`public.cycles`), runs `supabase/rebuild-from-wave1.sql` (which stops itself if real data exists).
2. Stops with an error if the database has tables but no `app.schema_migrations`.
3. For each file in `supabase/migrations/` in order, skips it if `app.schema_migrations` lists it, else runs it **in its own transaction** together with the insert that records it (`psql -1 -v ON_ERROR_STOP=1`).
4. On a brand-new database, loads the seed files.
5. Writes `db-status.json` (counts only) and prints the latest version.

### How migrations are validated

Before merge, by CI (see section 3, step 1): fresh database, Supabase's own Postgres, update applied at the live version, rollback exact, update again. Before applying, by the Backup run's staging rehearsal on a copy of the live data.

### How failures are handled

The failing migration rolls back (its own transaction) and the script stops (`ON_ERROR_STOP`, `set -e`). **Migrations before it in the same run stay applied**, so a run can leave the database between two parts. That is one reason `update.sql` (one transaction for the whole release) remains the release path.

### Rollback and recovery

Each pending migration has a tested down script in `supabase/rollback/`. Data damage is recovered by restoring a backup into a new project (docs/RECOVERY.md).

### How production changes are approved

Today: the owner's own paste after the release checklist (section 3). If the workflow is ever switched on: the owner starts it by hand, names the backup run and types the version. Environment "required reviewers" would add a second gate, but GitHub offers it for private repositories only on Enterprise plans, so on a private repository the typed confirmation and the backup check are the gate.

## 5. Before the workflow may be switched on

All of these must be true and checked by the owner. Until then, **do not create the `production` environment at all**, and never create a repository secret called `SUPABASE_DB_URL` (docs/RECOVERY.md §4).

1. ~~Manual trigger only~~ — done (Phase 0).
2. ~~A backup step before applying~~ — done: the run requires a verified Backup run under 6 hours old.
3. ~~A rehearsal step~~ — done: every Backup run rehearses `update.sql` on a restored copy of the live data.
4. ~~CI that tests first~~ — done: `.github/workflows/ci.yml`; it blocks merging once branch protection requires "CI passed".
5. ~~Status publishing removed~~ — done.
6. **Branch protection on `main`** active (docs/GITHUB-PROTECTION.md).
7. **Repository private** with GitHub Pro (otherwise environments and protection don't work on a private repository), or a decision to stay public.
8. **One transaction per release**: change `apply-migrations.sh` to apply a whole release in one transaction, as `update.sql` does.
9. **A recovery drill done once** (docs/RECOVERY.md §8) and timed.
10. **`update.sql` retired** for anything the workflow applies, so the two paths never race.

## 6. Deploying the other pieces

- **Plain-HTTP door worker** (`tools/device-worker/worker.js`): Cloudflare → Workers & Pages → the device worker → Edit code → paste the file → Deploy. Keep its `/iclock` logic the same as `public/_worker.js`. Its custom domain is `device.shaanfitness.com`. The device speaks plain HTTP, so Cloudflare's "Always Use HTTPS" (SSL/TLS → Edge Certificates) must stay off; the website stays HTTPS-only anyway through Pages and its HSTS header.
- **Provider settings** (Razorpay keys, SMTP, WhatsApp, Meta, Justdial, push keys): entered by the owner in the dashboard; they go to `studio_secrets` and never through GitHub or Cloudflare. See [INTEGRATIONS.md](INTEGRATIONS.md).
- **Supabase Auth URLs**: Supabase → Authentication → URL Configuration must have `https://www.shaanfitness.com` as the site URL and the reset and sign-up pages as redirect URLs.
