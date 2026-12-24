"""Whom a risk concerns, beside who hears of it (design 13).

A story says itself whom it concerns: women on a road without lamps, riders on a stretch full of holes, foreigners at a ticket
counter. That is shown to everybody in the same words. For the traveller it only decides how loudly it is told: something that
concerns others stays on the map and in the inbox, and nothing is ever hidden or explained with who they are. What is known about
them is what they wrote into their profile; it is read when an alert is about to go out and kept nowhere else.
"""
from __future__ import annotations

import binascii
import json
import logging
import os
from datetime import datetime
from typing import Iterable, Optional
from zoneinfo import ZoneInfo

from .worth import CRIME

logger = logging.getLogger(__name__)
IST = ZoneInfo("Asia/Kolkata")
PEOPLE = {"women", "foreigners"}                # what a profile can answer; the rest (alone, on two wheels) nobody has told us
MORE, LESS = 1.25, 0.5
DARK_FROM, DARK_TO = 19, 6


def about(profile: dict) -> dict[str, bool]:
    """Which of PEOPLE they are, as far as their profile says so."""
    out = {}
    if (g := str(profile.get("gender") or "").strip().lower()) in ("male", "female"):
        out["women"] = g == "female"
    if (n := str(profile.get("nationality") or "").strip().lower()) and n not in ("other", "not specified", "unknown"):
        out["foreigners"] = n not in ("indian", "india")
    return out


def factor(who: Optional[Iterable[str]], me: dict[str, bool]) -> float:
    """How much more or less it matters to them. What is not known about them changes nothing."""
    named = PEOPLE & set(who or ())
    if any(me.get(x) for x in named):
        return MORE
    return LESS if named and all(me.get(x) is False for x in named) and not set(who or ()) - PEOPLE - {"night", "alone"} else 1.0


def is_dark(t: datetime) -> bool:
    h = t.astimezone(IST).hour
    return h >= DARK_FROM or h < DARK_TO


def only_after_dark(who: Optional[Iterable[str]], category: str) -> bool:
    """A street without lamps is a street like any other at noon. A road full of holes is bad by day as well."""
    tags = set(who or ())
    return "night" in tags and (category in CRIME or tags <= {"night", "alone"})


def profile_of(uid: str) -> dict:
    """An account's own profile (blocking: MySQL); empty when it cannot be read."""
    from ...crypto_utils import decrypt_json, unwrap_dek
    from ...db import SessionLocal, Tourist
    try:
        with SessionLocal() as s:
            row = s.query(Tourist.encrypted_profile, Tourist.profile_dek_wrapped).filter(Tourist.id == uid).first()
        if row is None:
            return {}
        dek = unwrap_dek(json.loads(row[1]), binascii.unhexlify(os.environ["MASTER_KEY"]))
        return decrypt_json(json.loads(row[0]), dek)
    except Exception as exc:  # noqa: BLE001
        logger.info("whom: a profile could not be read (%s)", type(exc).__name__)
        return {}


def of_account(uid: str) -> dict[str, bool]:
    """about() of an account's own profile (blocking: MySQL)."""
    return about(profile_of(uid))
