"""City essentials (plan section 16, features 13, 15, 16 and 17): the practical cards a traveller checks once and
comes back to: when to go and when it is crowded, money and payments, phone and internet, health, and the rules
and permits that apply. Written from the city's facts like the arrival brief (the model sees numbered facts and
cites the ids it uses), plus a fixed table of official rules the facts may miss (permits, dry states, drones,
district passes). Travels in the phone pack, so it works offline.
"""
from __future__ import annotations

import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..llm import LLMError, run_json
from ..models import City, Fact, Place
from .guide import POINT_ICONS, _fact_line

logger = logging.getLogger(__name__)

GROUPS = {
    # key: (title, icon, topics the facts come from)
    "best_time": ("When to go", "event", ("best_time", "crowds", "weather", "festivals")),
    "money": ("Money", "local_atm", ("money", "tickets", "shopping")),
    "phone": ("Phone and internet", "wifi", ("connectivity",)),
    "health": ("Health", "medical_services", ("health", "weather", "emergency", "food")),
    "rules": ("Rules and permits", "confirmation_number", ("etiquette", "dress_code", "photography", "warnings")),
}
MAX_FACTS = 80
RETRY_HOURS = 6

# Rules from official sources, by state or district. Each: (icon, text, source title, url).
ALL_INDIA = [
    ("photo_camera", "Drones over 250 g need registration; check the no-fly zones before flying",
     "Digital Sky", "https://digitalsky.dgca.gov.in"),
    ("local_atm", "Foreign visitors can pay by UPI with UPI One World at the airport",
     "NPCI UPI One World", "https://www.npci.org.in/what-we-do/upi/upi-one-world"),
]
BY_STATE = {
    "arunachal pradesh": [("confirmation_number", "Indians need an Inner Line Permit to enter; apply online",
                           "Arunachal ILP", "https://arunachalilp.com")],
    "nagaland": [("confirmation_number", "Indians need an Inner Line Permit to enter; apply online",
                  "Nagaland ILP", "https://ilp.nagaland.gov.in"),
                 ("info", "Alcohol is banned in the state", "", "")],
    "mizoram": [("confirmation_number", "Indians need an Inner Line Permit to enter",
                 "Mizoram ILP", "https://mizoram.gov.in"),
                ("info", "Alcohol sale is restricted in the state", "", "")],
    "manipur": [("confirmation_number", "Indians need an Inner Line Permit to enter",
                 "Manipur ILP", "https://manipurilponline.mn.gov.in")],
    "gujarat": [("info", "Alcohol is banned; visitors can apply for a temporary liquor permit", "", "")],
    "bihar": [("info", "Alcohol is banned in the state, including for visitors", "", "")],
    "lakshadweep": [("confirmation_number", "Every visitor needs an entry permit", "Lakshadweep",
                     "https://epermit.utl.gov.in")],
    "sikkim": [("confirmation_number", "Foreigners need a Restricted Area Permit; some areas need extra permits",
                "Sikkim Tourism", "https://sikkimtourism.gov.in")],
    "ladakh": [("confirmation_number", "Some areas (Nubra, Pangong) need an Inner Line or Protected Area Permit",
                "Ladakh permits", "https://lahdclehpermit.in")],
}
BY_DISTRICT = {
    # city names (lower case) in the district -> rules
    ("ooty", "udhagamandalam", "coonoor", "kotagiri", "gudalur"): [
        ("confirmation_number", "Vehicles from outside the Nilgiris need an e-pass to enter",
         "TN e-pass", "https://epass.tnega.org"),
        ("shopping_bag", "Single-use plastic is banned in the Nilgiris: carry a cloth bag and a bottle",
         "", ""),
    ],
    ("kodaikanal",): [("confirmation_number", "Vehicles from outside need an e-pass to enter Kodaikanal",
                       "TN e-pass", "https://epass.tnega.org")],
}


def official_rules(city: City) -> list[dict]:
    name, state = (city.name or "").lower(), (city.state or "").lower()
    out = []
    for names, rules in BY_DISTRICT.items():
        if name in names or any(a.lower() in names for a in (city.aliases or [])):
            out += rules
    out += BY_STATE.get(state, [])
    out += ALL_INDIA
    return [{"icon": i, "text": t, **({"source": s, "url": u} if u else {}), "official": True}
            for i, t, s, u in out]


class Tile(BaseModel):
    label: str = Field(..., description="2 to 4 words (\"Best months\", \"Quietest hours\", \"ATMs\")")
    value: str = Field(..., description="only the value (\"Mar to Jun\", \"before 9 am\", \"plenty in town\")")
    icon: str = "info"
    fact_ids: list[int] = Field(default_factory=list)


class Line(BaseModel):
    icon: str = "info"
    text: str
    fact_ids: list[int] = Field(default_factory=list)


class Group(BaseModel):
    tiles: list[Tile] = Field(default_factory=list)
    points: list[Line] = Field(default_factory=list)


