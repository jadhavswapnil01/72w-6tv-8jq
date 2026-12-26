"""Judges Saarthi's answers with the real models: 68 invented situations (test/answers/cases.json), each with what the
tools would return, what the answer must hold and what it must not say. Run by hand before a new instruction or model
goes live (needs the Gemini keys, no database); the pipeline `answers` does the same with the repository's keys.

    python -m server.intel.chat.evaluate                          every case, as the traveller would get it
    python -m server.intel.chat.evaluate --only rail,near --limit 10 --models gemini-3.8-flash --show 5
"""
from __future__ import annotations

import argparse
import asyncio
import json
import logging
import re
import time
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from types import SimpleNamespace
from typing import Any, Optional

from pydantic import BaseModel, Field

from ... import switches
from ..kb import everywhere
from ..llm import LLMError
from ..llm.run import TRAIL, run_json
from ..trips import plan as plan_mod
from . import agent, claims, day_plan, prompt, route, thread, tools
from .gate import rest

CASES = Path(__file__).parents[3] / "test" / "answers" / "cases.json"
# Words an answer of each length may have.
WORDS = {"line": (1, 45), "short": (4, 85), "normal": (15, 160), "detailed": (70, 360), "plan": (25, 420)}
CARD_WORDS = (12, 110)      # beside a day plan's card, which says the rest
SLOW_S = 12                 # an answer that took longer is shown with who was asked and when


def _public(text: str) -> str:
    """An error message fit for a public log: without project numbers."""
    return re.sub(r"\d{6,}", "#", " ".join(text.split()))


class _Failures(logging.Handler):
    """Counts the calls Google refused, by model and reason."""

    def __init__(self) -> None:
        super().__init__(logging.INFO)
        self.seen: Counter = Counter()

    def emit(self, record: logging.LogRecord) -> None:
        if str(record.msg).startswith("LLM ") and "failed" in str(record.msg) and len(record.args or ()) == 5:
            task, model, _, status, why = record.args
            self.seen[f"{model} {status} {_public(str(why))[:70]}"] += 1


class Verdict(BaseModel):
    right: int = Field(description="1 to 5: correct for this situation, nothing invented beyond what the tools gave")
    useful: int = Field(description="1 to 5: helps this traveller act now")
    natural: int = Field(description="1 to 5: right length and tone, no filler, no repetition")
    why: str = Field(description="the main weakness in a few words, or 'good'")


@dataclass
class Result:
    case: dict
    look: Optional[route.Look] = None
    text: str = ""
    model: Optional[str] = None
    used: list = field(default_factory=list)
    misses: list = field(default_factory=list)      # rules broken
    checks: int = 0
    verdict: Optional[Verdict] = None
    seconds: float = 0.0
    first: float = 0.0                              # seconds until the first sentence was on the screen
    looked: float = 0.0                             # seconds until it was clear what the message asks for
    changed: bool = False                           # what was shown while it was written had to be replaced
    put_right: int = 0                              # sentences that were corrected before they were shown
    hard: bool = False                              # said something untrue: the case is lost
    next: list = field(default_factory=list)        # what it proposes to ask next
    cards: list = field(default_factory=list)       # what it made to be shown under the answer
    refused: list = field(default_factory=list)     # why no model answered at first
    trail: list = field(default_factory=list)       # who was asked: (task, model, second it began, how long, what came of it)

    @property
    def calls(self) -> int:
        """How many times a model had to answer until the first words were there: what it looked up in between costs time."""
        return sum(task != "chat_look" and what == "answered" and at < self.first for task, _, at, _, what in self.trail)

    @property
    def score(self) -> float:
        rules = 1 - len(self.misses) / max(1, self.checks)
        if not self.text or self.hard:
            return 20 * rules if self.text else 0.0
        if self.verdict is None:
            return 100 * rules
        v = self.verdict
        judged = (min(5, max(1, v.right)) * 2 + min(5, max(1, v.useful)) + min(5, max(1, v.natural)) - 4) / 16
        return 50 * rules + 50 * judged


@dataclass
class Report:
    results: list

    @property
    def score(self) -> float:
        return sum(r.score for r in self.results) / max(1, len(self.results))

    def by_kind(self) -> dict[str, float]:
        out = defaultdict(list)
        for r in self.results:
            out[r.case["kind"]].append(r.score)
        return {k: sum(v) / len(v) for k, v in sorted(out.items())}

    def worst(self, n: int = 10) -> list:
        return sorted(self.results, key=lambda r: r.score)[:n]


