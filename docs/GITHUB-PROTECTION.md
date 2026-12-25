# GitHub: who can change main, and how

`main` is production: every commit on it is built and published by Cloudflare Pages within minutes. These settings make sure nothing reaches `main` unless it went through a pull request, passed CI, and was reviewed by the owner.

## 1. State on 25 December 2026

| Item | State |
|---|---|
| Repository | `shaanfitness/shaan-fitness-app`, owned by the personal account `shaanfitness`, **public** |
| Branch rules on `main` | **none** (the rulesets list is empty) |
| CI | `.github/workflows/ci.yml` — runs on every pull request and push (Phase 0) |
| Code owner | `.github/CODEOWNERS`: the owner reviews every change |
| Collaborators and their roles | the owner checks: Settings → Collaborators (the tools here can't list them) |
| Other branches | `og-look`, `website-film` (old experiments, kept until their purpose is confirmed); `phase-0-*` (open pull requests) |

## 2. Protect main (owner, 2 minutes) — do this now, while the repository is public

Settings → Rules → **Rulesets** → New ruleset → **Import a ruleset** → choose `docs/github/main-ruleset.json` from this repository (download it first). Check it shows:

- Target: the default branch (`main`); Enforcement: **Active**; Bypass list: **empty**.
- Restrict deletions; Block force pushes.
- Require a pull request before merging: **1 approval**, dismiss stale approvals, **require review from Code Owners**, require approval of the most recent push, require conversation resolution.
- Require status checks to pass: **CI passed** (from GitHub Actions), branches up to date before merging.

Then **Create**. From that moment nobody, including Claude and the owner, can push straight to `main`; a pull request whose CI fails can't be merged; and because Cloudflare only deploys `main`, a failed check can't reach the live site.

How a change flows afterwards: Claude (or a developer) pushes a branch and opens a pull request → CI runs → the owner reads it (and its screenshots) → approves → merges. If the owner opens a pull request himself, a second reviewer is needed; for a sole owner the practical route is to let Claude open it, or to add himself to the bypass list with "For pull requests only" (which still forbids direct pushes).

Two things that follow from these rules:

- **Merge with "Create a merge commit"**, not squash or rebase. A pull request stacked on another one (like part 87 on Phase 0) then keeps showing only its own changes after the first is merged.
- **Don't press "Update branch" on a pull request yourself.** The rules require the most recent push to be approved by someone other than the person who pushed it. If the owner pushes the update, the owner can't approve it, and Claude can't approve its own pull request, so it could never be merged. Ask Claude to bring the branch up to date; that push also starts a fresh CI run against `main`. Changing a pull request's base alone starts no run, and "Re-run" repeats the old test.

### Recovery route

If a rule ever blocks an urgent fix: Settings → Rules → the ruleset → Enforcement **Disabled** → make the fix through a pull request → set it back to **Active**. Every change to rulesets is recorded in the repository's audit trail. Cloudflare can also roll the site back to any earlier deployment without GitHub (docs/DEPLOYMENT.md §2).

## 3. Private repository: a founder decision

On GitHub's free plan, **a private repository loses** branch rulesets, environments and environment secrets (used by the Backup and Restore workflows), and free secret scanning. GitHub's documentation: rulesets "are available in public repositories with GitHub Free … and in public and private repositories with GitHub Pro, GitHub Team, and GitHub Enterprise Cloud"; for environment secrets, "if you are using GitHub Free, environment secrets are only available in public repositories". Required reviewers on environments are not available for private repositories on Free, Pro or Team.

| Choice | Code visible to the public | Protection of main | Backup secrets in an environment | Cost |
|---|---|---|---|---|
| A. Stay public (today) | yes (no secrets or client data in it: scanned) | yes | yes | free |
| B. GitHub Pro, then private (recommended) | no | yes | yes | about $4 a month |
| C. Private on the free plan | no | **no** | **no** (repository secrets only) | free |

Recommended: **B**. Order matters: upgrade first, then make private, then check.

1. github.com → your avatar → Settings → Billing and plans → upgrade the account to **Pro**.
2. Repository → Settings → General → Danger Zone → **Change visibility** → Private.
3. Check: Settings → Rules still shows the ruleset Active; Settings → Environments still shows `backup` with its secrets.
4. **Cloudflare**: open a small pull request (Claude can) and check its "Cloudflare Pages" check and then the deployment after merge both succeed. If Cloudflare can't see the repository: Cloudflare → Workers & Pages → the project → Settings → Builds → Git repository → reconnect, and on GitHub → Settings → Applications → Cloudflare Workers and Pages → Configure → make sure `shaan-fitness-app` is selected.
5. Run Actions → Backup once and confirm **Backup verified**.

GitHub Actions minutes on a private repository: 3,000 a month with Pro. CI uses about 40 minutes per pull request; a backup run about 8.

## 4. Collaborators

Give the least access that does the job (docs/DEVELOPMENT.md §8): developers get **Write** (they can open pull requests; the ruleset stops them merging unreviewed work), never Admin. Remove access the day someone leaves.
