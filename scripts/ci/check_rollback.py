"""Proves the pending database release can be undone, on a real Supabase database at the live version:

    up (supabase/update.sql) → down (supabase/rollback/<version>.down.sql, newest first) → exactly as before → up again

    DB_URL=postgres://… python3 scripts/ci/check_rollback.py
The database must be at the version in supabase/live-version.txt (scripts/backup/local_supabase.py up … --migrations-upto).
Every migration newer than the live version must have a down script, or this fails. Structure compared: tables, views,
functions, policies (storage too), triggers, privileges and scheduled jobs."""
from __future__ import annotations

import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "backup"))
from common import Fail, latest_migration, psql, scalar, structure  # noqa: E402

KEYS = ("tables", "views", "functions", "policies", "triggers", "grants", "cron_jobs")
JD_KEY = "rollbackcheck0000111122223333444455556666777788889999aaaabbbbcc"[:64]


def main() -> int:
    url = os.environ["DB_URL"]
    live = (ROOT / "supabase" / "live-version.txt").read_text().strip()
    update = ROOT / "supabase" / "update.sql"
    pending = [p.stem for p in sorted((ROOT / "supabase" / "migrations").glob("*.sql")) if p.stem > live]
    ok = True

    def check(name: str, cond: bool, detail: str = "") -> None:
        nonlocal ok
        ok &= cond
        print(f"  {'PASS' if cond else 'FAIL'}  {name}{': ' + detail if detail else ''}", flush=True)

    try:
        check("database is at the live version", latest_migration(url) == live, str(latest_migration(url)))
        missing = [v for v in pending if not (ROOT / "supabase" / "rollback" / f"{v}.down.sql").exists()]
        check("every pending migration has a down script", not missing, ", ".join(missing))
        # Data the release moves: a Justdial key in the settings, as on the live database.
        psql(url, sql=f"""update public.studios set settings = jsonb_set(settings, '{{justdial}}',
                          coalesce(settings->'justdial', '{{}}') || jsonb_build_object('key', '{JD_KEY}'))""")
        before = structure(url)
        out = psql(url, files=[str(update)])
        target = re.search(r"up to (\S+)\)", update.read_text().splitlines()[0]).group(1)
        check("update applies", "up to date" in out and latest_migration(url) == target, f"{live} -> {latest_migration(url)}")
        for v in reversed(pending):
            psql(url, files=[str(ROOT / "supabase" / "rollback" / f"{v}.down.sql")])
        check("down scripts bring it back to the live version", latest_migration(url) == live, str(latest_migration(url)))
        after = structure(url)
        for k in KEYS:
            gone, extra = sorted(set(before[k]) - set(after[k])), sorted(set(after[k]) - set(before[k]))
            check(f"{k} exactly as before", not gone and not extra,
                  "; ".join(filter(None, [("missing " + ", ".join(gone[:6])) if gone else "", ("left over " + ", ".join(extra[:6])) if extra else ""])))
        check("the Justdial key is back where it was",
              scalar(url, "select settings->'justdial'->>'key' from public.studios limit 1") == JD_KEY)
        out = psql(url, files=[str(update)])
        check("the update applies again after the rollback", "up to date" in out and latest_migration(url) == target)
    except Fail as e:
        check("rollback check", False, str(e))
    print("ROLLBACK CHECK PASSED" if ok else "ROLLBACK CHECK FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
