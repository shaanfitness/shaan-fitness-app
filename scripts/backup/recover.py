"""Disaster recovery: restores an encrypted backup (from the Backup workflow) into a NEW, empty Supabase project.

    BACKUP_PASSPHRASE=… TARGET_DB_URL=<new project's session pooler URL> \
      python3 scripts/backup/recover.py <folder with the .gpg files and SHA256SUMS> [--storage] [--test-copy]

--storage      also upload the files (TARGET_S3_ENDPOINT, TARGET_S3_REGION, TARGET_S3_ACCESS_KEY_ID, TARGET_S3_SECRET_ACCESS_KEY
               from the new project's Storage → S3 configuration)
--test-copy    a drill: keep the scheduled jobs off and remove keys, as for a staging copy

It refuses a database that already has the app's tables, so it can never overwrite the live one.
After a real recovery: docs/RECOVERY.md, section "After a restore"."""
from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from common import need_env, sha256  # noqa: E402
from cycle import decrypt  # noqa: E402


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("folder")
    ap.add_argument("--storage", action="store_true")
    ap.add_argument("--test-copy", action="store_true")
    ap.add_argument("--public-log", action="store_true")
    a = ap.parse_args()
    passphrase = need_env("BACKUP_PASSPHRASE")
    need_env("TARGET_DB_URL")
    folder = Path(a.folder)
    sums = {}
    for line in (folder / "SHA256SUMS").read_text().splitlines():
        h, name = line.split(None, 1)
        sums[name.strip()] = h
    backups = sorted(n for n in sums if n.startswith("shaan-fitness-backup-") and n.endswith(".tar.gz.gpg"))
    if not backups:
        sys.exit("no shaan-fitness-backup-*.tar.gz.gpg listed in SHA256SUMS")
    enc = folder / backups[-1]
    if sha256(enc) != sums[enc.name]:
        sys.exit(f"{enc.name} doesn't match its SHA-256: the file is damaged or was changed. Use another backup.")
    print(f"{enc.name}: SHA-256 matches")
    with tempfile.TemporaryDirectory() as tmp:
        tar = Path(tmp) / "backup.tar.gz"
        decrypt(enc, tar, passphrase)
        subprocess.run(["tar", "-xzf", str(tar), "-C", tmp], check=True)
        tar.unlink()
        cmd = [sys.executable, str(HERE / "restore.py"), "--bundle", str(Path(tmp) / "bundle"),
               "--report", str(folder / "recovery-report.json")]
        cmd += ["--staging"] if a.test_copy else ["--activate-cron"]
        cmd += ["--storage"] if a.storage else []
        cmd += ["--public-log"] if a.public_log else []
        rc = subprocess.run(cmd).returncode
        shutil.rmtree(Path(tmp) / "bundle", ignore_errors=True)
    sys.exit(rc)


if __name__ == "__main__":
    main()
