"""Reading a trip out of what the traveller shares: train, bus and flight tickets (PDF or screenshot), hotel
bookings, itinerary photos and handwritten notes, pasted messages and plans, and voice notes, all in one go so one
input can fill in another ("the 9 pm train" in a note is the ticket's Nilgiri Express).

An import runs in the background (it can take a minute) and its result waits in Redis for the phone: the plan as it
would become, one change per item for the preview, questions where the inputs disagree, and suggestions.
"""
from __future__ import annotations

import asyncio
import io
import logging
import secrets
import time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Literal, Optional

from pydantic import BaseModel, Field

from ..common import cache
from .plan import MODES, Item, Plan, Spot, brief

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
JOB_TTL = 24 * 3600      # the result waits a day for a traveller who left the screen

IMAGE = ("image/jpeg", "image/png", "image/webp", "image/heic", "image/heif")
AUDIO = ("audio/wav", "audio/x-wav", "audio/mp3", "audio/mpeg", "audio/aac", "audio/ogg", "audio/flac",
         "audio/aiff", "audio/webm", "audio/mp4", "audio/m4a", "audio/x-m4a")
PDF = ("application/pdf",)
MAX_FILE = 8 * 1024 * 1024
MAX_TOTAL = 18 * 1024 * 1024
MAX_INPUTS = 10


@dataclass
class Input:
    kind: str                 # text | image | pdf | audio | video (a YouTube url in text)
    data: bytes = b""
    mime: str = ""
    name: str = ""
    text: str = ""


# ------------------------------------------------------------------------------------------ what the model gives

class XSpot(BaseModel):
    name: str = Field(..., max_length=160)
    city: Optional[str] = Field(None, max_length=80)
    code: Optional[str] = Field(None, max_length=12)
    address: Optional[str] = Field(None, max_length=240)


class XItem(BaseModel):
    kind: Literal["travel", "stay", "visit"]
    mode: Optional[str] = Field(None, description=", ".join(MODES))
    origin: Optional[XSpot] = Field(None, description="travel: where it leaves from")
    to: Optional[XSpot] = Field(None, description="travel: where it arrives")
    place: Optional[XSpot] = Field(None, description="stay or visit: the hotel or the place")
    start: Optional[str] = Field(None, description="YYYY-MM-DD or YYYY-MM-DDTHH:MM local: departure, check-in, visit")
    end: Optional[str] = Field(None, description="arrival, check-out, end of the visit")
    carrier: Optional[str] = Field(None, description="train name, airline, bus operator, hotel chain")
    number: Optional[str] = Field(None, description="train number, flight number, bus service number")
    seat: Optional[str] = Field(None, description="class and coach/berth/seat, e.g. '3A · B2 34, 35'")
    ref: Optional[str] = Field(None, description="PNR or booking id as printed")
    status: Optional[str] = Field(None, description="confirmed, waitlist, rac, cancelled, tentative")
    notes: Optional[str] = Field(None, max_length=200, description="only what matters later: platform, pickup")
    booked: bool = Field(False, description="a ticket or booking confirmation backs it")
    input: int = Field(1, description="the number of the input it mostly comes from")


class XQuestion(BaseModel):
    text: str = Field(..., max_length=160)
    options: list[str] = Field(default_factory=list, max_length=4)


class Extracted(BaseModel):
    title: Optional[str] = Field(None, max_length=60, description="a short trip name, e.g. 'Nilgiris and Bengaluru'")
    items: list[XItem] = Field(default_factory=list, max_length=80)
    questions: list[XQuestion] = Field(default_factory=list, max_length=4)
    no_trip: list[int] = Field(default_factory=list, description="inputs with nothing about a trip")


