"""Restores a backup folder made by scripts/backup/backup.py into another database, then proves it matches.

    TARGET_DB_URL=postgres://… python3 scripts/backup/restore.py --bundle backup/ --report restore-report.json
        [--storage]              also upload the files (TARGET_S3_ENDPOINT, _REGION, _ACCESS_KEY_ID, _SECRET_ACCESS_KEY)
        [--staging]              a copy for testing: scheduled jobs stay off and the phone-notification keys and phone
                                 subscriptions are removed, so the copy can never message or notify a real client
        [--rehearse FILE.sql]    then run a pending update (supabase/update.sql) on the copy, twice
        [--public-log]           print only pass/fail lines (no row counts); the full report goes to --report

The target must be a fresh Supabase database (a new project, or `supabase start` for a test). Restoring follows
Supabase's documented method (one transaction: roles, schema, data with triggers off), then adds extras.sql and cron.sql.
Exit code 0 only if every check passed."""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from backup import copy_counts  # noqa: E402
from common import COUNT_SCHEMAS, SKIP_COUNT, Fail, latest_migration, log, need_env, psql, s3_client, sanitize, scalar, sha256, structure, table_counts  # noqa: E402


# A staging copy must never reach a real client: no provider or notification keys, no phone subscriptions, jobs off.
QUARANTINE = """
    delete from public.studio_secrets;
    do $q$ begin
      if to_regclass('public.push_subscriptions') is not null then delete from public.push_subscriptions; end if;
      perform cron.alter_job(jobid, active => false) from cron.job where active;
    end $q$;"""


class Checks:
    def __init__(self, public: bool):
        self.items: list[dict] = []
        self.public = public

    def add(self, name: str, ok: bool, detail: str = "", private: str = "") -> bool:
        self.items.append({"check": name, "ok": ok, "detail": detail, "private": private})
        log(f"  {'PASS' if ok else 'FAIL'}  {name}{(': ' + detail) if detail else ''}"
            + ("" if self.public or not private else f" ({private})"))
        return ok

    @property
    def ok(self) -> bool:
        return all(i["ok"] for i in self.items)


def restore(url: str, b: Path, logf: Path) -> None:
    # psql runs -f/-c in order, all in one transaction (Supabase's documented restore), then our extras.
    args = ["psql", url, "-X", "-q", "--single-transaction", "-v", "ON_ERROR_STOP=1",
            "-f", str(b / "roles.sql"), "-f", str(b / "schema.sql"),
            "-c", "SET session_replication_role = replica", "-f", str(b / "data.sql"),
            "-c", "SET session_replication_role = origin", "-f", str(b / "secrets_kept.sql"), "-f", str(b / "extras.sql"),
            "-f", str(b / "acl.sql")]
    p = subprocess.run(args, capture_output=True, text=True)
    logf.write_text(p.stdout[-100000:] + "\n" + p.stderr[-100000:])
    if p.returncode != 0:
        raise Fail(f"restore failed: {sanitize(p.stderr)}")


def verify(url: str, b: Path, man: dict, c: Checks) -> None:
    want = {t: n for t, n in copy_counts(b / "data.sql").items()
            if t.split(".")[0] in COUNT_SCHEMAS and t not in SKIP_COUNT}
    got = table_counts(url)
    bad = sorted(t for t, n in want.items() if got.get(t) != n)
    c.add("rows in every table match the backup", not bad, f"{len(want) - len(bad)}/{len(want)} tables",
          ", ".join(f"{t}: {got.get(t)} vs {want[t]}" for t in bad[:10]))
    kept = man["extras"]["secrets_kept"]
    n_sec = int(scalar(url, "select count(*) from public.studio_secrets"))
    c.add("provider credentials left out, phone keys kept", n_sec == kept, f"{n_sec} key(s) restored")
    s_want, s_got = man["structure"], structure(url)
    for k in ("tables", "views", "functions", "policies", "triggers", "grants"):
        missing = sorted(set(s_want[k]) - set(s_got[k]))
        extra = sorted(set(s_got[k]) - set(s_want[k])) if k == "grants" else []
        if extra:
            missing += ["+" + e for e in extra]
        c.add(f"{k} match" + (" exactly (visitors and logins get no more than before)" if k == "grants" else ""), not missing, f"{len(s_got[k])} restored" + (f", {len(missing)} missing" if missing else ""),
              ", ".join(missing[:8]))
    c.add("no public table without row-level security", not s_got["rls_off"], ", ".join(s_got["rls_off"][:8]))
    ext_missing = sorted(set(s_want["extensions"]) - set(s_got["extensions"]))
    c.add("extensions present", not ext_missing, ", ".join(ext_missing))
    c.add("scheduled jobs restored", sorted(s_got["cron_jobs"]) == sorted(s_want["cron_jobs"]), f"{len(s_got['cron_jobs'])} jobs")
    c.add("latest migration matches", latest_migration(url) == man.get("latest_migration"), str(latest_migration(url)))
    # A restored database must still answer the website's public call and keep its access rules.
    try:
        psql(url, sql="set role anon; select public.site_info() is not null;")
        c.add("website's public call answers on the copy", True)
    except Fail as e:
        c.add("website's public call answers on the copy", False, str(e))
    # Row-level security on the copy: a visitor sees no clients, payments or health records (zero rows, or no access).
    seen = []
    for t in ("members", "payments", "member_health", "member_medical", "client_briefs", "dm_messages"):
        try:
            n = int(scalar(url, f"set role anon; select count(*) from public.{t};"))
        except Fail:
            n = 0
        if n:
            seen.append(t)
    c.add("visitors see no client, payment, health or chat rows on the copy", not seen, ", ".join(seen))


