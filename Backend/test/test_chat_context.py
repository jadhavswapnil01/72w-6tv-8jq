"""Saarthi is told how old a position is and does not take an old town for where the traveller is now.

    docker exec -w /app dtid_backend python -m pytest test/test_chat_context.py -q
"""
from datetime import date
from types import SimpleNamespace

import pytest

from server.intel.chat import agent, tools
from server.intel.chat import whereabouts as where
from server.intel.chat.route import Look


def city(name):
    return SimpleNamespace(id=1, name=name, aliases=[])


def ctx(**kw):
    return tools.Ctx(s=None, user_id="u", **kw)


def test_a_fresh_exact_point_is_where_they_are():
    said = where.where_text(ctx(lat=12.97, lng=77.59, city=city("Bengaluru"), pos_age_s=250, accuracy_m=15))
    assert "in Bengaluru, position 4 minutes old, 15 m" in said


def test_a_town_seen_hours_ago_is_not_where_they_are():
    said = where.where_text(ctx(city=city("Ooty"), city_age_s=9 * 3600))
    assert "last seen in Ooty 9 hours ago; where they are now is not known" in said
    assert "is in Ooty" not in said
    old_point = where.where_text(ctx(lat=11.4, lng=76.7, city=city("Ooty"), pos_age_s=5 * 3600))
    assert "last seen in Ooty 5 hours ago" in old_point and "is in Ooty" not in old_point


def test_nothing_known_is_said_so():
    assert "where they are is not known; ask if it matters" in where.where_text(ctx()).lower()


def test_an_older_app_that_sends_no_time():
    assert "in Pune" in where.where_text(ctx(lat=18.5, lng=73.8, city=city("Pune")))
    said = where.where_text(ctx(), "Pune")
    assert "Pune" in said and "when is not known" in said and "is in Pune" not in said


AT = dict(lat=26.86, lng=75.79, pos_age_s=30, accuracy_m=20)


@pytest.mark.parametrize("known,look,how", [
    ({}, dict(intent="near", needs=["near"]), "exact"), (AT, dict(intent="near", needs=["near"]), None),
    ({**AT, "accuracy_m": 1800}, dict(intent="near"), "exact"), ({**AT, "pos_age_s": 1500}, dict(intent="idea", needs=["near"]), "exact"),
    ({}, dict(intent="near", around="Hawa Mahal"), None), ({}, dict(intent="near", town="Hampi"), None),
    ({}, dict(intent="near", town="Jaipur"), "exact"), ({}, dict(intent="way"), "rough"), ({**AT, "accuracy_m": 1800}, dict(intent="way"), None),
    ({}, dict(intent="fact", needs=["safety"]), "rough"), ({}, dict(intent="fact", needs=["safety"], town="Jaipur"), None),
    ({}, dict(intent="near", around="me"), "exact"), ({}, dict(intent="near", around="Jaipur"), "exact"), ({}, dict(intent="fact", needs=["guide"]), None),
    ({}, dict(intent="near", talk=True), None), ({}, dict(intent="trouble", needs=["near"], emergency=True), None),
])
def test_the_phone_is_asked_where_it_is_only_when_the_answer_depends_on_it(known, look, how):
    assert where.missing(ctx(city=city("Jaipur"), city_age_s=60, **known), Look(**look)) == how


