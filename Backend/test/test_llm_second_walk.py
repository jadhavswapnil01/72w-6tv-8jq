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
