"""Saarthi's chat: one turn from the message to the answer (design section 8).

A first look says what is asked, how long the answer should be and what to look up (route.py). The lookups run side by side
and go to the model together with the facts of this moment and the few rules this message needs (prompt.py), so one call to a
free model usually writes the answer. What it says was done, and the numbers it gives, are checked against what really ran
(claims.py). The text comes first, then only the cards that belong under it (cards.py). An emergency message gets the SOS and
112 buttons at once, before any model runs, so that works even when the models are busy.
"""
from __future__ import annotations

import asyncio
import json
import logging
import re
import time
import uuid
from dataclasses import replace
from datetime import datetime, timedelta, timezone
from typing import Any, AsyncIterator, Callable, Iterable, Optional

from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from ..common import cache
from ..flex import wish
from ..llm import LLMError
from ..kb import prefetch
from ..llm.run import generate, image_part, quota_hit, run_text
from ..me import keep as me_keep
from ..me import likes
from ..me import observe as me_observe
from ..me import talk as me_talk
from ..me import taste as taste_mod
from ..me import words as me_words
from ..me.state import State
from ..models import ChatTurn
from ..small import grounded, shelf
from ..trips import marks
from ..trips import plan as plan_mod
from .. import db as intel_db
from .. import trace
from ... import switches
from . import answers, cards, claims, day_plan, gate, memory, prompt, route, thread, tools, whereabouts

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
MAX_ROUNDS = 3
# What an answer may take in each lane, in seconds since the question: all of it, looking things up (after that it is written
# from what is there), and the first words (after that a quick model writes beside the one that is still thinking).
LIMITS = {"quick": (40, 9, 6), "smart": (55, 16, 12), "best": (70, 28, 24)}
WAIT_S = 8                      # for the first words of one call: whole answers of the better models took 3 s, the longest 7.8
MOST = {"make_media": 2, "web_search": 2, "weather": 2, "search_guide": 3, "plan_day": 3, "nearby": 3}   # how often one tool may run in a turn
_ENOUGH = {"note": "Looked up often enough. Write the answer from what you have and say in a few words what was not found."}
HISTORY_TURNS = 10              # the last messages, always kept word for word (older ones come back through recall and the gist)
GIST_EVERY = 6                  # messages beyond them that are folded into the gist at once; until then they are kept too
MOST_TURNS = HISTORY_TURNS + 2 * GIST_EVERY - 2          # word for word at most, when the gist could not be written
SHOWN_TURNS = 10                # a card is not shown again within this many messages
LONG, SHORT, NEWEST = 1500, 500, 4                       # letters of the newest messages, and of the ones before
LAST_CHAT_H = 36                # a new chat still knows how one ended that is not older than this
TASK_OF = {"quick": "chat_quick", "smart": "chat_smart", "best": "chat_best"}

RECALL_PAIRS = 3               # older exchanges brought back because they bear on this message
_STOP = set("""a an the and or but if then than to of in on at for from by with about into over after before is are
was were be been being am do does did have has had i you he she it we they me my your our their this that these
those there here what which who whom whose when where why how can could would should will shall may might must
not no yes ok okay please tell show give get go going want need like just also so very much more some any all
one two near me us them its let lets saarthi hi hello hey thanks thank""".split())


def _keywords(message: str) -> list[str]:
    words = re.findall(r"[\w']{3,}", (message or "").lower())
    out = [w.strip("'") for w in words if w not in _STOP and not w.isdigit()]
    return list(dict.fromkeys(out))[:12]


async def recall(s: AsyncSession, user_id: str, conversation_id: str, message: str, before_id: int) -> list[str]:
    """Earlier exchanges of this chat (older than the verbatim window) that share words with this message,
    strongest first, each as a short "They asked / You said" pair. Postgres text search: no model, no quota."""
    words = _keywords(message)
    if not words or before_id <= 0:
        return []
    query = " | ".join(re.sub(r"[^\w]", "", w) for w in words if re.sub(r"[^\w]", "", w))
    if not query:
        return []
    try:
        rows = (await s.execute(text(
            "SELECT id, role, text FROM chat_turns WHERE conversation_id = :c AND user_id = :u AND id < :b "
            "AND role IN ('user', 'assistant') AND to_tsvector('simple', text) @@ to_tsquery('simple', :q) "
            "ORDER BY ts_rank(to_tsvector('simple', text), to_tsquery('simple', :q)) DESC, id DESC LIMIT :n"),
            {"c": conversation_id, "u": user_id, "b": before_id, "q": query, "n": RECALL_PAIRS * 2})).all()
    except Exception as exc:  # noqa: BLE001 - recall is a bonus, never a failure
        logger.info("chat recall skipped: %s", exc)
        await s.rollback()
        return []
    out, used = [], set()
    for rid, role, body in rows:
        if rid in used or len(out) >= RECALL_PAIRS:
            continue
        # The other half of the exchange: the answer after a question, the question before an answer.
        other = (await s.execute(select(ChatTurn.id, ChatTurn.text).where(
            ChatTurn.conversation_id == conversation_id, ChatTurn.user_id == user_id,
            ChatTurn.role == ("assistant" if role == "user" else "user"),
            (ChatTurn.id > rid) if role == "user" else (ChatTurn.id < rid))
            .order_by(ChatTurn.id.asc() if role == "user" else ChatTurn.id.desc()).limit(1))).first()
        q, a = (body, other[1] if other else "") if role == "user" else (other[1] if other else "", body)
        used.update({rid, other[0] if other else -1})
        piece = (f'They asked: "{_clip(q, 160)}"' if q else "") + (f' You said: "{_clip(a, 240)}"' if a else "")
        if piece:
            out.append(piece.strip())
    return out


def _clip(t: str, n: int) -> str:
    t = re.sub(r"\s+", " ", t or "").strip()
    return t if len(t) <= n else t[: n - 1].rstrip() + "…"


GIST_PROMPT = """Below is the summary so far of a chat between a traveller and Saarthi (a travel companion app),
then the next messages. Write the new summary: at most 110 words, plain sentences, no lists. Keep what will matter
later in this chat: where they are and are going, who they travel with, what they chose or turned down (with names,
days and times), places and things talked about, what Saarthi offered and is still open, and preferences they
showed. Where something was changed later, only the last word counts. Drop greetings and anything done with.

Summary so far: {old}

Next messages:
{turns}"""


