#!/usr/bin/env python3
"""Publishes a release into a releases folder: copies the APK as saarthi-<build>.apk and writes manifest.json
(the format `Backend/server/routers/app_update.py` serves). The release it replaces moves to `history`.

    write_manifest.py --apk app-release.apk --name 2.1.0 --build 25 --notes notes.txt --min-build 0 --out-dir DIR

Refuses a build number that is not greater than the one already in DIR/manifest.json: an update must never go
backwards (Android would refuse to install it and the app would offer it forever).
"""
import argparse
import hashlib
import json
import secrets
import shutil
import sys
from pathlib import Path

MAX_HISTORY = 20


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", required=True)
    ap.add_argument("--name", required=True)
    ap.add_argument("--build", required=True, type=int)
    ap.add_argument("--notes", required=True, help="text file: one note per non-empty line")
    ap.add_argument("--min-build", type=int, default=None, help="keep the published one when omitted")
    ap.add_argument("--out-dir", required=True)
    a = ap.parse_args()

    out = Path(a.out_dir)
    manifest = out / "manifest.json"
    min_build = a.min_build if a.min_build is not None else 0
    history = []
    if manifest.exists():
        try:
            published = json.loads(manifest.read_text(encoding="utf-8"))
            prev = published.get("latest") or {}
            history = [h for h in (published.get("history") or []) if isinstance(h, dict)]
            if prev.get("build") is not None:
                history.insert(0, {"build": int(prev["build"]), "name": prev.get("name", ""), "notes": prev.get("notes") or []})
            current = int(published["latest"]["build"])
            if a.min_build is None:
                min_build = int(published.get("min_build") or 0)
        except (ValueError, KeyError, TypeError):
            current = 0
        if a.build <= current:
            print(f"build {a.build} is not newer than the published build {current}", file=sys.stderr)
            return 1

    apk = Path(a.apk)
    data = apk.read_bytes()
    name = f"saarthi-{a.build}.apk"
    out.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(apk, out / name)
    notes = [l.strip() for l in Path(a.notes).read_text(encoding="utf-8").splitlines() if l.strip()]
    manifest.write_text(json.dumps({
        "min_build": min_build,
        "latest": {"build": a.build, "name": a.name, "notes": notes, "sha256": hashlib.sha256(data).hexdigest(),
                   "size": len(data), "file": name, "token": secrets.token_urlsafe(32)},
        # Earlier releases' notes (newest first, no files): a phone several builds behind is told everything
        # it gains, while it still downloads only the latest build.
        "history": history[:MAX_HISTORY],
    }, indent=2), encoding="utf-8")
    print(f"published build {a.build} ({a.name}), {len(data)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
