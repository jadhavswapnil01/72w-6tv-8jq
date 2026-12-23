"""The first look at a message: length, tools and models (chat/route.py). No network.

    docker exec -w /app dtid_backend python -m pytest test/test_chat_route.py -q
"""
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
    town, asked = SimpleNamespace(name="Hyderabad", lat=17.385, lng=78.4867), []

    async def find_city(ctx, name):
        return town if "hyderabad" in (name or "").lower() else None

    async def spot(ctx, name, city):
        return (17.3616, 78.4747, name) if (name, city) == ("Charminar", town) else None

    async def nowhere(ctx, place):
        return None

    async def find(s, lat, lng, kind, **kw):
        asked.append((lat, lng))
        return near.Found("atm", "ATMs", "local_atm", [near.Near("SBI ATM", lat, lng, 80)], 5000, True)
    for name, fake in {"find_city": find_city, "_spot": spot, "_plan_point": nowhere}.items():
        monkeypatch.setattr(tools, name, fake)
    monkeypatch.setattr(near, "find", find)
    for around in ("Charminar, Hyderabad", "Hyderabad", "Golconda, Hyderabad"):      # one that is not found: the town
        await tools.t_nearby(tools.Ctx(s=None, user_id="u"), "atm", around=around)
    assert asked == [(17.3616, 78.4747), (17.385, 78.4867), (17.385, 78.4867)]

    async def nothing(*_, **__):
        return near.Found("ev", "EV charging", "local_atm", [], 5000, True)
    monkeypatch.setattr(near, "find", nothing)
    ctx = tools.Ctx(s=None, user_id="u")
    assert (await tools.t_nearby(ctx, "ev", around="Hyderabad"))["places"] == []
    assert [(a["kind"], a["params"]) for a in ctx.actions] == [("open_map", {"place": "EV charging near Hyderabad"})], "a way on"


def test_the_length_follows_the_moment_and_the_person():
    normal, plan = Look(depth="normal"), Look(depth="plan", intent="plan")
    assert route.adjust(normal, moving=True).depth == "short" and route.adjust(normal, danger=True).depth == "short"
    assert route.adjust(normal, length=-0.6).depth == "short" and route.adjust(normal, length=0.6).depth == "detailed"
    assert route.adjust(plan, moving=True, length=-1).depth == "plan"
    assert [route.step("normal", w) for w in ("shorter", "more")] == ["short", "detailed"] and route.step("line", "shorter") == "line"
