"""The guides as the developer sees them (kb/backstage.py): how far each one is, what every step took, cost and brought, the raw
content with its sources. Pausing, hiding, deleting and writing again act on one town and on nothing else."""
import os
from datetime import datetime, timedelta, timezone

import pytest
import pytest_asyncio
from sqlalchemy import delete, func, select

from server.intel import cities, db
from server.intel.common import cache
from server.intel.kb import backstage, build, export, guide, prefetch
from server.intel.kb.topics import GUIDE_SECTIONS
from server.intel.llm import quota
from server.intel.models import City, Fact, GuideSection, KbChunk, KbSource, KbStep, KbVideo, Place

LONG = "The old town is best seen on foot, early, before the buses arrive. " * 5
NOW = datetime.now(timezone.utc)


class Redis:
    """What the builder uses of it."""
    def __init__(self):
        self.kv, self.sets, self.lists = {}, {}, {}
        self.by_name = set()                       # the guides that phones find by name

    async def set(self, k, v, nx=False, ex=None):
        if nx and k in self.kv:
            return None
        self.kv[k] = v
        return True

    async def delete(self, k):
        return self.kv.pop(k, None)

    async def exists(self, k):
        return int(k in self.kv)

    async def zadd(self, k, d):
        self.sets.setdefault(k, {}).update(d)

    async def zrem(self, k, v):
        self.sets.get(k, {}).pop(v, None)

    async def zremrangebyscore(self, *_):
        return 0

    async def zrange(self, k, *_, withscores=False):
        return list(self.sets.get(k, {}).items())

    async def lrange(self, k, a, b):
        return self.lists.get(k, [])[a:b + 1]


async def _town(s, key, **more):
    c = City(key=key, name=more.pop("name", key.split(":")[1].title()), state="Goa", lat=15.5, lng=73.8, trip_count=1, languages=["en"], aliases=[], **more)
    s.add(c)
    await s.flush()
    wiki = KbSource(city_id=c.id, kind="wikivoyage", ref="Page", url="https://en.wikivoyage.org/wiki/Page", title="Wikivoyage: Page", licence="CC BY-SA 4.0")
    video = KbSource(city_id=c.id, kind="youtube", ref="abc", url="https://youtu.be/abc", title="Two days there")
    fort = Place(city_id=c.id, name="Red Fort", category="heritage", lat=15.5, lng=73.8, popularity=0.9, summary="A fort above the river.", details={"card": {"summary": "x"}})
    s.add_all([wiki, video, fort])
    await s.flush()
    fact = lambda topic, text, **k: Fact(city_id=c.id, topic=topic, key=f"{topic}.x{len(text)}", text=text, source_ids=[wiki.id], citations=[
        {"source_id": wiki.id, "url": wiki.url, "label": "Wikivoyage"}], **k)
    s.add_all([fact("food", "Fish curry is on every menu."), fact("food", "Cashews are sold by weight."), fact("money", "Small shops take UPI."),
               fact("money", "The ATM at the bus stand is often empty."), fact("tickets", "Entry is 25 rupees.", place_id=fort.id, confidence=0.9),
               fact("scams", "One tout asks for a parking fee that is none.")])
    s.add_all([GuideSection(city_id=c.id, slug="getting_there", title="Getting there", icon="directions", order=0, body=LONG, points=[{"icon": "bus", "text": "Buses every hour"}], fact_ids=[1]),
               GuideSection(city_id=c.id, slug="food", title="Food", icon="restaurant", order=5, body=LONG, points=[], fact_ids=[1]),
               GuideSection(city_id=c.id, slug="shopping", title="Shopping", icon="shopping_bag", order=6, body="Too short.", points=[], fact_ids=[1]),
               KbVideo(city_id=c.id, video_id="abc", title="Two days there", channel="Asha", status="done", facts_added=7, score=0.8),
               KbVideo(city_id=c.id, video_id="def", title="Drone view", channel="Ravi", status="found", score=0.2)])
    await s.commit()
    return c


@pytest_asyncio.fixture
async def two(monkeypatch, tmp_path):
    """Two towns with the same guide; what is done to the first must not touch the second."""
    r = Redis()
    monkeypatch.setattr(cache, "redis", lambda: r)
    monkeypatch.setattr(export, "PACK_DIR", str(tmp_path / "packs"))
    monkeypatch.setattr(export, "write_legacy", lambda name, aliases, made: r.by_name.add(name) or {"name": name, "version": 1})
    monkeypatch.setattr(export, "withdraw_legacy", lambda name, aliases: r.by_name.discard(name))
    keys = ("test:sandgaon", "test:hillgaon")

    async def clear(s):
        await s.rollback()
        await s.execute(delete(City).where(City.key.in_(keys)))
        await s.commit()
    async with db.session() as s:
        await clear(s)
        try:
            yield s, await _town(s, keys[0]), await _town(s, keys[1]), r
        finally:
            await clear(s)


