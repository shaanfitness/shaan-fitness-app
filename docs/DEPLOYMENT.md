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

This is how every database change has reached production so far, and how it must keep reaching production until section 5 is complete.

1. **Merge** the pull request with the migration. The site deploys; screens that need the new functions must cope until step 5 (they show "not ready yet" or hide the feature).
2. **Build the update**: `scripts/build-update-sql.sh <BASE> supabase/update.sql`, where BASE is a migration the live database already has (today `20261209000054_justdial`). Commit the file. It must stay under about 1 MB for Supabase's SQL editor.
3. **Rehearse** on a copy: a database built from the migrations up to the live version plus realistic data, then `update.sql` applied, then applied again (the second run must report every part as already there). Run the database tests.
4. **Back up** (see [DATABASE.md](DATABASE.md#9-backups-and-recovery)): a fresh dump on the owner's computer, or at least confirm today's Supabase backup exists.
5. **Apply**: the owner opens Supabase → SQL Editor → New query, pastes the whole file and runs it. It runs in one transaction behind a guard; if anything fails, nothing changes. It ends with `Shaan Fitness database is up to date` and the latest version.
6. **Verify**: the new functions answer `401` instead of `404` with the public key (see DATABASE.md), and the feature works on the live site.

The owner is the only person who applies database changes. Nobody else needs, or should have, the database password.

## 4. The database workflow

`.github/workflows/database.yml` ("Database updates") can apply migrations automatically. **It is not active**, and must stay inactive until the checklist in section 5 is done. Here is exactly what it does today.

### What triggers it

- A push to `main` that changes any of: `supabase/migrations/**`, `supabase/seed.sql`, `supabase/seed-ydl.sql`, `supabase/seed-ydl-offers.sql`, `supabase/seed-ydl-center.sql`, `supabase/rebuild-from-wave1.sql`, `scripts/apply-migrations.sh`, or the workflow file itself.
- A manual run (Actions → Database updates → Run workflow).
- Only one run at a time (`concurrency: database`, queued, never cancelled).

### Which credentials it needs

- One repository secret, `SUPABASE_DB_URL`: the Postgres connection string (Supabase → Connect → session pooler URI with the database password). **It is not set.** Without it the first step prints "not set yet" and every other step is skipped; that is why every run so far shows "success" while changing nothing.
- `contents: write` on the repository's own token, used to force-push a status file to a `db-status` branch. That branch has never been created.

### What it does when the secret is set

`scripts/apply-migrations.sh`:

1. If the old wave-1 test tables exist (`public.cycles`), runs `supabase/rebuild-from-wave1.sql` (which stops itself if real data exists).
2. Stops with an error if the database has tables but no `app.schema_migrations`.
3. For each file in `supabase/migrations/` in order, skips it if `app.schema_migrations` lists it, else runs it **in its own transaction** together with the insert that records it (`psql -1 -v ON_ERROR_STOP=1`).
4. On a brand-new database, loads the seed files.
5. Writes `db-status.json` (counts only: migrations, studios, plans, batches, staff, clients, subscriptions).

Then the workflow force-pushes `status.json` to the `db-status` branch: the counts on success, or "The database update failed" with the last 4,000 characters of the log on failure.

### How migrations are validated

Only by running them. There is no dry run, no test run first, no check that `update.sql` and the workflow agree, and no comparison with the live schema. The migrations themselves are tested by `scripts/test-db.sh` on a developer's machine, but no workflow runs those tests.

### How failures are handled

The failing migration rolls back (its own transaction) and the script stops (`ON_ERROR_STOP`, `set -e`). **Migrations before it in the same run stay applied**, so a run can leave the database between two parts. The failure is visible in the Actions log and the status branch.

### Rollback and recovery

There are no down-migrations and the workflow takes no backup. Recovery is a forward fix (a new migration) or a restore from backup by the owner.

### How production changes are approved

They aren't. Anything merged to `main` would run against the live database at once, with no reviewer, no environment protection and no wait. That is the main reason it stays off.

### Specific risks if it were switched on today

- The live database is updated by `update.sql`, which records versions in the same table, so the workflow would immediately apply anything merged but not yet pasted (today: part 86, `20261225000105_push`).
- The repository is public. A failed run publishes the last 4,000 characters of the log to a public branch; Postgres errors can quote row values (for example a duplicate phone number).
- Each migration commits on its own, so a multi-migration release can stop half-way, unlike `update.sql`.
- Anyone who can push to `main` (or edit the workflow in a branch that gets merged) can run any SQL as the database owner.

## 5. Before the workflow may be switched on

All of these must be true and checked by the owner. Until then, do not add `SUPABASE_DB_URL`.

1. **Repository private**, or the status step changed to publish nothing beyond counts (never log text), and logs kept out of public view.
2. **Branch protection on `main`**: pull request required, at least one approval, status checks required (step 3), no force pushes, administrators included.
3. **CI that tests first**: a workflow on every pull request that runs `npx tsc -b`, `npm run build` and `scripts/test-db.sh`, required to pass before merge.
4. **A GitHub Environment `production`** holding `SUPABASE_DB_URL` (not a repository secret), with the owner as required reviewer, so every database run waits for the owner's approval. Use a dedicated database role for migrations if Supabase allows, and rotate the password when anyone with access leaves.
5. **Manual trigger only** at first (`workflow_dispatch`), not on push.
6. **A backup step** before applying: on a Supabase plan with backups or point-in-time recovery, record the restore point; otherwise `pg_dump` to storage that is private and encrypted (never a workflow artifact on a public repository).
7. **A rehearsal step**: apply the pending migrations to a scratch database restored from the backup (or a Supabase branch), and stop if that fails.
8. **One transaction per release** (as `update.sql` does), or an explicit rule that each release has a single migration.
9. **A written recovery drill**: restore a backup to a scratch database once, time it, and note the steps in DATABASE.md.
10. **`update.sql` retired** for anything the workflow applies, so the two paths never race.

When all ten are done, switch on by: adding the environment and its secret, running the workflow manually once on a release that has already been applied (it must report nothing to do), then on the next real release with the owner approving.

## 6. Deploying the other pieces

- **Plain-HTTP door worker** (`tools/device-worker/worker.js`): Cloudflare → Workers & Pages → the device worker → Edit code → paste the file → Deploy. Keep its `/iclock` logic the same as `public/_worker.js`. Its custom domain is `device.shaanfitness.com`. The device speaks plain HTTP, so Cloudflare's "Always Use HTTPS" (SSL/TLS → Edge Certificates) must stay off; the website stays HTTPS-only anyway through Pages and its HSTS header.
- **Provider settings** (Razorpay keys, SMTP, WhatsApp, Meta, Justdial, push keys): entered by the owner in the dashboard; they go to `studio_secrets` and never through GitHub or Cloudflare. See [INTEGRATIONS.md](INTEGRATIONS.md).
- **Supabase Auth URLs**: Supabase → Authentication → URL Configuration must have `https://www.shaanfitness.com` as the site URL and the reset and sign-up pages as redirect URLs.