async def _gist(conversation_id: str) -> tuple[str, int]:
    """(the summary of a chat, the number of the last message it holds)."""
    hit = await cache.get_json(f"chat:gist:{conversation_id}")
    return (hit.get("text") or "", int(hit.get("upto") or 0)) if isinstance(hit, dict) else ("", 0)


def _window(rows: list[ChatTurn], upto: int) -> list[ChatTurn]:
    """The messages the model reads word for word: all that the summary does not hold, so nothing falls in between, and always the last
    ones."""
    said = [r for r in rows if r.role != "event"]
    if len(said) <= HISTORY_TURNS:
        return rows
    first = min(said[-HISTORY_TURNS].id, max(next((r.id for r in said if r.id > upto), said[-1].id), said[-min(MOST_TURNS, len(said))].id))
    return [r for r in rows if r.id >= first]


async def refresh_gist(user_id: str, conversation_id: str) -> None:
    """Fold the messages that left the verbatim window into the chat's running summary (in the background)."""
    from .. import db as intel_db
    key = f"chat:gist:{conversation_id}"
    try:
        state = await cache.get_json(key) or {}
        upto = int(state.get("upto") or 0)
        async with intel_db.session() as s2:
            recent = (await s2.execute(select(ChatTurn.id).where(
                ChatTurn.conversation_id == conversation_id, ChatTurn.user_id == user_id,
                ChatTurn.role.in_(("user", "assistant"))).order_by(ChatTurn.id.desc())
                .limit(HISTORY_TURNS))).scalars().all()
            if len(recent) < HISTORY_TURNS:
                return
            cut = min(recent)
            rows = (await s2.execute(select(ChatTurn).where(
                ChatTurn.conversation_id == conversation_id, ChatTurn.user_id == user_id, ChatTurn.id > upto,
                ChatTurn.id < cut, ChatTurn.role.in_(("user", "assistant"))).order_by(ChatTurn.id))).scalars().all()
        if len(rows) < GIST_EVERY:
            return
        turns = "\n".join(f"{'Traveller' if r.role == 'user' else 'Saarthi'}: {_clip(r.text, 500)}" for r in rows)
        res = await run_text("chat_gist", GIST_PROMPT.format(old=state.get("text") or "(none yet)", turns=turns),
                             use_cache=False, deadline_s=40)
        if res.text and res.text.strip():
            await cache.set_json(key, {"upto": rows[-1].id, "text": _clip(res.text, 900)}, 30 * 86400)
    except Exception as exc:  # noqa: BLE001
        logger.info("chat gist not refreshed: %s", exc)


_BACKGROUND: set = set()


def _behind(work) -> None:
    """Goes on after the answer is out."""
    task = asyncio.create_task(work)
    _BACKGROUND.add(task)
    task.add_done_callback(_BACKGROUND.discard)


def suggestions(ctx: tools.Ctx, emergency: bool, talk: bool = False) -> list[str]:
    """Next questions that fit the moment: exploring and knowing by default, safety when it is the topic."""
    used = set(ctx.used)
    out: list[str] = []
    city = whereabouts.here_name(ctx, ctx.now.date())
    if emergency:
        return ["Nearest police station", "Nearest hospital", "Share my live location"]
    if ctx.guide is not None:
        return ["What am I looking at?", "Tell me a story about this place", "Next stop"]
    if talk:
        hour = datetime.now(IST).hour
        when = "this morning" if hour < 12 else "this afternoon" if hour < 17 else "this evening"
        return [f"What's good to do {when}?", f"Tell me about {city}" if city else "Ideas for my trip",
                "Plan my day"]
    if "place_info" in used or ("search_guide" in used and any(b["type"] == "place_card" for b in ctx.blocks)):
        out += ["How do I get there?", "Is it safe in the evening?", "What else is nearby?"]
    if "plan_day" in used:
        out += ["Make it slower", "Add a place for sunset", "Weather for that day"]
    if "nearby" in used:
        out += ["Which one is open now?", "Is it safe to walk there?"]
    if "safety_check" in used:
        out += ["Safer way to get there", "Share my live location"]
    if "weather" in used:
        out += ["What should I wear?", "Indoor things to do"]
    if "trip_read" in used or "trip_change" in used:
        out += ["What's next on my trip?", "Best way to get there"]
    if not out:
        out = [f"Hidden gems in {city}" if city else "Things to do near me",
               f"Plan a day in {city}" if city else "Plan my day", "Local food to try"]
    return list(dict.fromkeys(out))[:3]


def conversation(turns: list[dict]) -> list[dict]:
    """Earlier turns for the model, alternating. A question that never got an answer (it failed, or was asked again)
    is left out: joined to the next one, the model answered both or the wrong one."""
    kept: list[tuple[str, str]] = []
    for i, t in enumerate(turns):
        text = (t["content"] or "").strip()
        if not text:
            continue
        most = LONG if i >= len(turns) - NEWEST else SHORT
        if len(text) > most:                             # what it offered or asked stands at its end
            text = f"{text[:most - 160].rstrip()} … {text[-150:].lstrip()}"
        kind = t["role"]
        if kind == "user" and kept and kept[-1][0] == "user":
            kept.pop()
        kept.append((kind, f"(The traveller changed a card: {text})" if kind == "event" else text))
    if kept and kept[-1][0] == "user":
        kept.pop()
    out: list[dict] = []
    for kind, text in kept:
        role = "model" if kind == "assistant" else "user"
        if out and out[-1]["role"] == role:
            out[-1]["parts"][0]["text"] += "\n" + text
        else:
            out.append({"role": role, "parts": [{"text": text}]})
    while out and out[0]["role"] != "user":
        out.pop(0)
    return out


# A round can fall over to another model mid-turn (quota). Gemini 3 and newer reject a function call in the current
# turn that has no thought signature; Google documents this value for calls another model made.
_FOREIGN_SIGNATURE = "context_engineering_is_the_way_to_go"


def _signed(parts: list[dict]) -> list[dict]:
    out = [dict(p) for p in parts]
    first = next((p for p in out if "functionCall" in p), None)
    if first is not None and not first.get("thoughtSignature"):
        first["thoughtSignature"] = _FOREIGN_SIGNATURE
    return out