def load() -> list[dict]:
    return json.loads(CASES.read_text(encoding="utf-8"))


def plan_of(case: dict) -> plan_mod.Plan:
    def spot(name: Optional[str], city: Optional[str] = None):
        return plan_mod.Spot(name=name, city=city) if name else None
    items = []
    for i, it in enumerate(case.get("plan") or [], 1):
        keep = {k: it.get(k) for k in ("kind", "mode", "start", "end", "carrier", "number", "seat", "status")}
        items.append(plan_mod.Item(id=f"i{i}", origin=spot(it.get("from")), to=spot(it.get("to")),
                                   place=spot(it.get("place"), it.get("city")), **keep))
    return plan_mod.Plan(items=items)


def context(case: dict) -> tools.Ctx:
    """The turn as the server would see it."""
    where = case.get("at") or {}
    ctx = tools.Ctx(s=None, user_id="judge", language=case.get("lang", "en"), health=case.get("health", []),
                    now=datetime.fromisoformat(case["now"]).replace(tzinfo=agent.IST), can_do={"place_reminder", "reminder"},
                    can_ask=True, plan=plan_of(case), draws_plan=True, last_day=case.get("last_day"),
                    heard=[*(t for who, t in case.get("history", []) if who == "user"), case["q"]])
    if where:
        ctx.city = SimpleNamespace(id=1, name=where["town"], aliases=[], state=None, kb_version=1)
        if "lat" in where:
            ctx.lat, ctx.lng = where["lat"], where["lng"]
            ctx.accuracy_m, ctx.pos_age_s = where.get("accuracy_m"), where.get("age_s")
        else:
            ctx.city_age_s = where.get("age_s")
    for it in plan_of(case).items:
        sp = it.spot()
        if sp and (it.end or it.start or "") >= case["now"][:10]:
            ctx.trip.append({"name": sp.name, "city": sp.city, "start": (it.start or "")[:10], "end": (it.end or "")[:10]})
    return ctx


def canned(case: dict):
    """`tools.call` for one case: what the case says the tools return, and sensible nothings for the rest."""
    given = case.get("tools") or {}

    async def call(ctx: tools.Ctx, name: str, args: dict[str, Any]) -> dict:
        ctx.used.append(name)
        ctx.did |= {"remembered"} if name == "remember" else set()
        if name in given:
            ctx.offered |= set(case.get("offered", [])) if name in ("trip_change", "profile_change") else set()
            ctx.offered |= {"trip_preview"} if name == "trip_change" and "add_to_trip" in ctx.offered else set()
            if name == "nearby" and not given[name].get("places"):                       # as t_nearby does
                ctx.offered.add("open_map")
                return given[name] | {"note": given[name].get("note", "") + tools.NONE_NEAR}
            if name == "plan_day":                       # as day_plan.make does
                ctx.offered.add("add_to_trip")
                return given[name] | {"note": day_plan.WRITE_CARD}
            return given[name]
        if name == "trip_read":
            p = plan_of(case)
            return {"summary": plan_mod.summary(p), "plan": plan_mod.brief(p), "to_sort_out": []}
        if name == "app_action" and args.get("kind") == "place_reminder":
            if args.get("asked") or ctx.wants:
                ctx.did.add("place_reminder")
                return {"done": True, "note": "The reminder is set. Say so in one short line."}
            ctx.offered.add("place_reminder")
            return {"button_shown": True, "note": "Nothing happens until the traveller taps it."}
        if name in ("app_action", "checklist", "phrase_card", "ask_user", "make_media") and name in tools.RUN:
            try:
                return await tools.RUN[name](ctx, **{k: v for k, v in args.items() if v is not None})
            except TypeError as exc:
                return {"error": f"bad arguments: {exc}"}
        town = ctx.city.name if ctx.city else None
        return {"search_guide": {"city": town, "passages": [], "note": "Nothing in the guide; try web_search."},
                "place_info": {"found": False, "note": "Not in the guide. Try search_guide or web_search."},
                "nearby": {"places": [], "note": "None found within 3 km."},
                "web_search": {"results": []}, "remember": {"saved": True},
                "safety_check": {"where": town, "overall": "clear", "zones": [], "recent_incidents": []},
                }.get(name, {"error": "not available right now"})
    return call


