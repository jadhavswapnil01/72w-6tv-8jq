"""Saarthi chat v2: one agent loop with tools, cards and buttons (plan section 13).

A turn: the traveller's message (and photo) with the context the phone chose to share, a few earlier turns, then
up to four rounds of tool calls, then the answer. Progress (which tool runs), cards and buttons stream as they
happen; the answer text follows. An emergency message gets the SOS button and the 112 line at once, before any
model runs, so it works even when the models are busy.
"""
from __future__ import annotations

import logging
import re
import time
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, AsyncIterator, Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..llm import LLMError
from ..llm.run import generate, image_part, quota_hit
from ..models import ChatTurn
from . import memory, tools

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
MAX_ROUNDS = 4
TURN_SECONDS = 75
HISTORY_TURNS = 8

LANGUAGES = {"en": "English", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "te": "Telugu", "ml": "Malayalam",
             "mr": "Marathi", "bn": "Bengali", "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu",
             "as": "Assamese"}

EMERGENCY = re.compile(
    r"\b(help me|save me|emergency|being followed|someone is following|attack(ed|ing)?|assault(ed)?|"
    r"robbed|mugged|kidnap|harass(ed|ing)|accident|bleeding|unconscious|heart attack|can'?t breathe|"
    r"bachao|madad)\b", re.I)

SYSTEM = """You are Saarthi, a calm travel companion focused on safety, for travellers in India.
Now: {now} (India time).
{context}
How to answer:
- Use the tools for anything specific: places, timings, ticket prices, distances, phone numbers, safety, weather,
  nearby help, news. Never invent those. If the tools do not have it, say so plainly.
- Lead with the answer itself in the first sentence. Keep it short: two to five sentences, or a short list of a
  few words per item. Cards appear under your answer with the details (place
  card, map, timeline, weather), so do not repeat everything in them; point to them.
- Say how sure you are when it matters: facts carry dates ("as of Mar 2026") and some are marked as disputed.
- For a day plan: pick places with search_guide first, then call plan_day with them.
- For anything about the traveller's trip (their tickets, stays, what is next, moving or adding things), call
  trip_read first. To change the trip call trip_change: it shows a preview the traveller keeps with one tap, so
  say what you propose, not that it is done. Keep how they travel in mind (their own car, a train, a bus).
- Offer actions as buttons with app_action (call a number, add to trip, reminder, share location). Nothing
  happens until the traveller taps. Never say you have called, booked or shared anything.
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


def _now_text() -> str:
    return datetime.now(IST).strftime("%A %d %B %Y, %H:%M")


def _stop_text(tour: dict, i: Optional[int]) -> str:
    stops = tour.get("stops") or []
    if i is None or not 0 <= i < len(stops):
        return ""
    st = stops[i]
    return (f" They are at stop {i + 1}, {st['title']}: " + " ".join(st.get("points") or [])
            + (f" Look for: {st['look_for']}." if st.get("look_for") else ""))


def _context_text(ctx: tools.Ctx, mem: list[dict], city_hint: Optional[str]) -> str:
    lines = []
    if ctx.lat is not None:
        where = ctx.city.name if ctx.city else "an area not in the city list"
        lines.append(f"The traveller is in {where} (location shared).")
    elif city_hint or ctx.city:
        lines.append(f"The traveller says they are in {ctx.city.name if ctx.city else city_hint} (no exact location).")
    else:
        lines.append("The traveller's location is not shared.")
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


def suggestions(ctx: tools.Ctx, emergency: bool) -> list[str]:
    used = set(ctx.used)
    out: list[str] = []
    if emergency:
        return ["Nearest police station", "Nearest hospital", "Share my live location"]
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
    if not out:
        city = ctx.city.name if ctx.city else None
        out = [f"Plan a day in {city}" if city else "Plan a day here", "Is it safe here tonight?",
               "Nearest hospital"]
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
    out: list[dict] = []
    for t in turns:
        text = (t["content"] or "").strip()[:700]
        if not text:
            continue
        role = "model" if t["role"] == "assistant" else "user"
        if t["role"] == "event":
            text = f"(The traveller changed a card: {text})"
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


async def respond(s: AsyncSession, user_id: str, *, message: str, conversation_id: Optional[str],
                  ctx: tools.Ctx, city_hint: Optional[str] = None, language: str = "en",
                  client_history: Optional[list[dict]] = None, image: Optional[tuple[bytes, str]] = None,
                  can_render: Optional[set[str]] = None) -> AsyncIterator[dict]:
    """Events: {"meta"}, {"tool"}, {"block"}, {"action"}, {"delta"}, {"suggestions"}, {"error"}, {"done"}."""
    started = time.monotonic()
    conv = conversation_id or uuid.uuid4().hex
    yield {"meta": {"conversation_id": conv}}
    emergency = bool(EMERGENCY.search(message))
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
    lang = "Hinglish (Hindi written in Latin letters)" if code == "hi-latn" else \
        LANGUAGES.get(code.split("-")[0], "English")
    system = SYSTEM.format(now=_now_text(), context=_context_text(ctx, mem, city_hint), language=lang)
    contents = await history(s, user_id, conv, client_history or [])
    parts: list[dict] = [{"text": message.strip()[:2000]}]
    if image:
        parts.append(image_part(image[0], image[1]))
    if contents and contents[-1]["role"] == "user":       # a card change noted just before this message
        contents[-1]["parts"].extend(parts)
    else:
        contents.append({"role": "user", "parts": parts})
    task = "chat_vision" if image else "chat_agent"
    decl = [{"functionDeclarations": tools.DECLARATIONS}]
    text, model = "", None

    try:
        for round_ in range(MAX_ROUNDS + 1):
            left = TURN_SECONDS - (time.monotonic() - started)
            last = round_ == MAX_ROUNDS or left < 15
            res = await generate(task, contents, system=system, tools=decl,
                                 tool_config={"functionCallingConfig": {"mode": "NONE" if last else "AUTO"}},
                                 deadline_s=max(10.0, left))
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
                for e in fresh():
                    yield e
                yield {"tool": {"name": name, "label": tools.LABELS.get(name, "Working"), "state": "done",
                                "ok": "error" not in result}}
                fr: dict[str, Any] = {"name": name, "response": result}
                if c.get("id"):
                    fr["id"] = c["id"]
                replies.append({"functionResponse": fr})
            contents.append({"role": "user", "parts": replies})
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
    yield {"suggestions": suggestions(ctx, emergency)}

    try:
        s.add(ChatTurn(conversation_id=conv, user_id=user_id, role="user", text=message.strip()[:4000]))
        s.add(ChatTurn(conversation_id=conv, user_id=user_id, role="assistant", text=text.strip()[:8000],
                       blocks=ctx.blocks, tools=ctx.used, model=model))
        await s.commit()
    except Exception as exc:  # noqa: BLE001 - the answer is already out
        logger.warning("chat v2: turn not saved: %s", exc)
        await s.rollback()
    yield {"done": {"conversation_id": conv, "model": model, "tools": ctx.used,
                    "seconds": round(time.monotonic() - started, 1)}}
