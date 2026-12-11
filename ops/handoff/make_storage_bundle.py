#!/usr/bin/env python3
"""Packs what the public repository must not hold, ready to upload to the PRIVATE storage repository.

  python ops/handoff/make_storage_bundle.py --out C:\\Users\\you\\saarthi-bundle [--ngrok-domain D] [--db]

Writes into --out (a folder outside the project):
  weights.tar          the two geofence model folders and category_encoder.pkl (too big for git: 2 x 265 MB)
  env.enc              settings + Firebase / search keys (+ ngrok details), encrypted with the passphrase
  db_dump.sql.gz.enc   only with --db: a dump of the running local MySQL, encrypted
The passphrase is typed twice at the terminal and never printed. (BUNDLE_PASSPHRASE in the environment is accepted for scripts.)
Upload all of it as assets of a release called `bundle` in the private repository (see one_time_checklist.txt).
"""
import argparse
import getpass
import gzip
import io
import os
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

WEIGHTS = ["severity_model_bert", "radius_model_bert", "category_encoder.pkl"]


def find_openssl():
    for cand in (os.environ.get("OPENSSL"), shutil.which("openssl"), r"C:\Program Files\Git\usr\bin\openssl.exe"):
        if cand and subprocess.run([cand, "version"], capture_output=True).returncode == 0:
            return cand
    sys.exit("openssl was not found (it comes with Git for Windows: C:\\Program Files\\Git\\usr\\bin).")


def encrypt_file(openssl: str, src: Path, passphrase: str, dest: Path) -> None:
    r = subprocess.run([openssl, "enc", "-aes-256-cbc", "-pbkdf2", "-iter", "600000", "-pass", "stdin",
                        "-in", str(src), "-out", str(dest)], input=(passphrase + "\n").encode(), capture_output=True)
    if r.returncode != 0:
        sys.exit(f"openssl failed: {r.stderr.decode(errors='ignore')[:200]}")


def secret_files(compose: Path) -> dict:
    """{'firebase-key.json': <real file>, ...} from the bind mounts in docker-compose.yml."""
    found = {}
    for m in re.finditer(r"\./secrets/(\S+?\.json):/app/(firebase-key\.json|google-search-key\.json)", compose.read_text()):
        found[m.group(2)] = compose.parent / "secrets" / m.group(1)
    return found


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--root", default=str(Path(__file__).resolve().parents[2]))
    ap.add_argument("--ngrok-domain", default="")
    ap.add_argument("--ngrok-token", default="", help="otherwise asked at the terminal when a domain is given")
    ap.add_argument("--db", action="store_true", help="also dump the running local MySQL (docker container dtid_mysql)")
    ap.add_argument("--force", action="store_true")
    a = ap.parse_args()

    root, out = Path(a.root).resolve(), Path(a.out).resolve()
    backend = root / "Backend"
    if root == out or root in out.parents:
        sys.exit("--out must be outside the project folder (the bundle holds secrets).")
    if out.exists() and any(out.iterdir()) and not a.force:
        sys.exit(f"{out} is not empty. Use --force to replace the bundle.")

    problems = [str(backend / n) for n in WEIGHTS if not (backend / n).exists()]
    if not (backend / ".env.docker").is_file():
        problems.append(f"{backend / '.env.docker'} (the settings file the server needs)")
    keys = secret_files(backend / "docker-compose.yml")
    problems += [f"{p}" for p in keys.values() if not p.is_file()]
    if problems:
        print("Missing:\n  " + "\n  ".join(problems))
        return 1

    passphrase = os.environ.get("BUNDLE_PASSPHRASE", "")
    if not passphrase:
        passphrase = getpass.getpass("Passphrase for the bundle (keep it: it is needed in the GitHub secrets): ")
        if passphrase != getpass.getpass("Again: ") or len(passphrase) < 12:
            sys.exit("The passphrases differ, or are shorter than 12 characters.")
    token = a.ngrok_token or os.environ.get("NGROK_AUTHTOKEN", "")
    if a.ngrok_domain and not token:
        token = getpass.getpass("ngrok authtoken (kept in the encrypted bundle only): ")

    openssl = find_openssl()
    out.mkdir(parents=True, exist_ok=True)

    with tarfile.open(out / "weights.tar", "w") as t:
        for name in WEIGHTS:
            t.add(backend / name, arcname=name)

    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as t:
        t.add(backend / ".env.docker", arcname=".env.docker")
        if (backend / ".env.local").is_file():
            t.add(backend / ".env.local", arcname=".env.local")
        for arc, real in keys.items():
            t.add(real, arcname=arc)
        if a.ngrok_domain:
            extra = f"NGROK_DOMAIN={a.ngrok_domain}\nNGROK_AUTHTOKEN={token}\nCOMPOSE_PROFILES=tunnel\n".encode()
            info = tarfile.TarInfo("compose.extra.env")
            info.size = len(extra)
            t.addfile(info, io.BytesIO(extra))
    tmp = out / "env.tar.gz.tmp"
    tmp.write_bytes(buf.getvalue())
    encrypt_file(openssl, tmp, passphrase, out / "env.enc")
    tmp.unlink()

    if a.db:
        r = subprocess.run(["docker", "exec", "dtid_mysql", "sh", "-c",
                            'mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" --single-transaction --routines dtid_db'],
                           capture_output=True)
        if r.returncode != 0 or not r.stdout:
            sys.exit("The database dump failed (is the local dtid_mysql container running?).")
        tmp = out / "dump.sql.gz.tmp"
        tmp.write_bytes(gzip.compress(r.stdout))
        encrypt_file(openssl, tmp, passphrase, out / "db_dump.sql.gz.enc")
        tmp.unlink()

    print(f"Bundle written to {out}:")
    for f in sorted(out.iterdir()):
        print(f"  {f.name:24s} {f.stat().st_size / 1_000_000:8.1f} MB")
    print("Keep the passphrase safe; it goes into the GitHub secret BUNDLE_PASSPHRASE.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
