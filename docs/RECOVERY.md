# Backups and recovery

How Shaan Fitness's data is backed up, how each backup is proven usable, and exactly what to do to recover.

## 1. The situation (checked 25 December 2026)

| Fact | Value |
|---|---|
| Supabase plan | **Free** (organisation "shaan-fitness", 1 project) |
| Supabase's own backups | **None.** The dashboard says: "Free Plan does not include project backups." No point-in-time recovery. |
| Database | Mumbai (ap-south-1), Nano compute, 96 MB of the 500 MB the plan allows |
| Uploaded files (Storage) | About 2 MB (photos, documents, logos) |
| Storage S3 access keys | None created yet |

So until this workflow runs with its secrets, **there is no backup of the live database anywhere**. Setting it up (section 3) is the most urgent item in Phase 0.

## 2. How the backups work

The **Backup** workflow (`.github/workflows/backup.yml`) runs every day at 02:11 India time and whenever it is started by hand. Each run:

1. **Reads** the live database (it never writes to it) with Supabase's own method, `supabase db dump`: roles, schema and data.
2. Adds what that method leaves out, which a restore would otherwise lose:
   - the two triggers the app puts on Supabase's login table (they link a new login to its client or staff record);
   - the 13 storage policies (who may open which photo or document);
   - the 19 scheduled jobs;
   - **the exact privileges**. A restore by Supabase's method alone gives visitors every function: in a test it opened 333 functions to visitors instead of 49. The backup restores privileges exactly.
3. Downloads every uploaded file (if the storage key is set) with its SHA-256 checksum.
4. Leaves provider credentials out (Razorpay, SMTP, WhatsApp, Meta, Justdial). They are re-entered after a restore. The phone-notification keys are kept, so phones stay subscribed.
5. Packs and **encrypts** everything (GPG, AES-256, with your passphrase), then **decrypts it again**.
6. **Restores the decrypted copy** into a separate, empty Supabase started on the GitHub runner. That is the "separate environment"; it is destroyed when the run ends.
7. Checks the copy: rows in every table, tables, views, functions, policies, triggers, privileges, scheduled jobs, files read back byte for byte, that visitors see no client data, and that the website's public call answers.
8. Optionally runs the next release (`supabase/update.sql`) on the copy, twice: a staging rehearsal on real data. The copy has no provider keys and its jobs are off, so it can never message a client.
9. Keeps the encrypted backup, an encrypted report and `SHA256SUMS` as an artifact: 10 days for daily runs, up to 90 for runs you start by hand.

The logs show pass/fail only. Row counts and anything about clients stay inside the encrypted report.

The same cycle runs on every change to the backup tools, against a made-up live-like database, so the procedure itself is always tested.

## 3. Setting it up (owner, once, about 10 minutes)

None of these values ever goes into chat, email or the repository.

