"""Who sees the developer section of the app: the accounts named in the server setting DEV_ACCOUNTS, with commas between them.
An account is named by its mobile number as typed at sign-in, or by its id. No number stands in the code or leaves the server."""
import os
import re
from functools import lru_cache
from typing import Optional

from fastapi import Depends, HTTPException

from .db import Tourist
from .routers.auth import get_current_user, get_mobile_hash


@lru_cache(maxsize=4)
def _named(setting: str) -> frozenset[str]:
    """The ids that are named, and the hashes under which the numbers are stored."""
    out = set()
    for one in filter(None, (x.strip() for x in setting.split(","))):
        out.add(one)
        digits = re.sub(r"[\s()+-]", "", one)
        if re.fullmatch(r"(?:0|91)?[6-9]\d{9}", digits):
            out.add(get_mobile_hash("+91" + digits[-10:]))
        elif one.startswith("+") and re.fullmatch(r"[1-9]\d{7,14}", digits):
            out.add(get_mobile_hash("+" + digits))
    return frozenset(out)


def allowed(user: Tourist, *, setting: Optional[str] = None) -> bool:
    named = _named(setting if setting is not None else os.getenv("DEV_ACCOUNTS", ""))
    return user.id in named or user.mobile_hash in named


async def require_dev(user: Tourist = Depends(get_current_user)) -> Tourist:
    """For everybody else there is nothing at this address."""
    if not allowed(user):
        raise HTTPException(404, "Not Found")
    return user
