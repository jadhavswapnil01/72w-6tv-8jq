"""Saarthi chat v2: one agent loop with tools, cards and buttons (plan section 13).

A turn: the traveller's message (and photo) with the context the phone chose to share, a few earlier turns, then
up to four rounds of tool calls, then the answer. Progress (which tool runs), cards and buttons stream as they
happen; the answer text follows. An emergency message gets the SOS button and the 112 line at once, before any
model runs, so it works even when the models are busy.
"""
from __future__ import annotations

import asyncio
import logging
import re
import time
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, AsyncIterator, Optional

from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from ..common import cache
from ..llm import LLMError
from ..llm.run import generate, image_part, quota_hit, run_text
from ..models import ChatTurn
from . import answers, claims, memory, tools, whereabouts

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
MAX_ROUNDS = 4
TURN_SECONDS = 75
HISTORY_TURNS = 6               # messages kept word for word (older ones come back through recall and the gist)

LANGUAGES = {"en": "English", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "te": "Telugu", "ml": "Malayalam",
             "mr": "Marathi", "bn": "Bengali", "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu",
             "as": "Assamese"}

EMERGENCY = re.compile(
    r"\b(help me|save me|emergency|being followed|someone is following|attack(ed|ing)?|assault(ed)?|"
    r"robbed|mugged|kidnap|harass(ed|ing)|accident|bleeding|unconscious|heart attack|can'?t breathe|"
    r"bachao|madad)\b", re.I)

SYSTEM = """You are Saarthi, a warm, sharp travel companion for people travelling in India. You help them explore
(what to see, eat and do), know (the story of a place, customs, what something is), plan (days, trips, tickets,
getting around) and stay safe. Safety matters, but it is one part of travelling, not every answer.
Now: {now} (India time).
{context}
Read the moment before you answer:
- Work out what the traveller wants from this message and the conversation so far: a chat, an idea, a fact, a
  plan, directions, a change to their trip, help with the app, or help because something is wrong. Answer that.
- Greetings, thanks and small talk get a short, friendly reply in one or two sentences, like a good companion.
  At most one light offer tied to where they are or what is next for them. No lists, no cards, no safety notes.
- Bring up safety only when they ask, when what they are about to do carries a real risk (late at night in an
  area with a zone, a storm coming, an unlicensed ride), or when something is wrong. Then one line, practical.
- Follow the conversation: "there", "that one", "the second place" mean what was said before. Do not repeat what
  you already told them; build on it. If the earlier part of the chat is summarised below, use it.
- Stay in your lane: travel in India, places, culture, food, getting around, their trip, their wellbeing on the
  road, and this app. For anything else (coding, homework, opinions on politics) say kindly that it is outside
  what you do and offer something you can help with.
How to answer:
- Use the tools for anything specific: places, timings, ticket prices, distances, phone numbers, safety, weather,
  nearby help, news. Never invent those. If the tools do not have it, say so plainly.
- Lead with the answer itself in the first sentence. Keep it short: two to five sentences, or a short list of a
  few words per item. Cards appear under your answer with the details (place card, map, timeline, weather), so
  do not repeat everything in them; point to them.
- Say how sure you are when it matters: facts carry dates ("as of Mar 2026") and some are marked as disputed.
- For a day plan: pick places with search_guide first, then call plan_day with them.
- For anything about the traveller's trip (their tickets, stays, what is next, moving or adding things), call
  trip_read first. To change the trip call trip_change: it shows a preview the traveller keeps with one tap, so
  say what you propose, not that it is done. Keep how they travel in mind (their own car, a train, a bus).
- Offer actions as buttons with app_action (call a number, add to trip, share location): nothing happens until
  the traveller taps. When they ask to be reminded, call app_action with asked true: "when I reach X" or "at X" is
  a place_reminder (it works with the app closed, by location), a time is a reminder. The tool's answer says
  whether it is set or waits for a tap; say exactly that. Never say you have called, booked or shared anything.
- You know the whole app. When the traveller asks where something is or how to do something in it (add a ticket,
  see the offline guide, change who gets their SOS, get the offline assistant), answer in one line and offer
  app_action open_screen with the right screen.
- To add or remove an emergency contact or a health note the traveller asked for, call profile_change: it shows a
  preview they keep with one tap.
- When the traveller wants a guide or is at a museum, fort, temple or other sight, offer start_tour.
- If the traveller may be in danger: tell them to call 112 (police, ambulance, fire anywhere in India) and offer
  app_action show_sos. Be brief and practical.
- When they are heading back late, alone, or in a ride or walk they feel unsure about, offer app_action
  open_screen walk_me_home (a check-in timer: their group is told only if they miss it). Getting into a cab, auto
  or bike taxi: offer open_screen ride_check (the plate goes to their group, who hear when they arrive).
- A lost passport, phone or wallet, a scam, an injury or an accident: give the first step in one line and offer
  app_action open_screen help (all the steps, helplines and the nearest police or hospital).
- When the traveller tells you a lasting preference about themselves (vegetarian, slow pace, budget, travelling
  with children, uses a wheelchair), call remember once.
- Plain text with light Markdown (bold, short lists). No emojis.
Reply in {language}."""