async def _n(s, model, town_id):
    return (await s.execute(select(func.count()).select_from(model).where(model.city_id == town_id))).scalar()


@pytest.mark.asyncio
async def test_progress_is_the_sections_written_of_twelve_and_each_says_what_it_waits_for(two):
    s, a, _, _ = two
    out = await backstage.town(s, a)
    assert (out["guide"]["sections"], out["guide"]["of"], out["guide"]["places"], out["guide"]["facts"]) == (2, len(GUIDE_SECTIONS), 1, 6)
    rows = {x["slug"]: x for x in out["sections"]}
    assert [x["slug"] for x in out["sections"]] == [slug for slug, *_ in GUIDE_SECTIONS] and len(rows) == 12
    assert (rows["food"]["state"], rows["shopping"]["state"]) == ("written", "short")
    assert rows["practical"]["state"] == "waits" and rows["practical"]["facts"] >= 2       # there is enough to write it from
    assert rows["etiquette"]["state"] == "few"
    assert out["made_from"] == [{"kind": "wikivoyage", "n": 1}, {"kind": "youtube", "n": 1}]
    listed = {g["city_id"]: g for g in (await backstage.overview(s))["guides"]}
    assert listed[a.id]["sections"] == 2 and listed[a.id]["state"] in ("next", "queued")


@pytest.mark.asyncio
async def test_the_raw_content_is_all_there_with_where_it_came_from(two):
    s, a, _, _ = two
    await cities.note(s, a, kb_essentials={"tiles": [{"label": "Bus", "value": "Rs 20"}]}, kb_arrival={"headline": "Take the bus"})
    await s.commit()
    facts = await backstage.raw(s, a, "facts")
    assert facts["of"] == 6
    ticket = next(x for x in facts["rows"] if x["topic"] == "tickets")
    assert (ticket["text"], ticket["place"], ticket["confidence"]) == ("Entry is 25 rupees.", "Red Fort", 0.9)
    assert ticket["sources"] == [{"title": "Wikivoyage: Page", "url": "https://en.wikivoyage.org/wiki/Page", "at": None}]
    assert [x["text"] for x in (await backstage.raw(s, a, "facts", q="CASHEW"))["rows"]] == ["Cashews are sold by weight."]
    assert [x["name"] for x in (await backstage.raw(s, a, "places"))["rows"]] == ["Red Fort"]
    videos = (await backstage.raw(s, a, "videos"))["rows"]
    assert [(v["title"], v["status"], v["facts_added"]) for v in videos] == [("Two days there", "done", 7), ("Drone view", "found", 0)]
    assert {x["kind"] for x in (await backstage.raw(s, a, "sources"))["rows"]} == {"wikivoyage", "youtube"}
    kept = await backstage.raw(s, a, "essentials")
    assert kept["data"]["arrival"]["headline"] == "Take the bus" and kept["data"]["essentials"]["tiles"][0]["value"] == "Rs 20"
    food = await backstage.section(s, a, "food")
    assert food["body"] == LONG and {f["text"] for f in food["facts"]} == {"Fish curry is on every menu.", "Cashews are sold by weight."}
    assert await backstage.section(s, a, "nothing") is None


def _quiet(monkeypatch, **does):
    """The builder's stages without a model or the internet; [does] says what some of them do instead."""
    async def nothing(*_, **__):
        return {}
    for module, name in ((build.skeleton, "build"), (build.first, "write"), (build.facts, "from_skeleton"), (build.facts, "put_right"), (build.guide, "write_sections"),
                         (build.guide, "write_cards"), (build.arrival, "write"), (build.essentials, "write"), (build.tour, "warm"),
                         (build.pictures, "find"), (build.guide, "index"), (build.youtube, "discover"), (build.youtube, "process_queue")):
        monkeypatch.setattr(module, name, does.get(f"{module.__name__.rsplit('.', 1)[-1]}.{name}", nothing))
    monkeypatch.setattr(build.youtube, "key", lambda: "")


