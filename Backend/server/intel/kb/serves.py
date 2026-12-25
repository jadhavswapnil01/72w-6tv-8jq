"""What people go to a place for, in the words of taste.py: "history" and "views" for a hill fort.

At once from its kind, its name and its first sentences. When a guide is written, a small model judges the sights of the town in one go
(`judge`), because much of it stands in no text: nobody writes that people come to the Gateway of India for a photo."""
from __future__ import annotations

import json
import logging
import re
import time
from dataclasses import replace
from pathlib import Path
from typing import Any, Iterable, Optional

from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..llm import LLMError, run_json
from ..llm.tasks import TASKS
from ..me.taste import DIMENSIONS, SEEN
from ..models import City, Place

logger = logging.getLogger(__name__)
MAIN, ALSO = 1.0, 0.7                           # what it is for first, and what it is good for as well
AT_ONCE = 40                                    # sights in one question
RULE = 1                                        # goes up when they are to be judged again

KIND: dict[str, tuple[str, ...]] = {
    "heritage": ("history",), "religious": ("temples",), "museum": ("museums",), "viewpoint": ("views",), "trek": ("treks",), "park": ("gardens",),
    "lake": ("water",), "waterfall": ("falls",), "beach": ("beaches",), "market": ("markets",), "shopping": ("markets",), "zoo": ("wildlife", "family"),
    "food": ("restaurants",), "cafe": ("cafes",), "nightlife": ("nightlife",),
}
# In the name, and in the first two sentences: only words that say what it is.
_WORDS: dict[str, tuple[str, str]] = {
    "history": (r"fort|palace|mahal|wada|tomb|maqbara|minar|gateway|caves?|ruins?|memorial|jail|haveli|kila|qila|gadh|garh",
                r"unesco|world heritage|mausoleum|(?:1[0-8]|[2-9])th[- ]century|dynasty|mughal|rajput|vijayanagar\w*|palace|fort(?:ress|ification)?|monument|archaeolog\w+"),
    "temples": (r"temple|mandir|church|cathedral|basilica|mosque|masjid|dargah|gurudwara|gurdwara|monastery|gompa|stupa|shrine|devi",
                r"(?:hindu|jain|buddhist|sikh|rock-cut|cave) temples?|jyotirlinga|shakti peeth\w*|pilgrim\w*|holiest|gurdwara|dedicated to (?:lord|the (?:hindu )?god\w*|shiva|vishnu)"),
    "museums": (r"museum|gallery|sangrahalaya|planetarium|science cent\w+", r"is an? (?:[\w-]+ ){0,4}museum"),
    "art": (r"art|crafts?|biennale|kala|shilp\w*|haat", r"sculptur\w+|carv(?:ed|ings?)|murals?|paintings?|frescoes|handicrafts?|artisans?|potters?"),
    "views": (r"view ?points?|point|peak|pass|top|gondola|loop", r"view ?points?|panoram\w+|scenic|sunrise|sunset|vantage|(?:views?|overlook\w*) (?:of|over)|hill station|highest (?:peak|mountain)|cable car"),
    "treks": (r"trek|trail|peak", r"trek(?:s|king|kers?)?|hik(?:e|ing|ers?)|climb(?:ing|ers)"),
    "gardens": (r"gardens?|bagh|bari|(?<!national )(?<!zoological )(?<!water )park", r"(?:botanical|mughal|terraced|persian) gardens?|flowers?|lawns|fountains"),
    "wildlife": (r"national park|wildlife|sanctuary|zoo\w*|bird|tiger reserve", r"wildlife|national park|tiger|biosphere reserve|migratory|elephants?|flora and fauna|zoo"),
    "water": (r"lake|tso|sarovar|backwaters?|sagar|dam", r"lagoon|boat(?:s|ing)|houseboats?|backwaters|riverfront|(?:is|was) an? (?:\w+[ -]){0,3}(?:lake|reservoir|river)"),
    "falls": (r"falls|waterfalls?", r"waterfalls?"),
    "beaches": (r"beach|chowpatty|island", r"beach(?:es)?"),
    "adventure": (r"adventure|paragliding|rafting", r"paraglid\w+|raft\w*|scuba|div(?:ing|e sites?)|ski(?:ing)?|water ?sports?|bungee|roller coasters?|snorkel\w+"),
    "markets": (r"market|bazaa?r|haat|mandi|mall road|causeway", r"bazaa?rs?|market(?:s|place)?|shopping"),
    "street_food": (r"chowpatty|khau", r"street food|snacks|food stalls|chaat|eateries"),
    "restaurants": (r"restaurant|dhaba|bhojanalay|tiffin", r"restaurants?|biryani"),
    "cafes": (r"cafe|café|coffee|bakery", r"caf[eé]s?|coffee ?houses?|bakery"),
    "nightlife": (r"club|pub|bar", r"nightlife|night ?clubs?|pubs"),
    "shows": (r"show|natya|theatre|film city", r"danc(?:e|es|ing)|theatre|performing arts|light (?:and sound )?show|sound and light|aarti|film studio"),
    "festivals": (r"festival|mela|fair|biennale|utsav", r"annual fair|mela|carnival|arts? festival"),
    "local_life": (r"village|tribal", r"trib(?:es|al)|village life|fishermen|indigenous|artisans?|traditional (?:life|way)"),
    "photos": (r"gateway|bridge|charminar", r"iconic|landmark|most (?:photographed|recognis\w+|recogniz\w+)"),
    "family": (r"zoo\w*|science cent\w+|planetarium|film city|water ?park", r"amusement|theme park|water park|zoo"),
    "wellness": (r"ashram|yoga|spa|ayurved\w*", r"yoga|meditation|ayurved\w*|ashrams?|experimental township"),
    "rides": (r"railway|gondola|ropeway|toy train|loop|cable car", r"ropeway|cable car|gondola|toy train|mountain railway|narrow[- ]gauge|aerial tramway"),
}
_IN_NAME = {k: re.compile(rf"\b(?:{a})\b", re.I) for k, (a, _) in _WORDS.items()}
_IN_TEXT = {k: re.compile(rf"\b(?:{b})\b", re.I) for k, (_, b) in _WORDS.items()}
_OLD = {"heritage", "museum", "sight"}           # a lake from the 16th century is still a lake
_MONUMENT = re.compile(r"\b(?:unesco|world heritage|ruins?|monument)\b", re.I)


