# Release: <parts> (<migration versions>)

Copy this file to `docs/releases/<yyyy-mm-dd>-<parts>.md` and fill it in. It is the record that the release was reviewed, backed up, rehearsed and approved.

## 1. Review

| | |
|---|---|
| Migrations | `…` |
| Pull request | #… |
| What changes for people | … |
| Data it changes | … (none / rows moved / defaults) |
| Risk | low / medium / high, and why |
| Down script | `supabase/rollback/<version>.down.sql` (tested by CI: up → down → exactly as before → up again) |
| Live version before | `…` (`supabase/live-version.txt`) |

## 2. Rehearsal before merging

- [ ] CI passed on the pull request's head commit `…` (link)
- [ ] Backup run # … on `main`, "Rehearse the update from this commit" = that head commit: **Backup verified**, update applied twice on the restored copy, all checks passed (link)
- [ ] Backup artifact downloaded to the owner's storage (docs/RECOVERY.md §5)

## 3. Approval

- [ ] Approved by the founder: name, date, time

## 4. Merge and apply (owner)

- [ ] Pull request approved and merged with **Create a merge commit**; CI passed on `main`; the Cloudflare deployment succeeded and the site works (on the old database)
- [ ] If the rehearsal backup is more than a few hours old: a new Backup run # … , **Backup verified**
- [ ] Supabase → SQL Editor → paste `supabase/update.sql` from `main` → Run → "Shaan Fitness database is up to date", latest = `…`
- [ ] Time applied:

## 5. After

- [ ] New functions answer 401, not 404 (DATABASE.md §8)
- [ ] Feature checked on the live site
- [ ] `supabase/live-version.txt` updated in a pull request

## 6. If it goes wrong

1. New Backup run first.
2. Small problem caused by this release: paste its down script(s), newest first.
3. Data damaged: restore into a new project (docs/RECOVERY.md §7).
