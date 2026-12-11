"""Unit tests for the quota-aware Gemini fallback router (plan Task 2.2).

    docker exec -w /app dtid_backend python -m pytest test/test_gemini_router.py -q
"""
from datetime import datetime
from zoneinfo import ZoneInfo

import pytest

from tourist_safety_chatbot.utils.gemini_router import (
    GeminiRouter,
    LLMUnavailable,
    ModelQuota,
    next_pacific_midnight,
)

PT = ZoneInfo("America/Los_Angeles")


def ok(text):
    return 200, {"candidates": [{"content": {"parts": [{"text": text}]}, "finishReason": "STOP"}]}


def quota_429(quota_id, retry="37s"):
    return 429, {"error": {"code": 429, "status": "RESOURCE_EXHAUSTED", "message": "quota", "details": [
        {"@type": "type.googleapis.com/google.rpc.QuotaFailure",
         "violations": [{"quotaId": quota_id, "quotaValue": "20"}]},
        {"@type": "type.googleapis.com/google.rpc.RetryInfo", "retryDelay": retry},
    ]}}


class FakeTransport:
    """Scripted responses per model; records every call."""

    def __init__(self, script):
        self.script = {m: list(r) for m, r in script.items()}
        self.calls = []

    def __call__(self, model, payload, timeout):
        self.calls.append((model, payload))
        queue = self.script.get(model) or [(500, {"error": {"message": "unscripted"}})]
        return queue.pop(0) if len(queue) > 1 else queue[0]


class Clock:
    def __init__(self, t):
        self.t = t

    def __call__(self):
        return self.t


CHAIN = [ModelQuota("gemini-a", rpm=5, rpd=20, tpm=250_000),
         ModelQuota("gemini-b", rpm=15, rpd=500, tpm=250_000),
         ModelQuota("gemma-c", rpm=30, rpd=14_400, tpm=16_000)]
NOON_PT = datetime(2026, 12, 2, 12, 0, tzinfo=PT).timestamp()


def make(script, t=NOON_PT):
    transport = FakeTransport(script)
    clock = Clock(t)
    return GeminiRouter(api_key="k", chain=CHAIN, transport=transport, clock=clock), transport, clock


def test_first_model_answers():
    router, transport, _ = make({"gemini-a": [ok("hello")]})
    assert router.generate("hi") == "hello"
    assert [m for m, _ in transport.calls] == ["gemini-a"]


def test_per_minute_429_falls_through_and_cools_down_for_retry_delay():
    router, transport, clock = make({"gemini-a": [quota_429("GenerateRequestsPerMinutePerProjectPerModel-FreeTier", "37s"), ok("a")],
                                     "gemini-b": [ok("b")]})
    assert router.generate("hi") == "b"
    clock.t += 30
    assert router.generate("again") == "b"            # gemini-a still cooling down: not called
    assert [m for m, _ in transport.calls] == ["gemini-a", "gemini-b", "gemini-b"]
    clock.t += 10                                       # 40 s > 37 s retry delay
    assert router.generate("later") == "a"


def test_per_day_429_skips_model_until_pacific_midnight():
    router, transport, clock = make({"gemini-a": [quota_429("GenerateRequestsPerDayPerProjectPerModel-FreeTier", "20s"), ok("a")],
                                     "gemini-b": [ok("b")]})
    assert router.generate("hi") == "b"
    clock.t += 6 * 3600                                 # 18:00 PT, same day
    assert router.generate("evening") == "b"
    clock.t = datetime(2026, 12, 3, 0, 0, 5, tzinfo=PT).timestamp()
    assert router.generate("next day") == "a"


def test_local_rpm_budget_skips_model_without_calling_it():
    router, transport, _ = make({"gemini-a": [ok("a")], "gemini-b": [ok("b")]})
    answers = [router.generate(f"q{i}") for i in range(6)]
    assert answers == ["a"] * 5 + ["b"]
    assert [m for m, _ in transport.calls].count("gemini-a") == 5


def test_server_error_falls_through_to_next_model():
    router, _, _ = make({"gemini-a": [(503, {"error": {"message": "overloaded"}})], "gemini-b": [ok("b")]})
    assert router.generate("hi") == "b"


def test_all_models_failing_raises_llm_unavailable():
    router, _, _ = make({"gemini-a": [(500, {})], "gemini-b": [(500, {})], "gemma-c": [(500, {})]})
    with pytest.raises(LLMUnavailable):
        router.generate("hi")