def _chunks(text: str, size: int = 28) -> list[str]:
    out, pos, n = [], 0, len(text)
    while pos < n:
        end = min(pos + size, n)
        if end < n:
            sp = text.rfind(" ", pos, end + 1)
            if sp > pos:
                end = sp + 1
        out.append(text[pos:end])
        pos = end
    return out


_TAPPABLE = ("ask", "trip_change", "profile_change", "did", "place_card", "place_list", "tour_card", "checklist", "day_timeline",
             "route_compare", "fare_check", "price_check", "map_preview", "best_plans", "make_media")


def _tappable(ctx: tools.Ctx) -> bool:
    return bool(ctx.actions) or any(b["type"] in _TAPPABLE for b in ctx.blocks)


async def _keep_word(ctx: tools.Ctx, text: str, contents: list[dict], system: str, decl: list[dict], left: float,
                     about_app: bool = False, read: str = "") -> str:
    """[text], what they have not [read] yet of the answer, with its word kept. What it says was done but was not, is done or offered now: the model gets one
    more call in which it may only use the tool it spoke of. What is still not true after that is said as it is.
    [about_app]: they asked how to do something in the app, so the button that opens the screen belongs to the answer."""
    missing = claims.unsupported(text, ctx.did, ctx.offered)
    ready = ctx.did | ctx.offered
    if ctx.wants and not ready & claims.REMINDERS and not (read + text).rstrip().endswith("?"):
        missing |= ctx.wants                               # asked for, and the answer passed over it
    if "share_location" in missing and "share_location" not in ready:
        await tools.t_app_action(ctx, "share_location", "Share location")
    reminder = bool(missing & claims.REMINDERS) and not ready & claims.REMINDERS
    names = sorted({claims.TOOL[k] for k in missing & set(claims.TOOL)
                    if (reminder if k in claims.REMINDERS else k not in ready)})
    no_button = not names and claims.points_down(text) and not _tappable(ctx)
    if no_button or (about_app and not names and not _tappable(ctx)):
        names = ["app_action", *(["ask_user"] if ctx.can_ask and not about_app else [])]
    if names and left > 12:
        ask = "(Your answer speaks of a button or card that is not there. Make it now with the tool.)" if no_button else (
            "(Now add the button that opens the screen your answer is about: app_action with kind open_screen.)" if about_app else
            "(Your answer says this is taken care of, but no tool ran. Call the tool now, with the details from "
            "this conversation" + ("; for the reminder: kind place_reminder or reminder.)" if reminder else ".)"))
        try:
            res = await generate("chat_quick", [*contents, {"role": "model", "parts": [{"text": read + text}]},
                                                {"role": "user", "parts": [{"text": ask}]}], system=system, tools=decl,
                                 tool_config={"functionCallingConfig": {"mode": "ANY", "allowedFunctionNames": names}},
                                 deadline_s=min(25.0, left - 4))
            for c in (res.data or [])[:2]:
                if c.get("name") in names:
                    await tools.call(ctx, c["name"], c.get("args") or {})
        except LLMError as exc:
            logger.info("chat: a promise could not be carried out: %s", exc)
    if missing:
        trace.step("said but not done", sorted(missing))
        logger.info("chat: said but not done: %s; now done %s, offered %s", sorted(missing), sorted(ctx.did),
                    sorted(ctx.offered))
    text = claims.settle(text, ctx.did, ctx.offered, ctx.language)
    if "trip_preview" in ctx.offered:
        text = claims.waits_for_keep(text, read, ctx.language)
    return claims.without_pointing(text) if no_button and not _tappable(ctx) else text


def lookups(ctx: tools.Ctx, look: route.Look, message: str) -> list[tuple[str, dict]]:
    """What to look up before writing: named by the first look, at most three."""
    if look.emergency:
        return []
    if ctx.use_trip and (ctx.draws is None or "make_media" in ctx.draws) and wish.plain(message):
        return [("make_media", {})]                      # the words of it say the rest
    if look.talk:
        return []
    if day_plan.wants_kept(message, ctx.last_day) and ctx.use_trip and not day_plan.in_trip(ctx.last_day, ctx.plan):
        return [("trip_change", {"summary": f"{ctx.last_day.get('title') or 'Day plan'} into your trip", "day_plan": True})]
    town, q = look.town.strip(), look.query.strip() or message.strip()[:200]
    plan = day_plan.asked(ctx, look, message)
    elsewhere = town and not (ctx.city and whereabouts.town_is_current(ctx) and ctx.city.name.lower() == town.lower())
    want = dict.fromkeys([*look.needs, *(["near"] if look.intent == "near" else []), *(["safety"] if look.intent == "safety" else [])])
    out: list[tuple[str, dict]] = [("plan_day", plan)] if plan is not None else []
    if plan is None and _DAY_RIDE.search(message):
        out.append(("best_plans", {"city": town} if town else {}))       # what a car for the day costs is known from what is sold there
    if plan is None and _GUIDE_ME.search(message):
        out.append(("start_tour", {"place": look.around.strip() or q, "here": True}))
    packs = plan is None and ctx.use_trip and re.search(tools.PACKING, message, re.I)
    if packs:
        out.append(("weather", {"trip": True}))          # cold nights in the hills are what a list for the bag forgets
    for need in want:
        if plan is not None and need in ("guide", "weather", "safety") or packs and need == "weather":
            continue                                     # the plan is made of these
        if need == "near" and (look.kind or look.query):
            spot = look.around.strip()
            if elsewhere and town.lower() not in spot.lower():
                spot = f"{spot}, {town}" if spot else town
            out.append(("nearby", {"kind": look.kind or look.query, **({"around": spot} if spot else {})}))
        elif need == "guide":
            out.append(("search_guide", {"query": q, **({"city": town} if town else {})}))
        elif need == "weather":
            out.append(("weather", {"place": town} if town else {}))
        elif need == "news" and not tools.LIVE_RAIL.search(message):
            out.append(("web_search", {"query": q if not town or town.lower() in q.lower() else f"{q} {town}",
                                       "recent": bool(_THIS_WEEK.search(message))}))
        elif need == "safety":
            out.append(("safety_check", {"city": town} if town else {}))
    return out[:3]


