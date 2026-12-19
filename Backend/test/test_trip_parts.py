"""Long shares are read in parts, each part told what the earlier ones found; gaps become questions.

    docker exec -w /app dtid_backend python -m pytest test/test_trip_parts.py -q
"""
import asyncio
from datetime import date

from server.intel import llm
from server.intel.llm.run import LLMResult
from server.intel.trips import extract, gaps
from server.intel.trips.plan import Item, Plan, Spot


def _text(n):
    return "\n\n".join(f"Day {d}: visit place {d} and eat at cafe {d}. " + "x" * 400 for d in range(1, n + 1))


def test_long_text_is_cut_at_blank_lines_and_every_piece_is_read():
    text = _text(40)
    pieces = extract._pieces(text)
    assert len(pieces) > 1 and all(len(p) <= extract.PIECE for p in pieces)
    assert "Day 40:" in pieces[-1] and "".join(pieces).count("Day ") == 40


def test_small_shares_are_one_reading_and_big_ones_are_parts():
    small = [extract.Input(kind="text", text="Day 1 Ooty"), extract.Input(kind="image", data=b"i", mime="image/jpeg")]
    assert len(extract.batches_of(extract.units_of(small))) == 1
    big = [extract.Input(kind="text", text=_text(40))] + [
        extract.Input(kind="image", data=b"i", mime="image/jpeg") for _ in range(5)]
    batches = extract.batches_of(extract.units_of(big))
    assert len(batches) > 2
    assert sum(1 for b in batches for u in b if u[1].kind == "image") == 5


def test_later_parts_get_the_notes_and_items_of_earlier_ones(monkeypatch):
    seen = []

    async def run_json(task, parts, schema, system=None, priority=None):
        n = len(seen) + 1
        seen.append("\n".join(p.get("text", "") for p in parts))
        item = extract.XItem(kind="visit", place=extract.XSpot(name=f"Place {n}", city="Ooty"),
                             start=f"2026-12-{20 + n}T10:00", input=1)
        return LLMResult(data=extract.Extracted(items=[item], context=f"Trip is in Ooty, part {n} done",
                                                questions=[extract.XQuestion(text=f"Question {n}?", kind="yes_no")]),
                         text="", model="gemma")

    monkeypatch.setattr(llm, "run_json", run_json)
    ex, items = asyncio.run(extract.read([extract.Input(kind="text", text=_text(40))], Plan()))
    assert len(seen) > 1 and len(items) == len(seen)
    assert "part 2 of" in seen[1] and "Place 1" in seen[1] and "Trip is in Ooty, part 1 done" in seen[1]
    assert "part 2 of" not in seen[0]
    assert len(ex.questions) == len(seen)                 # each part's questions are kept


def test_here_is_named_in_the_prompt_and_my_location_becomes_the_place(monkeypatch):
    prompts = []

    async def run_json(task, parts, schema, system=None, priority=None):
        prompts.append(system)
        item = extract.XItem(kind="travel", mode="cab", origin=extract.XSpot(name="My location"),
                             to=extract.XSpot(name="Doddabetta Peak", city="Ooty"), start="2026-12-21T09:00", input=1)
        return LLMResult(data=extract.Extracted(items=[item]), text="", model="gemma")

    monkeypatch.setattr(llm, "run_json", run_json)
    here = {"lat": 11.41, "lng": 76.69, "city": "Ooty", "label": "Lakeview Hotel"}
    _, items = asyncio.run(extract.read([extract.Input(kind="text", text="from where I'm staying to Doddabetta")],
                                        Plan(), here=here))
    assert "Lakeview Hotel" in prompts[0]
    assert items[0].origin.name == "Lakeview Hotel"


def _visit(name, day, lat, lng, time=None):
    return Item(kind="visit", place=Spot(name=name, lat=lat, lng=lng), start=f"2026-12-{day}" + (f"T{time}" if time else ""))


def test_questions_ask_only_what_is_missing_and_not_twice():
    plan = Plan(items=[_visit("Doddabetta", 22, 11.40, 76.73), _visit("Rose Garden", 22, 11.41, 76.71),
                       _visit("Boat House", 22, 11.42, 76.70)])
    qs = gaps.questions_for(plan, None, date(2026, 12, 20))
    ids = [q["id"] for q in qs]
    assert "start:2026-12-22" in ids and "order:2026-12-22" in ids
    assert all(q["kind"] in ("choice", "yes_no", "text") for q in qs)
    again = gaps.questions_for(plan, None, date(2026, 12, 20), tuple(ids))
    assert not [q for q in again if q["id"] in ids]
    timed = Plan(items=[_visit("Doddabetta", 22, 11.40, 76.73, "09:00"), _visit("Rose Garden", 22, 11.41, 76.71, "12:00")])
    assert not [q for q in gaps.questions_for(timed, None, date(2026, 12, 20)) if q["id"].startswith(("start:", "order:"))]


def test_my_location_names_are_recognised():
    assert gaps.is_here("My location") and gaps.is_here("where I'm staying") and not gaps.is_here("Ooty")


def test_roads_pick_walk_or_drive_and_skip_flights(monkeypatch):
    from server.intel.geo import google
    from server.intel.trips import roads as trip_v2

    asked = []

    async def routes(a, b, mode, via=None, alternatives=True):
        asked.append(mode)
        return [{"line": [(a[0], a[1]), (b[0], b[1])], "metres": 3200, "seconds": 600}]

    monkeypatch.setattr(google, "routes", routes)
    body = trip_v2.RoadsIn(legs=[
        trip_v2.RoadLeg(a=(11.41, 76.69), b=(11.411, 76.695)),     # near: walk
        trip_v2.RoadLeg(a=(11.41, 76.69), b=(11.50, 76.80)),       # drive
        trip_v2.RoadLeg(a=(11.41, 76.69), b=(28.6, 77.2)),         # Delhi: too far to draw as a road
    ])
    out = asyncio.run(trip_v2.legs(body.legs))
    assert [l["mode"] for l in out] == ["WALK", "DRIVE", "DRIVE"]
    assert out[0]["line"] and out[1]["metres"] == 3200 and "line" not in out[2]
    assert asked == ["WALK", "DRIVE"]
