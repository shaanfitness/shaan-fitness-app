"""Shared helpers for the backup and restore scripts (scripts/backup/backup.py, scripts/backup/restore.py).

Nothing here prints a connection string, a password or a row of client data. Database errors are reduced to their first
line, and the DETAIL/CONTEXT/LINE parts Postgres adds (which can quote values) are dropped, because these scripts also
run in GitHub Actions, whose logs may be public."""
from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

# Schemas whose tables we count and compare. auth and storage are Supabase's, but their rows (logins, file records) are
# part of a backup.
COUNT_SCHEMAS = ("public", "app", "auth", "storage")
# Tables Supabase recreates itself or that hold nothing worth comparing.
SKIP_COUNT = {
    "auth.schema_migrations", "storage.migrations", "auth.audit_log_entries", "auth.refresh_tokens", "auth.sessions",
    "auth.flow_state", "auth.one_time_tokens", "auth.mfa_challenges", "auth.mfa_amr_claims",
    "storage.buckets_vectors", "storage.vector_indexes",
}
# Provider credentials are left out of every backup (they are re-entered, ideally rotated, after a restore).
# The phone notification keys are kept, because new ones would cut every phone off until people turn notifications on again.
SECRETS_KEPT = ("push_vapid_public", "push_vapid_private")


class Fail(Exception):
    """A step failed; the message is safe to print."""


def log(msg: str) -> None:
    print(msg, flush=True)


def sanitize(text: str) -> str:
    keep = []
    for line in (text or "").splitlines():
        s = line.strip()
        if not s or re.match(r"^(DETAIL|CONTEXT|LINE \d+|QUERY|WHERE|HINT|\^)", s) or s.startswith("^"):
            continue
        s = re.sub(r"\(([^()]*)\)=\(([^()]*)\)", r"(\1)=(…)", s)          # Key (phone)=(…) already exists
        s = re.sub(r"postgres(ql)?://\S+", "postgres://…", s)
        keep.append(s)
        if len(keep) >= 3:
            break
    return " / ".join(keep)[:400]


def psql(url: str, *, sql: str | None = None, files: list[str] | None = None, single: bool = False,
         variables: dict[str, str] | None = None, tuples: bool = True, log_to: Path | None = None) -> str:
    cmd = ["psql", url, "-X", "-q", "-v", "ON_ERROR_STOP=1"]
    if tuples:
        cmd += ["-A", "-t", "-F", "\t"]
    if single:
        cmd.append("--single-transaction")
    for k, v in (variables or {}).items():
        cmd += ["-v", f"{k}={v}"]
    for f in files or []:
        cmd += ["-f", f]
    if sql is not None:
        cmd += ["-c", sql]
    p = subprocess.run(cmd, capture_output=True, text=True)
    if log_to:
        with open(log_to, "a") as fh:
            fh.write(p.stdout[-200000:] + "\n" + p.stderr[-200000:] + "\n")
    if p.returncode != 0:
        raise Fail(sanitize(p.stderr) or f"psql exited with {p.returncode}")
    return p.stdout


def rows(url: str, sql: str) -> list[list[str]]:
    return [line.split("\t") for line in psql(url, sql=sql).splitlines() if line]


def scalar(url: str, sql: str) -> str:
    out = psql(url, sql=sql).strip()
    return out.splitlines()[0] if out else ""


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def table_counts(url: str) -> dict[str, int]:
    tables = rows(url, f"""
        select n.nspname || '.' || c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
        where c.relkind in ('r', 'p') and n.nspname in ({', '.join(repr(s) for s in COUNT_SCHEMAS)}) order by 1""")
    names = [t[0] for t in tables if t[0] not in SKIP_COUNT]
    if not names:
        return {}
    union = " union all ".join(
        f"select '{n}', count(*) from {'.'.join(chr(34) + p + chr(34) for p in n.split('.'))}" for n in names)
    return {r[0]: int(r[1]) for r in rows(url, union)}


