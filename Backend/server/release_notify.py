"""Tells every phone with a push address that a new build of the app is out: `python -m server.release_notify`.

Run by `ops/deploy/publish_release.sh` right after a release is published. Sends once per build (a marker file
next to the manifest remembers the last build announced), so a re-run or a re-publish never repeats it. The push
opens the app's update page (`route: /update`); a phone already on the newest build ignores it.
"""
import asyncio
import json
import logging
import os
import sys
from pathlib import Path
from typing import List, Tuple

from fastapi.concurrency import run_in_threadpool
from sqlalchemy import select

from . import notifications
from .async_db import get_db_session
from .db import Tourist

logger = logging.getLogger(__name__)

RELEASES_DIR = Path(os.getenv("APP_RELEASES_DIR", "storage/app_releases"))
MARKER = "announced_build"


def message_for(latest: dict) -> Tuple[str, str]:
    """The notification's title and body: the version, and the first note's headline."""
    name = str(latest.get("name") or "").strip()
    title = f"Saarthi {name} is ready" if name else "A new Saarthi is ready"
    notes = [str(n) for n in (latest.get("notes") or []) if str(n).split("::")[0].strip()]
    if notes:
        first = notes[0].split("::")[0].strip()
        more = len(notes) - 1
        body = f"{first}{f' and {more} more' if more > 0 else ''}. Tap to see what is new."
    else:
        body = "Tap to see what is new and update."
    return title, body


def _announced(folder: Path) -> int:
    try:
        return int((folder / MARKER).read_text(encoding="utf-8").strip())
    except (OSError, ValueError):
        return 0


async def _addresses() -> List[str]:
    async with get_db_session() as db:
        rows = (await db.execute(select(Tourist.fcm_token).where(Tourist.fcm_token.is_not(None)))).scalars().all()
    return sorted({r for r in rows if r})


async def main(folder: Path = RELEASES_DIR) -> int:
    try:
        latest = json.loads((folder / "manifest.json").read_text(encoding="utf-8"))["latest"]
        build = int(latest["build"])
    except (OSError, ValueError, KeyError, TypeError) as e:
        print(f"release_notify: no release to announce ({e})")
        return 0
    if _announced(folder) >= build:
        print(f"release_notify: build {build} was already announced")
        return 0
    if not notifications.FCM_ENABLED:
        print("release_notify: push is not set up on this server; nothing sent")
        return 0
    title, body = message_for(latest)
    data = {"type": "app_update", "route": "/update", "build": build}
    sent = 0
    addresses = await _addresses()
    for address in addresses:
        ok = await run_in_threadpool(
            notifications.send_push_notification, address, title, body, data, "saarthi_general", "app-update"
        )
        sent += 1 if ok else 0
    (folder / MARKER).write_text(str(build), encoding="utf-8")
    print(f"release_notify: build {build} announced to {sent} of {len(addresses)} phones")
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