def test_gemma_is_skipped_when_prompt_exceeds_its_token_budget():
    router, transport, _ = make({"gemini-a": [(500, {})], "gemini-b": [(500, {})], "gemma-c": [ok("c")]})
    with pytest.raises(LLMUnavailable):
        router.generate("x" * 60_000)                   # ~15k tokens > 12k safe budget for 16k TPM
    assert "gemma-c" not in [m for m, _ in transport.calls]


def test_gemma_gets_system_prompt_inlined_not_as_system_instruction():
    router, transport, _ = make({"gemini-a": [(500, {})], "gemini-b": [(500, {})], "gemma-c": [ok("c")]})
    assert router.generate("question", system="You are Saarthi.") == "c"
    model, payload = transport.calls[-1]
    assert model == "gemma-c"
    assert "systemInstruction" not in payload
    assert payload["contents"][0]["parts"][0]["text"].startswith("You are Saarthi.")


def test_gemini_gets_system_instruction_field():
    router, transport, _ = make({"gemini-a": [ok("a")]})
    router.generate("question", system="You are Saarthi.")
    _, payload = transport.calls[0]
    assert payload["systemInstruction"]["parts"][0]["text"] == "You are Saarthi."


def test_thought_parts_are_not_returned():
    router, _, _ = make({"gemini-a": [(200, {"candidates": [{"content": {"parts": [
        {"text": "thinking...", "thought": True}, {"text": "answer"}]}, "finishReason": "STOP"}]})]})
    assert router.generate("hi") == "answer"


def test_next_pacific_midnight():
    t = datetime(2026, 12, 2, 23, 59, tzinfo=PT).timestamp()
    assert next_pacific_midnight(t) == datetime(2026, 12, 3, 0, 0, tzinfo=PT).timestamp()


def test_a_cut_off_answer_is_logged(caplog):
    cut = (200, {"candidates": [{"finishReason": "MAX_TOKENS", "content": {"parts": [{"text": "Call 112 or **1"}]}}]})
    router, _, _ = make({"gemini-a": [cut]})
    with caplog.at_level("WARNING"):
        assert router.generate("emergency numbers") == "Call 112 or **1"
    assert any("MAX_TOKENS" in r.getMessage() and "gemini-a" in r.getMessage() for r in caplog.records)


def test_a_deadline_stops_the_chain_and_shortens_the_last_wait():
    """A chat answer cannot wait for ten slow models in turn (a 503 can take ~35 s to come back)."""
    busy = (503, {"error": {"message": "high demand"}})
    clock = Clock(NOON_PT)
    script = FakeTransport({"gemini-a": [busy], "gemini-b": [busy], "gemma-c": [ok("c")]})
    timeouts = []

    def slow(model, payload, timeout):
        timeouts.append(timeout)
        clock.t += 35
        return script(model, payload, timeout)

    router = GeminiRouter(api_key="k", chain=CHAIN, transport=slow, clock=clock, request_timeout=45.0)
    with pytest.raises(LLMUnavailable):
        router.generate("hi", deadline=60)
    assert [m for m, _ in script.calls] == ["gemini-a", "gemini-b"]
    assert timeouts == [45.0, 25.0]


def test_without_a_deadline_every_model_is_tried():
    busy = (503, {"error": {"message": "high demand"}})
    clock = Clock(NOON_PT)
    script = FakeTransport({"gemini-a": [busy], "gemini-b": [busy], "gemma-c": [ok("c")]})

    def slow(model, payload, timeout):
        clock.t += 35
        return script(model, payload, timeout)

    router = GeminiRouter(api_key="k", chain=CHAIN, transport=slow, clock=clock)
    assert router.generate("hi") == "c"


def test_each_attempt_can_be_capped_so_slow_refusals_leave_time_for_the_next_model():
    busy = (503, {"error": {"message": "high demand"}})
    clock = Clock(NOON_PT)
    script = FakeTransport({"gemini-a": [busy], "gemini-b": [busy], "gemma-c": [ok("c")]})
    timeouts = []

    def slow(model, payload, timeout):
        timeouts.append(timeout)
        clock.t += timeout if model != "gemma-c" else 3   # the busy ones use up their whole wait
        return script(model, payload, timeout)

    router = GeminiRouter(api_key="k", chain=CHAIN, transport=slow, clock=clock, request_timeout=45.0)
    assert router.generate("hi", deadline=60, attempt_timeout=20) == "c"
    assert timeouts == [20.0, 20.0, 20.0]
