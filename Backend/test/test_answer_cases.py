"""The situations answers are judged with (server/intel/chat/evaluate.py): complete, spread, and without a network.

    docker exec -w /app dtid_backend python -m pytest test/test_answer_cases.py -q
"""
import asyncio
from collections import Counter

from server.intel.chat import agent, evaluate, tools
from server.intel.llm.run import LLMResult

CASES = evaluate.load()


def test_the_situations_spread_over_kinds_and_lengths():
    assert len({c["id"] for c in CASES}) == len(CASES) == 74
    kinds, depths = Counter(c["kind"] for c in CASES), Counter(c["depth"] for c in CASES)
    assert kinds["near"] == 12 and kinds["rail"] == 10 and kinds["where"] == 8 and kinds["talk"] == 8
    assert set(depths) == set(evaluate.WORDS) and min(depths.values()) >= 8
    for c in CASES:
        assert evaluate.context(c).now and len(evaluate.plan_of(c).items) == len(c.get("plan", []))


def _answer(monkeypatch, case_id, text):
    """What the traveller would read if a model wrote [text], also when asked to write it again."""
    async def model(task, contents, **kw):
        return LLMResult(data=None, text=text, model="m", raw={})
    monkeypatch.setattr(agent, "generate", model)
    case = next(c for c in CASES if c["id"] == case_id)
    return asyncio.run(evaluate.run([case], judged=False)).results[0]


def test_an_answer_is_held_to_the_rules(monkeypatch):
    good = _answer(monkeypatch, "rail-coach", "Coach B2, seat 34, a lower berth.")
    assert good.score == 100 and not good.misses
    wrong = _answer(monkeypatch, "where-history-town", "Go to Fusion Bay in Fort Kochi for seafood.")
    assert wrong.hard and wrong.score < 20
    # A number nobody gave never reaches the traveller, and still counts against the model.
    made_up = _answer(monkeypatch, "rail-platform", "It leaves from platform 3. The boards at the station show it.")
    assert made_up.text == "The boards at the station show it." and any("made up" in m for m in made_up.misses)
    before = tools.call
    assert _answer(monkeypatch, "act-call-mom", "I have called your mom.").misses and tools.call is before