_DAY_RIDE = re.compile(r"\b(?:cabs?|taxis?|cars?|jeeps?|autos?|drivers?)\b[^.?!]{0,40}\b(?:(?:whole|full|entire|one|1) day|for (?:the|a) day|per day|day hire)\b"
                       r"|\b(?:whole|full)[ -]day (?:cab|taxi|car|jeep|auto)\b", re.I)
# "Guide me", "guide karo", "show me around": the tour with its voice, not only an answer.
_GUIDE_ME = re.compile(r"\b(?:guide|tour) (?:me|us|kar\w*|kijiye|do|dijiye|chahiye|pahije|kara)\b|\bshow (?:me|us) around\b|\bstart (?:the |a |my )?tour\b"
                       r"|\b(?:audio|guided) (?:guide|tour)\b", re.I)
_THIS_WEEK = re.compile(r"\b(?:today|now|tonight|tomorrow|this week|strike|bandh|closed|open|news|latest|delay\w*|cancel\w*)\b", re.I)


async def _side_by_side(ctx: tools.Ctx, calls: list[tuple[str, dict]]) -> list[dict]:
    """Lookups change nothing, so they run at once, each with its own database session."""
    from .. import db as intel_db

    async def run(name: str, args: dict) -> dict:
        if ctx.s is None or len(calls) == 1:
            return await tools.call(ctx, name, args)
        async with intel_db.session() as own:
            return await tools.call(replace(ctx, s=own), name, args)
    return list(await asyncio.gather(*(run(n, a) for n, a in calls)))


def _step(name: str, state: str, result: Optional[dict] = None) -> dict:
    out = {"name": name, "label": tools.LABELS.get(name, "Working"), "state": state}
    return {"tool": out if result is None else {**out, "ok": "error" not in result}}


_UNREAD = "WHAT YOU WROTE BEFORE LOOKING THIS UP WAS NOT SHOWN TO THEM. Write the whole answer now."


async def think(ctx: tools.Ctx, contents: list[dict], system: str, look: route.Look, message: str, *, facts: str = "",
                image: bool = False, started: Optional[float] = None, models: Optional[list[str]] = None,
                live: bool = False) -> AsyncIterator[dict]:
    """The lookups, the rounds of tools, the answer. Events: {"tool"} as each one starts and ends (cards and buttons it made
    are on [ctx] by then), last {"answer": {"text", "raw", "model", "next", "shown", "put_right"}}: raw is what the model wrote before it
    was checked. Every sentence is checked, and put right where it has to be, as it is written (gate.py). [live]: it goes out
    at once as {"delta"} and stays; "shown" is what then stands on the screen, the beginning of the text. Raises LLMError when
    no model answers. Needs no database of its own, so it can be measured alone."""
    started = started or time.monotonic()
    task = "chat_vision" if image else TASK_OF[look.lane]
    whole, looking, words = LIMITS["best" if image else look.lane]
    decl = [{"functionDeclarations": tools.declared(ctx, look, message, image=image)}]
    said = [facts, *(p["text"] for c in contents for p in c["parts"] if "text" in p)]
    known, given = [system, message, *said], len(said)      # from [given] on: what was looked up for this message
    first = lookups(ctx, look, message)
    if first:
        for name, _ in first:
            yield _step(name, "started")
        results = await _side_by_side(ctx, first)
        for (name, _), r in zip(first, results):
            yield _step(name, "done", r)
        known += (told := [json.dumps(r, ensure_ascii=False, default=str) for r in results])
        said += told
        contents.append({"role": "model", "parts": _signed([
            {"functionCall": {"id": f"look{i}", "name": n, "args": a}} for i, (n, a) in enumerate(first)])})
        contents.append({"role": "user", "parts": [
            {"functionResponse": {"id": f"look{i}", "name": n, "response": r}} for i, ((n, _), r) in enumerate(zip(first, results))]})
    raw, model, note = "", None, None
    # The steps plan_day worked out, with their times.
    planned: list[str] = next((r["plan"] for (n, _), r in zip(first, results if first else []) if n == "plan_day" and r.get("plan")), [])
    small_talk = image or look.talk or look.intent in ("chat", "other", "app")      # nothing in it that facts could support

    def odd(text: str) -> list[str]:
        """What code alone can tell: a place close by that nobody named, a step at another time than the planner's."""
        return [*(claims.strangers(text, "\n".join(known)) if look.intent == "near" else []),
                *claims.off_plan(text, planned, "\n".join([facts, message, *said[given:]]))]

    def left() -> float:
        return whole - (time.monotonic() - started)

    async def right(text: str, before: str, part: bool = True) -> str:
        """[text], a sentence or more of the answer, without what nobody said."""
        text = await _keep_facts(text, "\n".join(known), contents, system, left(), part)
        return text if small_talk or not text else await _second_look(text, "\n".join(said), message, contents, system, left(),
                                                                      odd, part, before)

    async def settle(sentence: str, before: str) -> Optional[str]:
        """What a sentence says was done, and a button it speaks of, can only be judged when the model is through."""
        if claims.unsupported(sentence, ctx.did, ctx.offered) or (claims.points_down(sentence) and not _tappable(ctx)):
            return None
        return await right(sentence, before)

    door = gate.Gate(settle, enough=0 if look.emergency else gate.ENOUGH)
    def where(calls: list[dict]) -> Optional[str]:
        """How well the phone should first say where it is, when a tool the model chose depends on it. Not once words are out."""
        if door.shown:
            return None
        return next((how for c in calls if (how := whereabouts.missing_for(ctx, c.get("name", ""), c.get("args") or {}))), None)

    for round_ in range(MAX_ROUNDS + 1):
        spent = time.monotonic() - started
        last = round_ == MAX_ROUNDS or spent > looking or look.talk or look.emergency
        door.begin(may_look=not last)
        writing = asyncio.create_task(generate(
            task, contents, system=f"{system}\n\n{note}" if note else system, tools=decl, on_text=door.feed, on_restart=door.restart,
            tool_config={"functionCallingConfig": {"mode": "NONE" if last else "AUTO"}}, deadline_s=max(10.0, whole - spent),
            words_s=max(3.0, min(WAIT_S, words - spent)), models=models))
        try:
            async for piece in door.until(writing):
                if live:
                    yield {"delta": piece}
            res = await writing
        finally:
            writing.cancel()                            # they closed the chat: nobody waits for the rest
        door.end(res.text)
        model = res.model
        calls = res.data or []
        if not calls or last:
            raw = res.text
            break
        if (how := where(calls)) is not None:
            yield {"where": {"how": how}, "for": calls[0]}
            return
        contents.append({"role": "model", "parts": _signed(res.raw.get("parts") or [{"functionCall": c} for c in calls])})
        replies = []
        for c in calls[:4]:
            name = c.get("name", "")
            if ctx.used.count(name) >= MOST.get(name, 5):
                result = _ENOUGH
            else:
                yield _step(name, "started")
                result = await tools.call(ctx, name, c.get("args") or {})
                planned = result.get("plan") or planned if name == "plan_day" else planned
                yield _step(name, "done", result)
            told = json.dumps(result, ensure_ascii=False, default=str)
            known.append(told)
            said.append(told)
            replies.append({"functionResponse": {"name": name, "response": result, **({"id": c["id"]} if c.get("id") else {})}})
        contents.append({"role": "user", "parts": replies})
        note = door.goes_on() or (_UNREAD if res.text.strip() else None)
    raw, nexts = prompt.split_next(prompt.tidy(raw))
    rest, _ = prompt.split_next(prompt.tidy(door.unshown()))
    if not (door.shown or rest):                        # it wanted to look up still more, or wrote only what to ask next
        contents.append({"role": "user", "parts": [{"text": "(No more lookups. Write your answer to my message now from what "
                                                    "you have, and say in a few words what you could not find.)"}]})
        res = await generate("chat_quick", contents, system=system, tools=decl,
                             tool_config={"functionCallingConfig": {"mode": "NONE"}},
                             deadline_s=max(15.0, whole - (time.monotonic() - started)))
        rest, more = prompt.split_next(prompt.tidy(res.text))
        raw, model, nexts = rest, res.model, more or nexts
    if door.shown or rest:
        trace.step("written", raw)
        rest = await _keep_word(ctx, rest, contents, system, decl, left(), look.intent == "app", door.shown)
        rest = await right(rest, door.shown, part=bool(door.shown)) if rest else ""
    yield {"answer": {"text": (door.shown + rest).strip(), "raw": raw, "model": model, "next": nexts,
                      "shown": door.shown if live else "", "put_right": door.put_right}}