API_ROLES = ("anon", "authenticated", "service_role")
_ROLE = "case when a.grantee = 0 then 'public' else r.rolname end"
_WHO = "(a.grantee = 0 or r.rolname in ('anon', 'authenticated', 'service_role'))"
# Every privilege the API roles (and PUBLIC) hold on the app's schemas, tables, columns and functions, one line each.
GRANTS_SQL = f"""
    select {_ROLE} || ':' || a.privilege_type || ':' || n.nspname || '.' || c.relname
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    cross join lateral aclexplode(coalesce(c.relacl, acldefault((case when c.relkind = 'S' then 's' else 'r' end)::"char", c.relowner))) a
    left join pg_roles r on r.oid = a.grantee
    where n.nspname in ('public', 'app') and c.relkind in ('r', 'p', 'v', 'm', 'S', 'f') and {_WHO}
    union all
    select {_ROLE} || ':' || a.privilege_type || ':' || n.nspname || '.' || c.relname || '.' || at.attname
    from pg_attribute at join pg_class c on c.oid = at.attrelid join pg_namespace n on n.oid = c.relnamespace
    cross join lateral aclexplode(at.attacl) a left join pg_roles r on r.oid = a.grantee
    where n.nspname in ('public', 'app') and at.attacl is not null and {_WHO}
    union all
    select {_ROLE} || ':' || a.privilege_type || ':' || n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a left join pg_roles r on r.oid = a.grantee
    where n.nspname in ('public', 'app') and p.prokind in ('f', 'p') and {_WHO}
    union all
    select {_ROLE} || ':' || a.privilege_type || ':schema ' || n.nspname
    from pg_namespace n cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a left join pg_roles r on r.oid = a.grantee
    where n.nspname in ('public', 'app') and {_WHO}"""

# The same privileges as statements that put them back exactly: revoke everything from the API roles, then grant what
# the source had. Needed because a restored table or function first gets the new project's default privileges
# (Supabase grants everything in public to anon and authenticated), which would open functions the app had closed.
ACL_SQL = f"""
    set search_path = '';
    with rel as (
      select n.nspname, c.relname, c.relkind, coalesce(c.relacl, acldefault((case when c.relkind = 'S' then 's' else 'r' end)::"char", c.relowner)) acl
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname in ('public', 'app') and c.relkind in ('r', 'p', 'v', 'm', 'S', 'f')),
    fn as (
      select p.oid::regprocedure::text sig, p.prokind, coalesce(p.proacl, acldefault('f', p.proowner)) acl
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'app') and p.prokind in ('f', 'p')),
    st(ord, k, line) as (
      select 1, n.nspname, format('revoke all on schema %I from public, anon, authenticated, service_role;', n.nspname)
      from pg_namespace n where n.nspname in ('public', 'app')
      union all
      select 2, n.nspname, format('grant %s on schema %I to %s;', a.privilege_type, n.nspname, case when a.grantee = 0 then 'public' else quote_ident(r.rolname) end)
      from pg_namespace n cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a left join pg_roles r on r.oid = a.grantee
      where n.nspname in ('public', 'app') and {_WHO}
      union all
      select 3, rel.nspname || '.' || rel.relname, format('revoke all on %s %I.%I from public, anon, authenticated, service_role;',
             case when rel.relkind = 'S' then 'sequence' else 'table' end, rel.nspname, rel.relname) from rel
      union all
      select 4, rel.nspname || '.' || rel.relname, format('grant %s on %s %I.%I to %s;', a.privilege_type,
             case when rel.relkind = 'S' then 'sequence' else 'table' end, rel.nspname, rel.relname,
             case when a.grantee = 0 then 'public' else quote_ident(r.rolname) end)
      from rel cross join lateral aclexplode(rel.acl) a left join pg_roles r on r.oid = a.grantee where {_WHO}
      union all
      select 5, n.nspname || '.' || c.relname, format('grant %s (%I) on table %I.%I to %s;', a.privilege_type, at.attname, n.nspname, c.relname,
             case when a.grantee = 0 then 'public' else quote_ident(r.rolname) end)
      from pg_attribute at join pg_class c on c.oid = at.attrelid join pg_namespace n on n.oid = c.relnamespace
      cross join lateral aclexplode(at.attacl) a left join pg_roles r on r.oid = a.grantee
      where n.nspname in ('public', 'app') and at.attacl is not null and {_WHO}
      union all
      select 6, fn.sig, format('revoke all on %s %s from public, anon, authenticated, service_role;', case when fn.prokind = 'p' then 'procedure' else 'function' end, fn.sig) from fn
      union all
      select 7, fn.sig, format('grant %s on %s %s to %s;', a.privilege_type, case when fn.prokind = 'p' then 'procedure' else 'function' end, fn.sig,
             case when a.grantee = 0 then 'public' else quote_ident(r.rolname) end)
      from fn cross join lateral aclexplode(fn.acl) a left join pg_roles r on r.oid = a.grantee where {_WHO})
    select coalesce(string_agg(line, E'\n' order by ord, k, line), '') from st"""


