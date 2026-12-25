"""How well the real models read tours: invented pages and posters (test/what_tours_say.json) go the way of the live ones, checks and all
(server/intel/chat/evaluate.py --plans). Counted are prices with whom they are for, places found on our map, numbers to call."""
from __future__ import annotations

import io
import json
import logging
import time
from dataclasses import replace
from datetime import date
from pathlib import Path
from types import SimpleNamespace
from typing import Optional

from PIL import Image, ImageDraw, ImageFont

from ..llm.run import LLMError
from ..llm.tasks import TASKS
from ..web.pages import Page
from . import read

logger = logging.getLogger(__name__)


def _photo(lines: list[str], turn: float) -> bytes:
    """A printed poster as a phone sees it: a little askew, not evenly lit, grainy."""
    im = Image.new("RGB", (1100, 260 + 120 * len(lines)), (250, 226, 120))
    draw = ImageDraw.Draw(im)
    for i, line in enumerate(lines):
        draw.text((70, 110 + 120 * i), line, font=ImageFont.load_default(82 if i == 0 else 62), fill=(150, 20, 20) if i % 3 == 0 else (25, 25, 70))
    wall = Image.new("RGB", (im.width + 400, im.height + 400), (120, 116, 108))
    wall.paste(im, (200, 200))
    wall = wall.rotate(turn, Image.Resampling.BICUBIC, fillcolor=(120, 116, 108)).resize((wall.width * 3 // 4, wall.height * 3 // 4))
    light = Image.linear_gradient("L").resize(wall.size).point(lambda v: 150 + v * 105 // 255)
    wall = Image.composite(wall, Image.new("RGB", wall.size), light)
    noise = Image.effect_noise(wall.size, 28).convert("RGB")
    out = io.BytesIO()
    Image.blend(wall, noise, 0.10).save(out, "JPEG", quality=80)
    return out.getvalue()


def _against(got: read.Read, case: dict, names: dict[int, str]) -> tuple[int, int, int, int, int, list[str]]:
    """Prices found, wrong and there; places found and there; and what is odd, in words."""
    found = [((p.amount, p.per), o) for o in got.offers for p in o.prices]
    want = [(tuple(p), o) for o in case["offers"] for p in o["prices"]]
    fine = {tuple(p) for p in case.get("may", [])} | {k for k, _ in want}
    odd = [f"{k[0]} per {k[1]} is not there" for k, _ in found if k not in fine]
    odd += [f"{k[0]} per {k[1]} was not found" for k, _ in want if k not in [f for f, _ in found]]
    hit = there = 0
    for o in case["offers"]:
        its = {tuple(p) for p in o["prices"]}
        best = max((len({names[s.place_id] for s in g.stops if s.place_id is not None} & {*o["stops"]}) for k, g in found if k in its), default=0)
        hit, there = hit + best, there + len(o["stops"])
        if best < len(o["stops"]):
            odd.append(f"{len(o['stops']) - best} of {len(o['stops'])} places of the tour at {o['prices'][0][0]} missing")
    call = got.contact.phone if got.contact else None
    if case["offers"] and call != case["phone"]:
        odd.append(f"to call: {'nobody' if call is None else 'another number'}, there {'is one' if case['phone'] else 'is none'}")
    return sum(k in [f for f, _ in found] for k, _ in want), sum(k not in fine for k, _ in found), len(want), hit, there, odd


async def _read(case: dict, today: date) -> read.Read:
    places = [SimpleNamespace(id=i, name=n, aliases=[], popularity=0.5) for i, n in enumerate(case["places"])]
    if "turn" not in case:
        page = Page(f"https://{case['site']}/", case["site"], case["title"], case["lines"])
        return await read.page(page, case["town"], places, case["towns"], today)
    said, page = await read.poster([_photo(case["lines"], case["turn"])], case["town"])
    return read.checked(said, page, places, case["towns"], today, seen=True)


async def compare(path: Path, models: Optional[list[str]] = None) -> str:
    cases, out = json.loads(path.read_text(encoding="utf-8")), []
    for task, rows in (("plan_offers", cases["pages"]), ("plan_poster", cases["posters"])):
        spec = TASKS[task]
        try:
            for m in models or spec.models:
                TASKS[task] = replace(spec, models=[m], cache_ttl=0)
                sums, lines, silent, t = [0] * 5, [], 0, time.monotonic()
                for case in rows:
                    try:
                        got = await _read(case, date.today())
                    except LLMError as exc:
                        logger.warning("%s: %s", m, str(exc)[-160:])
                        silent += 1
                        continue
                    *n, odd = _against(got, case, dict(enumerate(case["places"])))
                    sums = [a + b for a, b in zip(sums, n)]
                    lines += [f"  {case['id']}: {x}" for x in odd]
                right, wrong, there, hit, stops = sums
                out.append(f"{task}, {m}: {right} of {there} prices, {wrong} that are not there, {hit} of {stops} places; "
                           f"{silent} of {len(rows)} without an answer, {time.monotonic() - t:.0f} s")
                out += lines
        finally:
            TASKS[task] = spec
    return "\n".join(out)