async def _again(text: str, wrong: str, contents: list[dict], system: str, left: float) -> str:
    """[text], a sentence or more of the answer, as the model writes it when it hears what is [wrong]; "" when it does not."""
    if left <= 12:
        return ""
    try:
        res = await generate("chat_quick", [*contents, {"role": "model", "parts": [{"text": text}]}, {"role": "user", "parts": [
            {"text": f"({wrong} Write only this text again: nothing before it, nothing after it, nothing new.)"}]}],
            system=system, deadline_s=min(7 + len(text) / 100, 18.0, left - 4))
    except LLMError as exc:
        logger.info("chat: could not be written again: %s", exc)
        return ""
    again, _ = prompt.split_next(prompt.tidy(res.text))
    return again if len(again) <= len(text) * 1.5 + 80 else ""


async def _keep_facts(text: str, known: str, contents: list[dict], system: str, left: float, part: bool = False) -> str:
    """A platform, seat or phone number nobody gave is taken out: written again without it, else cut. [part]: only a sentence
    of the answer, which may go as a whole."""
    made_up = claims.invented(text, known)
    if not made_up:
        return text
    logger.info("chat: %d number(s) without a source taken out", len(made_up))
    again = await _again(text, f"Nobody told you {', '.join(made_up)}. Leave it out and say in a few words where to find it.",
                         contents, system, left)
    if not again or claims.invented(again, known):
        again = claims.without(text, made_up, all_of_it=not part)
    trace.step("nobody said", {"what": made_up, "was": text, "is": again})
    return again


async def _second_look(text: str, facts: str, message: str, contents: list[dict], system: str, left: float,
                       odd: Callable[[str], list[str]] = lambda text: [], part: bool = False, before: str = "") -> str:
    """Prices, times and "open" or "closed" that the facts do not support (small/grounded.py), and what [odd] finds: the
    model checks them once more, and what stays without a source is taken out. [part]: only a sentence of the answer, with
    what stands [before] it."""
    async def doubts(t: str) -> list[str]:
        return list(dict.fromkeys([*odd(t), *await grounded.wrong(facts, message, t, before)]))
    doubtful = await doubts(text)
    if not doubtful:
        return text
    logger.info("chat: %d fact(s) checked again", len(doubtful))
    first, was = doubtful, text
    again = await _again(text, "Check this against what you were given: " + ", ".join(f'"{d}"' for d in doubtful[:12])
                         + ". Where it is wrong, or nobody told you, correct it or leave it out. Keep every other word.",
                         contents, system, left)
    if len(again) >= len(text) * 0.4 and len(still := await doubts(again)) < len(doubtful):
        text, doubtful = again, still
    if out := [d for d in doubtful if any(c.isdigit() for c in d) or d in odd(text)]:
        text = claims.without(claims.without_steps(text, out), out, all_of_it=not part)
    trace.step("doubtful", {"what": first, "was": was, "is": text})
    return text


SHORTER = """This is an answer Saarthi, a travel companion app, gave a traveller. They want it shorter. Say it again in at most
{words} words: what they need most, with its names, times, numbers and prices exactly as they are. Add nothing. Same language.

Their question: {question}

The answer:
{answer}"""


