"""What is not finished yet is in the running server and in the app already, behind a switch: only the developer's accounts have it
until it is switched on for everyone (Settings > Developer > Switches).

A switch is declared here and appears in that list by itself; the table keeps only what was chosen there. In a request `begin(user)`
says once who asks, from then on `on("name")` knows it anywhere below. The app asks `/v2/me/flags` for the names that are on and
hides the rest (`DevSwitch`). Once a thing has proved itself for everyone, its switch goes, and with it the older way."""
from __future__ import annotations

import logging
import time
from contextvars import ContextVar
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Callable, Literal, Optional

logger = logging.getLogger(__name__)
Who = Literal["nobody", "developers", "everyone"]
LOOK_S = 30                                             # another process hears of a change after so many seconds


@dataclass(frozen=True)
class Switch:
    name: str
    title: str
    about: str                                          # what is different for those who have it
    usual: Who = "developers"
    lacks: Callable[[], Optional[str]] = lambda: None   # what is still missing before it can do anything


def _no_pack(job: str) -> Callable[[], Optional[str]]:
    def lacks() -> Optional[str]:
        from .intel.small import shelf
        return None if shelf.has_own(job) else "The model is not on the server yet"
    return lacks


ALL: dict[str, Switch] = {s.name: s for s in (
    Switch("own_reader", "Our own Reader", "A model taught for Saarthi understands the message, and what it leans on from the one before. "
           "Without it the older model does, and asks Google more often.", lacks=_no_pack("reader")),
    Switch("own_checker", "Our own Checker", "A model taught for Saarthi looks for prices, times and days in an answer that its facts do not "
           "support. Without it a ready-made one does.", lacks=_no_pack("checker")),
    Switch("own_news", "Our own news judge", "For everyone: a model taught for Saarthi reads the local news first, and only what it is not sure about goes to "
           "Google. For developers: it only reads along, and the worker's log says how often both agree.", lacks=_no_pack("news")),
    Switch("understanding", "Saarthi understands your day", "The phone tells Saarthi where it was and how it moved; from that, the plan and what "
           "you say it knows where you are, what is done and what comes next. The same on every screen."),
    Switch("taste", "What Saarthi thinks you like", "What you add to a trip, visit or dismiss teaches Saarthi your taste; places, plans and "
           "answers follow it. The page about it shows each of these and lets you change them.", usual="everyone"),
    Switch("offers", "Tours and cars from the web", "Under a ready plan stand the tours and day cars sold there, with price, date, number and link, read "
           "from the web by a small model. Look at some under Developer > Trip plans before everyone sees them."),
)}

_chosen: dict[str, tuple[Who, datetime]] = {}
_read_at: Optional[float] = None
_developer: ContextVar[bool] = ContextVar("developer", default=False)


async def look() -> None:
    """What was chosen, read again when that is a while ago. While the database is away the last known counts."""
    global _chosen, _read_at
    if _read_at is not None and time.monotonic() - _read_at < LOOK_S:
        return
    _read_at = time.monotonic()
    try:
        from sqlalchemy import select

        from .intel import db                           # only here: the models are also used where there is no database (training/)
        from .intel.models import SwitchChoice
        async with db.session() as s:
            _chosen = {c.name: (c.who, c.at) for c in (await s.execute(select(SwitchChoice))).scalars()}
    except Exception as exc:  # noqa: BLE001
        logger.warning("switches: what was chosen cannot be read: %r", exc)


def who(name: str) -> Who:
    return _chosen[name][0] if name in _chosen else ALL[name].usual


def as_developer(yes: bool = True) -> None:
    """From here on it is a developer who asks; the answers test does."""
    _developer.set(yes)


async def begin(user) -> None:
    from .dev_access import allowed
    await look()
    as_developer(allowed(user))


def on(name: str) -> bool:
    """Whether the one who asks has it."""
    has = who(name)
    return has == "everyone" or has == "developers" and _developer.get()


async def choose(name: str, has: Who) -> None:
    from sqlalchemy.dialects.postgresql import insert

    from .intel import db
    from .intel.models import SwitchChoice
    global _read_at
    row = {"who": has, "at": datetime.now(timezone.utc)}
    async with db.session() as s:
        await s.execute(insert(SwitchChoice).values(name=name, **row).on_conflict_do_update(index_elements=["name"], set_=row))
        await s.commit()
    logger.info("switches: %s is for %s", name, has)
    _read_at = None
    await look()


async def overview() -> list[dict]:
    await look()
    return [{"name": s.name, "title": s.title, "about": s.about, "who": who(s.name), "usual": s.usual, "lacks": s.lacks(),
             "changed_at": _chosen[s.name][1].isoformat() if s.name in _chosen else None} for s in ALL.values()]
