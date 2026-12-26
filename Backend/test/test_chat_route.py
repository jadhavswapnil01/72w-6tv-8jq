"""The first look at a message: length, tools and models (chat/route.py). No network.

    docker exec -w /app dtid_backend python -m pytest test/test_chat_route.py -q
"""
import json
from pathlib import Path
from types import SimpleNamespace

import pytest

from server.intel import near
from server.intel.chat import agent, route, tools
from server.intel.chat.route import Form, Look
from server.intel.llm import LLMError
from server.intel.llm.run import LLMResult

URGENT = ["help me", "please help me!!", "HELP", "someone is following me", "a man is following us near the ghat",
          "The auto driver has taken a different road and won't stop", "he won't let me out", "I was just robbed",
          "my friend had an accident", "she is bleeding a lot", "it's an emergency", "bachao", "madad karo", "बचाओ",
          "they are harassing me at the station", "I can't breathe properly up here"]
CALM = ["can you help me plan a day", "help me find a hotel", "how do I change my emergency contacts", "who attacked Hampi?",
        "tell me about the attack on Hampi in 1565", "the rain won't stop", "he won't stop talking about Goa",
        "is this road accident-prone?", "what is the emergency number in India", "meri madad karo hotel dhundhne me"]


def test_danger_is_heard_in_the_words_the_app_knows_too():
    said = json.loads((Path(__file__).parent / "danger.json").read_text(encoding="utf-8"))
    assert [m for m in said["yes"] if not (route.rules(m) or Look()).emergency] == []
    assert [m for m in said["no"] if (route.rules(m) or Look()).emergency] == []


def test_an_emergency_is_seen_without_a_model_and_a_request_for_help_is_not_one():
    assert [m for m in URGENT if not (route.rules(m) or Look()).emergency] == []
    assert [m for m in CALM if (route.rules(m) or Look()).emergency] == []


@pytest.mark.asyncio
async def test_the_model_reads_the_rest_and_code_picks_the_lane(monkeypatch):
    asked = []

    def says(**form):
        async def run_json(task, prompt, out, **kw):
            asked.append(prompt)
            return LLMResult(data=Form(**form), text="", model="m")
        monkeypatch.setattr(route, "run_json", run_json)

    hello = await route.look("hi Saarthi!")
    assert (hello.depth, hello.lane, hello.talk, asked) == ("line", "quick", True, [])

    says(intent="near", depth="line", needs=["near"], kind="medical shop")
    near = await route.look("medical shop near me", moment="Now: Thursday, 20:15", before=[("user", "a\nb")])
    assert (near.lane, near.kind) == ("quick", "medical shop") and "Thursday, 20:15" in asked[0] and "a b" in asked[0]

    says(intent="idea", depth="normal")
    day = await route.look("plan my day tomorrow")
    assert (day.intent, day.depth, day.lane) == ("plan", "plan", "best")
    assert (await route.look("explain in detail why it is empty")).depth == "detailed"

    says(intent="trouble", depth="normal", hard=True)
    assert (await route.look("we missed the train, what now?")).lane == "best"
    says(intent="trip", depth="line", hard=True)
    assert (await route.look("which side of the train is the lake on?")).lane == "smart"

    async def busy(*a, **kw):
        raise LLMError("busy")
    monkeypatch.setattr(route, "run_json", busy)
    unread = await route.look("which side of the lake is quieter?")
    assert (unread.depth, unread.lane) == ("normal", "smart")


@pytest.mark.parametrize("message,searched", [
    ("Is my PNR confirmed now?", False), ("मेरा टिकट कन्फर्म हुआ क्या?", False), ("is my train running late", False),
    ("which platform for the Goa Express", False), ("any strike in the city today", True), ("is the toy train running in December", True)])
def test_live_train_status_is_not_searched_on_the_web(message, searched):
    look, ctx = Look(intent="trip", needs=["news"], query="status"), tools.Ctx(s=None, user_id="u")
    assert ("web_search" in {d["name"] for d in tools.declared(ctx, look, message)}) == searched
    assert any(name == "web_search" for name, _ in agent.lookups(ctx, look, message)) == searched