def _first(text: str) -> str:
    """Its first two sentences, without what stands in brackets."""
    return " ".join(re.split(r"(?<=[a-z)]\.)\s+(?=[A-Z])", re.sub(r"\([^)]*\)", "", text or ""))[:2])


def by_words(name: str, category: str = "", text: str = "") -> dict[str, float]:
    """From what is written about it, without a model."""
    first, kinds = _first(text), KIND.get(category, ())
    out = {k: MAIN for k in kinds}
    for k in _WORDS:
        if k in out or k == "history" and category not in _OLD and not _MONUMENT.search(first):
            continue
        if k == "gardens" and category in ("market", "shopping"):           # flowers are sold there
            continue
        if _IN_NAME[k].search(name):
            out[k] = MAIN if not kinds else ALSO
        elif _IN_TEXT[k].search(first):
            out[k] = ALSO
    return out


def of(p: Any) -> dict[str, float]:
    """What the place [p] is for: as it was judged, else by words."""
    d = p.details or {}
    if isinstance(judged := d.get("serves"), list) and judged:
        return {k: MAIN if i == 0 else ALSO for i, k in enumerate(judged) if k in DIMENSIONS}
    return by_words(p.name, p.category or "", (d.get("card") or {}).get("summary") or p.summary or "")


# ------------------------------------------------------------------------------------------------------ judged

class ForOut(BaseModel):
    n: int
    what: list[str] = Field(default_factory=list, description="one to four of the words, what most people come for first")


class AllOut(BaseModel):
    places: list[ForOut] = Field(default_factory=list)


_SYSTEM = """You know India's sights. For each numbered place say what travellers go there for, only with these words:
{words}
What most people come for stands first. Add another word only when it is a real reason to go there, at most four. Judge from the text and \
from what is commonly known of that very place; when you know nothing of it, from its kind."""