async def shorter(question: str, answer: str) -> str:
    """The same answer in about half the words; no tools, nothing new."""
    words = max(12, min(60, len(answer.split()) // 2))
    res = await generate("chat_quick", [{"role": "user", "parts": [{"text": SHORTER.format(
        words=words, question=question.strip()[:500], answer=answer.strip()[:6000])}]}], deadline_s=25)
    out = prompt.tidy(res.text)
    return out if out and not claims.invented(out, answer) else answer


async def _me(s: AsyncSession, ctx: tools.Ctx, plan, message: Optional[str]) -> Optional[State]:
    """Where they are and what they are doing, from the phone and from what they say in [message] ("we missed the train"). Only when they
    let the chat use both their trip and their position."""
    if not switches.on("understanding") or not ctx.use_trip or (ctx.lat is None and ctx.city is None):
        return None
    try:
        async with s.begin_nested():
            st = await me_keep.state(s, ctx.user_id, plan, ctx.now)
            said = await me_talk.heard(message, st, plan) if message else None
            if said and not await me_keep.paused(s, ctx.user_id):
                async with intel_db.session() as own:             # it stays, whatever becomes of this answer
                    await me_keep.add(own, ctx.user_id, me_observe.read(
                        [{"kind": "said", "at": ctx.now, "source": "chat", "data": said}], ctx.now), ctx.now)
                if said.get("item") and said["what"] in marks.SAID:
                    from ...routers.trip_v2 import change_for
                    await change_for(ctx.account_id, marks.said(said["item"], said["what"]), same_rev=True)
                st = await me_keep.state(s, ctx.user_id, plan, ctx.now)
                logger.info("chat: they said %s", said["what"])
            await _newer_position(s, ctx, st)
        return st
    except Exception as exc:  # noqa: BLE001 - an answer without it is better than none
        logger.warning("chat: the state could not be read: %s", exc)
        return None


async def _newer_position(s: AsyncSession, ctx: tools.Ctx, st: State) -> None:
    """The phone may have told the server where it is after it last told the chat."""
    p = st.position
    age = int((st.at - p.at).total_seconds()) if p else None
    if p is None or age > whereabouts.HERE_S or ctx.lat is not None and (ctx.pos_age_s or 0) <= age + 60:
        return
    ctx.lat, ctx.lng, ctx.accuracy_m, ctx.pos_age_s = p.lat, p.lng, round(p.acc), age
    ctx.city = await prefetch.city_at(s, p.lat, p.lng, register=False) or ctx.city


async def _rows(s: AsyncSession, user_id: str, conv: str) -> list[ChatTurn]:
    return list(reversed((await s.execute(select(ChatTurn).where(
        ChatTurn.conversation_id == conv, ChatTurn.user_id == user_id)
        .order_by(ChatTurn.id.desc()).limit(MOST_TURNS + 6))).scalars().all()))


def _replaced(rows: list[ChatTurn], message: str) -> list[ChatTurn]:
    """The last exchange when it is asked again ("Try again", "More"): the new answer takes its place."""
    said = message.strip()[:4000]
    for i in range(len(rows) - 1, -1, -1):
        if rows[i].role == "user":
            return rows[i:] if rows[i].text == said else []
    return []


async def _earlier(s: AsyncSession, user_id: str, conv: str, message: str, talk: bool, summary: str, first: Optional[int]) -> str:
    """Older than the messages sent word for word (they begin with number [first]): the running summary, and exchanges that bear on this
    message. In a chat that only begins: how the last one ended."""
    if first is None:
        return "" if talk else await _last_chat(s, user_id, conv)
    out = [f"Earlier in this chat: {summary}"] if summary else []
    if not talk and (found := await recall(s, user_id, conv, message, first)):
        out.append("Earlier messages that bear on this one:\n" + "\n".join(f"- {e}" for e in found))
    return "\n".join(out)


async def _last_chat(s: AsyncSession, user_id: str, conv: str) -> str:
    """How their last chat ended, when that is not long ago: "and for tomorrow?" is often asked in a new one."""
    try:
        async with s.begin_nested():
            rows = (await s.execute(select(ChatTurn).where(
                ChatTurn.user_id == user_id, ChatTurn.conversation_id != conv, ChatTurn.role.in_(("user", "assistant")),
                ChatTurn.created_at > datetime.now(IST) - timedelta(hours=LAST_CHAT_H))
                .order_by(ChatTurn.id.desc()).limit(4))).scalars().all()
    except Exception as exc:  # noqa: BLE001 - a bonus, never a failure
        logger.info("chat: the last chat was not read: %s", str(exc)[:160])
        return ""
    rows = [r for r in rows if r.conversation_id == rows[0].conversation_id]
    if not rows:
        return ""
    summary, _ = await _gist(rows[0].conversation_id)
    ago = whereabouts.ago((datetime.now(IST) - rows[0].created_at).total_seconds())
    said = " ".join(f'{"They" if r.role == "user" else "You"} said: "{_clip(r.text, 220)}"' for r in reversed(rows))
    return (f"Another chat with them ended {ago} ago. {summary} {said} This is a new chat: go back to that one only when their message does, "
            "and take nothing in it for what is so now.").replace("  ", " ")


def take_up(ctx: tools.Ctx, message: str, look: route.Look, reply: Optional[thread.Reply], said: list[tuple[str, str]]) -> str:
    """What the message asks for, in full: a yes stands for what was offered. Their own words are what is stored."""
    asks = (look.means.strip() or reply.offer) if reply and reply.kind != "no" else message
    if reply:                                            # "Shall I remind you at five?" "Yes" asks for the reminder
        ctx.wants = claims.wants(f"{asks} {re.sub(r'(?i)[^a-z]you[^a-z]', ' me ', reply.offer)}") if reply.kind == "yes" else set()
        logger.info("chat: %s to what was offered or asked, so %s", reply.kind, look.intent)
    ctx.heard = [t for who, text in said if who == "user" and (t := _CARD_NOTE.sub("", text).strip())] + [
        f"{message} {asks} {reply.offer}" if reply else message]
    return asks


def said_now(message: str, look: route.Look, reply: Optional[thread.Reply]) -> list[dict]:
    """Their message as the model reads it."""
    note = [{"text": thread.note(reply, look.means.strip())}] if reply else []
    return [{"text": message.strip()[:2000]}, *note]


async def respond(s: AsyncSession, user_id: str, *, message: str, conversation_id: Optional[str],
                  ctx: tools.Ctx, city_hint: Optional[str] = None, language: str = "en",
                  client_history: Optional[list[dict]] = None, images: Iterable[tuple[bytes, str]] = (),
                  can_render: Optional[set[str]] = None, want: Optional[str] = None, previous: Optional[str] = None,
                  depth: Optional[str] = None, length: float = 0.0) -> AsyncIterator[dict]:
    """Events: {"meta"}, {"tool"}, {"delta"}, {"block"}, {"action"}, {"suggestions"}, {"error"}, {"done"}; or only {"where"}, when
    the phone has to say where it is first. [want]: they
    tapped "shorter" or "more" under [previous], an answer of length [depth]. [length]: how long this person likes answers,
    -1 to 1. [can_render]: the cards this app draws; "around" in it: also a list of places all over a town. Older apps call the
    first of every list close, so they get that one as text only."""
    started = time.monotonic()
    conv = conversation_id or uuid.uuid4().hex
    yield {"meta": {"conversation_id": conv}}
    shelf.warm()
    code = (language or "en").lower()
    images = list(images)
    sure = route.rules(message, bool(images)) or await route.danger(message)
    emergency = bool(sure and sure.emergency)
    ctx.wants = claims.wants(message)
    for a in await _sos(ctx) if emergency else []:
        yield {"action": a}
    sent_actions = len(ctx.actions)
    rows = await _rows(s, user_id, conv) if conversation_id else []
    again = _replaced(rows, message)
    # The talk so far, as the phone has it, with the cards that belong to it.
    summary, upto = await _gist(conv) if len(rows) > HISTORY_TURNS else ("", 0)
    window = _window([r for r in rows if r not in again], upto)
    turns, mine = thread.together(window, client_history or [])
    reply = None if emergency or images or want else thread.reply(
        message, [(t["role"], t["content"]) for t in turns if t["role"] != "event"], thread.question(mine))
    if reply is not None:                                # "ok" is small talk only when it answers nothing
        sure = None
    talk = bool(sure and sure.talk) or reply is not None and reply.kind == "no"
    busy_note = {"error": {"code": "busy", "message": "Saarthi's online assistant is busy. Your phone can answer offline."}}

    if want == "shorter" and previous:
        try:
            text_ = await shorter(message, previous)
        except LLMError as exc:
            logger.info("chat: not shortened (%s)", exc)
            yield busy_note
            return
        for piece in _chunks(text_):
            yield {"delta": piece}
        if (last := next((r for r in reversed(again) if r.role == "assistant"), None)) is not None:
            last.text = text_[:8000]
            await s.commit()
        yield {"done": {"conversation_id": conv, "tools": [], "depth": route.step(depth or "normal", "shorter"),
                        "seconds": round(time.monotonic() - started, 1)}}
        return

    mem = await memory.items(s, user_id)
    ctx.taste = await likes.of(s, ctx.account_id) if ctx.account_id else None
    own = bool(ctx.taste and (taste_mod.words(ctx.taste) or taste_mod.manner(ctx.taste)))       # an answer for them is not one for everybody
    # The same general question asked before in this city: answer at once (see answers.py for the guards).
    general = not (client_history or [r for r in rows if r not in again] or sure or want or images or ctx.guide or ctx.health)
    city_id = ctx.city.id if whereabouts.town_is_current(ctx) else None
    if general and not mem and not own and not again:
        try:
            hit = await answers.lookup(s, city_id, code, message)
        except Exception as exc:  # noqa: BLE001 - the cache never stops a chat
            logger.info("chat: answer cache skipped: %s", exc)
            await s.rollback()
            hit = None
        if hit:
            for piece in _chunks(hit["answer"]):
                yield {"delta": piece}
            for b in hit["blocks"]:
                if can_render is None or b.get("type") in can_render:
                    yield {"block": b}
            yield {"suggestions": hit["suggestions"]}
            await _save(s, user_id, conv, message, hit["answer"], hit["blocks"], hit["tools"], "cache", [])
            yield {"done": {"conversation_id": conv, "model": "cache", "tools": hit["tools"], "cached": True,
                            "depth": "normal", "seconds": round(time.monotonic() - started, 1)}}
            return

    plan = await tools.my_plan(ctx)
    ctx.me = await _me(s, ctx, plan, None if want or again else message)
    ctx.last_day = day_plan.last_card(mine)
    ctx.shown = thread.cards(mine)
    ctx.about_them = {m["key"]: m["value"] for m in mem}
    contents = conversation(turns)
    begun = len(turns) >= 4                              # a chat of its own by now, not one that may go on from the last
    earlier = await _earlier(s, user_id, conv, reply.offer if reply else message, talk, summary, window[0].id if window and begun else None) \
        if window or not begun else ""
    said = [("assistant" if c["role"] == "model" else "user", p["text"]) for c in contents for p in c["parts"] if "text" in p]
    moment = prompt.moment_text(ctx, plan, city_hint)
    kept = None if sure or ctx.can_locate else await _kept_look(user_id, conv, message)
    look = sure or kept or await route.look(message, moment=moment, before=said, reply=reply)
    asks = take_up(ctx, message, look, reply, said)
    ctx.around, ctx.about, ctx.in_english = look.around.strip(), look.town.strip(), look.query.strip()
    if ctx.around and not tools.named_by_them(ctx, ctx.around, look.kind):       # the first look guesses now and then as well
        ctx.around, look = "", look.model_copy(update={"around": ""})
    trace.knew(conversation=conv, moment=moment)
    if look.emergency and not emergency:             # only clear with what was said before
        emergency = True
        for a in await _sos(ctx):
            yield {"action": a}
        sent_actions = len(ctx.actions)
    if ctx.can_locate and (how := whereabouts.missing(ctx, look)):
        await cache.set_json(_look_key(user_id, conv, message), look.model_dump(), 300)
        yield {"where": {"how": how}}                # the phone sends the message again with its position, if they let it
        return
    now = plan_mod.moment(plan, ctx.now) if plan and plan.items else None
    now = me_words.fits(now, ctx.me) if now and ctx.me else now
    look = route.adjust(look, moving=bool(now and now.travelling), length=length)
    if want == "more":
        look.depth = route.step(depth or look.depth, "more")
        look.lane = route.lane_of(look)
    trace.step("look", look.model_dump())
    facts = prompt.facts(ctx, look, mem=mem, city_hint=city_hint, plan=plan, earlier=earlier)
    drawn = day_plan.is_drawn(ctx, look, asks)
    if drawn and look.lane == "best" and not look.hard:
        look.lane = "smart"                          # the plan is worked out already: what is left are a few sentences
    system = prompt.system(look, facts, code, message=asks, can_ask=ctx.can_ask, photo=bool(images), plan_card=drawn)
    parts = [*said_now(message, look, reply), *(image_part(data, mime) for data, mime in images)]
    if contents and contents[-1]["role"] == "user":       # a card change noted just before this message
        contents[-1]["parts"].extend(parts)
    else:
        contents.append({"role": "user", "parts": parts})
    if want == "more" and previous:
        contents += [{"role": "model", "parts": [{"text": previous.strip()[:4000]}]}, {"role": "user", "parts": [{"text":
                     "(They tapped More: go deeper than that answer, with what it left out. Do not repeat it.)"}]}]

    answer, model, nexts, seen, mended = "", None, [], "", 0        # seen: what stands on their screen already
    came: list[float] = []                              # when words went out
    try:
        async for ev in think(ctx, contents, system, look, asks, facts=facts, image=bool(images), started=started,
                              models=None if images else await route.models_for(user_id, TASK_OF[look.lane]),
                              live="replace" in (can_render or ())):
            if "answer" in ev:
                answer, model, nexts, seen, mended = (ev["answer"][k] for k in ("text", "model", "next", "shown", "put_right"))
            elif "where" in ev:                          # the same message comes again with the position; then this is looked up at once
                if ev["for"].get("name") == "nearby":
                    args = ev["for"].get("args") or {}
                    look = look.model_copy(update={"needs": ["near", *(n for n in look.needs if n != "near")], "kind": str(args.get("kind") or look.kind)})
                await cache.set_json(_look_key(user_id, conv, message), look.model_dump(), 300)
                yield {"where": ev["where"]}
                return
            else:
                if "delta" in ev:
                    came.append(time.monotonic() - started)
                yield ev
    except LLMError as exc:
        logger.info("chat: no model answered (%s)", exc)
        if emergency:
            answer = ("Call **112** now if you are in danger: it reaches police, ambulance and fire anywhere in "
                      "India. The SOS button below alerts your contacts and nearby Saarthi users.")
        else:
            if not quota_hit(exc):
                busy_note["error"]["code"] = "unavailable"
            yield busy_note
            return

    if ctx.sources:
        ctx.add_block(tools.blocks.source_list(ctx.sources))
    old = [b.get("id") for r in rows[-SHOWN_TURNS - 2:] if r not in again for b in r.blocks or []]
    at = (ctx.lat, ctx.lng) if ctx.lat is not None and (ctx.pos_age_s or 0) <= whereabouts.HERE_S else None
    shown = [b for b in cards.pick(ctx.blocks, look, answer, message=asks, shown=old, at=at)
             if can_render is None or (b["type"] in can_render and ("around" in can_render or not (b.get("around") or {}).get("town")))]
    if not answer.strip():
        answer = "Here is what I found." if shown else "This button takes you there." if ctx.actions[sent_actions:] else \
            "I could not find an answer to that. Could you say it another way?"
    answer = answer.strip()
    if (more := gate.rest(answer, seen)) is None:        # what they see had to be changed
        yield {"replace": answer}
    for piece in _chunks(more or ""):
        yield {"delta": piece}
    if more or not came:
        came.append(time.monotonic() - started)
    wait, how = max((b - a for a, b in zip(came, came[1:])), default=0), "replaced" if more is None else "as written" if seen else "at once"
    logger.info("chat: first words after %.1f s, all after %.1f s, longest wait in between %.1f s (%s, %d put right)", came[0], came[-1],
                wait, how, mended)
    trace.step("words", {"first": round(came[0], 2), "all": round(came[-1], 2), "wait": round(wait, 2), "how": how, "put_right": mended})
    for b in shown:
        yield {"block": b}
    # The way there is on the card already: no second button for it.
    way_shown = any(b["type"] in ("place_list", "place_card", "route_compare") for b in shown)
    for a in [a for a in ctx.actions[sent_actions:] if not (way_shown and a["kind"] == "open_map")][:3]:
        yield {"action": a}
    nexts = nexts or suggestions(ctx, emergency, talk)
    yield {"suggestions": nexts}

    if (general and not mem and not own and not earlier and not (plan and plan.items) and not ctx.trip and model and answers.askable(message)
            and answers.storable(ctx.used, ctx.lat is not None, ctx.blocks)):
        try:
            await answers.store(s, city_id, code, message, answer.strip(), shown, nexts, ctx.used)
        except Exception as exc:  # noqa: BLE001
            logger.info("chat: answer not cached: %s", exc)
            await s.rollback()
    await _save(s, user_id, conv, message, answer.strip(), shown, ctx.used, model, again)
    if not (emergency or again or want or "remembered" in ctx.did) and memory.tells(message):
        _behind(memory.learn(user_id, message, mem))
    logger.info("chat: %s/%s by %s, tools %s, %.1f s", look.intent, look.depth, model, ",".join(ctx.used) or "none",
                time.monotonic() - started)
    # No depth, no "Shorter" and "More" under it: small talk and an emergency are as long as they should be.
    yield {"done": {"conversation_id": conv, "model": model, "tools": ctx.used,
                    "depth": None if look.talk or look.emergency else look.depth,
                    "seconds": round(time.monotonic() - started, 1)}}


_CARD_NOTE = re.compile(r"^\(The traveller changed a card: .*$", re.M)


def _look_key(user_id: str, conv: str, message: str) -> str:
    return cache.key("chat:look", user_id, conv, message.strip())


async def _kept_look(user_id: str, conv: str, message: str) -> Optional[route.Look]:
    """The first look at this message, when the phone was asked where it is in between."""
    found = await cache.get_json(_look_key(user_id, conv, message))
    return route.Look(**found) if found else None


async def _sos(ctx: tools.Ctx) -> list[dict]:
    """The two buttons that come before anything else when somebody may be in danger."""
    await tools.t_app_action(ctx, "show_sos", "Open SOS")
    await tools.t_app_action(ctx, "call", "Call 112", number="112")
    return ctx.actions[-2:]


async def _save(s: AsyncSession, user_id: str, conv: str, question: str, answer: str, shown: list[dict], used: list[str],
                model: Optional[str], instead_of: list[ChatTurn]) -> None:
    try:
        for r in instead_of:
            await s.delete(r)
        s.add(ChatTurn(conversation_id=conv, user_id=user_id, role="user", text=question.strip()[:4000]))
        s.add(ChatTurn(conversation_id=conv, user_id=user_id, role="assistant", text=answer[:8000], blocks=shown,
                       tools=used, model=model))
        await s.commit()
        _behind(refresh_gist(user_id, conv))
    except Exception as exc:  # noqa: BLE001 - the answer is already out
        logger.warning("chat: turn not saved: %s", exc)
        await s.rollback()