def storage_restore(b: Path, man: dict, c: Checks) -> None:
    s3 = s3_client("TARGET")
    if s3 is None:
        raise Fail("--storage needs TARGET_S3_ENDPOINT, TARGET_S3_REGION, TARGET_S3_ACCESS_KEY_ID, TARGET_S3_SECRET_ACCESS_KEY")
    files = man.get("storage", {}).get("files", [])
    bad = 0
    for f in files:
        src = b / "storage" / f["bucket"] / f["name"]
        if sha256(src) != f["sha256"]:
            bad += 1
            continue
        s3.upload_file(str(src), f["bucket"], f["name"])
    c.add("backed-up files are intact", bad == 0, f"{len(files) - bad}/{len(files)} files")
    # Read every file back from the restored storage and compare.
    wrong = 0
    with tempfile.TemporaryDirectory() as tmp:
        for i, f in enumerate(files):
            dest = Path(tmp) / str(i)
            try:
                s3.download_file(f["bucket"], f["name"], str(dest))
                if sha256(dest) != f["sha256"]:
                    wrong += 1
            except Exception:  # noqa: BLE001
                wrong += 1
            finally:
                if dest.exists():
                    os.remove(dest)
    c.add("files read back from the restored storage match", wrong == 0, f"{len(files) - wrong}/{len(files)} files")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--bundle", required=True)
    ap.add_argument("--report", required=True)
    ap.add_argument("--storage", action="store_true")
    ap.add_argument("--staging", action="store_true")
    ap.add_argument("--activate-cron", action="store_true", help="a real recovery: turn the scheduled jobs on")
    ap.add_argument("--rehearse")
    ap.add_argument("--public-log", action="store_true")
    a = ap.parse_args()
    url = need_env("TARGET_DB_URL")
    b = Path(a.bundle)
    man = json.loads((b / "manifest.json").read_text())
    c = Checks(a.public_log)
    report: dict = {"backup_made_at": man["made_at"], "latest_migration": man.get("latest_migration")}
    try:
        for n, h in man["files"].items():
            if sha256(b / n) != h:
                raise Fail(f"{n} changed since the backup was made")
        c.add("backup files unchanged since the backup", True)
        if scalar(url, "select to_regclass('public.studios') is not null") == "t":
            raise Fail("the target already has the app's tables; restore only into a fresh database")
        log("Restoring (one transaction)")
        restore(url, b, b.parent / "restore.log")
        c.add("restore ran without errors", True)
        log("Scheduled jobs")
        psql(url, files=[str(b / "cron.sql")])
        if not a.activate_cron:
            psql(url, sql="select count(cron.alter_job(jobid, active => false)) from cron.job;")
        active = int(scalar(url, "select count(*) from cron.job where active"))
        c.add("scheduled jobs " + ("on" if a.activate_cron else "kept off on this copy"),
              (active > 0) if a.activate_cron else active == 0, f"{active} active")
        log("Comparing with the backup")
        verify(url, b, man, c)
        if a.storage:
            log("Files")
            storage_restore(b, man, c)
        if a.staging:
            psql(url, sql=QUARANTINE)
            c.add("copy can't message or notify real clients (keys and phone subscriptions removed, jobs off)", True)
        if a.rehearse:
            log(f"Rehearsing {a.rehearse} on the copy")
            before = latest_migration(url)
            out1 = psql(url, files=[a.rehearse], tuples=True)
            after = latest_migration(url)
            out2 = psql(url, files=[a.rehearse], tuples=True)
            after2 = latest_migration(url)
            target_version = None
            for line in Path(a.rehearse).read_text().splitlines()[:3]:
                if "up to " in line:
                    target_version = line.split("up to ")[-1].strip(" )")
            c.add("update runs on the copy", "up to date" in out1, f"{before} -> {after}")
            c.add("update brings the copy to its version", after == target_version if target_version else True, str(target_version))
            c.add("running the update again changes nothing", "up to date" in out2 and after2 == after)
            if a.staging:   # the update may schedule jobs of its own; they stay off on a copy
                psql(url, sql=QUARANTINE)
                c.add("jobs still off on the copy after the update",
                      int(scalar(url, "select count(*) from cron.job where active")) == 0)
            s_after = structure(url)
            c.add("no public table without row-level security after the update", not s_after["rls_off"])
            report["rehearsal"] = {"before": before, "after": after}
    except Fail as e:
        c.add("restore", False, str(e))
    report["checks"] = c.items
    report["ok"] = c.ok
    Path(a.report).write_text(json.dumps(report, indent=1))
    log(("ALL CHECKS PASSED" if c.ok else "SOME CHECKS FAILED") + f" ({sum(i['ok'] for i in c.items)}/{len(c.items)})")
    sys.exit(0 if c.ok else 1)


if __name__ == "__main__":
    main()
