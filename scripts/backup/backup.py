"""Makes a complete backup of the Shaan Fitness database (and, optionally, its storage files) as a folder.

    SOURCE_DB_URL=postgres://… python3 scripts/backup/backup.py --out backup/
    # with the files too (Supabase → Storage → S3 connection → access key):
    SOURCE_S3_ENDPOINT=https://<ref>.supabase.co/storage/v1/s3 SOURCE_S3_REGION=<region> \
    SOURCE_S3_ACCESS_KEY_ID=… SOURCE_S3_SECRET_ACCESS_KEY=… python3 scripts/backup/backup.py --out backup/ --storage

The folder holds:
    roles.sql, schema.sql, data.sql   Supabase's own backup method (`supabase db dump`, three files)
    extras.sql                         what that method leaves out: our triggers on auth.users, the storage policies
    acl.sql                            exact privileges (a plain restore would give visitors every function)
    cron.sql                           the scheduled jobs
    secrets_kept.sql                   the phone-notification keys (provider credentials are never in a backup)
    storage/<bucket>/<path>            every uploaded file, if --storage
    manifest.json                      rows per table (counted from data.sql itself), structure, files with their SHA-256
Then scripts/backup/restore.py puts it into another database and proves it matches.

Needs: the Supabase CLI (`supabase`, or SUPABASE_CLI=/path) with Docker, psql, and boto3 for --storage."""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ACL_SQL, SECRETS_KEPT, Fail, latest_migration, log, rows, s3_client, sanitize, scalar, sha256, structure, need_env, psql  # noqa: E402

CLI = os.environ.get("SUPABASE_CLI", "supabase")


def dump(url: str, out: Path) -> None:
    jobs = [
        ("roles.sql", ["--role-only"]),
        ("schema.sql", []),
        # Provider credentials stay out of backups; the storage vector tables are Supabase's (their docs exclude them).
        ("data.sql", ["--data-only", "--use-copy", "-x", "storage.buckets_vectors", "-x", "storage.vector_indexes",
                      "-x", "public.studio_secrets"]),
    ]
    for name, extra in jobs:
        p = subprocess.run([CLI, "db", "dump", f"--remote={url}", "-f", str(out / name), *extra],
                           capture_output=True, text=True)
        (out / "logs").mkdir(exist_ok=True)
        (out / "logs" / f"dump-{name}.log").write_text(re.sub(r"postgres(ql)?://\S+", "postgres://…", p.stdout + p.stderr))
        if p.returncode != 0 or not (out / name).exists() or (out / name).stat().st_size == 0:
            raise Fail(f"supabase db dump ({name}) failed: {sanitize(p.stderr)}")
        log(f"  {name}: {(out / name).stat().st_size:,} bytes")


def extras(url: str, out: Path) -> dict[str, int]:
    # Triggers we put on Supabase's own tables (a new login links to its client or staff record).
    triggers = psql(url, sql=r"""
        select coalesce(string_agg(format('drop trigger if exists %I on %I.%I;', t.tgname, n.nspname, c.relname) || E'\n'
               || pg_get_triggerdef(t.oid) || ';', E'\n' order by n.nspname, c.relname, t.tgname), '')
        from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
        join pg_proc p on p.oid = t.tgfoid join pg_namespace pn on pn.oid = p.pronamespace
        where not t.tgisinternal and n.nspname in ('auth', 'storage') and pn.nspname in ('public', 'app')""").strip()
    # Who may read and write which files.
    policies = psql(url, sql=r"""
        select coalesce(string_agg(format('drop policy if exists %I on %I.%I;', policyname, schemaname, tablename) || E'\n' ||
               format('create policy %I on %I.%I as %s for %s to %s%s%s;', policyname, schemaname, tablename, permissive, cmd,
                      (select string_agg(case when r = 'public' then 'public' else quote_ident(r) end, ', ') from unnest(roles) r),
                      case when qual is not null then ' using (' || qual || ')' else '' end,
                      case when with_check is not null then ' with check (' || with_check || ')' else '' end),
               E'\n' order by tablename, policyname), '')
        from pg_policies where schemaname = 'storage'""").strip()
    (out / "extras.sql").write_text(
        "-- Our triggers on Supabase's tables and the storage policies (supabase db dump leaves these out).\n"
        "set session_replication_role = origin;\n" + triggers + "\n" + policies + "\n")
    has_cron = scalar(url, "select to_regclass('cron.job') is not null") == "t"
    cron = psql(url, sql=r"""
        select coalesce(string_agg(format('select cron.schedule(%L, %L, %L);', jobname, schedule, command)
               || case when not active then format(E'\nselect cron.alter_job(jobid, active => false) from cron.job where jobname = %L;', jobname) else '' end,
               E'\n' order by jobname), '') from cron.job""").strip() if has_cron else ""
    acl = psql(url, sql=ACL_SQL).strip()
    (out / "acl.sql").write_text("-- Exactly who may use each schema, table, column and function (see common.ACL_SQL).\n" + acl + "\n")
    (out / "cron.sql").write_text("-- The scheduled jobs, as they were.\n" + cron + "\n")
    kept = psql(url, sql=f"""
        select coalesce(string_agg(format('insert into public.studio_secrets (studio_id, key, value, updated_at) values (%L, %L, %L, %L) '
               'on conflict (studio_id, key) do update set value = excluded.value, updated_at = excluded.updated_at;',
               studio_id, key, value, updated_at), E'\\n'), '')
        from public.studio_secrets where key in ({', '.join(repr(k) for k in SECRETS_KEPT)})""").strip()
    (out / "secrets_kept.sql").write_text("-- Phone notification keys only. Provider credentials are re-entered after a restore.\n" + kept + "\n")
    return {
        "auth_storage_triggers": triggers.count("CREATE TRIGGER"),
        "storage_policies": policies.count("create policy"),
        "cron_jobs": cron.count("cron.schedule("),
        "secrets_kept": kept.count("insert into"),
        "grant_statements": acl.count("\ngrant ") + acl.startswith("grant "),
        "secrets_left_out": int(scalar(url, f"select count(*) from public.studio_secrets where key not in ({', '.join(repr(k) for k in SECRETS_KEPT)})") or 0),
    }


