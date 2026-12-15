#!/usr/bin/env python3
"""Builds the clean, history-free copy of the project that goes to the new GitHub repository.

    python ops/export_clean_repo.py <target-dir> [--force]

What it does
  1. Takes every file git knows about or would add (tracked + untracked, minus .gitignore).
  2. Drops secrets, data, logs, model weights and anything over MAX_MB (DENY below). Those are
     fetched at deploy time from the secret store / the storage bucket, never from git.
  3. Scans what is left for key-shaped strings and for private keys. Any hit stops the export:
     the target is only left in place when the scan is clean.
  4. Writes the files to <target-dir>, runs `git init` and makes one commit with a neutral author.

It never prints a secret, only the file and the kind of match. It never pushes.
"""
from __future__ import annotations

import fnmatch
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAX_MB = 50  # GitHub refuses single files over 100 MB; anything this big is data, not source.

# Matched against the repo-relative path with forward slashes. A pattern with no slash matches
# the file name anywhere.
DENY = [
    # secrets and local configuration
    ".env", ".env.*", "*.env", "*.denv", "secrets.json", "local.properties", "key.properties",
    "*.jks", "*.keystore", "Backend/secrets/*", "**/google-services.json", "**/GoogleService-Info.plist",
    "Backend/.env.local", "authority-dashboard/.env*",
    # data, dumps, logs
    "*.sql", "*.log", "*-log.txt", "Backend/storage/*", "Backend/data/*", "Backend/logs/*",
    "Backend/celerybeat-schedule", "authority-dashboard/dtid-local_all_contents*", ".playwright-mcp/*",
    "all_files.txt",
    # model weights and caches: stored in the storage bucket
    "*.pt", "*.pth", "*.gguf", "*.safetensors", "Backend/.torch_cache/*", "*.pkl",
    # build output and tool caches
    "__pycache__/*", "*.pyc", "*/__pycache__/*", "build/*", "*/build/*", ".dart_tool/*", "node_modules/*",
    # no README anywhere (the repository front page stays empty), no scratch folders
    "README*", "**/README*", ".superpowers/*",
    # one-off dev helpers that carry real keys
    "Backend/tourist_safety_chatbot/setup_bot.py",
]
# Kept even though a DENY pattern matches (the example files hold names, not values).
KEEP = [".env.example", "Backend/build/contracts/*", "Backend/db/dtid_schema.sql"]

# Files that legitimately carry a placeholder where a key goes: the key is swapped for the
# placeholder in the exported copy (the source working tree is untouched).
REDACT = ["Frontend/tourist_safety/ios/Runner/*", "authority-dashboard/.env.example"]
PLACEHOLDER = "REPLACE_WITH_KEY"

# (name, pattern). Dev-only defaults (root123 and friends) are reported as a note, not a failure.
SECRET_PATTERNS = [
    ("google api key", re.compile(r"AIza[0-9A-Za-z_\-]{30,}")),
    ("google oauth-style key", re.compile(r"\bAQ\.[0-9A-Za-z_\-]{30,}")),
    ("newsdata key", re.compile(r"\bpub_[0-9a-f]{20,}")),
    ("private key block", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("provider token", re.compile(r"\b(gsk_[0-9A-Za-z]{20,}|hf_[0-9A-Za-z]{20,}|ghp_[0-9A-Za-z]{20,}|github_pat_[0-9A-Za-z_]{20,}|sk-[0-9A-Za-z\-]{20,})")),
    ("aws access key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("twilio sid/token", re.compile(r"\b(AC|SK)[0-9a-f]{32}\b")),
    ("ethereum private key", re.compile(r"(?i)(private_key|eth_private_key)\s*[=:]\s*[\"']?0x[0-9a-f]{64}")),
    ("long hex assigned to a secret name", re.compile(r"(?i)(secret|token|api_?key|pepper|master_?key|jwt)[\w]*\s*[=:]\s*[\"']?[0-9a-f]{32,}\b")),
]
DEV_DEFAULTS = re.compile(r"root123|dtid_pass123|postgres:postgres")
SKIP_SCAN_EXT = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".ico", ".mp4", ".ttf", ".otf", ".woff", ".woff2",
                 ".bin", ".so", ".jar", ".apk", ".aab", ".zip", ".db", ".onnx", ".tflite", ".task"}


def rmtree(path: Path) -> None:
    """shutil.rmtree that also removes read-only files (git objects on Windows)."""
    import stat

    def clear(func, p, _exc):
        os.chmod(p, stat.S_IWRITE)
        func(p)

    shutil.rmtree(path, onexc=clear)


def rel_match(rel: str, pattern: str) -> bool:
    if "/" not in pattern:
        return fnmatch.fnmatch(Path(rel).name, pattern)
    if pattern.startswith("**/"):
        return fnmatch.fnmatch(rel, pattern) or fnmatch.fnmatch(rel, pattern[3:])
    return fnmatch.fnmatch(rel, pattern)


def denied(rel: str) -> bool:
    if any(rel_match(rel, p) for p in KEEP):
        return False
    return any(rel_match(rel, p) for p in DENY)


def listed_files() -> list[str]:
    out = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "-z"], cwd=ROOT,
                         capture_output=True, check=True).stdout.decode("utf-8")
    return sorted({f for f in out.split("\0") if f})



