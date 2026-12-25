"""Takes supabase/update.sql exactly as it is in one commit, so the Backup workflow can rehearse a pull request's
release on a restored copy of real data before it is merged, while the workflow itself and its secrets stay on main.

    python3 scripts/backup/update_from_commit.py <full 40-character commit SHA> <output file>

Only the file is read from that commit; no code from it runs here. The commit must be in this repository's GitHub
(a pull request's head commit is). Prints the commit, its subject and the file's SHA-256, so the run records exactly
what was rehearsed. Exits non-zero, and writes nothing, if anything doesn't fit."""
from __future__ import annotations

import hashlib
import re
import subprocess
import sys
from pathlib import Path

PATH_IN_COMMIT = "supabase/update.sql"
SHA = re.compile(r"[0-9a-f]{40}")


def git(*args: str) -> subprocess.CompletedProcess:
    return subprocess.run(["git", *args], capture_output=True, text=True)


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: update_from_commit.py <full commit SHA> <output file>", file=sys.stderr)
        return 2
    sha, out = sys.argv[1].strip(), Path(sys.argv[2])
    if not SHA.fullmatch(sha):
        print("The commit must be a full 40-character SHA in lower case (the pull request's head commit).", file=sys.stderr)
        return 1
    if git("cat-file", "-e", f"{sha}^{{commit}}").returncode != 0:
        f = git("fetch", "--quiet", "--no-tags", "--depth=1", "origin", sha)
        if f.returncode != 0 or git("cat-file", "-e", f"{sha}^{{commit}}").returncode != 0:
            print(f"Commit {sha} isn't in this repository.", file=sys.stderr)
            return 1
    show = subprocess.run(["git", "show", f"{sha}:{PATH_IN_COMMIT}"], capture_output=True)
    if show.returncode != 0 or not show.stdout.strip():
        print(f"Commit {sha} has no {PATH_IN_COMMIT}.", file=sys.stderr)
        return 1
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(show.stdout)
    subject = git("log", "-1", "--format=%s", sha).stdout.strip()
    print(f"Rehearsing {PATH_IN_COMMIT} from commit {sha} ({subject}), "
          f"{len(show.stdout):,} bytes, sha256 {hashlib.sha256(show.stdout).hexdigest()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
