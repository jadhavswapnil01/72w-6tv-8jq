"""Who may sit at the authority desk (the dashboard).

On the owner's own computer (ENVIRONMENT=development) the dashboard signs itself in, as before. Everywhere else the
person must give DESK_PASSWORD from the server settings. Without that setting the desk is closed: it runs itself
(server/desk.py), so nobody needs to be able to get in.

The password opens one account of the desk's own. Accounts registered earlier are not used: anyone could have made them.
"""
import hmac
import os
import time
from typing import Optional

from sqlalchemy import select

from .db import Authority, AuthorityRole, AuthorityStatus

MIN_LENGTH = 12
ADDRESS = "0x" + "0" * 36 + "de5c"  # not a wallet, only the desk's name in the access log
CLAIM = {"desk": 2}  # in every desk token since the desk has a password; older ones no longer count


def is_development(env: Optional[str] = None) -> bool:
    return (env if env is not None else os.getenv("ENVIRONMENT", "production")).strip().lower() == "development"


def allowed(given: Optional[str], *, env: Optional[str] = None, setting: Optional[str] = None) -> bool:
    if is_development(env):
        return True
    secret = (setting if setting is not None else os.getenv("DESK_PASSWORD", "")).strip()
    if len(secret) < MIN_LENGTH or not given:
        return False
    return hmac.compare_digest(given.strip().encode(), secret.encode())


async def account(db) -> Optional[Authority]:
    """The desk account to sign in as. Development keeps using the first one in the database."""
    if is_development():
        first = (await db.execute(select(Authority))).scalars().first()
        if first is not None:
            return first
    row = await db.get(Authority, ADDRESS)
    if row is None:
        row = Authority(eth_address=ADDRESS, name="Saarthi desk", role=AuthorityRole.ADMIN, status=AuthorityStatus.ACTIVE,
                        added_by="server", added_at=int(time.time() * 1000))
        db.add(row)
        await db.flush()
    return row