@pytest.mark.asyncio
async def test_a_step_keeps_what_each_stage_took_cost_and_brought(two, monkeypatch):
    s, a, _, r = two

    async def texts(session, city):
        await quota.record_usage("kb_facts", "gemma-test", 900, 100, True)
        await quota.record_usage("kb_facts", "gemma-test", 500, 0, False)
        session.add(Fact(city_id=city.id, topic="food", key="food.new", text="Tea is five rupees."))
        await session.commit()
        return {"facts": 1}

    async def cards(*_, **__):
        raise RuntimeError("the model said no")
    _quiet(monkeypatch, **{"facts.from_skeleton": texts, "guide.write_cards": cards})
    town = a.id
    out = await build.step(town, why="asked")
    assert out["error"] == "the model said no"
    s.expire_all()
    step = (await s.execute(select(KbStep).where(KbStep.city_id == town))).scalar_one()
    assert (step.state, step.why, step.error, step.gained) == ("failed", "asked", "the model said no", {"facts": 1})
    stages = {x["stage"]: x for x in step.stages}
    assert list(stages) == ["places", "first", "publish", "texts", "sections", "cards"] and all(x["took_s"] is not None for x in step.stages)
    assert stages["texts"]["models"] == {"gemma-test": [2, 1400, 100]} and stages["places"]["models"] == {}
    told = (await backstage.town(s, await s.get(City, town)))["steps"][0]
    assert (told["state"], told["calls"], told["tokens"]) == ("failed", 2, 1500)
    assert r.kv == {}                                                      # nothing stays locked


@pytest.mark.asyncio
async def test_a_paused_town_gets_no_step_until_it_goes_on(two):
    s, a, b, _ = two
    ours = lambda rows: [c.name for c, *_ in rows if c.key.startswith("test:")]
    assert set(ours(await build.queue())) == {"Sandgaon", "Hillgaon"}
    await backstage.pause(s, a, True)
    assert ours(await build.queue()) == ["Hillgaon"]
    states = {g["city_id"]: g["state"] for g in (await backstage.overview(s))["guides"]}
    assert states[a.id] == "paused" and states[b.id] != "paused"
    await backstage.pause(s, a, False)
    assert set(ours(await build.queue())) == {"Sandgaon", "Hillgaon"}


@pytest.mark.asyncio
async def test_a_hidden_guide_is_offered_to_nobody_and_comes_back_as_it_was(two, monkeypatch):
    s, a, b, r = two
    monkeypatch.setattr(guide, "fill_meanings", _none)
    for c in (a, b):
        await guide.index(s, c)
        await export.publish(s, c)
    assert (a.kb_version, b.kb_version) == (1, 1)
    await backstage.hide(s, a, True)
    names = {g["name"] for g in await build.guides(s)}
    assert "Hillgaon" in names and "Sandgaon" not in names
    assert (a.kb_version, await _n(s, KbChunk, a.id)) == (0, 0) and await _n(s, KbChunk, b.id) > 0
    assert build.set_aside(a) and not build.set_aside(b)                         # its travellers get the nearest other guide
    assert "Sandgaon" not in [c.name for c, *_ in await build.queue()]
    plan = await prefetch.plan(s, None, None, [], {a.id: 1, b.id: 1, 999999999: 3})
    assert set(plan["gone"]) == {a.id, 999999999}                                 # phones that have it put it away
    assert "Sandgaon" in plan["gone_names"] and "Hillgaon" not in plan["gone_names"] and r.by_name == {"Hillgaon"}

    await cities.note(s, a, kb_arrival={"headline": "New while it was hidden"})
    assert (await export.publish(s, a))["version"] == 2 and a.kb_version == 0       # work on it goes on behind the curtain
    assert r.by_name == {"Hillgaon"}
    await backstage.hide(s, a, False)
    assert a.kb_version == 2 and os.path.exists(export.pack_path(a.id, 2)) and await _n(s, KbChunk, a.id) > 0
    assert "Sandgaon" in {g["name"] for g in await build.guides(s)} and r.by_name == {"Hillgaon", "Sandgaon"}