class EssentialsOut(BaseModel):
    best_time: Group = Field(default_factory=Group)
    money: Group = Field(default_factory=Group)
    phone: Group = Field(default_factory=Group)
    health: Group = Field(default_factory=Group)
    rules: Group = Field(default_factory=Group)


SYSTEM = """You write the essentials cards for {city}, {state} in a travel app: short, scannable, from ONLY the \
numbered facts given. Five groups:
- best_time: best months and season to avoid; quietest days and hours; crowd peaks (festivals, weekends).
- money: UPI and cards or cash only, ATMs, typical costs (meals, entry, a day's budget), bargaining.
- phone: mobile signal and which networks work, SIM or eSIM for visitors, wifi.
- health: altitude, cold or heat, water and food safety, insects, the nearest good hospital.
- rules: dress codes, photography rules, closed days, local rules visitors break by mistake.
Each group: up to 3 tiles (label 2 to 4 words; value only the value: "Mar to Jun", "before 9 am", "₹600 a day") \
and up to 3 points (ONE short sentence of at most 14 words, no full stop, concrete numbers where the facts give \
them). Pick each icon from: {icons}. List the fact ids each item relies on. Leave a group empty when no fact \
covers it; never fill it with general advice. No emojis, no links."""


def _clean(text: str, limit: int = 120) -> str:
    t = re.sub(r"\s+", " ", text or "").strip().rstrip(".")
    return t if 0 < len(t) <= limit else ""


def _icon(i: str, default: str) -> str:
    return i if i in POINT_ICONS else default


def tidy(res: EssentialsOut, valid: set[int]) -> dict:
    out = {}
    for key, (title, icon, _) in GROUPS.items():
        g: Group = getattr(res, key)
        tiles = [{"label": lb, "value": v, "icon": _icon(t.icon, icon), "fact_ids": [i for i in t.fact_ids if i in valid]}
                 for t in g.tiles if (lb := _clean(t.label, 40)) and (v := _clean(t.value, 40))][:3]
        points = [{"icon": _icon(p.icon, icon), "text": t, "fact_ids": [i for i in p.fact_ids if i in valid]}
                  for p in g.points if (t := _clean(p.text))][:3]
        out[key] = {"title": title, "icon": icon, "tiles": tiles, "points": points}
    return out


def assemble(city: City, written: Optional[dict]) -> dict:
    """The block for the pack: the written groups with the official rules first in "rules"."""
    groups = {k: dict(v) for k, v in (written or {}).items() if isinstance(v, dict)}
    for key, (title, icon, _) in GROUPS.items():
        groups.setdefault(key, {"title": title, "icon": icon, "tiles": [], "points": []})
    official = official_rules(city)
    if official:
        groups["rules"]["points"] = official + groups["rules"].get("points", [])
    order = ["best_time", "money", "phone", "health", "rules"]
    return {"groups": [{"key": k, **groups[k]} for k in order if groups[k]["tiles"] or groups[k]["points"]]}


async def write(s: AsyncSession, city: City, force: bool = False) -> dict:
    """Writes the city's essentials into city.meta["kb_essentials"] when its facts changed."""
    m = city.meta or {}
    topics = sorted({t for _, _, ts in GROUPS.values() for t in ts})
    facts = list((await s.execute(select(Fact).where(
        Fact.city_id == city.id, Fact.status.in_(["active", "conflicting"]), Fact.topic.in_(topics))
        .order_by(Fact.confidence.desc()).limit(MAX_FACTS))).scalars().all())
    ids = sorted(f.id for f in facts)
    now = datetime.now(timezone.utc)
    if not force and m.get("kb_essentials") is not None and m.get("kb_essentials_ids") == ids:
        return {"kept": True}
    tried = m.get("kb_essentials_try")
    if not force and tried and now - datetime.fromisoformat(tried) < timedelta(hours=RETRY_HOURS):
        return {"waiting": True}
    if len(facts) < 4:
        city.meta = {**m, "kb_essentials": {}, "kb_essentials_ids": ids}
        await s.commit()
        return {"thin": len(facts)}
    pids = {f.place_id for f in facts if f.place_id}
    names = dict((await s.execute(select(Place.id, Place.name).where(Place.id.in_(pids)))).all()) if pids else {}
    prompt = "Facts:\n" + "\n".join(_fact_line(f, names) for f in facts)
    try:
        res = await run_json("kb_essentials", prompt, EssentialsOut,
                             system=SYSTEM.format(city=city.name, state=city.state or "India",
                                                  icons=", ".join(POINT_ICONS)))
    except LLMError as exc:
        logger.info("essentials %s failed: %s", city.name, exc)
        city.meta = {**m, "kb_essentials_try": now.isoformat()}
        await s.commit()
        return {"failed": str(exc)[:120]}
    city.meta = {**(city.meta or {}), "kb_essentials": tidy(res.data, set(ids)), "kb_essentials_ids": ids,
                 "kb_essentials_try": None, "kb_essentials_at": now.isoformat()}
    await s.commit()
    return {"written": True, "facts": len(ids)}
