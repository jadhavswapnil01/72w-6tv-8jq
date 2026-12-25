"""How the real models tell a trip from words about its photos: an invented one, three wishes (server/intel/chat/evaluate.py --director).
Printed is what holds after the checks, and what was thrown away."""
from __future__ import annotations

import time
from dataclasses import replace

from ..llm.run import LLMError
from ..llm.tasks import TASKS
from . import director

_STOPS = [("a", "Government Botanical Garden", "Ooty"), ("b", "Ooty Lake", "Ooty"), ("c", "Doddabetta Peak", "Ooty"), ("d", "Pykara Falls", "Ooty"),
          ("e", "Sim's Park", "Coonoor"), ("f", "Lamb's Rock", "Coonoor")]
# stop, when, what the phone saw, people, smiling, golden light, how good
_SEEN = [
    ("a", "Mon 10:20", "Garden, Flower", 0, 0, 0, 71), ("a", "Mon 10:31", "Flower, Petal", 0, 0, 0, 84), ("a", "Mon 10:48", "Garden, Smile", 2, 1, 0, 78),
    ("a", "Mon 11:20", "Tree, Garden", 0, 0, 0, 44), ("b", "Mon 15:40", "Lake, Boat", 0, 0, 0, 76), ("b", "Mon 15:52", "Boat, Smile", 3, 1, 0, 81),
    ("b", "Mon 15:53", "Boat", 3, 0, 0, 58), ("b", "Mon 17:35", "Lake, Sky", 0, 0, 1, 88), (None, "Mon 18:20", "Food, Tableware", 0, 0, 0, 69),
    (None, "Mon 18:22", "Coffee, Cup", 0, 0, 0, 74), ("c", "Tue 06:12", "Mountain, Sunset, Sky", 0, 0, 1, 93), ("c", "Tue 06:20", "Mountain, Fog", 0, 0, 1, 86),
    ("c", "Tue 06:31", "Selfie, Smile", 2, 1, 1, 79), ("c", "Tue 07:05", "Mountain", 0, 0, 0, 61), (None, "Tue 08:40", "Coffee, Bread", 0, 0, 0, 72),
    ("d", "Tue 15:10", "Waterfall, River", 0, 0, 0, 87), ("d", "Tue 15:18", "Waterfall, Person", 1, 0, 0, 80), ("d", "Tue 15:44", "Food, Fruit", 0, 0, 0, 66),
    (None, "Wed 09:10", "Train, Vehicle", 0, 0, 0, 90), (None, "Wed 09:25", "Train, Mountain", 0, 0, 0, 85), (None, "Wed 09:40", "Smile, Train", 2, 1, 0, 77),
    ("e", "Wed 11:05", "Garden, Park", 0, 0, 0, 63), ("e", "Wed 11:22", "Flower", 0, 0, 0, 75), ("e", "Wed 11:30", "Park, Smile", 2, 1, 0, 70),
    ("f", "Wed 14:35", "Cliff, Mountain, Sky", 0, 0, 0, 89), ("f", "Wed 14:42", "Person, Mountain", 1, 0, 0, 91), ("f", "Wed 16:50", "Mountain, Sunset", 0, 0, 1, 92),
]
_ROOM = {"beat": 13, "film": 6, "clean": 1, "four": 4, "pile": 5, "strip": 3, "cover": 1, "postcard": 2, "route": 3, "scrap": 4, "stamps": 4}
_WISHES = [{"kind": "film", "seconds": 15}, {"kind": "story", "people": "none", "mood": "warm"}, {"kind": "post", "focus": "food", "style": "scrap"}]


def _ask(**w) -> director.Ask:
    room = {k: n for k, n in _ROOM.items() if w["kind"] == "film" or k not in ("beat", "film")}
    return director.Ask(
        label="Ooty and Coonoor", when="12 to 14 October 2026", stops=[{"item": i, "name": n, "town": t} for i, n, t in _STOPS],
        photos=[{"n": n, "item": i, "at": at, "shows": s.split(", "), "people": p, "smile": bool(j), "golden": bool(g), "good": q}
                for n, (i, at, s, p, j, g, q) in enumerate(_SEEN) if w.get("people") != "none" or not p],
        canvases=[{"id": k, "photos": n} for k, n in room.items()], **w)


async def compare(models: list[str]) -> str:
    out, spec = [], TASKS["flex_plan"]
    try:
        for m in models or spec.models[:2]:
            TASKS["flex_plan"] = replace(spec, models=[m])
            for w in _WISHES:
                a, began, kept = _ask(**w), time.monotonic(), []
                raw: list[director.Version] = []
                real = director.checked

                def seen(got, ask, real=real, raw=raw):
                    raw.extend(got)
                    return real(got, ask)
                director.checked = seen
                try:
                    kept = await director.plan(a)
                except LLMError as exc:
                    out.append(f"{m} {w}: {exc}")
                finally:
                    director.checked = real
                out.append(f"\n{m}, {w}: {len(kept)} of {len(raw)} hold, {time.monotonic() - began:.1f} s")
                for v in raw:
                    k = next((x for x in kept if x["style"] == v.look.strip().lower()), None)
                    out.append(f"  {v.look} {v.photos} | {v.title!r} | {v.line!r} | {v.idea!r}" + ("" if k else "  THROWN AWAY") + "".join(
                        f"  {name} not used" for name, said, used in (("title", v.title, k and k["title"]), ("line", v.line, k and k["words"]), ("idea", v.idea, k and k["idea"]))
                        if k and said and not used))
    finally:
        TASKS["flex_plan"] = spec
    return "\n".join(out)