@pytest.mark.asyncio
async def test_what_others_do_while_a_step_runs_stays_done(two, monkeypatch):
    """The step, the news and the developer each hold a copy of the town: the last to write must not undo the others."""
    s, a, _, r = two
    await export.publish(s, a)
    town = a.id

    async def texts(session, city):
        session.add(Fact(city_id=city.id, topic="food", key="food.new", text="Tea is five rupees."))
        await session.commit()
        async with db.session() as other:
            mine = await other.get(City, town)
            await cities.note(other, mine, history={"zones": 3})
            await backstage.pause(other, mine, True)
            await backstage.hide(other, mine, True)
        return {"facts": 1}
    _quiet(monkeypatch, **{"facts.from_skeleton": texts})
    out = await build.step(town)
    assert "error" not in out and out["gained"] == {"facts": 1}
    await s.refresh(a)
    assert (a.meta["history"], a.meta["kb_paused"], a.meta["kb_counts"]["facts"]) == ({"zones": 3}, True, 7)
    assert (a.meta["kb_hidden"], a.kb_version, r.by_name) == (2, 0, set())           # the newer guide is hidden as well


async def _none(*_, **__):
    return 0


@pytest.mark.asyncio
async def test_deleting_takes_everything_of_one_town_and_the_next_guide_is_a_newer_one(two, monkeypatch):
    s, a, b, r = two
    monkeypatch.setattr(guide, "fill_meanings", _none)
    for _ in range(2):
        await cities.note(s, a, kb_arrival={"headline": str(a.kb_version)})
        await export.publish(s, a)
    await export.publish(s, b)
    assert a.kb_version == 2
    r.kv[f"intel:kb:lock:{a.id}"] = "1"
    with pytest.raises(backstage.Busy):
        await backstage.wipe(s, a)                                                # not under the hands of a running step
    r.kv.clear()
    waiting = await backstage.ask(s, a)
    with pytest.raises(backstage.Busy):
        await backstage.wipe(s, a)                                                # nor while one waits, which would build it anew
    waiting.state = "done"
    await s.commit()
    await backstage.wipe(s, a)
    for model in (Place, Fact, GuideSection, KbVideo, KbSource, KbChunk):
        assert (await _n(s, model, a.id), await _n(s, model, b.id) > 0 or model is KbChunk) == (0, True), model
    assert (a.kb_status, a.kb_version, a.trip_count) == ("none", 0, 1) and not os.path.exists(export.pack_path(a.id, 2))
    assert not [k for k in a.meta if k.startswith("kb_") and k != "kb_last"] and b.kb_version == 1
    assert "skeleton" in build.stages_due(a)
    await export.publish(s, a)
    assert a.kb_version == 3                                                     # a phone with the old one sees that this is newer


@pytest.mark.asyncio
async def test_one_section_is_written_again_and_the_others_stay(two, monkeypatch):
    s, a, _, _ = two
    asked = []

    async def model(task, prompt, schema, **k):
        asked.append((prompt.split("\n")[0], k.get("use_cache")))
        from server.intel.llm.run import LLMResult
        return LLMResult(data=schema(paragraphs=[{"text": "Written anew. " * 20, "fact_ids": []}], points=[]), text="", model="gemma-test")
    monkeypatch.setattr(guide, "run_json", model)
    monkeypatch.setattr(guide, "fill_meanings", _none)
    town = a.id
    out = await build.rewrite(town, "food")
    assert out["sections"]["written"] == 1 and asked == [("Section: Food", False)]          # not the same words from the cache
    s.expire_all()
    bodies = {g.slug: g.body for g in (await s.execute(select(GuideSection).where(GuideSection.city_id == town))).scalars()}
    assert bodies["food"].startswith("Written anew.") and bodies["getting_there"] == LONG and "practical" not in bodies
    step = (await s.execute(select(KbStep).where(KbStep.city_id == town))).scalar_one()
    assert (step.state, step.section) == ("done", "food")
    with pytest.raises(ValueError):
        await build.rewrite(town, "nothing")


@pytest.mark.asyncio
async def test_a_step_that_broke_off_is_said_so_and_old_ones_go(two):
    s, a, _, _ = two
    s.add_all([KbStep(city_id=a.id, at=NOW - timedelta(hours=3), state="running", why="trip", stages=[]),
               KbStep(city_id=a.id, at=NOW - timedelta(minutes=2), state="running", why="trip", stages=[{"stage": "videos", "at": 0, "took_s": None, "models": {}}]),
               KbStep(city_id=a.id, at=NOW - timedelta(days=61), state="done", why="trip", stages=[])])
    await s.commit()
    steps = (await backstage.town(s, a))["steps"]
    assert [x["state"] for x in steps] == ["running", "lost", "done"] and steps[0]["stages"][0]["stage"] == "videos"
    assert await backstage.clean() >= 1
    assert await _n(s, KbStep, a.id) == 2