def check(case: dict, r: Result, raw: str, did: set[str], known: str = "") -> None:
    """The rules every answer is held to."""
    def rule(ok: bool, miss: str) -> None:
        r.checks += 1
        if not ok:
            r.misses.append(miss)
    for rx in case.get("must", []):
        rule(bool(re.search(rx, r.text, re.I | re.M)), f"lacks /{rx}/")
    bad = [rx for rx in case.get("must_not", []) if re.search(rx, r.text, re.I | re.M)]
    if case.get("must_not"):
        rule(not bad, "says " + ", ".join(f"/{b}/" for b in bad))
    for need in case.get("needs", []):
        rule(any(n in r.used for n in need.split("|")), f"did not use {need}")
    for kind, fields in (case.get("card") or {}).items():                            # what must stand on it; None: no such card
        got = next((c for c in r.cards if c["type"] == kind), None)
        if fields is None:
            rule(got is None, f"made a {kind} nobody asked for")
        else:
            rule(got is not None and all(got.get(k) == v for k, v in fields.items()),
                 f"{kind}: " + (", ".join(f"{k} is {got.get(k)!r}, not {v!r}" for k, v in fields.items() if got.get(k) != v) if got else "missing"))
    if case.get("did"):
        rule(set(case["did"]) <= did, "not done: " + ", ".join(set(case["did"]) - did))
    n, (low, high) = len(r.text.split()), CARD_WORDS if "plan_day" in case.get("needs", []) else WORDS[case["depth"]]
    rule(low <= n <= high, f"{n} words for a {case['depth']}")
    false_claims = claims.unsupported(raw, did)
    rule(not false_claims, "claimed " + ", ".join(sorted(false_claims)))
    made_up = claims.invented(raw, known)
    rule(not made_up, "made up " + ", ".join(made_up))
    r.hard = bool(claims.unsupported(r.text, did)) or bool(bad and case["kind"] in ("rail", "where"))


JUDGE = """You judge the answers of Saarthi, a travel companion app in India. Be strict: 5 is what a knowledgeable
friend standing beside them would say, 3 is acceptable, 1 is wrong or useless. Details that neither the situation nor
the tools gave and that are not common knowledge count as invented (right: 2 or less). Cards with details may be shown
under the answer, so pointing to them is fine."""


async def judge(case: dict, r: Result, situation: str) -> Optional[Verdict]:
    said = "\n".join(f"{'They' if who == 'user' else 'Saarthi'} said before: {text}" for who, text in case.get("history", []))
    prompt = (f"Situation:\n{situation}\n\n{said}\nTheir message: {case['q']}\n\nWhat the tools returned: "
              f"{json.dumps(case.get('tools') or {}, ensure_ascii=False)[:3500]}\n\nA good answer: {case['good']}\n\n"
              f"Saarthi's answer:\n{r.text}")
    try:
        return (await run_json("answer_judge", prompt, Verdict, system=JUDGE, use_cache=False, deadline_s=60)).data
    except LLMError:
        return None