SYSTEM = """You read the travel documents and plans an Indian traveller shares and turn them into one trip plan.
Today is {today}. The inputs are numbered; read them all together and output each journey leg, stay and visit once,
combining details from every input that mentions it.

Kinds:
- travel: a journey between places, with mode = flight, train, bus, cab, own_car, own_bike, rental, auto, metro,
  ferry, walk or other. "Our car", "driving", "road trip" = own_car; a scooter or motorbike they ride = own_bike;
  self-drive rental (Zoomcar, Royal Brothers) = rental; taxi, Ola, Uber, pre-booked cab = cab; the Nilgiri Mountain
  Railway (toy train) is a train. A plan that says "drive to Ooty, then to Coonoor" is two own_car legs.
- stay: a hotel, homestay, hostel, relative's house; start = check-in, end = check-out.
- visit: a place they plan to see or do; one item per place, with the day it is planned for.
- A shared video, reel or link (travel vlogs, "10 places in Ooty"): each real place it shows or names becomes a
  visit with its city, no date unless the traveller gives one; skip shops and hotels it only advertises.

Reading tickets:
- IRCTC train e-ticket: PNR (10 digits), train number (5 digits) and name, From and To stations with codes in
  brackets (put the code in `code`), boarding station if different (use it as the origin), departure and arrival
  date and time, class (SL, 3A, 2A, 1A, CC, EC, 2S, 3E), coach and berth, booking status CNF = confirmed, RAC = rac,
  WL / GNWL / PQWL / RLWL / TQWL = waitlist (keep the number in seat, e.g. "3A · WL 12"), CAN = cancelled.
- Bus ticket (KSRTC, TNSTC, SETC, redBus, private operators): operator in carrier, service or bus number, boarding
  point and time as the origin, dropping point as `to`, seat numbers.
- Flight ticket or boarding pass: airline in carrier, flight number like "6E 512", airports with IATA codes, local
  departure and arrival times, PNR.
- Hotel booking: hotel name and address, check-in and check-out dates and times, booking id in ref.
- An overnight journey arrives the next day: when only times are printed and the arrival time is earlier than the
  departure time, the arrival is on the next day.

Dates and times: YYYY-MM-DD, or YYYY-MM-DDTHH:MM in 24-hour local time as printed. Work out relative days ("Day 2",
"Friday", "next morning") from the trip's own dates and today's date. Leave a field empty rather than guess.
Places: names as printed, with the city they are in. Do not invent places, times or bookings. Ask a question (at
most 4, each with up to 4 short options) only when inputs disagree or something essential is missing.

The traveller's plan so far (do not repeat an item unless an input adds to it or corrects it):
{current}"""


def _parts(inputs: list[Input]) -> tuple[list[dict], bool]:
    from ..llm.run import image_part, text_part

    parts: list[dict] = []
    media = False
    for i, x in enumerate(inputs, 1):
        label = {"text": "text", "image": "image", "pdf": "PDF document", "audio": "voice note",
                 "video": "shared video"}[x.kind]
        parts.append(text_part(f"\n--- Input {i}: {label}{f' ({x.name})' if x.name else ''} ---"))
        if x.kind == "video":
            from ..llm.run import video_url_part
            media = True
            parts.append(video_url_part(x.text, fps=0.5))
            continue
        if x.kind == "text":
            parts.append(text_part(x.text[:15000]))
            continue
        media = True
        parts.append(image_part(x.data, x.mime))      # inline data: images, PDFs and audio alike
        if x.kind == "pdf":
            words = _pdf_text(x.data)
            if words:
                parts.append(text_part(f"(The text layer of input {i}, to check names and numbers against:)\n"
                                       f"{words[:8000]}"))
    return parts, media


def _pdf_text(data: bytes) -> str:
    try:
        from PyPDF2 import PdfReader
        reader = PdfReader(io.BytesIO(data))
        return "\n".join((p.extract_text() or "") for p in reader.pages[:6]).strip()
    except Exception:  # noqa: BLE001 - scanned PDFs have no text layer; the model reads the pages
        return ""


def _source(x: Optional[Input], booked: bool) -> str:
    if x is None:
        return "text"
    if booked and x.kind in ("pdf", "image"):
        return "ticket"
    return {"image": "photo", "pdf": "ticket", "audio": "voice"}.get(x.kind, "text")