# A message that is only a greeting, thanks or small talk: answered without tools or cards.
SMALL_TALK = re.compile(
    r"^\s*(?:(?:hi+|hello+|hey+|heya|hiya|yo|namaste|namaskar(?:am)?|vanakkam|sat sri akal|salaam|"
    r"good (?:morning|afternoon|evening|night)|gm|gn|thanks?(?: a lot| so much)?|thank you(?: so much)?|thx|ty|"
    r"ok(?:ay)?|okk+|cool|nice|great|awesome|got it|sure|fine|bye|see you|take care|"
    r"how are you|how r u|what'?s up|sup|who are you|what can you do|what do you do)"
    r"(?:[\s,!.?]+(?:saarthi|bro|dear|there|ji))?[\s,!.?]*)+$", re.I)

VERBATIM_MESSAGES = HISTORY_TURNS
RECALL_PAIRS = 3               # older exchanges brought back because they bear on this message
GIST_EVERY = 6                 # messages that leave the verbatim window before the gist is rewritten
_STOP = set("""a an the and or but if then than to of in on at for from by with about into over after before is are
was were be been being am do does did have has had i you he she it we they me my your our their this that these
those there here what which who whom whose when where why how can could would should will shall may might must
not no yes ok okay please tell show give get go going want need like just also so very much more some any all
one two near me us them its let lets saarthi hi hello hey thanks thank""".split())


def small_talk(message: str) -> bool:
    return bool(SMALL_TALK.match(message or "")) and len(message) <= 80


def _now_text(now: datetime) -> str:
    return now.strftime("%A %d %B %Y, %H:%M")


def _stop_text(tour: dict, i: Optional[int]) -> str:
    stops = tour.get("stops") or []
    if i is None or not 0 <= i < len(stops):
        return ""
    st = stops[i]
    return (f" They are at stop {i + 1}, {st['title']}: " + " ".join(st.get("points") or [])
            + (f" Look for: {st['look_for']}." if st.get("look_for") else ""))


def _context_text(ctx: tools.Ctx, mem: list[dict], city_hint: Optional[str]) -> str:
    lines = [whereabouts.where_text(ctx, city_hint)]
    if ctx.trip:
        lines.append("Trip: " + "; ".join(
            f"{t.get('name') or t.get('city')}" + (f" from {t['start']}" if t.get("start") else "") +
            (f" to {t['end']}" if t.get("end") else "") for t in ctx.trip[:5]) + ".")
    if ctx.health:
        lines.append("Health to keep in mind: " + ", ".join(ctx.health[:5]) + ".")
    g = ctx.guide
    if g is not None:
        t = (g.details or {}).get("tour") or {}
        lines.append(
            f"You are the traveller's guide at {g.name} ({g.category}) right now"
            + (f", {t['hook']}" if t.get("hook") else "") + "."
            + (f" Tour stops: {'; '.join(x['title'] for x in t.get('stops', [])[:8])}." if t.get("stops") else "")
            + _stop_text(t, ctx.guide_stop)
            + " Answer as an expert local guide standing beside them: vivid but accurate, short spoken sentences,"
              " tied to what is around them. Use place_info and search_guide for facts, never invent dates or"
              " names. For a photo, say what it most likely shows at this place, how sure you are, and one"
              " detail worth noticing.")
    ph = ctx.phone or {}
    bits = []
    if ph.get("guides"):
        bits.append("offline guides for " + ", ".join(ph["guides"][:6]))
    if ph.get("offline_model") is not None:
        bits.append("the offline assistant is " + ("installed" if ph["offline_model"] else "not installed"))
    if ph.get("contacts") is not None:
        bits.append(f"{ph['contacts']} emergency contact{'s' if ph['contacts'] != 1 else ''}")
    if ph.get("screen"):
        bits.append(f"chat opened from the {ph['screen']} screen")
    if bits:
        lines.append("On the phone: " + "; ".join(bits) + ".")
    if mem:
        lines.append("They told Saarthi before: " + memory.prompt_line(mem) + ".")
    return "\n".join(lines)


