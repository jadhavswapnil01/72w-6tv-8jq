"""What Saarthi remembers about a traveller: a few short preferences they stated (diet, pace, budget, interests,
mobility, language, travelling with). Shown in "What Saarthi knows about me", where each item can be changed or
deleted. Nothing is inferred silently: an item is kept only when the traveller said it, and its words are checked for that."""
from __future__ import annotations

import logging
import re
from typing import Literal, Optional

from pydantic import BaseModel, Field
from sqlalchemy import delete, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db as intel_db
from ..llm import LLMError
from ..llm.run import run_json
from ..models import UserMemory

logger = logging.getLogger(__name__)

KEYS = {
    "diet": "Food", "pace": "Pace", "budget": "Budget", "interests": "Interests", "mobility": "Getting around",
    "language": "Language", "travelling_with": "Travelling with", "avoid": "Avoids", "health_note": "Health note",
    "other": "Other",
}
MAX_CHARS = 300
ONE = ("pace", "budget", "language")        # of these only the newest holds; the others are lists that grow


def clean_key(key: str) -> str:
    k = re.sub(r"[^a-z_]", "_", (key or "").strip().lower())[:40].strip("_")
    return k if k in KEYS else "other"


async def items(s: AsyncSession, user_id: str) -> list[dict]:
    rows = (await s.execute(select(UserMemory).where(UserMemory.user_id == user_id)
                            .order_by(UserMemory.key))).scalars().all()
    return [{"key": r.key, "label": KEYS.get(r.key, r.key.replace("_", " ").title()), "value": r.value,
             "source": r.source, "updated_at": r.updated_at.isoformat() if r.updated_at else None} for r in rows]


def joined(old: str, new: str) -> str:
    """What was known and what is new, each thing once; when it gets too long the oldest goes."""
    def plain(x: str) -> str:
        return " ".join(re.findall(r"\w+", x.lower()))
    parts = [p.strip() for p in old.split(";") if p.strip()]
    for n in (p.strip() for p in new.split(";") if p.strip()):
        if any(plain(n) in plain(p) for p in parts):
            continue
        parts = [p for p in parts if plain(p) not in plain(n)] + [n]
    while len(parts) > 1 and len("; ".join(parts)) > MAX_CHARS:
        parts.pop(0)
    return "; ".join(parts)[:MAX_CHARS]


async def put(s: AsyncSession, user_id: str, key: str, value: str, source: str = "chat", instead: bool = True) -> Optional[dict]:
    """[instead]: in place of what was known; else it is added to that."""
    key, value = clean_key(key), (value or "").strip()[:MAX_CHARS]
    if not value:
        return None
    if not instead and key not in ONE:
        old = (await s.execute(select(UserMemory.value).where(UserMemory.user_id == user_id, UserMemory.key == key))).scalar_one_or_none()
        value = joined(old or "", value)
    await s.execute(insert(UserMemory).values(user_id=user_id, key=key, value=value, source=source)
                    .on_conflict_do_update(constraint="uq_user_memory",
                                           set_={"value": value, "source": source, "updated_at": func.now()}))
    await s.commit()
    return {"key": key, "label": KEYS.get(key), "value": value}


async def forget(s: AsyncSession, user_id: str, key: Optional[str] = None, what: str = "") -> int:
    """All of it, one kind, or of that kind only [what]."""
    if key and what.strip():
        old = (await s.execute(select(UserMemory.value).where(UserMemory.user_id == user_id, UserMemory.key == clean_key(key)))).scalar_one_or_none()
        parts = [p.strip() for p in (old or "").split(";") if p.strip()]
        rest = [p for p in parts if what.strip().lower() not in p.lower()]
        if rest and rest != parts:
            await put(s, user_id, key, "; ".join(rest))
            return len(parts) - len(rest)
        if not parts or rest == parts:
            return 0
    q = delete(UserMemory).where(UserMemory.user_id == user_id)
    if key:
        q = q.where(UserMemory.key == clean_key(key))
    n = (await s.execute(q)).rowcount or 0
    await s.commit()
    return n


# ------------------------------------------------------------------------------ what they tell about themselves in passing