def _spot(x: Optional[XSpot]) -> Optional[Spot]:
    if x is None or not x.name.strip():
        return None
    return Spot(name=x.name.strip(), city=(x.city or None), code=(x.code or "").upper() or None,
                address=x.address or None)


def to_items(ex: Extracted, inputs: list[Input]) -> list[Item]:
    out = []
    for x in ex.items:
        try:
            it = Item(kind=x.kind, mode=x.mode if x.kind == "travel" else None, origin=_spot(x.origin),
                      to=_spot(x.to), place=_spot(x.place), start=x.start, end=x.end, carrier=x.carrier,
                      number=x.number, seat=x.seat, ref=x.ref, status=(x.status or "").lower() or None,
                      notes=x.notes, locked=x.booked,
                      source=_source(inputs[x.input - 1] if 0 < x.input <= len(inputs) else None, x.booked))
        except Exception as exc:  # noqa: BLE001 - one unreadable item does not lose the rest
            logger.info("trip import item skipped: %s", exc)
            continue
        if it.kind == "travel" and not (it.to or it.origin):
            continue
        if it.kind != "travel" and it.place is None:
            continue
        if it.kind != "travel":
            it.origin, it.to = None, None
        else:
            it.place = None
        out.append(it)
    return out


FALLBACK_NOTE = """

Some inputs below were turned into text on the server because no model could read the files themselves: photos
and PDFs by OCR, voice notes by speech-to-text. Expect misspelt words and broken lines: correct obvious mistakes in
place, station and hotel names, but keep PNRs, train and flight numbers, dates and times exactly as written."""


async def as_text(inputs: list[Input], note=None) -> list[dict]:
    """Every input as text: what a text-only model can read when no model can take the files."""
    from ..common import ocr, stt
    from ..llm.run import text_part

    parts: list[dict] = []
    for i, x in enumerate(inputs, 1):
        name = f" ({x.name})" if x.name else ""
        if x.kind == "text":
            parts.append(text_part(f"\n--- Input {i}: text{name} ---\n{x.text[:15000]}"))
            continue
        if x.kind == "video":
            parts.append(text_part(f"\n--- Input {i}: a shared video link{name}, which could not be watched now: "
                                   f"{x.text[:300]} ---"))
            continue
        if x.kind == "audio":
            if note:
                await note("Listening to your voice note")
            words, how = await stt.transcribe(x.data), "voice note, transcribed"
        elif x.kind == "pdf":
            if note:
                await note("Reading the text in your PDF")
            words, how = await ocr.pdf_text(x.data), "PDF document, text read by OCR"
        else:
            if note:
                await note("Reading the text in your photo")
            words, how = await ocr.image_text(x.data), "photo, text read by OCR"
        parts.append(text_part(f"\n--- Input {i}: {how}{name} ---\n"
                               f"{words.strip() or '(nothing could be read from this input)'}"))
    return parts


async def read(inputs: list[Input], base: Plan, note=None) -> tuple[Extracted, list[Item]]:
    """Reads the inputs with a model that takes the files as they are; when none can (quota, an outage, a file it
    refuses), the files become text on the server (OCR, speech-to-text) and a text model reads that instead."""
    from ..llm import LLMError, run_json

    parts, media = _parts(inputs)
    today = datetime.now(IST).strftime("%A %d %B %Y")
    system = SYSTEM.format(today=today, current=brief(base))
    if not media:
        res = await run_json("trip_import_text", parts, Extracted, system=system, priority="interactive")
        return res.data, to_items(res.data, inputs)
    try:
        res = await run_json("trip_import", parts, Extracted, system=system, priority="interactive")
        return res.data, to_items(res.data, inputs)
    except LLMError as exc:
        logger.info("trip import: files not read by a model (%s); reading them on the server", exc)
    text = await as_text(inputs, note)
    if note:
        await note("Putting your trip together")
    res = await run_json("trip_import_text", text, Extracted, system=system + FALLBACK_NOTE, priority="interactive")
    return res.data, to_items(res.data, inputs)


# ------------------------------------------------------------------------------------------------------ jobs

def _key(job: str) -> str:
    return f"intel:tripjob:{job}"