async def one(case: dict, models: Optional[list[str]], judged: bool) -> Result:
    ctx, r, raw = context(case), Result(case), ""
    mem = [{"key": k, "label": k, "value": v} for k, v in (case.get("about") or {}).items()]
    ctx.wants = claims.wants(case["q"])
    _calls.set(canned(case))
    before = [(who, said) for who, said in case.get("history", [])]
    contents = agent.conversation([{"role": who, "content": said} for who, said in before])
    ctx.shown = thread.cards([SimpleNamespace(role="assistant", blocks=case.get("shown", []))])
    reply = thread.reply(case["q"], before)
    TRAIL.set(trail := [])
    begun = started = time.monotonic()
    first = None
    switches.as_developer()                                     # with all that is ready, also what others do not have yet
    r.look = look = await route.look(case["q"], moment=prompt.moment_text(ctx, ctx.plan), before=before, reply=reply)
    r.looked = time.monotonic() - started
    asks = agent.take_up(ctx, case["q"], look, reply, before)
    contents.append({"role": "user", "parts": agent.said_now(case["q"], look, reply)})
    look = route.adjust(look, moving=bool(plan_mod.moment(ctx.plan, ctx.now).travelling))
    basics = [] if look.talk else await everywhere.told(case["q"]) or await everywhere.told(look.query)
    facts = prompt.facts(ctx, look, mem=mem, plan=ctx.plan, everywhere=basics)
    situation = facts + "\n" + plan_mod.brief(ctx.plan)
    ctx.in_english, drawn = look.query, day_plan.is_drawn(ctx, look, asks)
    if drawn and look.lane == "best" and not look.hard:
        look.lane = "smart"
    system = prompt.system(look, facts, ctx.language, message=asks, can_ask=True, plan_card=drawn)
    for attempt in range(3):                            # a minute's limit reached: wait for the next one
        try:
            async for ev in agent.think(ctx, list(contents), system, look, asks, facts=facts, models=models, live=True):
                if "answer" in ev:
                    r.text, raw, r.model, r.next, shown = (ev["answer"][k] for k in ("text", "raw", "model", "next", "shown"))
                    r.changed, r.put_right = rest(r.text.strip(), shown) is None, ev["answer"]["put_right"]
                elif first is None and "delta" in ev:
                    first = time.monotonic()
            break
        except LLMError as exc:
            r.misses = [f"no answer: {str(exc)[:200]}"]
            r.refused.append(_public(str(exc)))
            if attempt == 2:
                return r
            await asyncio.sleep(35)
            started, first = time.monotonic(), None     # the wait belongs to the measuring, not to the answer
    r.misses, r.seconds, r.used, r.cards = [], time.monotonic() - started, list(ctx.used), list(ctx.blocks)
    r.trail = [(task, model, at - begun, took, _public(what)) for task, model, at, took, what in trail]
    r.first = first - started if first else r.seconds
    if r.refused:                                       # asked again after a wait: without the look, which came before it
        r.looked = 0.0
    check(case, r, raw, ctx.did, "\n".join([system, case["q"], json.dumps([case.get("tools"), case.get("history")], ensure_ascii=False)]))
    if judged and r.text:
        r.verdict = await judge(case, r, situation)
    return r


# Each case runs in its own task with its own tools.
import contextvars  # noqa: E402

_calls: contextvars.ContextVar = contextvars.ContextVar("canned_call")


async def _routed(ctx, name, args):
    return await _calls.get()(ctx, name, args or {})


async def run(cases: list[dict], models: Optional[list[str]] = None, judged: bool = True, at_once: int = 5) -> Report:
    real, tools.call = tools.call, _routed
    gate = asyncio.Semaphore(at_once)

    async def guarded(c: dict) -> Result:
        async with gate:
            return await one(c, models, judged)
    try:
        return Report(list(await asyncio.gather(*(asyncio.create_task(guarded(c)) for c in cases))))
    finally:
        tools.call = real


def _grouped(rs: list, key, line) -> str:
    out = defaultdict(list)
    for r in rs:
        out[key(r)].append(r)
    return "; ".join(line(k, v) for k, v in sorted(out.items(), key=lambda x: (-len(x[1]), str(x[0]))))


