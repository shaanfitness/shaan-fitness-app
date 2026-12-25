"""Throwaway Supabase stacks (Docker, via the Supabase CLI) for testing backups, restores and updates without touching
the live project.

    python3 scripts/backup/local_supabase.py up   <dir> --ports 54 [--migrations-upto VERSION] [--sample-data] [--major 17]
    python3 scripts/backup/local_supabase.py env  <dir> --prefix SOURCE      # prints SOURCE_DB_URL=… and SOURCE_S3_*=… lines
    python3 scripts/backup/local_supabase.py down <dir>

`up` with --migrations-upto builds a database like the live one at that version: the migrations up to it, the seed,
the YDL centre settings, test plans, made-up clients, three sample files, and app.schema_migrations filled in the way
the pasted update files fill it. Without it, the stack is empty (a "new project" to restore into).
--ports 54 gives the usual ports (54321 API, 54322 database); --ports 55 gives 55321/55322, so two stacks can run at once."""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLI = os.environ.get("SUPABASE_CLI", "supabase")
EXCLUDE = "realtime,imgproxy,mailpit,studio,edge-runtime,logflare,vector,supavisor,postgres-meta"
SAMPLE = ["supabase/fixtures/test-plans.sql", "supabase/seed-ydl-center.sql", "scripts/local-api/demo-data.sql",
          "supabase/fixtures/health-checks.sql"]
STUDIO = "00000000-0000-4000-8000-000000000001"


def run(cmd: list[str], cwd: Path | None = None, quiet: bool = True) -> str:
    p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if p.returncode != 0:
        sys.stderr.write((p.stdout + p.stderr)[-3000:])
        sys.exit(f"failed: {' '.join(cmd[:3])}")
    return p.stdout


def status(d: Path) -> dict:
    return json.loads(run([CLI, "status", "-o", "json", "--workdir", str(d)]))


def up(d: Path, ports: str, upto: str | None, sample: bool, major: int) -> None:
    if d.exists():
        shutil.rmtree(d)
    (d / "supabase" / "migrations").mkdir(parents=True)
    run([CLI, "init", "--yes", "--workdir", str(d), "--force"])
    cfg = d / "supabase" / "config.jsonc"
    text = cfg.read_text()
    text = re.sub(r'"project_id": "[^"]*"', f'"project_id": "sf-{d.name}"', text)
    text = re.sub(r'"(port|shadow_port)": 54(\d{3})', lambda m: f'"{m.group(1)}": {ports}{m.group(2)}', text)
    text = re.sub(r'"major_version": \d+', f'"major_version": {major}', text)
    cfg.write_text(text)
    applied: list[str] = []
    if upto:
        for f in sorted((ROOT / "supabase" / "migrations").glob("*.sql")):
            if f.stem <= upto:
                shutil.copy(f, d / "supabase" / "migrations" / f.name)
                applied.append(f.stem)
        shutil.copy(ROOT / "supabase" / "seed.sql", d / "supabase" / "seed.sql")
    run([CLI, "start", "-x", EXCLUDE, "--workdir", str(d)])
    st = status(d)
    url = st["DB_URL"]
    if upto:
        # The live database records its versions in app.schema_migrations (the update files and scripts/apply-migrations.sh).
        values = ",".join(f"('{v}')" for v in applied)
        run(["psql", url, "-X", "-q", "-v", "ON_ERROR_STOP=1", "-c",
             "create table if not exists app.schema_migrations (version text primary key, applied_at timestamptz not null default now());"
             f"insert into app.schema_migrations (version) values {values} on conflict do nothing;"])
    if sample:
        for f in SAMPLE:
            run(["psql", url, "-X", "-q", "-v", "ON_ERROR_STOP=1", "-f", str(ROOT / f)])
        import urllib.request
        for path, size in ((f"progress-photos/{STUDIO}/m1/front.jpg", 50000), (f"studio-media/{STUDIO}/logo.png", 12000),
                           (f"member-files/{STUDIO}/m1/form.pdf", 9000)):
            req = urllib.request.Request(f"{st['API_URL']}/storage/v1/object/{path}", data=os.urandom(size), method="POST",
                                         headers={"Authorization": f"Bearer {st['SERVICE_ROLE_KEY']}",
                                                  "Content-Type": "application/octet-stream"})
            urllib.request.urlopen(req).read()
    print(f"{d.name}: up, database {url.rsplit('@', 1)[-1]}, {len(applied)} migrations" + (", sample data" if sample else ""))


def env(d: Path, prefix: str) -> None:
    st = status(d)
    print(f"{prefix}_DB_URL={st['DB_URL']}")
    print(f"{prefix}_S3_ENDPOINT={st['STORAGE_S3_URL']}")
    print(f"{prefix}_S3_REGION={st['S3_PROTOCOL_REGION']}")
    print(f"{prefix}_S3_ACCESS_KEY_ID={st['S3_PROTOCOL_ACCESS_KEY_ID']}")
    print(f"{prefix}_S3_SECRET_ACCESS_KEY={st['S3_PROTOCOL_ACCESS_KEY_SECRET']}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("action", choices=["up", "env", "down"])
    ap.add_argument("dir")
    ap.add_argument("--ports", default="54")
    ap.add_argument("--migrations-upto")
    ap.add_argument("--sample-data", action="store_true")
    ap.add_argument("--major", type=int, default=17)
    ap.add_argument("--prefix", default="TARGET")
    a = ap.parse_args()
    d = Path(a.dir).resolve()
    if a.action == "up":
        up(d, a.ports, a.migrations_upto, a.sample_data, a.major)
    elif a.action == "env":
        env(d, a.prefix)
    else:
        run([CLI, "stop", "--no-backup", "--workdir", str(d)])
        print(f"{d.name}: stopped")


if __name__ == "__main__":
    main()