def structure(url: str) -> dict[str, object]:
    """What the app's schemas contain, as sorted name lists and a fingerprint, so a restore can be compared exactly."""
    q = {
        "tables": "select n.nspname||'.'||c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','app') and c.relkind in ('r','p')",
        "views": "select n.nspname||'.'||c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','app') and c.relkind in ('v','m')",
        "functions": "select n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','app')",
        "policies": "select schemaname||'.'||tablename||'.'||policyname from pg_policies where schemaname in ('public','app','storage')",
        "triggers": "select n.nspname||'.'||c.relname||'.'||t.tgname from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace join pg_proc p on p.oid=t.tgfoid join pg_namespace pn on pn.oid=p.pronamespace where not t.tgisinternal and (n.nspname in ('public','app') or pn.nspname in ('public','app'))",
        "rls_off": "select n.nspname||'.'||c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and not c.relrowsecurity",
        "extensions": "select extname from pg_extension",
        "grants": GRANTS_SQL,
        "cron_jobs": "select jobname from cron.job" if scalar(url, "select to_regclass('cron.job') is not null") == "t" else "select null where false",
    }
    out: dict[str, object] = {}
    for k, sql in q.items():
        out[k] = sorted(r[0] for r in rows(url, sql))
    fp = hashlib.sha256(json.dumps({k: out[k] for k in ("tables", "views", "functions", "policies", "triggers", "grants")}).encode()).hexdigest()
    out["fingerprint"] = fp
    return out


def latest_migration(url: str) -> str | None:
    if scalar(url, "select to_regclass('app.schema_migrations') is not null") != "t":
        return None
    return scalar(url, "select max(version) from app.schema_migrations") or None


def s3_client(prefix: str):
    """An S3 client for Supabase Storage from <prefix>_S3_ENDPOINT, _S3_REGION, _S3_ACCESS_KEY_ID, _S3_SECRET_ACCESS_KEY."""
    env = {k: os.environ.get(f"{prefix}_S3_{k}", "") for k in ("ENDPOINT", "REGION", "ACCESS_KEY_ID", "SECRET_ACCESS_KEY")}
    if not all(env.values()):
        return None
    import boto3
    from botocore.config import Config
    return boto3.client("s3", endpoint_url=env["ENDPOINT"], region_name=env["REGION"],
                        aws_access_key_id=env["ACCESS_KEY_ID"], aws_secret_access_key=env["SECRET_ACCESS_KEY"],
                        config=Config(s3={"addressing_style": "path"}, retries={"max_attempts": 5}))


def need_env(name: str) -> str:
    v = os.environ.get(name, "")
    if not v:
        sys.exit(f"{name} is not set")
    return v
