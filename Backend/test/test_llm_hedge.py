"""Nobody waits for a model that hangs: the next one is asked beside it and the first answer counts."""
import asyncio
import json
import time

import httpx
import pytest

from server.intel.llm import LLMError, quota, run

HELLO = [{"role": "user", "parts": [{"text": "hi"}]}]
CHAIN = ["first", "second", "third"]


def _good(text):
    return 200, {"candidates": [{"content": {"parts": [{"text": text}]}, "finishReason": "STOP"}]}


@pytest.fixture
def world(monkeypatch):
    """[plan]: model -> (seconds until its first word, its words, what the call returns). What happened is in the rest.
    A model in plan["thinking"] shows at once that it is at work."""
    plan, asked, stopped, rests = {}, [], [], []

    async def answer(model, sink=None, alive=None):
        asked.append(model)
        wait, words, result = plan[model]
        try:
            if alive and model in plan.get("thinking", ()):
                alive()
            await asyncio.sleep(wait)
            for w in words:
                if sink:
                    sink(w)
                await asyncio.sleep(0.01)
        except asyncio.CancelledError:
            stopped.append(model)
            raise
        return result

    async def call(model, payload, timeout, key):
        return await answer(model)

    async def stream(model, payload, timeout, key, sink, alive):
        return await answer(model, sink, alive)

    async def room(*a, **k):
        return True

    async def nothing(*a, **k):
        return None

    async def rest(model, seconds, why="", slot=""):
        rests.append((model, seconds, why, slot))

    async def tire(model, seconds, why=""):
        rests.append((model, seconds, why, ""))

    async def payload(*a, **k):
        return {}

    async def count(key, by, ttl):
        counted[key] = counted.get(key, 0) + by
        return counted[key]
    counted = {}
    monkeypatch.setattr(quota, "_incr", count)
    monkeypatch.setattr(run, "api_keys", lambda: [("", "k")])
    monkeypatch.setattr(run, "_call", call)
    monkeypatch.setattr(run, "_stream", stream)
    monkeypatch.setattr(run, "_payload", payload)
    monkeypatch.setitem(run.TASKS, "chat_quick", run.TaskSpec(CHAIN, priority="interactive", hedge_s=0.05))
    monkeypatch.setattr(quota, "acquire", room)
    monkeypatch.setattr(quota, "cool_down", rest)
    monkeypatch.setattr(quota, "tire", tire)
    for f in ("settle_tokens", "record_usage", "exhaust_day"):
        monkeypatch.setattr(quota, f, nothing)
    return plan, asked, stopped, rests


def _ask(**kw):
    return asyncio.run(run.generate("chat_quick", HELLO, deadline_s=30, **kw))


def test_the_second_model_answers_when_the_first_hangs(world):
    plan, asked, stopped, rests = world
    plan |= {"first": (20, [], _good("late")), "second": (0.01, [], _good("Hello"))}
    assert _ask().model == "second"
    assert asked == ["first", "second"]
    assert stopped == ["first"]
    assert rests == [("first", quota.SLOW_REST_S, "slow", "")]    # not asked again for a while, on any key


def test_a_model_that_hangs_again_and_again_rests_longer_each_time(world):
    plan, asked, stopped, rests = world
    plan |= {"first": (20, [], _good("late")), "second": (0.01, [], _good("Hello"))}
    for _ in range(4):
        assert _ask().model == "second"
    assert [r[1] for r in rests] == [90, 270, 810, 1800]


def test_a_quick_model_is_asked_alone_and_a_later_loser_is_not_punished(world):
    plan, asked, stopped, rests = world
    plan |= {"first": (0.01, [], _good("Hi")), "second": (20, [], _good("late"))}
    assert _ask().model == "first" and asked == ["first"]
    asked.clear()
    plan["first"] = (0.075, [], _good("Hi"))
    assert _ask().model == "first"
    assert asked == ["first", "second"] and stopped == ["second"] and rests == []


def test_a_model_that_is_seen_thinking_is_waited_for(world):
    plan, asked, stopped, rests = world
    plan |= {"thinking": ["first"], "first": (0.3, ["Hi"], _good("Hi")), "second": (0.0, ["x"], _good("x"))}
    assert _ask(on_text=lambda w: None).model == "first" and asked == ["first"]


def test_when_the_time_for_first_words_is_up_a_sure_model_is_asked_and_the_thinker_is_not_punished(world, monkeypatch):
    plan, asked, stopped, rests = world
    monkeypatch.setitem(run.TASKS, "chat_quick", run.TaskSpec(CHAIN, priority="interactive", hedge_s=0.05, sure=("third",)))
    plan |= {"thinking": ["first"], "first": (20, [], _good("late")), "third": (0.01, ["Hi"], _good("Hi"))}
    assert _ask(on_text=lambda w: None, words_s=0.15).model == "third"
    assert asked == ["first", "third"] and stopped == ["first"] and rests == []


