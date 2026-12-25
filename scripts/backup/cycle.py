"""One full backup cycle, as the Backup workflow runs it (and as you can run it on any machine with Docker):

    back up → pack and encrypt → decrypt again → restore the decrypted copy into a fresh Supabase → verify
    [→ rehearse supabase/update.sql on that copy] → encrypted backup + encrypted report + SHA256SUMS in <work>/out

    BACKUP_PASSPHRASE=… SOURCE_DB_URL=… python3 scripts/backup/cycle.py <work> [--storage] [--rehearse supabase/update.sql]
        [--fresh <dir>]   start the throwaway target Supabase here (same Postgres version as the source)
        [--public-log]    pass/fail lines only (for public logs)
Without --fresh, TARGET_DB_URL (and TARGET_S3_* for --storage) must point at an empty Supabase.

Restoring from the decrypted copy, not the original folder, proves the file we keep is the one that restores."""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from common import need_env, sha256  # noqa: E402


def gpg(args: list[str], passphrase: str) -> None:
    p = subprocess.run(["gpg", "--batch", "--yes", "--quiet", "--pinentry-mode", "loopback", "--passphrase-fd", "0", *args],
                       input=passphrase, text=True, capture_output=True)
    if p.returncode != 0:
        sys.exit("gpg failed: " + p.stderr.strip().splitlines()[-1] if p.stderr.strip() else "gpg failed")


def encrypt(src: Path, dst: Path, passphrase: str) -> None:
    gpg(["--symmetric", "--cipher-algo", "AES256", "--s2k-mode", "3", "--s2k-digest-algo", "SHA512",
         "--s2k-count", "65011712", "-o", str(dst), str(src)], passphrase)


def decrypt(src: Path, dst: Path, passphrase: str) -> None:
    gpg(["--decrypt", "-o", str(dst), str(src)], passphrase)


def run(cmd: list[str], env: dict | None = None) -> int:
    return subprocess.run(cmd, env=env).returncode


def summary(lines: list[str]) -> None:
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    text = "\n".join(lines) + "\n"
    print(text)
    if path:
        with open(path, "a") as fh:
            fh.write(text)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("work")
    ap.add_argument("--storage", action="store_true")
    ap.add_argument("--rehearse")
    ap.add_argument("--fresh")
    ap.add_argument("--public-log", action="store_true")
    a = ap.parse_args()
    passphrase = need_env("BACKUP_PASSPHRASE")
    need_env("SOURCE_DB_URL")
    work = Path(a.work)
    if work.exists():
        shutil.rmtree(work)
    (work / "out").mkdir(parents=True)
    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%d-%H%M")

    # 1. Back up.
    if run([sys.executable, str(HERE / "backup.py"), "--out", str(work / "bundle")] + (["--storage"] if a.storage else [])):
        summary(["## Backup FAILED", "The backup couldn't be made; see the log above. The live database was only read."])
        sys.exit(1)
    man = json.loads((work / "bundle" / "manifest.json").read_text())

    # 2. Pack and encrypt; 3. decrypt again and check it is the same archive.
    tar = work / f"shaan-fitness-backup-{stamp}.tar.gz"
    subprocess.run(["tar", "-czf", str(tar), "-C", str(work), "bundle"], check=True)
    enc = work / "out" / f"{tar.name}.gpg"
    encrypt(tar, enc, passphrase)
    back = work / "decrypted.tar.gz"
    decrypt(enc, back, passphrase)
    same = sha256(back) == sha256(tar)
    (work / "check").mkdir()
    subprocess.run(["tar", "-xzf", str(back), "-C", str(work / "check")], check=True)
    tar.unlink()
    back.unlink()
    shutil.rmtree(work / "bundle")

    # 4. A fresh Supabase on the same Postgres major version.
    env = dict(os.environ)
    if a.fresh:
        major = man["server_version"].split(".")[0]
        if run([sys.executable, str(HERE / "local_supabase.py"), "up", a.fresh, "--ports", "55", "--major", major]):
            sys.exit("couldn't start the throwaway Supabase")
        out = subprocess.run([sys.executable, str(HERE / "local_supabase.py"), "env", a.fresh, "--prefix", "TARGET"],
                             capture_output=True, text=True, check=True).stdout
        env.update(dict(line.split("=", 1) for line in out.splitlines() if "=" in line))

    # 5. Restore the decrypted copy and verify.
    cmd = [sys.executable, str(HERE / "restore.py"), "--bundle", str(work / "check" / "bundle"),
           "--report", str(work / "report.json"), "--staging"]
    cmd += ["--storage"] if a.storage else []
    cmd += ["--rehearse", a.rehearse] if a.rehearse else []
    cmd += ["--public-log"] if a.public_log else []
    rc = run(cmd, env)
    report = json.loads((work / "report.json").read_text()) if (work / "report.json").exists() else {"checks": [], "ok": False}
    report["encrypted_file_decrypts_to_same_archive"] = same
    (work / "report.json").write_text(json.dumps(report, indent=1))
    encrypt(work / "report.json", work / "out" / f"report-{stamp}.json.gpg", passphrase)
    shutil.rmtree(work / "check")

    sums = [f"{sha256(f)}  {f.name}" for f in sorted((work / "out").glob("*.gpg"))]
    (work / "out" / "SHA256SUMS").write_text("\n".join(sums) + "\n")
    ok = rc == 0 and same
    passed = sum(1 for c in report["checks"] if c["ok"])
    summary([
        f"## Backup {'verified' if ok else 'NOT verified'}",
        f"- Made: {man['made_at']} (UTC); database Postgres {man['server_version'].split(' ')[0]}, latest migration {man.get('latest_migration') or 'not recorded'}",
        f"- Encrypted file: `{enc.name}`, {enc.stat().st_size / 1e6:.1f} MB; decrypts to the same archive: {'yes' if same else 'NO'}",
        f"- Restored into a separate, empty Supabase and checked: {passed}/{len(report['checks'])} checks passed",
        f"- Files: {'included' if a.storage else 'not included (no storage access key set)'}",
        f"- Update rehearsed on the copy: {report.get('rehearsal', {}).get('after') or ('no' if not a.rehearse else 'FAILED')}",
        "- SHA-256:", "```", *sums, "```",
    ])
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
