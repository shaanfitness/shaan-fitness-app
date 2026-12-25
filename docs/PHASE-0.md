# Phase 0: production security, backups and governance — status

Approved by the founder on 25 December 2026. Report as of 25 December 2026, 19:05 India time. "Verified" means a test proved it, with the evidence named; "completed" means built but not yet proven on the live system.

## Checklist

| # | Item | State | Evidence |
|---|---|---|---|
| **1. Backup and recovery** | | | |
| 1.1 | Identify the Supabase subscription | **Verified** | Supabase dashboard (read only, 25 Dec): organisation "shaan-fitness", **Free plan**, 1 project, Mumbai, Nano compute; database 96 MB of 500 MB; files about 2 MB |
| 1.2 | Confirm backup facilities | **Verified** | Dashboard → Database → Backups: "Free Plan does not include project backups." No point-in-time recovery. Today there is **no backup of the live database anywhere**. |
| 1.3 | Take a complete database backup | **Blocked: needs the owner** | The Backup workflow is built and proven (1.5). It needs the database connection string and a passphrase in GitHub's `backup` environment (docs/RECOVERY.md §4). Claude never asks for those. |
| 1.4 | Preserve storage files separately | Completed; **needs the owner** | Files are downloaded with SHA-256 checksums and restored separately (proven in 1.5). Needs a Supabase S3 access key (none exists yet). |
| 1.5 | Verify the backup is usable / test restoration elsewhere | **Verified** (procedure); pending on live data | Each run restores the *decrypted* backup into a separate Supabase and checks 25 things. GitHub run [51792104156](https://github.com/shaanfitness/shaan-fitness-app/actions/runs/51792104156): 25/25 on a live-like database. Negative tests: a changed file is refused; a restore by Supabase's plain method is caught (1,703 extra privileges). Local tests (25 Dec): a wrong passphrase is refused; recovery into an empty project 19/19 with jobs on; a non-empty database is refused. |
| 1.6 | Document recovery procedures | **Completed** | docs/RECOVERY.md: what a backup holds, who can download it (public repository) and the passphrase rules, retention and GitHub's 60-day schedule pause, set-up (secrets usable from `main` only), your own copies outside GitHub, release order, recovery with and without GitHub, after a restore, drills. Corrected 25 Dec, 23:30. |
| — | Finding during the work | **Fixed** | Supabase's documented restore alone would have opened **333 functions to visitors instead of 49** and dropped the login-linking triggers, 13 storage policies and 19 scheduled jobs. The tools restore all of them exactly. |
| **2. GitHub** | | | |
| 2.1 | Review visibility and collaborators | **Verified** (visibility) / needs owner (list) | Public; no rulesets; Claude's account `fitwithsabir` has Write, not Admin. The collaborator list isn't readable from here: Settings → Collaborators. |
| 2.2 | Prepare for private visibility | **Requires founder approval** | On GitHub's free plan a private repository loses rulesets and environment secrets. Recommended: GitHub Pro (about $4/month), then private, then the Cloudflare check (docs/GITHUB-PROTECTION.md §3). |
| 2.3 | Cloudflare compatibility | Verified for public; pending for private | Cloudflare Pages builds every pull request ("Cloudflare Pages: success" on both PRs). Re-check after any visibility change (steps in §3 of the doc). |
| 2.4 | Require pull requests; prevent unreviewed changes; protect main | Completed; **needs the owner (2 minutes)** | Ruleset to import: docs/github/main-ruleset.json (PR + code-owner approval + "CI passed" + no force push/deletion, no bypass). CODEOWNERS and a PR template added. Claude can't change settings (no admin). |
| 2.5 | Recovery route | **Completed** | Ruleset can be disabled and re-enabled by the owner; Cloudflare rollback independent of GitHub (docs/GITHUB-PROTECTION.md §2) |
| **3. Automated testing** | | | |
| 3.1 | CI: type check, build | **Verified** | [CI run 51792104194](https://github.com/shaanfitness/shaan-fitness-app/actions/runs/51792104194) |
| 3.2 | Unit tests | **Verified** | Coach programs, workout maker, website assistant, phone-notification encryption (a flaky test fixed) |
| 3.3 | Integration tests | **Verified** | Database suite: 2,337 checks, 0 failures; 10 browser click-throughs |
| 3.4 | Migration validation | **Verified** | Every migration on Supabase's own Postgres 17 (with Auth, Storage, pg_cron, http); `update.sql` must match the migrations; the pending release applied, undone exactly (tables, views, functions, policies, triggers, privileges, jobs), applied again |
| 3.5 | Security checks | **Verified** | gitleaks over the full history (177 commits; two old public values allow-listed by exact pattern, a service-role key is still caught), `npm audit` (2 high advisories patched), no `.env`/dumps, security guard test (row-level security everywhere, search paths, invoker views, the 49 functions visitors may call) |
| 3.6 | Failed checks prevent production deployment | Completed; **needs the ruleset (2.4)** | "CI passed" goes red when any job fails (shown by the first runs, which failed on a flaky test and a gitleaks finding). It blocks merging once the ruleset requires it; Cloudflare deploys only `main`. |
| **4. Credentials** | | | |
| 4.1 | Investigate the Justdial key exposure | **Verified** | Row-level security lets every signed-in client read `studios.settings`, which held the key (shown in a test before the fix) |
| 4.2 | Move it to protected storage | Completed and tested; **requires founder approval to apply** | Part 87, PR #2: key into `studio_secrets`; same key, so the link keeps working; 36-check test; rollback exact |
| 4.3 | Inventory of exposed credentials | **Completed** | docs/SECURITY.md §10. Exposed: the Meta token (pasted in a chat), the Justdial key (client-readable), the door device's serial (in this public repository, finding F10). No secret in the repository history. |
| 4.4 | Which are still active | **Blocked: owner** | Only the owner can see `studio_secret_status` and each provider's dashboard; how to check each is in §10 |
| 4.5 | Rotate safely | **Requires founder action** | Meta token now; Justdial "Make a new link" after part 87; one at a time, checking each card |
| **5. Client data** | | | |
| 5.1 | Review every role's access | **Completed** | docs/SECURITY.md §8 (from the live policies of a database built from every migration) |
| 5.2 | Least-privilege recommendations | **Completed** | Same table; one further recommendation (daily logs with glucose readings) |
| 5.3 | Front desk medical access off by default | Completed and tested; **requires founder approval to apply** | Part 87, PR #2: desk records once, can't read or overwrite; owner may allow with a written, logged reason. Tests: database (36 checks), storage rule on Supabase's own Postgres, browser (desk sees "on file" only). |
| **6. Migration safety** | | | |
| 6.1 | Automatic production migrations disabled | **Verified** | `database.yml`: no push trigger, manual only, needs a verified Backup run under 6 h old and the typed version, publishes nothing, no secret. It has never applied anything. |
| 6.2 | Part 86 not applied automatically | **Verified** — and found already live | Part 86 answers on the live database (`push_config` → 401). It was applied by a paste in the SQL editor; the workflow has never had its secret. |
| 6.3 | Migration review | **Completed** | docs/releases/2026-12-25-part-87.md |
| 6.4 | Backup verification | Built; **pending the owner's first live backup** | Release checklist step "Backup run # …" |
| 6.5 | Staging execution | **Verified** (copy of a live-like database) | Backup run [51792107186](https://github.com/shaanfitness/shaan-fitness-app/actions/runs/51792107186): part 87 applied twice on a restored copy, 25/25. On live data: the first Backup run after the secrets are added. |
| 6.6 | Rollback or recovery | **Verified** | Down scripts for parts 86 and 87, proven exact on Supabase's own Postgres in CI |
| 6.7 | Production approval checklist | **Completed** | docs/releases/TEMPLATE.md; filled for part 87 |

## What only the founder can do (in order)

1. **Review and merge pull request #1** with **Create a merge commit** (keep its branch until pull request #2 is merged).
2. **Protect main**: import the ruleset (docs/GITHUB-PROTECTION.md §2). This comes before the backup secrets, so that only reviewed code on `main` can ever use them.
3. **Backups**: add the `backup` environment (Selected branches and tags → `main`) and its six secrets; run Backup; download the artifact to your own storage (docs/RECOVERY.md §4–5). *There is no backup until this is done.* Never create a `SUPABASE_DB_URL` secret or a `production` environment.
4. **Route 1**: review and merge the small pull request that lets Backup rehearse a pull request's update on a restored copy of real data (secrets stay on `main`).
5. **Part 87**: Claude retargets pull request #2 to `main` and brings it up to date; you review its 17 files; run Backup with "Rehearse the update from this commit" = its head commit; approve in docs/releases/2026-12-25-part-87.md; merge; paste `supabase/update.sql`.
6. **Rotate**: the Meta token (any time); the Justdial link after part 87.
7. **Decide**: GitHub Pro and private, or stay public; Supabase Pro or stay on Free with these backups; the door address restriction (F10).

## Not changed in Phase 0

No CRM rebuild, no new dashboard, no existing branch or configuration deleted (`og-look`, `website-film`, `netlify.toml` kept until their purpose is confirmed), no automatic database updates.

## Phase 1

The founder's priority until 4 January 2027 is completing the four existing products (CRM and owner dashboard, website, client app, coach app); of Phase 0, only the verified production backup and the medical-data correction (part 87) come before that. The rest of Phase 0 resumes after 4 January, then the Phase 1 plan for SHAAN FITNESS OPERATING SYSTEM.