@pytest.mark.asyncio
async def test_an_answer_waits_for_the_position_and_the_message_is_read_once(monkeypatch):
    """Seen on a phone: "I prefer veg" came without a position, and the answer was about places an hour away."""
    kept, looks = {}, []

    async def nothing(*_, **__):
        return []

    async def no_plan(*_):
        return None

    async def look(message, **_):
        looks.append(message)
        return Look(intent="near", depth="line", needs=["near"], kind="vegetarian food")

    async def think(c, *_, **__):
        yield {"answer": {"text": f"Natraj is close to {c.lat}.", "raw": "", "model": "m", "next": [], "shown": "", "put_right": 0}}

    async def get(k):
        return kept.get(k)

    async def put(k, v, ttl):
        kept[k] = v
    for of, name, fake in [(agent, "_rows", nothing), (agent, "history", nothing), (agent, "_earlier", nothing), (agent, "_save", nothing),
                           (agent.memory, "items", nothing), (tools, "my_plan", no_plan), (agent.route, "danger", nothing),
                           (agent.route, "look", look), (agent.route, "models_for", nothing), (agent, "think", think),
                           (agent.cache, "get_json", get), (agent.cache, "set_json", put)]:
        monkeypatch.setattr(of, name, fake)

    async def ask(**kw):
        c = ctx(city=city("Jaipur"), city_age_s=60, **kw)
        return [e async for e in agent.respond(None, "u", message="I prefer veg", conversation_id="c1", ctx=c)]
    first = await ask(can_locate=True)
    assert [next(iter(e)) for e in first] == ["meta", "where"] and first[1]["where"] == {"how": "exact"}
    again = await ask(**AT)
    assert any("Natraj is close to 26.86" in e.get("delta", "") for e in again) and looks == ["I prefer veg"]
    assert "where" not in {k for e in await ask() for k in e}, "an app that cannot say it is not asked"


def test_here_means_the_town_only_while_it_is_known():
    today = date(2026, 12, 26)
    trip = [{"name": "Shimoga", "start": "2026-12-26", "end": "2026-12-26"},
            {"name": "Ooty", "start": "2026-12-23", "end": "2026-12-25"}]
    assert where.here_name(ctx(city=city("Ooty"), city_age_s=600), today) == "Ooty"
    # The phone last saw Ooty yesterday: the plan says where they should be today.
    assert where.here_name(ctx(city=city("Ooty"), city_age_s=20 * 3600, trip=trip), today) == "Shimoga"
    assert where.here_name(ctx(city=city("Ooty"), city_age_s=20 * 3600), today) is None


def test_questions_without_an_answer_are_not_joined_to_the_next():
    turns = [{"role": "user", "content": "What is Hampi?"}, {"role": "assistant", "content": "A ruined city."},
             {"role": "user", "content": "how do I reach it"}, {"role": "user", "content": "best time to go?"},
             {"role": "assistant", "content": "October to March."}, {"role": "event", "content": "kept the plan"},
             {"role": "user", "content": "failed again"}]
    out = agent.conversation(turns)
    assert [t["role"] for t in out] == ["user", "model", "user", "model", "user"]
    assert out[2]["parts"] == [{"text": "best time to go?"}]
    assert out[4]["parts"] == [{"text": "(The traveller changed a card: kept the plan)"}]


@pytest.mark.asyncio
async def test_a_changed_plan_tells_when_the_hour_does_not_fit(monkeypatch):
    from server.intel.trips import advice, places
    from server.intel.trips.plan import Plan

    async def found(_s, items):
        for it in items:
            it.place.place_id, it.place.lat, it.place.lng = 7, 24.59, 73.63
        return []

    async def checks(_s, plan):
        return [{"item": plan.items[0].id, "icon": "schedule", "title": "Two things at 17:00", "line": "Boat on the lake, too"}]

    class Known:
        async def get(self, _model, place_id):
            return SimpleNamespace(name="Monsoon Palace", details={"card": {"hours": "9 am to 6 pm, last jeep up at 5 pm"}})
    monkeypatch.setattr(places, "resolve_plan", found)
    monkeypatch.setattr(advice, "checks", checks)
    ctx = tools.Ctx(s=Known(), user_id="u", use_trip=True, plan=Plan())
    got = await tools.t_trip_change(ctx, "Monsoon Palace", [{"op": "add", "place": "Monsoon Palace", "city": "Udaipur", "start": "2027-02-11T17:00"}])
    assert got["opening_times"] == {"Monsoon Palace": "9 am to 6 pm, last jeep up at 5 pm"}
    assert got["clashes"] == ["Two things at 17:00. Boat on the lake, too"] and "problems" not in got