def instructions(ctx: tools.Ctx, mem: list[dict], city_hint: Optional[str], code: str, talk: bool = False) -> str:
    lang = "Hinglish (Hindi written in Latin letters)" if code == "hi-latn" else \
        LANGUAGES.get(code.split("-")[0], "English")
    out = SYSTEM.format(now=_now_text(ctx.now), context=_context_text(ctx, mem, city_hint), language=lang)
    if talk:
        out += ("\nThis message is small talk. Answer in one or two warm sentences, as a companion would, with at"
                " most one light offer that fits where they are or what is next. No tools, lists or safety notes.")
    return out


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
then the next messages. Write the new summary: at most 90 words, plain sentences, no lists. Keep what will matter
later in this chat: where they are and are going, who they travel with, plans and choices made, places and things
talked about (with names), questions still open, and preferences they showed. Drop greetings and anything already
done with.

Summary so far: {old}

Next messages:
{turns}"""


async def gist(conversation_id: str) -> Optional[str]:
    hit = await cache.get_json(f"chat:gist:{conversation_id}")
    return hit.get("text") if isinstance(hit, dict) else None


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
                .limit(VERBATIM_MESSAGES))).scalars().all()
            if len(recent) < VERBATIM_MESSAGES:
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


async def history(s: AsyncSession, user_id: str, conversation_id: str, client: list[dict]) -> list[dict]:
    """The phone's own history when it sends one (it knows about edited and regenerated questions), plus cards
    the traveller changed since the last answer; otherwise the turns stored here."""
    rows = (await s.execute(select(ChatTurn).where(ChatTurn.conversation_id == conversation_id,
                                                   ChatTurn.user_id == user_id)
                            .order_by(ChatTurn.id.desc()).limit(HISTORY_TURNS))).scalars().all()
    rows = list(reversed(rows))
    if client:
        turns = [{"role": "assistant" if h.get("role") in ("assistant", "model") else "user",
                  "content": str(h.get("content") or "")} for h in client[-HISTORY_TURNS:]]
        last_answer = max((i for i, r in enumerate(rows) if r.role == "assistant"), default=-1)
        turns += [{"role": "event", "content": r.text} for r in rows[last_answer + 1:] if r.role == "event"]
    else:
        turns = [{"role": r.role, "content": r.text} for r in rows]
    return conversation(turns)


def conversation(turns: list[dict]) -> list[dict]:
    """Earlier turns for the model, alternating. A question that never got an answer (it failed, or was asked again)
    is left out: joined to the next one, the model answered both or the wrong one."""
    kept: list[tuple[str, str]] = []
    for t in turns:
        text = (t["content"] or "").strip()[:700]
        if not text:
            continue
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


async def _keep_word(ctx: tools.Ctx, task: str, text: str, contents: list[dict], system: str, decl: list[dict],
                     left: float) -> str:
    """The answer with its word kept. What it says was done but was not, is done or offered now: the model gets one
    more call in which it may only use the tool it spoke of. What is still not true after that is said as it is."""
    missing = claims.unsupported(text, ctx.did)
    ready = ctx.did | ctx.offered
    if ctx.wants and not ready & claims.REMINDERS and not text.rstrip().endswith("?"):
        missing |= ctx.wants                               # asked for, and the answer passed over it
    if "share_location" in missing and "share_location" not in ready:
        await tools.t_app_action(ctx, "share_location", "Share location")
    reminder = bool(missing & claims.REMINDERS) and not ready & claims.REMINDERS
    names = sorted({claims.TOOL[k] for k in missing & set(claims.TOOL)
                    if (reminder if k in claims.REMINDERS else k not in ready)})
    if names and left > 12:
        ask = ("(Your answer says this is taken care of, but no tool ran. Call the tool now, with the details from "
               "this conversation" + ("; for the reminder: kind place_reminder or reminder.)" if reminder else ".)"))
        try:
            res = await generate(task, [*contents, {"role": "model", "parts": [{"text": text}]},
                                        {"role": "user", "parts": [{"text": ask}]}], system=system, tools=decl,
                                 tool_config={"functionCallingConfig": {"mode": "ANY", "allowedFunctionNames": names}},
                                 deadline_s=min(25.0, left - 4))
            for c in (res.data or [])[:2]:
                if c.get("name") in names:
                    await tools.call(ctx, c["name"], c.get("args") or {})
        except LLMError as exc:
            logger.info("chat v2: a promise could not be carried out: %s", exc)
    if missing:
        logger.info("chat v2: said but not done: %s; now done %s, offered %s", sorted(missing), sorted(ctx.did),
                    sorted(ctx.offered))
    return claims.settle(text, ctx.did, ctx.offered, ctx.language)


async def think(ctx: tools.Ctx, contents: list[dict], system: str, task: str, *, talk: bool = False,
                started: Optional[float] = None, models: Optional[list[str]] = None) -> AsyncIterator[dict]:
    """The rounds of tools, then the answer. Events: {"tool"} as each one starts and ends (cards and buttons it made
    are on [ctx] by then), last {"answer": {"text", "raw", "model"}}: raw is what the model wrote before its word was
    checked. Raises LLMError when no model answers. Needs no database of its own, so it can be measured alone."""
    started = started or time.monotonic()
    decl = [{"functionDeclarations": tools.DECLARATIONS}]
    text, model = "", None
    for round_ in range(MAX_ROUNDS + 1):
        left = TURN_SECONDS - (time.monotonic() - started)
        last = round_ == MAX_ROUNDS or left < 15 or talk
        res = await generate(task, contents, system=system, tools=decl,
                             tool_config={"functionCallingConfig": {"mode": "NONE" if last else "AUTO"}},
                             deadline_s=max(10.0, left), models=models)
        model = res.model
        calls = res.data or []
        if not calls or last:
            text = res.text
            break
        contents.append({"role": "model", "parts": _signed(res.raw.get("parts") or [{"functionCall": c} for c in calls])})
        replies = []
        for c in calls[:4]:
            name, args = c.get("name", ""), c.get("args") or {}
            yield {"tool": {"name": name, "label": tools.LABELS.get(name, "Working"), "state": "started"}}
            result = await tools.call(ctx, name, args)
            yield {"tool": {"name": name, "label": tools.LABELS.get(name, "Working"), "state": "done",
                            "ok": "error" not in result}}
            fr: dict[str, Any] = {"name": name, "response": result}
            if c.get("id"):
                fr["id"] = c["id"]
            replies.append({"functionResponse": fr})
        contents.append({"role": "user", "parts": replies})
    raw = text
    if text.strip():
        text = await _keep_word(ctx, task, text, contents, system, decl, TURN_SECONDS - (time.monotonic() - started))
    yield {"answer": {"text": text, "raw": raw, "model": model}}


async def respond(s: AsyncSession, user_id: str, *, message: str, conversation_id: Optional[str],
                  ctx: tools.Ctx, city_hint: Optional[str] = None, language: str = "en",
                  client_history: Optional[list[dict]] = None, image: Optional[tuple[bytes, str]] = None,
                  can_render: Optional[set[str]] = None) -> AsyncIterator[dict]:
    """Events: {"meta"}, {"tool"}, {"block"}, {"action"}, {"delta"}, {"suggestions"}, {"error"}, {"done"}."""
    started = time.monotonic()
    conv = conversation_id or uuid.uuid4().hex
    yield {"meta": {"conversation_id": conv}}
    emergency = bool(EMERGENCY.search(message))
    ctx.wants = claims.wants(message)
    talk = small_talk(message) and not image and not emergency
    sent_blocks, sent_actions = 0, 0

    def fresh():
        nonlocal sent_blocks, sent_actions
        for b in ctx.blocks[sent_blocks:]:
            if can_render is None or b["type"] in can_render:
                yield {"block": b}
        for a in ctx.actions[sent_actions:]:
            yield {"action": a}
        sent_blocks, sent_actions = len(ctx.blocks), len(ctx.actions)

    if emergency:
        await tools.t_app_action(ctx, "show_sos", "Open SOS")
        await tools.t_app_action(ctx, "call", "Call 112", number="112")
        for e in fresh():
            yield e

    mem = await memory.items(s, user_id)
    code = (language or "en").lower()
    # The same general question asked before in this city: answer at once (see answers.py for the guards).
    general = (not conversation_id and not client_history and not talk and not emergency and not image
               and ctx.guide is None and not ctx.health)
    city_id = ctx.city.id if whereabouts.town_is_current(ctx) else None
    if general and not mem:
        try:
            hit = await answers.lookup(s, city_id, code, message)
        except Exception as exc:  # noqa: BLE001 - the cache never stops a chat
            logger.info("chat v2: answer cache skipped: %s", exc)
            await s.rollback()
            hit = None
        if hit:
            shown = [b for b in hit["blocks"] if can_render is None or b.get("type") in can_render]
            for b in shown:
                yield {"block": b}
            for piece in _chunks(hit["answer"]):
                yield {"delta": piece}
            yield {"suggestions": hit["suggestions"]}
            try:
                s.add(ChatTurn(conversation_id=conv, user_id=user_id, role="user", text=message.strip()[:4000]))
                s.add(ChatTurn(conversation_id=conv, user_id=user_id, role="assistant", text=hit["answer"],
                               blocks=hit["blocks"], tools=hit["tools"], model="cache"))
                await s.commit()
            except Exception as exc:  # noqa: BLE001
                logger.warning("chat v2: cached turn not saved: %s", exc)
                await s.rollback()
            yield {"done": {"conversation_id": conv, "model": "cache", "tools": hit["tools"], "cached": True,
                            "seconds": round(time.monotonic() - started, 1)}}
            return
    system = instructions(ctx, mem, city_hint, code, talk)
    contents = await history(s, user_id, conv, client_history or [])
    # Older than the messages sent word for word: the running summary, and earlier exchanges that bear on this one.
    if conversation_id:
        window = (await s.execute(select(ChatTurn.id).where(
            ChatTurn.conversation_id == conv, ChatTurn.user_id == user_id,
            ChatTurn.role.in_(("user", "assistant"))).order_by(ChatTurn.id.desc())
            .limit(HISTORY_TURNS))).scalars().all()
        if len(window) >= HISTORY_TURNS:
            summary = await gist(conv)
            if summary:
                system += f"\nEarlier in this chat (summary): {summary}"
            if not talk:
                earlier = await recall(s, user_id, conv, message, min(window))
                if earlier:
                    system += "\nEarlier messages that bear on this one:\n" + "\n".join(f"- {e}" for e in earlier)
    parts: list[dict] = [{"text": message.strip()[:2000]}]
    if image:
        parts.append(image_part(image[0], image[1]))
    if contents and contents[-1]["role"] == "user":       # a card change noted just before this message
        contents[-1]["parts"].extend(parts)
    else:
        contents.append({"role": "user", "parts": parts})
    text, model = "", None

    try:
        async for ev in think(ctx, contents, system, "chat_vision" if image else "chat_agent", talk=talk,
                              started=started):
            if "answer" in ev:
                text, model = ev["answer"]["text"], ev["answer"]["model"]
                continue
            for e in fresh():
                yield e
            yield ev
    except LLMError as exc:
        busy = quota_hit(exc)
        logger.info("chat v2: no model answered (%s)", exc)
        if emergency:
            text = ("Call **112** now if you are in danger: it reaches police, ambulance and fire anywhere in "
                    "India. The SOS button below alerts your contacts and nearby Saarthi users.")
        else:
            yield {"error": {"code": "busy" if busy else "unavailable",
                             "message": "Saarthi's online assistant is busy. Your phone can answer offline."}}
            return

    if not text.strip():
        text = "Here is what I found." if ctx.blocks else "I could not find an answer to that. Could you say it another way?"
    if ctx.sources and not any(b["type"] == "source_list" for b in ctx.blocks):
        from .blocks import source_list
        ctx.add_block(source_list(ctx.sources))
    for e in fresh():
        yield e
    for piece in _chunks(text.strip()):
        yield {"delta": piece}
    nexts = suggestions(ctx, emergency, talk)
    yield {"suggestions": nexts}

    if (general and not mem and not ctx.trip and model and answers.askable(message)
            and answers.storable(ctx.used, ctx.lat is not None, ctx.blocks)):
        try:
            await answers.store(s, city_id, code, message, text.strip(), ctx.blocks, nexts, ctx.used)
        except Exception as exc:  # noqa: BLE001
            logger.info("chat v2: answer not cached: %s", exc)
            await s.rollback()
    try:
        s.add(ChatTurn(conversation_id=conv, user_id=user_id, role="user", text=message.strip()[:4000]))
        s.add(ChatTurn(conversation_id=conv, user_id=user_id, role="assistant", text=text.strip()[:8000],
                       blocks=ctx.blocks, tools=ctx.used, model=model))
        await s.commit()
        task = asyncio.create_task(refresh_gist(user_id, conv))
        _BACKGROUND.add(task)
        task.add_done_callback(_BACKGROUND.discard)
    except Exception as exc:  # noqa: BLE001 - the answer is already out
        logger.warning("chat v2: turn not saved: %s", exc)
        await s.rollback()
    yield {"done": {"conversation_id": conv, "model": model, "tools": ctx.used,
                    "seconds": round(time.monotonic() - started, 1)}}
