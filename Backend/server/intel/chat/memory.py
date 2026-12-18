"""What Saarthi remembers about a traveller: a few short preferences they stated (diet, pace, budget, interests,
mobility, language, travelling with). Shown in "What Saarthi knows about me", where each item can be changed or
deleted. Nothing is inferred silently: an item is kept only when the traveller said it."""
from __future__ import annotations

import re
from typing import Optional

from sqlalchemy import delete, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..models import UserMemory

KEYS = {
    "diet": "Food", "pace": "Pace", "budget": "Budget", "interests": "Interests", "mobility": "Getting around",
    "language": "Language", "travelling_with": "Travelling with", "avoid": "Avoids", "health_note": "Health note",
    "other": "Other",
}
MAX_ITEMS = 20


def clean_key(key: str) -> str:
    k = re.sub(r"[^a-z_]", "_", (key or "").strip().lower())[:40].strip("_")
    return k if k in KEYS else "other"


async def items(s: AsyncSession, user_id: str) -> list[dict]:
    rows = (await s.execute(select(UserMemory).where(UserMemory.user_id == user_id)
                            .order_by(UserMemory.key))).scalars().all()
    return [{"key": r.key, "label": KEYS.get(r.key, r.key.replace("_", " ").title()), "value": r.value,
             "source": r.source, "updated_at": r.updated_at.isoformat() if r.updated_at else None} for r in rows]


async def put(s: AsyncSession, user_id: str, key: str, value: str, source: str = "chat") -> Optional[dict]:
    key, value = clean_key(key), (value or "").strip()[:300]
    if not value:
        return None
    count = len(await items(s, user_id))
    if count >= MAX_ITEMS and key == "other":
        return None
    await s.execute(insert(UserMemory).values(user_id=user_id, key=key, value=value, source=source)
                    .on_conflict_do_update(constraint="uq_user_memory",
                                           set_={"value": value, "source": source}))
    await s.commit()
    return {"key": key, "label": KEYS.get(key), "value": value}


async def forget(s: AsyncSession, user_id: str, key: Optional[str] = None) -> int:
    q = delete(UserMemory).where(UserMemory.user_id == user_id)
    if key:
        q = q.where(UserMemory.key == clean_key(key))
    n = (await s.execute(q)).rowcount or 0
    await s.commit()
    return n


def prompt_line(mem: list[dict]) -> str:
    return "; ".join(f"{m['label']}: {m['value']}" for m in mem)[:600]