def copy_counts(data_sql: Path) -> dict[str, int]:
    """Rows per table exactly as data.sql holds them (one line per row in COPY text format)."""
    counts: dict[str, int] = {}
    current = None
    with open(data_sql, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if current is None:
                m = re.match(r'^COPY "([^"]+)"\."([^"]+)" ', line)
                if m:
                    current = f"{m.group(1)}.{m.group(2)}"
                    counts[current] = 0
            elif line.rstrip("\n") == "\\.":
                current = None
            else:
                counts[current] += 1
    return counts


def storage(url: str, out: Path) -> dict[str, object]:
    s3 = s3_client("SOURCE")
    if s3 is None:
        raise Fail("--storage needs SOURCE_S3_ENDPOINT, SOURCE_S3_REGION, SOURCE_S3_ACCESS_KEY_ID and SOURCE_S3_SECRET_ACCESS_KEY")
    objects = rows(url, "select bucket_id, name, coalesce(metadata->>'size', '-1') from storage.objects order by 1, 2")
    files, missing, mismatched = [], 0, 0
    for bucket, name, size in objects:
        dest = out / "storage" / bucket / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        try:
            s3.download_file(bucket, name, str(dest))
        except Exception:  # noqa: BLE001 — a missing file is counted, not printed (names can be personal)
            missing += 1
            continue
        got = dest.stat().st_size
        if int(size) >= 0 and got != int(size):
            mismatched += 1
        files.append({"bucket": bucket, "name": name, "size": got, "sha256": sha256(dest)})
    buckets = {}
    for f in files:
        b = buckets.setdefault(f["bucket"], {"files": 0, "bytes": 0})
        b["files"] += 1
        b["bytes"] += f["size"]
    return {"listed": len(objects), "downloaded": len(files), "missing": missing, "size_mismatch": mismatched,
            "buckets": buckets, "files": files}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--storage", action="store_true", help="also download every storage file (needs SOURCE_S3_*)")
    a = ap.parse_args()
    url = need_env("SOURCE_DB_URL")
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    try:
        version = scalar(url, "show server_version")
        log(f"Source: Postgres {version.split(' ')[0]}, latest migration {latest_migration(url) or 'not recorded'}")
        log("Dumping roles, schema and data (supabase db dump)")
        dump(url, out)
        log("Writing what the dump leaves out (triggers on auth, storage policies, scheduled jobs)")
        ex = extras(url, out)
        counts = copy_counts(out / "data.sql")
        manifest = {
            "made_at": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
            "server_version": version,
            "latest_migration": latest_migration(url),
            "rows": counts,
            "total_rows": sum(counts.values()),
            "extras": ex,
            "structure": structure(url),
            "files": {n: sha256(out / n) for n in ("roles.sql", "schema.sql", "data.sql", "extras.sql", "acl.sql", "cron.sql", "secrets_kept.sql")},
        }
        if a.storage:
            log("Downloading storage files")
            manifest["storage"] = storage(url, out)
            st = manifest["storage"]
            if st["missing"] or st["size_mismatch"]:
                raise Fail(f"storage: {st['missing']} file(s) couldn't be downloaded, {st['size_mismatch']} with the wrong size")
        (out / "manifest.json").write_text(json.dumps(manifest, indent=1, sort_keys=True))
        s = manifest["structure"]
        log(f"Backup written: {len(counts)} tables, {len(s['functions'])} functions, {len(s['policies'])} policies, "
            f"{ex['cron_jobs']} scheduled jobs, {ex['auth_storage_triggers']} triggers on auth/storage, "
            f"{ex['storage_policies']} storage policies"
            + (f", {manifest['storage']['downloaded']} files" if a.storage else ", files not included"))
    except Fail as e:
        log(f"BACKUP FAILED: {e}")
        sys.exit(1)


if __name__ == "__main__":
    main()