ENV_FILES = ["Backend/server/.env", "Backend/.env.docker", "Backend/.env.local", "Frontend/tourist_safety/.env",
             "authority-dashboard/.env", "authority-dashboard/.env.local", "Backend/tourist_safety_chatbot/.denv"]
PUBLIC_ON_PURPOSE = re.compile(r"CONTRACT_ADDRESS|_HOST$|ENGINE_ID$")  # test-chain addresses, hostnames, search engine ids
DEV_PASSWORDS = {"root123", "dtid_pass123", "postgres"}  # local development defaults, replaced in production


def _looks_secret(v: str) -> bool:
    if len(v) < 16 or re.match(r"^(https?|redis|mysql|postgres|jdbc|ws)", v, re.I):
        return False
    return bool(re.search(r"[A-Za-z]", v)) and bool(re.search(r"\d", v))


def real_values() -> dict[str, str]:
    """Secret-looking values from the real local env files (value -> variable name). Never printed."""
    import json
    found: dict[str, str] = {}
    for f in ENV_FILES:
        p = ROOT / f
        if not p.exists():
            continue
        text = p.read_text(encoding="utf-8", errors="ignore")
        for line in text.splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            v = v.strip().strip("\"'")
            if _looks_secret(v) and not PUBLIC_ON_PURPOSE.search(k):
                found[v] = k
        for m in re.finditer(r"://([^/\s:@]+):([^/\s@]{4,})@", text):
            if m.group(2) not in DEV_PASSWORDS:
                found[m.group(2)] = "url password"
    sj = ROOT / "Frontend/tourist_safety/secrets.json"
    if sj.exists():
        try:
            for k, v in json.loads(sj.read_text(encoding="utf-8")).items():
                if _looks_secret(str(v)):
                    found[str(v)] = f"secrets.json:{k}"
        except ValueError:
            pass
    return found


def redactable(rel: str) -> bool:
    return any(rel_match(rel, p) for p in REDACT)


def scan(path: Path) -> list[str]:
    if path.suffix.lower() in SKIP_SCAN_EXT:
        return []
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except OSError:
        return []
    return [name for name, pat in SECRET_PATTERNS if pat.search(text)]


