"""What became of a ticket: read from the reply of 139 or of a page they copied, or asked from RailRadar (railradar.in) when
`RAILRADAR_KEY` is set. There is no official service for this. RailRadar gives 500 calls a month for nothing, so a ticket is asked only
when they tap for it, and never twice within ten minutes. A ticket number is in no log and in no key of the cache."""
from __future__ import annotations

import hashlib
import logging
import os
import re
from datetime import datetime, timezone
from typing import Optional

import httpx
from pydantic import BaseModel, Field

from ..common import cache
from ..common.http import client

logger = logging.getLogger(__name__)
URL = "https://api.railradar.in/v1"
A_MONTH, A_DAY_EACH, KEEP_S = 480, 6, 600       # calls a month for everybody (their limit is 500), a day for one person
PNR = re.compile(r"(?<!\d)(\d{3})[- ]?(\d{7})(?!\d)")


class Passenger(BaseModel):
    state: str                                  # confirmed | rac | waitlist | cancelled
    number: Optional[int] = None                # its place on the list
    berth: Optional[str] = None                 # "B2 34"


class PnrStatus(BaseModel):
    passengers: list[Passenger] = Field(default_factory=list)
    chart: Optional[bool] = None                # made already; None: not said

    @property
    def state(self) -> str:
        """The ticket as a whole: "partly" when only some of them have a place."""
        found = {p.state for p in self.passengers if p.state != "cancelled"}
        if not found:
            return "cancelled"
        if "waitlist" in found:
            return "waitlist" if found == {"waitlist"} else "partly"
        return "rac" if "rac" in found else "confirmed"

    def seats(self) -> str:
        return ", ".join(p.berth if p.berth and p.state != "waitlist" else {"waitlist": "WL", "rac": "RAC", "confirmed": "CNF"}[p.state]
                         + (f" {p.number}" if p.number else "") for p in self.passengers if p.state != "cancelled")[:80]


# ------------------------------------------------------------------------------------------- a copied reply

_STATE = re.compile(
    r"\b(?P<wl>(?:GN|RL|PQ|TQ|CK|RS|RQ|RAC|LD|PT)?\s?W\s?/?\s?L|wait\s?(?:ing\s)?list(?:ed)?|waiting)\b(?:[\s/#:-]*(?:no\.?\s*)?(?P<n>\d{1,4})\b)?"
    r"|\b(?P<rac>RAC)\b(?:[\s/#:-]*(?P<m>\d{1,4})\b)?"
    r"|\b(?P<cnf>CNF|confirmed|confirm)\b(?:[\s/,:-]*(?P<coach>[A-Z]{1,2}\d{1,2})[\s/,:-]*(?P<seat>\d{1,3})\b)?"
    r"|\b(?P<can>CAN(?:/MOD)?|cancelled|canceled)\b", re.I)
_WHO = re.compile(r"\b(?:passenger|pass|psgr|p)\s*[.:#-]?\s*(\d{1,2})\b(?!\s*/)", re.I)
_CHART = re.compile(r"chart(?:ing)?(?:\s+status)?[\s:-]*(?:is\s+)?(?P<no>not\s+|un)?(?:yet\s+)?(?:prepared|made|done)", re.I)


def _passenger(m: re.Match) -> Passenger:
    if m["wl"]:
        return Passenger(state="waitlist", number=int(m["n"]) if m["n"] else None)
    if m["rac"]:
        return Passenger(state="rac", number=int(m["m"]) if m["m"] else None)
    if m["cnf"]:
        return Passenger(state="confirmed", berth=f"{m['coach'].upper()} {m['seat']}" if m["coach"] else None)
    return Passenger(state="cancelled")


def read_reply(text: str) -> Optional[PnrStatus]:
    """The state in a message of 139 or a copied page; of each passenger the last one said, for the first is how it was booked.
    None when it says nothing about a ticket."""
    text = (text or "")[:4000]
    chart = _CHART.search(text)
    said = _CHART.sub(" ", text)
    marks = [m for m in _WHO.finditer(said)]
    parts = [said[a.end():b.start() if b else len(said)] for a, b in zip(marks, [*marks[1:], None])] if marks else [said]
    found = []
    for part in parts:
        states = list(_STATE.finditer(part))
        if states:
            found.append(_passenger(states[-1]))
    if not found:
        return None
    return PnrStatus(passengers=found[:6], chart=None if chart is None else not chart["no"])


def pnr_in(text: Optional[str]) -> Optional[str]:
    m = PNR.search(text or "")
    return m[1] + m[2] if m else None


# ------------------------------------------------------------------------------------------------ RailRadar

class Busy(Exception):
    """It cannot be asked now; the text says why."""


def can_ask() -> bool:
    return bool(os.getenv("RAILRADAR_KEY", "").strip())


def _of(d: dict) -> PnrStatus:
    out = []
    for p in d.get("passengers") or []:
        now = f"{p.get('currentStatus') or ''}"
        state = ("cancelled" if p.get("isCancelled") else "waitlist" if p.get("isWaitlisted") else "rac" if p.get("isRAC")
                 else "confirmed" if p.get("isConfirmed") else None)
        read = read_reply(now)
        if state is None and read is None:
            continue
        number = read.passengers[0].number if read else None
        berth = f"{p['coach']} {p['berthNumber']}" if p.get("coach") and p.get("berthNumber") else None
        out.append(Passenger(state=state or read.passengers[0].state, number=number, berth=berth))
    if not out:
        raise Busy("The railway's answer was not clear. Try again in a while")
    return PnrStatus(passengers=out, chart=(d.get("charting") or {}).get("isPrepared"))


async def ask(uid: str, pnr: str) -> PnrStatus:
    """RailRadar's answer about a ticket. Raises Busy."""
    key = os.getenv("RAILRADAR_KEY", "").strip()
    if not key:
        raise Busy("Saarthi cannot look this up yet")
    kept = cache.key("intel:rail:pnr", hashlib.sha256(f"{key}{pnr}".encode()).hexdigest()[:32])
    if (known := await cache.get_json(kept)) is not None:
        return PnrStatus(**known)
    now = datetime.now(timezone.utc)
    if await cache.incr_window(f"intel:rail:one:{uid}:{now:%Y%m%d}", 86400) > A_DAY_EACH:
        raise Busy("Checked often enough for today. SMS to 139 still works")
    if await cache.incr_window(f"intel:rail:month:{now:%Y%m}", 32 * 86400) > A_MONTH:
        raise Busy("No free checks are left this month. SMS to 139 still works")
    try:
        r = await client().get(f"{URL}/pnr/{pnr}", headers={"Authorization": f"Bearer {key}"}, timeout=httpx.Timeout(12.0, connect=5.0))
        body = r.json()
    except Exception as exc:  # noqa: BLE001
        logger.warning("railradar: %s", type(exc).__name__)     # the address holds the number: never the message itself
        raise Busy("The railway does not answer now. SMS to 139 still works") from None
    if r.status_code != 200 or not body.get("success"):
        logger.warning("railradar: %s %s", r.status_code, (body.get("error") or {}).get("code"))
        raise Busy("This ticket was not found" if r.status_code == 404 else "The railway does not answer now. SMS to 139 still works")
    out = _of(body.get("data") or {})
    await cache.set_json(kept, out.model_dump(), KEEP_S)
    return out