def test_a_resting_model_is_asked_rather_than_waiting_for_a_silent_one(world, monkeypatch):
    """The only rested model hung for 13 to 26 s, and everybody else was left alone after an overload."""
    plan, asked, stopped, _ = world

    async def room(model, *a, tired_too=False, **k):
        return model == "first" or tired_too
    monkeypatch.setattr(quota, "acquire", room)
    plan |= {"first": (20, [], _good("late")), "second": (0.01, ["Hi"], _good("Hi"))}
    begun = time.monotonic()
    assert _ask(on_text=lambda w: None, words_s=5).model == "second"
    assert asked == ["first", "second"] and stopped == ["first"]
    assert time.monotonic() - begun < 1, "asked when the first stayed silent, not when the time for first words was up"


def test_the_sure_one_goes_first_among_those_who_rest(world, monkeypatch):
    plan, asked, stopped, _ = world
    monkeypatch.setitem(run.TASKS, "chat_quick", run.TaskSpec(CHAIN, priority="interactive", hedge_s=0.05, sure=("third",)))

    async def room(model, *a, tired_too=False, **k):
        return model == "first" or tired_too
    monkeypatch.setattr(quota, "acquire", room)
    plan |= {"first": (20, [], _good("late")), "third": (0.0, [], (503, {"error": {"message": "high demand"}})),
             "second": (0.01, ["Hi"], _good("Hi"))}
    assert _ask(on_text=lambda w: None, words_s=5).model == "second"
    assert asked == ["first", "third", "second"] and stopped == ["first"]


def test_never_more_than_three_at_once(world, monkeypatch):
    plan, asked, stopped, _ = world
    chain = [*CHAIN, "fourth", "fifth"]
    monkeypatch.setitem(run.TASKS, "chat_quick", run.TaskSpec(chain, priority="interactive", hedge_s=0.03))
    plan |= {m: (20, [], _good("late")) for m in chain} | {"first": (0.4, [], _good("at last"))}
    assert _ask().text == "at last"
    assert asked == CHAIN and sorted(stopped) == ["second", "third"]


def test_errors_move_on_to_the_next_model(world):
    plan, asked, _, _ = world
    plan |= {m: (0.0, [], (400, {"error": {"message": "bad request"}})) for m in CHAIN}
    with pytest.raises(LLMError):
        _ask()
    assert asked == CHAIN


def test_words_come_from_one_model_only(world):
    plan, _, stopped, _ = world
    plan |= {"first": (0.1, ["a", "b"], _good("ab")), "second": (0.02, ["x", "y"], _good("xy"))}
    words = []
    got = _ask(on_text=words.append)
    assert (got.text, "".join(words)) == ("xy", "xy")
    assert stopped == ["first"]


def test_a_model_that_breaks_off_is_taken_over_after_a_restart(world):
    plan, asked, _, _ = world
    plan |= {"first": (0.0, ["half "], (599, {"error": {"message": "network: gone"}})),
             "second": (0.0, ["whole"], _good("whole"))}
    words = []
    got = _ask(on_text=words.append, on_restart=lambda: words.append("|"))
    assert words == ["half ", "|", "whole"] and got.model == "second" and asked == ["first", "second"]


def _streamed(monkeypatch, response, alive=lambda: None):
    async def same(name, key):
        return name

    def handler(request):
        assert request.url.path.endswith("/m:streamGenerateContent") and request.url.params["alt"] == "sse"
        return response
    monkeypatch.setattr(run.catalog, "real_id", same)
    words = []

    async def ask():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as c:
            monkeypatch.setattr(run, "client", lambda: c)
            return await run._stream("m", {}, 5, "k", words.append, alive)
    return (*asyncio.run(ask()), words)


def test_a_stream_shows_the_words_and_keeps_the_rest_as_sent(monkeypatch):
    call = {"functionCall": {"name": "nearby", "args": {}}, "thoughtSignature": "sig"}
    chunks = [{"candidates": [{"content": {"parts": [{"text": "hmm", "thought": True}]}}]},
              {"candidates": [{"content": {"parts": [{"text": "Hel"}]}}]},
              {"candidates": [{"content": {"parts": [{"text": "lo"}, call]}, "finishReason": "STOP"}],
               "usageMetadata": {"promptTokenCount": 5, "candidatesTokenCount": 2}}]
    signs = []
    status, body, words = _streamed(monkeypatch, httpx.Response(200, text="".join(f"data: {json.dumps(c)}\r\n\r\n" for c in chunks)),
                                    lambda: signs.append(1))
    assert status == 200 and words == ["Hel", "lo"] and signs == [1]
    assert not any(p.get("text") == "hmm" for p in body["candidates"][0]["content"]["parts"]), "a summary of thoughts is not sent back"
    assert run._text_of(body) == ("Hello", [{"name": "nearby", "args": {}}], "STOP")
    assert body["candidates"][0]["content"]["parts"][-1] == call and body["usageMetadata"]["promptTokenCount"] == 5


def test_half_an_answer_is_not_an_answer(monkeypatch):
    half = {"candidates": [{"content": {"parts": [{"text": "The last train leaves at"}]}}]}
    status, _, words = _streamed(monkeypatch, httpx.Response(200, text=f"data: {json.dumps(half)}\r\n\r\n"))
    assert status == 599 and words == ["The last train leaves at"]


def test_a_refused_stream_says_why(monkeypatch):
    status, body, words = _streamed(monkeypatch, httpx.Response(429, json={"error": {"message": "slow down"}}))
    assert (status, body["error"]["message"], words) == (429, "slow down", [])