def main() -> int:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    force = "--force" in sys.argv
    if len(args) != 1:
        print(__doc__)
        return 2
    target = Path(args[0]).resolve()
    if ROOT in target.parents or target == ROOT:
        print("The target must be outside the project folder.")
        return 2
    if target.exists() and any(target.iterdir()):
        if not force:
            print(f"{target} is not empty. Use --force to replace it.")
            return 2
        rmtree(target)
    target.mkdir(parents=True, exist_ok=True)

    kept: list[str] = []
    dropped: dict[str, int] = {}
    for rel in listed_files():
        src = ROOT / rel
        if not src.is_file():
            continue
        if denied(rel):
            dropped["deny list"] = dropped.get("deny list", 0) + 1
            continue
        if src.stat().st_size > MAX_MB * 1_000_000:
            dropped[f"over {MAX_MB} MB"] = dropped.get(f"over {MAX_MB} MB", 0) + 1
            print(f"  too large, left out: {rel}")
            continue
        kept.append(rel)

    findings: list[tuple[str, list[str]]] = []
    notes = 0
    for rel in kept:
        hits = [] if redactable(rel) else scan(ROOT / rel)
        if hits:
            findings.append((rel, hits))
        elif DEV_DEFAULTS.search((ROOT / rel).read_text(encoding="utf-8", errors="ignore")) if (ROOT / rel).suffix.lower() not in SKIP_SCAN_EXT else False:
            notes += 1
    if findings:
        print(f"\nSTOPPED: {len(findings)} file(s) still look like they hold secrets:")
        for rel, hits in findings:
            print(f"  {rel}: {', '.join(hits)}")
        print("Nothing was written. Fix these (read the value from the environment) or add them to DENY.")
        rmtree(target)
        return 1

    for rel in kept:
        dst = target / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / rel, dst)
        if redactable(rel):
            text = dst.read_text(encoding="utf-8", errors="ignore")
            for _, pat in SECRET_PATTERNS:
                text = pat.sub(PLACEHOLDER, text)
            dst.write_text(text, encoding="utf-8")

    # Windows checkouts hold CRLF; the server is Linux and a shell script with CRLF does not run. Text becomes LF.
    for f in target.rglob("*"):
        if not f.is_file() or ".git" in f.parts or f.suffix.lower() in {".bat", ".cmd"}:
            continue
        raw = f.read_bytes()
        if b"\r\n" in raw and b"\0" not in raw[:8000]:
            f.write_bytes(raw.replace(b"\r\n", b"\n"))

    values = real_values()
    leaks = []
    for f in target.rglob("*"):
        if not f.is_file() or f.suffix.lower() in SKIP_SCAN_EXT:
            continue
        text = f.read_text(encoding="utf-8", errors="ignore")
        leaks += [(f.relative_to(target).as_posix(), name) for v, name in values.items() if v in text]
    if leaks:
        print(f"\nSTOPPED: {len(leaks)} real secret value(s) found in the export (by name only):")
        for rel, name in leaks:
            print(f"  {name} in {rel}")
        rmtree(target)
        return 1
    print(f"Checked {len(values)} real secret values against every exported file: none found.")

    # The commit is the owner's: git's own identity on this machine (user.name / user.email). An invented name is
    # never used: GitHub links "<name>@users.noreply.github.com" to whichever real account has that name.
    who = {k: subprocess.run(["git", "config", "--get", k], capture_output=True, text=True).stdout.strip()
           for k in ("user.name", "user.email")}
    if not all(who.values()):
        print("\nSTOPPED: set your git identity first, e.g. git config --global user.name \"Your Name\" and")
        print("         git config --global user.email \"<id>+<username>@users.noreply.github.com\" (GitHub > Settings > Emails).")
        rmtree(target)
        return 1
    env = {**os.environ, "GIT_AUTHOR_NAME": who["user.name"], "GIT_AUTHOR_EMAIL": who["user.email"],
           "GIT_COMMITTER_NAME": who["user.name"], "GIT_COMMITTER_EMAIL": who["user.email"]}
    run = lambda *a: subprocess.run(a, cwd=target, env=env, check=True, capture_output=True)
    run("git", "init", "-b", "main")
    run("git", "config", "core.autocrlf", "false")
    run("git", "add", "-A")
    # Windows does not record the executable bit; the server runs these scripts directly.
    scripts = [l for l in subprocess.run(["git", "ls-files", "*.sh"], cwd=target, capture_output=True, text=True).stdout.splitlines() if l]
    if scripts:
        run("git", "update-index", "--chmod=+x", *scripts)
    run("git", "commit", "-m", "Initial import")
    size = sum(f.stat().st_size for f in target.rglob("*") if f.is_file() and ".git" not in f.parts)
    print(f"\nClean export written to {target}")
    print(f"  {len(kept)} files, {size / 1_000_000:.1f} MB, 1 commit; left out: {dict(dropped)}")
    if notes:
        print(f"  note: {notes} file(s) mention the local development passwords (root123 and similar);")
        print("        production uses strong ones from the secret store.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