def _asked(rows: list[tuple[str, str, str]]) -> str:
    return "\n".join(f"{i + 1}. {n} ({c}): {_first(t)[:260]}" for i, (n, c, t) in enumerate(rows))


async def judged(rows: list[tuple[str, str, str]], town: str = "") -> dict[int, list[str]]:
    """{number in [rows]: what it is for}. [rows]: name, kind, text."""
    told = "\n".join(f"{k}: {DIMENSIONS[k].title.lower()}" for k in SEEN)
    res = await run_json("kb_serves", (f"Town: {town}\n" if town else "") + _asked(rows), AllOut, system=_SYSTEM.format(words=told))
    out = {}
    for x in res.data.places:
        good = [k for k in dict.fromkeys(w.strip().lower() for w in x.what) if k in SEEN][:4]
        if 0 < x.n <= len(rows) and good:
            out[x.n - 1] = good
    return out


async def judge(s: AsyncSession, city: City, most: int = 2 * AT_ONCE) -> dict:
    """The sights of a town nobody has judged yet, the best known first."""
    from .guide import SERVICE
    places = [p for p in (await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active", Place.category.notin_(SERVICE))
                                          .order_by(Place.popularity.desc()).limit(200))).scalars() if (p.details or {}).get("serves_rule") != RULE][:most]
    done = 0
    for i in range(0, len(places), AT_ONCE):
        part = places[i:i + AT_ONCE]
        try:
            got = await judged([(p.name, p.category, (p.details or {}).get("card", {}).get("summary") or p.summary or "") for p in part], city.name)
        except LLMError as exc:
            logger.info("what places are for, %s: %s", city.name, exc)
            break
        for n, p in enumerate(part):
            p.details = {**(p.details or {}), "serves_rule": RULE, **({"serves": got[n]} if n in got else {})}
        await s.commit()
        done += len(got)
    return {"judged": done, "left": max(0, len(places) - done)}


# ---------------------------------------------------------------------------------------------------- measured

def _marks(name: str, said: dict[int, Iterable[str]], rows: list[dict], took: str = "") -> str:
    def of_(ids: list[int]) -> str:
        right = sum(len({*said[i]} & {*rows[i]["what"]}) for i in ids)
        told, there = sum(len({*said[i]}) for i in ids), sum(len(rows[i]["what"]) for i in ids)
        return f"{right / max(1, told):.0%} of what it says is right, {right / max(1, there):.0%} of what is there is found"
    return f"{name}: {of_(list(said))}; on the fresh ones {of_([i for i in said if rows[i].get('fresh')])}{took}"


async def compare(path: Path, models: Optional[list[str]] = None) -> str:
    """The words and each of the [models] on sights that were judged by hand (server/intel/chat/evaluate.py --serves)."""
    from ..web import wiki
    rows, spec = json.loads(path.read_text(encoding="utf-8")), TASKS["kb_serves"]
    texts = await wiki.intros([r["name"] for r in rows])
    asked = [(r["name"], r["category"], (texts.get(r["name"]) or {}).get("text") or "") for r in rows]
    out = [_marks("words", {i: by_words(n, c, t) for i, (n, c, t) in enumerate(asked)}, rows)]
    try:
        for m in models or spec.models:
            TASKS["kb_serves"], got, t = replace(spec, models=[m], cache_ttl=0), {}, time.monotonic()
            for i in range(0, len(asked), AT_ONCE):
                try:
                    got.update({i + n: w for n, w in (await judged(asked[i:i + AT_ONCE])).items()})
                except LLMError as exc:
                    logger.warning("%s: %s", m, str(exc)[-160:])
            out.append(_marks(m, got, rows, f"; {len(got)} of {len(rows)} answered in {time.monotonic() - t:.0f} s") if got else f"{m}: no answer")
            out += [f"  {rows[i]['name']}: said {' '.join(got[i])}, by hand {' '.join(rows[i]['what'])}" for i in list(got)[-25:] if {*got[i]} != {*rows[i]["what"]}]
    finally:
        TASKS["kb_serves"] = spec
    return "\n".join(out)