_TELLS = re.compile(
    r"(?<!can )(?<!could )(?<!should )(?<!shall )(?<!may )(?<!do )(?<!did )\b(?:i|we)(?: am|'m| are|'re)? (?:(?:really|also|only|just|always|usually|mostly|strictly|a|an|pure|very) )*"
    r"(?:don'?t (?:eat|drink|like|want any|walk|speak|fly)|do not (?:eat|drink|like|walk|speak|fly)|can'?t (?:eat|walk|climb|stand|have|take)|"
    r"cannot (?:eat|walk|climb|stand)|never (?:eat|drink)|hate|love|like|prefer|enjoy|avoid|eat|speak|fast(?:ing)?|travel(?:l?ing)? (?:with|alone|solo)|"
    r"allergic|veg(?:etarian|an)?|non-?veg\w*|jain|diabetic|afraid|scared|pregnant|student|retired|photographer)\b|"
    r"\bmy (?:mother|father|mom|mum|dad|parents?|wife|husband|partner|son|daughter|kids?|child(?:ren)?|baby|grand\w+|friends?|family|budget|knees?|back)\b"
    r".{0,60}\b(?:is|are|can'?t|cannot|doesn'?t|don'?t|has|have|with|needs?|likes?|loves?|hates?|\d+)\b|"
    r"\b(?:mujhe|hum(?:e|ein|ko)?|main|mai|mera|meri|mere)\b.{0,60}\b(?:pasand|khaa?t[aeio]|khaa?ti|peet[aei]|allergy|shakahari|jain|saath)\b|"
    r"(?:मुझे|हमें|मैं|हम|मेर[ािे]|मला|आम्हाला|मी).{0,60}(?:पसंद|खात|पीत|एलर्जी|शाकाहारी|आवड|डर|साथ|सोबत)", re.I)


def tells(message: str) -> bool:
    """Whether a message may say something lasting about them: only then a model reads it for that."""
    return bool(_TELLS.search((message or "").replace("’", "'")))


class Told(BaseModel):
    key: Literal["diet", "pace", "budget", "interests", "mobility", "language", "travelling_with", "avoid", "health_note", "other"]
    value: str = Field(description="a few words, in English")
    words: str = Field(description="their own words that say it, copied from the message")
    instead: bool = Field(False, description="true when it corrects what was known before")


class ToldForm(BaseModel):
    told: list[Told] = Field(default_factory=list)


_LEARN = """A traveller wrote this to their travel companion app. Which lasting things does it say about themselves or the people they travel
with: what they eat, their pace and budget, what they like or avoid, how they get around, who is with them? At most three, and often there
are none. Not what they want right now, not where they are or go, not what they only ask about, nothing you conclude.

Known already: {known}
Their message: {message}"""


async def _paused(s: AsyncSession, user_id: str) -> bool:
    from ..me import keep
    return await keep.paused(s, user_id)


async def learn(user_id: str, message: str, known: list[dict]) -> None:
    """Keeps what a message tells about them, when the model that answered did not (in the background). A health note is only kept when they
    ask for it."""
    def plain(x: str) -> str:
        return "".join(re.findall(r"\w+", x.lower()))
    try:
        res = await run_json("chat_memory", _LEARN.format(known=prompt_line(known) or "nothing", message=message.strip()[:900]), ToldForm,
                             use_cache=False, deadline_s=40)
        told = [t for t in res.data.told[:3] if t.key != "health_note" and len(plain(t.words)) > 3 and plain(t.words) in plain(message)]
        if not told:
            return
        async with intel_db.session() as s:
            if await _paused(s, user_id):
                return
            for t in told:
                await put(s, user_id, t.key, t.value, instead=t.instead)
        logger.info("chat: %d thing(s) they told are kept", len(told))
    except LLMError as exc:
        logger.info("chat: nothing learned (%s)", str(exc)[:120])
    except Exception as exc:  # noqa: BLE001 - the answer is out already
        logger.warning("chat: what they told was not kept: %s", str(exc)[:200])


def prompt_line(mem: list[dict]) -> str:
    return ". ".join(f"{m['label']}: {m['value']}" for m in mem)[:900]