@pytest.mark.asyncio
async def test_near_a_landmark_of_another_town_is_not_the_middle_of_that_town(monkeypatch):
    town, asked = SimpleNamespace(name="Hyderabad", aliases=[], bbox=None, lat=17.385, lng=78.4867), []

    async def find_city(ctx, name):
        return town if "hyderabad" in (name or "").lower() else None

    async def spot(ctx, name, city):
        return (17.3616, 78.4747, name) if (name, city) == ("Charminar", town) else None

    async def nowhere(ctx, place):
        return None

    async def find(s, lat, lng, kind, **kw):
        asked.append((lat, lng))
        return near.Found("atm", "ATMs", "local_atm", [near.Near("SBI ATM", lat, lng, 80)], 5000, True)

    async def towns(ctx):
        return {"hyderabad": town}
    for name, fake in {"find_city": find_city, "_spot": spot, "_plan_point": nowhere, "_town_names": towns}.items():
        monkeypatch.setattr(tools, name, fake)
    monkeypatch.setattr(near, "find", find)
    for around in ("Charminar, Hyderabad", "Hyderabad"):
        await tools.t_nearby(tools.Ctx(s=None, user_id="u"), "atm", around=around)
    assert asked == [(17.3616, 78.4747), (17.385, 78.4867)]
    told = await tools.t_nearby(tools.Ctx(s=None, user_id="u"), "atm", around="Golconda, Hyderabad")
    assert "which place they mean" in told["error"] and len(asked) == 2, "the closest to a place that is not found is not known"

    async def nothing(*_, **__):
        return near.Found("ev", "EV charging", "local_atm", [], 5000, True)
    monkeypatch.setattr(near, "find", nothing)
    ctx = tools.Ctx(s=None, user_id="u")
    assert (await tools.t_nearby(ctx, "ev", around="Hyderabad"))["places"] == []
    assert [(a["kind"], a["params"]) for a in ctx.actions] == [("open_map", {"place": "EV charging near Hyderabad"})], "a way on"


JAIPUR = SimpleNamespace(id=1, name="Jaipur", aliases=["Jeypore"], bbox=None, lat=26.9124, lng=75.7873, kb_version=1, trip_count=1)
PALACE = (26.9239, 75.8267, "Hawa Mahal")
AT = (26.8600, 75.7900)                                  # where they are: 6 km from the middle of the town


@pytest.fixture
def look_around(monkeypatch):
    """Runs a search as a model asks for it; gives (where it was made, what the model is told, the card)."""
    async def town(ctx, name):
        return JAIPUR if name and "jaipur" in name.lower() else ctx.city if not name else None

    async def towns(ctx):
        return {"jaipur": JAIPUR, "jeypore": JAIPUR}

    async def on_the_plan(ctx, place):
        return (26.95, 75.70, "Hotel Jaipur Residency") if place == "my hotel" else None

    async def spot(ctx, name, city):
        return {"hawa mahal": PALACE, "motiram khanaval": (26.99, 75.85, "Motiram Khanaval")}.get(name.lower())
    for name, fake in {"find_city": town, "_town_names": towns, "_plan_point": on_the_plan, "_spot": spot}.items():
        monkeypatch.setattr(tools, name, fake)
    made = []

    async def find(s, lat, lng, kind, **kw):
        made.append((lat, lng))
        return near.Found("veg", "Vegetarian food", "restaurant", [near.Near("Veg Corner", lat + 0.004, lng, 580, walk_min=8, rating=4.4)],
                          5000, True, closest=False)
    monkeypatch.setattr(near, "find", find)

    async def run(*said, around=None, here=True, kind="vegetarian food", read="", age=30):
        ctx = tools.Ctx(s=None, user_id="u", city=JAIPUR, city_age_s=60, heard=list(said), around=read)
        if here:
            ctx.lat, ctx.lng, ctx.pos_age_s, ctx.accuracy_m = *AT, age, 20
        told = await tools.t_nearby(ctx, kind, around=around)
        return made.pop() if made else None, told, ctx.blocks[0] if ctx.blocks else None
    return run


DINNER = "Good places for dinner in Jaipur that are open now?"