1. **Passphrase.** In your password manager, make a random passphrase of at least 20 characters. Keep it there. Without it, no backup can be opened.
2. **Database connection.** Supabase → your project → **Connect** → **Session pooler** → copy the URI. Replace `[YOUR-PASSWORD]` with the database password (Supabase → Project Settings → Database → reset it if you don't have it).
3. **Files (optional but recommended).** Supabase → Storage → **S3 Configuration** → turn on the S3 connection if it is off → **New access key** → copy the Access key ID and Secret. Note the Endpoint (`https://lntcpgoazfddrcgferme.storage.supabase.co/storage/v1/s3`) and Region (`ap-south-1`).
4. **GitHub.** Repository → Settings → **Environments** → **New environment** → name it `backup` → under "Deployment branches and tags" choose **Protected branches only** (or "Selected: main") → add these **environment secrets**:

   | Name | Value |
   |---|---|
   | `BACKUP_DB_URL` | the session pooler URI from step 2 |
   | `BACKUP_PASSPHRASE` | the passphrase from step 1 |
   | `BACKUP_S3_ENDPOINT` | the endpoint from step 3 |
   | `BACKUP_S3_REGION` | `ap-south-1` |
   | `BACKUP_S3_ACCESS_KEY_ID` | from step 3 |
   | `BACKUP_S3_SECRET_ACCESS_KEY` | from step 3 |

   Use the names exactly. Do **not** create a secret called `SUPABASE_DB_URL`.
5. **First run.** Actions → **Backup** → Run workflow → keep 30 days. When it finishes, its summary must say **Backup verified** with every check passed. Download the artifact and keep it in your own storage (Google Drive or a USB drive); it is encrypted.
6. Tell Claude the run number. It reads the summary and confirms.

Cost: GitHub Actions minutes are free while the repository is public. After making it private the free allowance is 2,000 minutes a month; a backup run takes about 6–8 minutes. Daily runs read roughly 50–100 MB from Supabase, well inside the Free plan's 5 GB monthly transfer.

## 4. Before every database release

1. Actions → Backup → Run workflow (keep 30 days, "rehearse the update" on).
2. Wait for **Backup verified**. Its summary also shows the update rehearsed on a copy of today's data.
3. Note the run number in the release checklist (`docs/releases/`).
4. Download the artifact to your own storage.

## 5. Recovering

### Something small went wrong after a release

Use the release's down script (`supabase/rollback/<version>.down.sql`, tested in CI), pasted in the SQL editor like an update, after taking a new backup. It undoes that release exactly. Data written to the release's new tables is lost.

### Data was damaged or deleted, or the project is lost

You restore into a **new** Supabase project. The live project is never overwritten: the restore refuses a database that already has the app's tables.

1. Create a new Supabase project (same region, Mumbai). Note its database password.
2. GitHub → Settings → Environments → **New environment** `restore` → **Required reviewers: you** → secrets:
   - `RESTORE_DB_URL` (the new project's session pooler URI);
   - `BACKUP_PASSPHRASE` (the same passphrase);
   - optionally `RESTORE_S3_*` (the new project's S3 key, for the files).
3. Actions → **Restore into a new project** → Run workflow → the Backup run number to restore → type `restore into a new project` → untick "drill" for a real recovery.
4. It decrypts, checks the SHA-256, restores, and runs the same checks. It must end with every check passed.

If the backup's artifact has expired but you kept a copy, upload the `.gpg` file and `SHA256SUMS` to a new release or ask Claude; it can run `scripts/backup/recover.py` the same way.

### After a restore

1. **Re-enter the provider keys** in the dashboard: Razorpay key secret and webhook secret, SMTP password, WhatsApp token, Meta token, and make a new Justdial link. Ideally new keys, rotated at each provider.
2. **Point the site at the new project.** Cloudflare Pages → Settings → Variables: set `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` (build) and `SUPABASE_URL` and `SUPABASE_ANON_KEY` (worker) to the new project's values, then redeploy. Update `src/lib/supabaseConfig.ts`, `public/_worker.js` and `tools/device-worker/worker.js` in a pull request so the fallbacks match.
3. **Auth settings**: new project → Authentication → URL configuration → site URL `https://www.shaanfitness.com` and the redirect URLs as on the old project. Email templates and SMTP for Auth if you had set them.
4. **Check**: sign in as the owner, a coach and a client; open a client profile; make a test booking with a Razorpay test; scan at the door; send a test notification.
5. Record what happened in `docs/CHANGELOG.md`.

Recovery time: about 30 minutes for the restore itself; up to a few hours including keys and checks. Data loss: anything written after the backup you restore (at most a day with daily backups).

## 6. Drills

- Every backup run already restores into a separate database and verifies it.
- Once a quarter, run **Restore into a new project** with "drill" ticked into a throwaway Supabase project (free plans allow two projects), then delete that project.

## 7. Options that need a decision (founder)

| Option | Gives | Cost |
|---|---|---|
| Keep Free + this workflow (in place now) | Daily verified, encrypted backups kept 10 days (longer by hand); restore by workflow | Free |
| Supabase Pro | Supabase's own daily backups (7 days) and the option of point-in-time recovery; no pausing; more room | $25 a month, PITR extra |
| Long-term storage of backups (Cloudflare R2 or Google Drive) | Backups kept for months, off GitHub | R2: free up to 10 GB |
