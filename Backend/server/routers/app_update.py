"""App updates: `GET /app/version` tells an installed app whether a newer build exists, and
`GET /app/download/{token}` serves that build.

A release is published by the app-release workflow, which drops the signed APK and a `manifest.json`
into the releases folder (`ops/ci/write_manifest.py`):

    {"min_build": 22,
     "latest": {"build": 25, "name": "2.1.0", "notes": ["..."], "sha256": "...", "size": 123,
                "file": "saarthi-25.apk", "token": "<random>"}}

Both endpoints are public: an app whose login expired must still be able to update, and the version check
runs before sign-in. The download link carries an unguessable per-release token, and the APK only holds
keys restricted to this app, so the token keeps the file out of search engines and casual scans; it is not
a secret store. Nothing here reveals a file path.
"""
import json
import os
import secrets
from pathlib import Path
from typing import List, Optional

from fastapi import APIRouter, HTTPException, Query
from fastapi.responses import FileResponse
from pydantic import BaseModel

router = APIRouter(prefix="/app", tags=["App updates"])

RELEASES_DIR = Path(os.getenv("APP_RELEASES_DIR", "storage/app_releases"))
APK_MIME = "application/vnd.android.package-archive"


class ReleaseNotes(BaseModel):
    build: int
    name: str
    notes: List[str] = []


class VersionInfo(BaseModel):
    update_available: bool
    required: bool
    min_build: int = 0
    latest_build: Optional[int] = None
    latest_name: Optional[str] = None
    notes: List[str] = []
    size: Optional[int] = None
    sha256: Optional[str] = None
    url: Optional[str] = None  # a path on this server, `/app/download/<token>`
    # Every release newer than the asking build, newest first (the latest included): what the user gains.
    releases: List[ReleaseNotes] = []
    # The latest release and the few before it, whatever the asking build: "what came in this version" on the
    # update page when there is nothing newer.
    recent: List[ReleaseNotes] = []


def _manifest() -> Optional[dict]:
    try:
        data = json.loads((RELEASES_DIR / "manifest.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    latest = data.get("latest") if isinstance(data, dict) else None
    needed = ("build", "name", "sha256", "size", "file", "token")
    if not isinstance(latest, dict) or any(k not in latest for k in needed):
        return None
    return data


@router.get("/version", response_model=VersionInfo)
def app_version(platform: str = Query("android"), build: int = Query(0, ge=0)) -> VersionInfo:
    """What the app that reports `build` should do. Unknown platforms and an empty releases folder mean
    "nothing to offer", never an error: the app checks this on every start."""
    data = _manifest() if platform == "android" else None
    if data is None:
        return VersionInfo(update_available=False, required=False)
    latest = data["latest"]
    min_build = int(data.get("min_build") or 0)
    return VersionInfo(
        update_available=build < int(latest["build"]),
        required=0 < build < min_build,
        min_build=min_build,
        latest_build=int(latest["build"]),
        latest_name=str(latest["name"]),
        notes=[str(n) for n in (latest.get("notes") or [])],
        size=int(latest["size"]),
        sha256=str(latest["sha256"]),
        url=f"/app/download/{latest['token']}",
        releases=_releases_since(data, build),
        recent=_recent(data),
    )


def _recent(data: dict, count: int = 5) -> List[ReleaseNotes]:
    out = []
    for r in [data["latest"], *(data.get("history") or [])][:count]:
        try:
            out.append(ReleaseNotes(build=int(r["build"]), name=str(r.get("name") or ""),
                                    notes=[str(n) for n in (r.get("notes") or [])]))
        except (KeyError, TypeError, ValueError):
            continue
    return out


def _releases_since(data: dict, build: int) -> List[ReleaseNotes]:
    latest = data["latest"]
    out = [ReleaseNotes(build=int(latest["build"]), name=str(latest["name"]),
                        notes=[str(n) for n in (latest.get("notes") or [])])]
    for h in data.get("history") or []:
        try:
            b = int(h["build"])
        except (KeyError, TypeError, ValueError):
            continue
        if b > build:
            out.append(ReleaseNotes(build=b, name=str(h.get("name") or ""), notes=[str(n) for n in (h.get("notes") or [])]))
    return out if build < int(latest["build"]) else []


@router.get("/download/{token}")
def download(token: str) -> FileResponse:
    data = _manifest()
    if data is None or not secrets.compare_digest(token, str(data["latest"]["token"])):
        raise HTTPException(404, "Not found")
    root = RELEASES_DIR.resolve()
    apk = (root / str(data["latest"]["file"])).resolve()
    if apk.parent != root or not apk.is_file():  # a manifest can never point outside the folder
        raise HTTPException(404, "Not found")
    return FileResponse(apk, media_type=APK_MIME, filename=f"saarthi-{data['latest']['build']}.apk")