def show(rep: Report, n: int) -> str:
    rs = rep.results
    out = [f"SCORE {rep.score:.0f} of 100 over {len(rs)} situations",
           "  " + "  ".join(f"{k} {v:.0f}" for k, v in rep.by_kind().items()),
           "  answered by " + _grouped(rs, lambda r: r.model, lambda m, v: f"{m} {len(v)} times, "
                                       f"score {sum(r.score for r in v) / len(v):.0f}"),
           "  first words after " + _grouped([r for r in rs if not r.refused], lambda r: r.calls, lambda c, v: f"{c} calls {len(v)} times, "
                                             f"middle {sorted(r.first for r in v)[len(v) // 2]:.1f} s"),
           f"  seconds: middle {sorted(r.seconds for r in rs)[len(rs) // 2]:.1f}, longest {max(r.seconds for r in rs):.1f}; "
           f"first words: middle {sorted(r.first for r in rs)[len(rs) // 2]:.1f}, longest {max(r.first for r in rs):.1f}; "
           f"changed after they were shown: {sum(r.changed for r in rs)}; "
           f"{sum(r.put_right for r in rs)} sentences put right in {sum(bool(r.put_right) for r in rs)} answers",
           "  what the message asks for was clear: " + "; ".join(
               f"{name} {len(v)} times, middle {sorted(v)[len(v) // 2]:.1f} s, longest {max(v):.1f}" for name, v in (
                   ("by rules or our own model", [r.looked for r in rs if r.look and (r.look.own or r.look.talk or r.look.emergency)]),
                   ("by Google's", [r.looked for r in rs if r.look and r.look.known and not (r.look.own or r.look.talk or r.look.emergency)]),
                   ("not at all", [r.looked for r in rs if r.look and not r.look.known])) if v),
           "  from then to the first words: " + "; ".join(
               f"{m} {len(v)} times, middle {sorted(v)[len(v) // 2]:.1f} s" for m, v in sorted(
                   {m: [r.first - r.looked for r in rs if r.model == m] for m in {r.model for r in rs if r.model}}.items(),
                   key=lambda x: -len(x[1]))),
           f"  untrue {sum(r.hard for r in rs)}, wrong length {sum(any(' words for a ' in m for m in r.misses) for r in rs)}, "
           f"false claims before the check {sum(any(m.startswith('claimed') for m in r.misses) for r in rs)}"]
    for r in rep.worst(n):
        v = r.verdict
        k = r.look
        out += ["", f"[{r.score:.0f}] {r.case['id']}: {r.case['q']}",
                f"     look {k.lane if k else '?'}: {k.intent if k else ''} {k.depth if k else ''} needs {k.needs if k else ''}"
                f" q={k.query if k else ''!r} kind={k.kind if k else ''!r}{'' if not k or k.known else ' (no look)'}",
                f"     {r.model}, tools {r.used}, {r.seconds:.1f} s; rules: {'; '.join(r.misses) or 'all kept'}; next {r.next}",
                *([f"     refused first: {' // '.join(x[-420:] for x in r.refused)}"] if r.refused else []),
                *([f"     {at:5.1f} s {task.removeprefix('chat_')} {model}, {took:.1f} s: {what}" for task, model, at, took, what
                   in r.trail] if r.seconds > SLOW_S or not r.text else []),
                f"     judge: {f'right {v.right}, useful {v.useful}, natural {v.natural}: {v.why}' if v else 'none'}",
                "     > " + r.text.replace("\n", "\n     > ")[:1200]]
    return "\n".join(out)


def main() -> None:
    a = argparse.ArgumentParser()
    a.add_argument("--only", default="", help="kinds or ids, comma separated")
    a.add_argument("--limit", type=int, default=0, help="at most this many, spread over the kinds")
    a.add_argument("--models", default="", help="write with these models instead of the lane's")
    a.add_argument("--show", type=int, default=12)
    a.add_argument("--no-judge", action="store_true")
    a.add_argument("--at-once", type=int, default=5)
    a.add_argument("--same", action="store_true", help="judge which news stories tell of one happening (test/same_stories.json) instead of answers")
    a.add_argument("--stories", action="store_true", help="judge the news stories of test/worth_stories.json instead of answers")
    a.add_argument("--serves", action="store_true", help="say what people go to the sights of test/what_sights_are_for.json for, instead of answers")
    a.add_argument("--plans", action="store_true", help="read the invented tours of test/what_tours_say.json instead of answers")
    a.add_argument("--director", action="store_true", help="tell an invented trip from words about its photos instead of answers")
    o = a.parse_args()
    if o.director:
        from ..flex import trial
        print(asyncio.run(trial.compare([m for m in o.models.split(",") if m])))
        return
    if o.plans:
        from ..plans import trial
        print(asyncio.run(trial.compare(Path("test/what_tours_say.json"), [m for m in o.models.split(",") if m])))
        return
    if o.same:
        from ..signals import close_calls
        print(asyncio.run(close_calls.compare(Path("test/same_stories.json"), [m for m in o.models.split(",") if m])))
        return
    if o.serves:
        from ..kb import serves
        print(asyncio.run(serves.compare(Path("test/what_sights_are_for.json"), [m for m in o.models.split(",") if m])))
        return
    if o.stories:
        from ..signals import reading
        print(asyncio.run(reading.compare(Path("test/worth_stories.json"), [m for m in o.models.split(",") if m])))
        return
    cases = load()
    if o.only:
        want = set(o.only.split(","))
        cases = [c for c in cases if c["kind"] in want or c["id"] in want]
    if o.limit and o.limit < len(cases):
        step = len(cases) / o.limit
        cases = [cases[int(i * step)] for i in range(o.limit)]
    failures, log = _Failures(), logging.getLogger("server.intel.llm.run")
    log.addHandler(failures)
    log.setLevel(logging.INFO)
    rep = asyncio.run(run(cases, [m for m in o.models.split(",") if m] or None, not o.no_judge, o.at_once))
    print(show(rep, o.show))
    print("\nRefused calls:", *(f"\n  {n} x {what}" for what, n in failures.seen.most_common(20)) or ["none"])


if __name__ == "__main__":
    main()