@pytest.mark.asyncio
@pytest.mark.parametrize("said,around", [
    ("I prefer veg", "Jaipur"), ("I prefer veg", "Jeypore, Rajasthan"), ("I prefer veg", "Motiram Khanaval, Jaipur"), ("I prefer veg", "me"),
    ("I prefer veg", "current location"), ("veg food near me", "Hawa Mahal"), ("मुझे शाकाहारी चाहिए", "Motiram Khanaval, Jaipur"),
    ("Is there any veg place?", "Motiram Khanaval, Jaipur"), ("veg khana kahan milega", "Motiram Khanaval"), ("dinner in Jaipur", "Jaipur Station"),
    ("any veg hotel by this evening", "Hotel Veg Corner, Jaipur"), ("veg dinner till 11 pm", "Pink Mall, Jaipur")])
async def test_what_a_model_puts_in_does_not_move_them(look_around, said, around):
    """Seen on a phone: "1.5 km, 20 min walk", and on the map it was 14 km away. The list was made around a place that the
    model had put in by itself."""
    where, told, card = await look_around(DINNER, said, around=around)
    assert where == AT and "measured_from" not in told and "around" not in card
    assert told["places"][0]["distance"] == "580 m, 8 min walk" and card["items"][0]["distance_m"] == 580


@pytest.mark.asyncio
@pytest.mark.parametrize("said,around,read", [
    (("veg food near Hawa Mahal",), "Hawa Mahal, Jaipur", ""), (("anything near hawamehal?", "I prefer veg"), "Hawa Mahal", ""),
    (("tell me about Hawa Mahal", "veg food near it"), "Hawa Mahal, Jaipur", ""), (("हवा महल के पास शाकाहारी",), "Hawa Mahal", "हवा महल"),
    (("what’s good nearby Hawa Mahal?",), "Hawa Mahal, Jaipur", ""), (("What can I eat there?",), "Hawa Mahal", "")])
async def test_a_list_around_a_place_they_named_says_from_where_it_is_measured(look_around, said, around, read):
    where, told, card = await look_around(*said, around=around, read=read)
    assert where == PALACE[:2] and told["measured_from"] == "Hawa Mahal"
    assert told["places"][0]["distance"] == "580 m, 8 min walk from Hawa Mahal; about 11 km from them"
    assert card["title"] == "Vegetarian food near Hawa Mahal" and card["around"] == {"name": "Hawa Mahal", "town": False}
    item = card["items"][0]
    assert (item["from_m"], item["from_min"]) == (580, 8) and 10_000 < item["distance_m"] < 12_000 and "walk_min" not in item


@pytest.mark.asyncio
async def test_without_a_position_a_town_is_only_a_town(look_around):
    """The middle of the town is not where they are: no distances, and nothing is called close."""
    for around in (None, "Jaipur", "Motiram Khanaval, Jaipur"):
        where, told, card = await look_around(DINNER, "I prefer veg", around=around, here=False)
        assert where == (JAIPUR.lat, JAIPUR.lng) and "distance" not in told["places"][0] and "as a whole" in told["note"]
        assert card["title"] == "Vegetarian food in Jaipur" and card["around"] == {"name": "Jaipur", "town": True}
        assert not {"distance_m", "walk_min", "from_m"} & card["items"][0].keys()
    where, told, card = await look_around("medical shop", around="Jaipur", here=False, kind="medical shop")
    assert where is None and card is None and "Ask where they are" in told["error"], "of a town the closest is not known"
    for said in ("where can I eat near my hotel", "food near the hotel"):
        assert (await look_around(said, around="my hotel", here=False))[0] == (26.95, 75.70)


def test_the_length_follows_the_moment_and_the_person():
    normal, plan = Look(depth="normal"), Look(depth="plan", intent="plan")
    assert route.adjust(normal, moving=True).depth == "short" and route.adjust(normal, danger=True).depth == "short"
    assert route.adjust(normal, length=-0.6).depth == "short" and route.adjust(normal, length=0.6).depth == "detailed"
    assert route.adjust(plan, moving=True, length=-1).depth == "plan"
    assert [route.step("normal", w) for w in ("shorter", "more")] == ["short", "detailed"] and route.step("line", "shorter") == "line"
