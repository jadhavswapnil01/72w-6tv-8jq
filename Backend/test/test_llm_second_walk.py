"""Someone who waits for an answer gets one more try when every free model is full for a moment."""
import asyncio

import pytest

from server.intel.llm import LLMError, quota, run

HELLO = [{"role": "user", "parts": [{"text": "hi"}]}]
GOOD = {"candidates": [{"content": {"parts": [{"text": "Hello"}]}, "finishReason": "STOP"}]}


@pytest.fixture
def calls(monkeypatch):
    """What each call answers, in order; the last one again after that."""
    script, made = [], []

    async def fake(model, payload, timeout, key):
        made.append(model)
        return script[min(len(made), len(script)) - 1]

    async def room(*a, **k):
        return True

    async def nothing(*a, **k):
        return None
    monkeypatch.setattr(run, "api_keys", lambda: [("", "k")])
    monkeypatch.setattr(run, "_call", fake)
    monkeypatch.setattr(run, "SECOND_WALK_S", 0.01)
    monkeypatch.setattr(quota, "acquire", room)
    for f in ("cool_down", "settle_tokens", "record_usage", "exhaust_day"):
        monkeypatch.setattr(quota, f, nothing)
    monkeypatch.setattr(quota.cache, "redis", lambda: (_ for _ in ()).throw(ConnectionError))    # counts in this process
    quota._local.clear()
    quota._local_exp.clear()
    return script, made


def _ask(task="chat_quick", **kw):
    return asyncio.run(run.generate(task, HELLO, **kw))


def test_full_for_a_moment_is_answered_on_the_second_walk(calls):
    script, made = calls
    n = len(run.TASKS["chat_quick"].models)
    script += [(503, {"error": {"message": "overloaded"}})] * n + [(200, GOOD)]
    assert _ask(deadline_s=30).text == "Hello"
    assert len(made) == n + 1


def test_a_refused_request_and_background_work_are_not_asked_twice(calls):
    script, made = calls
    script.append((400, {"error": {"message": "bad request"}}))
    with pytest.raises(LLMError):
        _ask(deadline_s=30)
    assert len(made) == len(run.TASKS["chat_quick"].models)
    made.clear()
    script[:] = [(503, {"error": {"message": "overloaded"}})]
    with pytest.raises(LLMError):
        _ask()                                            # nobody waits: no deadline
    assert len(made) == len(run.TASKS["chat_quick"].models)


def test_an_overloaded_model_rests_longer_each_time_and_costs_none_of_its_day(calls, monkeypatch):
    """Every round of a question asked it again, and every time it kept the traveller waiting before it refused."""
    monkeypatch.undo()
    monkeypatch.setattr(quota.cache, "redis", lambda: (_ for _ in ()).throw(ConnectionError))
    quota._local.clear()
    quota._local_exp.clear()
    model, now = "gemini-3.6-flash", [1000.0]
    monkeypatch.setattr(quota.time, "time", lambda: now[0])

    async def story():
        rests = []
        for _ in range(3):
            assert await quota.acquire(model, 10, "interactive", "a")
            await quota.overloaded(model, "a")
            assert not await quota.acquire(model, 10, "interactive", "b"), "it rests on every key"
            assert await quota.acquire(model, 10, "interactive", "b", tired_too=True), "but answers when nobody else can"
            start = now[0]
            while await quota.tired(model):
                now[0] += 5
            rests.append(now[0] - start)
        used = quota._local[f"intel:llm:rpd:a:{model}:{quota.pacific_day()}"]
        return rests, used
    rests, used = asyncio.run(story())
    assert rests[0] >= 30 and rests[1] >= 2 * rests[0] - 5 and rests[2] >= 2 * rests[1] - 5
    assert used == 0


def test_a_later_question_goes_past_the_overloaded_model_at_once(calls, monkeypatch):
    script, made = calls
    first, second = run.TASKS["chat_quick"].models[:2]

    async def room(model, est, priority="batch", slot="", day_share=1.0, tired_too=False):
        return tired_too or not await quota.tired(model)
    monkeypatch.setattr(quota, "acquire", room)
    script += [(503, {"error": {"message": "high demand"}}), (200, GOOD)]
    assert _ask(deadline_s=30).model == second and made == [first, second]
    assert _ask(deadline_s=30).model == second and made == [first, second, second]
