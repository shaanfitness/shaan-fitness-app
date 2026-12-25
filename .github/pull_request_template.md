## What changes and why

<!-- In plain words: what someone using the app or the dashboard will notice. -->

## Database

- [ ] No database change
- [ ] Migration: `supabase/migrations/…` with its test, its down script in `supabase/rollback/`, and `supabase/update.sql` rebuilt
- [ ] Release checklist started in `docs/releases/` (the owner applies the update after a verified Backup run)

## Checks

- [ ] CI passed (type check, lint, build, unit, database, Supabase rollback, browser tests, security)
- [ ] Screenshots for anything visible (phone and laptop)
- [ ] English and Telugu strings for client-facing words
- [ ] No secret, key, password, token or personal data in the diff, fixtures or screenshots
- [ ] Health and money data stay with the roles allowed in docs/SECURITY.md
- [ ] Docs and docs/CHANGELOG.md updated

## After merging, the owner needs to

<!-- e.g. run Backup, paste supabase/update.sql, add a secret, turn a switch on. "Nothing" if nothing. -->