async def job_get(job: str, uid: str) -> Optional[dict]:
    j = await cache.get_json(_key(job))
    return j if j and j.get("uid") == uid else None


async def _put(job: str, data: dict) -> None:
    await cache.set_json(_key(job), data, JOB_TTL)


def _shown(inputs: list[Input]) -> list[dict]:
    """What the screen lists while it works (names and kinds, never the files)."""
    return [{"kind": i.kind, "name": (i.name or "")[:80], "text": (i.text or "")[:120] if i.kind == "text" else ""}
            for i in inputs]


async def start(uid: str, inputs: list[Input], base: Plan) -> str:
    """Starts reading [inputs] against the traveller's plan; poll job_get for the result."""
    from ..common import jobs
    job = secrets.token_urlsafe(9)
    await _put(job, {"uid": uid, "status": "running", "step": "reading", "started": time.time(),
                     "inputs": _shown(inputs)})
    await jobs.remember("trip_import", uid, job, JOB_TTL)
    task = asyncio.create_task(_run(job, uid, inputs, base))
    _RUNNING.add(task)
    task.add_done_callback(_RUNNING.discard)
    return job


_RUNNING: set[asyncio.Task] = set()


async def _run(job: str, uid: str, inputs: list[Input], base: Plan) -> None:
    from .. import db
    from ..llm import LLMError
    from . import advice, places
    from .plan import dump, merge

    state = {"uid": uid, "status": "running", "step": "reading", "started": time.time(), "inputs": _shown(inputs)}
    try:
        async def note(detail: str) -> None:
            await _put(job, {**state, "detail": detail})

        try:
            ex, items = await read(inputs, base, note)
        except LLMError as exc:
            logger.info("trip import: %s", exc)
            await _put(job, {**state, "status": "failed",
                             "error": "Saarthi could not read these right now. Try again in a minute."})
            return
        if not items:
            await _put(job, {**state, "status": "done", "result": {
                "plan": dump(base), "changes": [], "questions": [q.model_dump() for q in ex.questions],
                "suggestions": [], "missing": [], "nothing": True}})
            return
        await _put(job, {**state, "step": "placing", "found": len(items)})
        async with db.session() as s:
            missing = await places.resolve_plan(s, items)
            plan, changes = merge(base, items)
            if ex.title and not plan.title:
                plan.title = ex.title
            await _put(job, {**state, "step": "checking", "found": len(items)})
            adv = await advice.advise(s, plan)
        await _put(job, {**state, "status": "done", "result": {
            "plan": dump(plan), "base_rev": base.rev, "changes": changes,
            "questions": [q.model_dump() for q in ex.questions], "suggestions": adv["suggestions"],
            "missing": missing, "unread": ex.no_trip}})
    except Exception as exc:  # noqa: BLE001 - the phone hears that it failed instead of waiting
        logger.exception("trip import failed: %s", exc)
        await _put(job, {**state, "status": "failed", "error": "Something went wrong while reading these."})
    finally:
        await _tell(job, uid)


async def _tell(job: str, uid: str) -> None:
    """A notification for a traveller who left the screen: what came out, and a tap back to it."""
    from ..common import jobs
    j = await cache.get_json(_key(job)) or {}
    route = f"/trip/import?job={job}"
    if j.get("status") == "done":
        r = j.get("result") or {}
        n = len(r.get("changes") or [])
        if r.get("nothing") or not n:
            title, body = "Nothing to add from those", "Saarthi read them but found no trip details. Tap to see."
        else:
            q = len(r.get("questions") or [])
            title = "Your trip is read"
            body = f"{n} {'change' if n == 1 else 'changes'} ready to review" + \
                (f", {q} {'question' if q == 1 else 'questions'} for you" if q else "") + ". Tap to see them."
        await jobs.finished(uid, "trip_import", job, title=title, body=body, route=route)
    elif j.get("status") == "failed":
        await jobs.finished(uid, "trip_import", job, title="Could not read your trip",
                            body=(j.get("error") or "Something went wrong.") + " Tap to try again.",
                            route=route, ok=False)
