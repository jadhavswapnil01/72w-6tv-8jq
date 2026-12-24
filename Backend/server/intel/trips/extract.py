"""Reading a trip out of what the traveller shares: train, bus and flight tickets (PDF or screenshot), hotel
bookings, itinerary photos and handwritten notes, pasted messages and plans, and voice notes, all in one go so one
input can fill in another ("the 9 pm train" in a note is the ticket's Nilgiri Express).

An import runs in the background (it can take a minute) and its result waits for the phone (common/kept.py): the plan as
it would become, one change per item for the preview, questions where the inputs disagree, and suggestions. What it is read
from waits there too, encrypted, until it is read: when the server is restarted in between, the reading starts again.
"""
from __future__ import annotations

import asyncio
import io
import json
import re
import logging
import secrets
import time
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta, timezone
from typing import Literal, Optional

from pydantic import BaseModel, Field

from ..common import kept
from .plan import MODES, Item, Plan, Spot, brief

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
KIND = "import"
JOB_TTL = 24 * 3600      # the result waits a day for a traveller who left the screen
LEASE_S = 90             # who gave no sign of life for so long does not read any more (the server was restarted)
TRIES = 3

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
    price: Optional[float] = Field(None, description="rupees in all, as the ticket or booking says")
    input: int = Field(1, description="the number of the input it mostly comes from")


class XQuestion(BaseModel):
    text: str = Field(..., max_length=160)
    kind: str = Field("choice", description="choice: tap one of the options; yes_no: a plain yes or no; "
                                            "text: a longer answer the traveller types, or sends as a photo, "
                                            "file or voice note (no options)")
    options: list[str] = Field(default_factory=list, max_length=6, description="2 to 5 short likely answers")
    hint: Optional[str] = Field(None, max_length=80, description="text questions: what to type or send")


class Extracted(BaseModel):
    title: Optional[str] = Field(None, max_length=60, description="a short trip name, e.g. 'Nilgiris and Bengaluru'")
    items: list[XItem] = Field(default_factory=list, max_length=80)
    questions: list[XQuestion] = Field(default_factory=list, max_length=4)
    no_trip: list[int] = Field(default_factory=list, description="inputs with nothing about a trip")
    context: Optional[str] = Field(None, max_length=700, description=(
        "notes for whoever reads the next part of this same material: the trip's dates and what 'Day 1' is, who is "
        "travelling, where each night is spent, what 'here' and 'the hotel' refer to, anything referred to but not "
        "yet pinned down. Facts only, no instructions."))


SYSTEM = """You read the travel documents and plans an Indian traveller shares and turn them into one trip plan.
Today is {today}. The inputs are numbered; read them all together and output each journey leg, stay and visit once,
combining details from every input that mentions it. Cover everything: every day, leg, stay and place that is
mentioned, however many there are; never summarise, merge days or stop early. Plans for later days count as much as
today's. {where}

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
- price: what was paid in all for this ticket or booking (total fare for every traveller, with fees and taxes), in
  rupees, only when it is printed on a ticket, bill or confirmation. Another currency, "from" prices and prices in a
  plan or a video: leave it empty. One total for two journeys on one ticket: only on the first.
- An overnight journey arrives the next day: when only times are printed and the arrival time is earlier than the
  departure time, the arrival is on the next day.

Dates and times: YYYY-MM-DD, or YYYY-MM-DDTHH:MM in 24-hour local time as printed. Work out relative days ("Day 2",
"Friday", "next morning") from the trip's own dates and today's date. Leave a field empty rather than guess.
Places: names as printed, with the city they are in. Do not invent places, times or bookings.
Work out what you can from the inputs together (a day's order from the way it is told, a mode from "we drive", a
stay from "back to the hotel"). Ask a question (at most 5) only when inputs disagree, or something that changes the
plan is unclear or never mentioned. Prefer the quickest answer: kind "yes_no" for a plain yes or no, kind "choice"
with 2 to 5 likely options when the answer is predictable, and kind "text" (no options) only when it needs a longer
answer such as a booking, an address or a day's detail; add a hint saying what can be typed or sent.

The traveller's plan so far (do not repeat an item unless an input adds to it or corrects it):
{current}"""


# A unit is one input, or one piece of a long text: (number of the input, the input, the piece of text or None).
Unit = tuple[int, Input, Optional[str]]
PART_TEXT = 6500      # characters of text one reading takes
PART_MEDIA = 3        # files one reading takes 
PIECE = 5500          # the longest piece a long text is cut into


def _pieces(text: str) -> list[str]:
    """A long text cut at blank lines (then line ends), so a day's plan is not cut in half when it can be avoided."""
    if len(text) <= PIECE:
        return [text]
    out: list[str] = []
    cur = ""
    for para in re.split(r"\n\s*\n", text):
        for line in ([para] if len(para) <= PIECE else re.split(r"(?<=\n)", para)):
            while len(line) > PIECE:
                if cur:
                    out.append(cur)
                    cur = ""
                out.append(line[:PIECE])
                line = line[PIECE:]
            if len(cur) + len(line) + 2 > PIECE and cur:
                out.append(cur)
                cur = ""
            cur = f"{cur}\n\n{line}" if cur else line
    if cur:
        out.append(cur)
    return [o.strip() for o in out if o.strip()]


def units_of(inputs: list[Input]) -> list[Unit]:
    out: list[Unit] = []
    for i, x in enumerate(inputs, 1):
        if x.kind == "text":
            out.extend((i, x, piece) for piece in _pieces(x.text[:60000]))
        else:
            out.append((i, x, None))
    return out


def batches_of(units: list[Unit]) -> list[list[Unit]]:
    """Units grouped into readings that fit one model call. Small shares stay in one reading, so one input fills in
    another; big ones are read in parts, each part given what the earlier ones found."""
    out: list[list[Unit]] = []
    cur: list[Unit] = []
    chars = media = 0
    for u in units:
        c = len(u[2] or "") if u[2] is not None else 0
        m = 0 if u[1].kind == "text" else 1
        if cur and (chars + c > PART_TEXT or media + m > PART_MEDIA):
            out.append(cur)
            cur, chars, media = [], 0, 0
        cur.append(u)
        chars += c
        media += m
    if cur:
        out.append(cur)
    return out


def _label(x: Input) -> str:
    return {"text": "text", "image": "image", "pdf": "PDF document", "audio": "voice note",
            "video": "shared video"}[x.kind]


def _parts(units: list[Unit]) -> tuple[list[dict], bool]:
    from ..llm.run import image_part, text_part

    parts: list[dict] = []
    media = False
    seen: dict[int, int] = {}
    for i, x, piece in units:
        seen[i] = seen.get(i, 0) + 1
        more = f", part {seen[i]}" if piece is not None and (seen[i] > 1 or len(x.text) > PIECE) else ""
        parts.append(text_part(f"\n--- Input {i}: {_label(x)}{f' ({x.name})' if x.name else ''}{more} ---"))
        if x.kind == "video":
            from ..llm.run import video_url_part
            media = True
            parts.append(video_url_part(x.text, fps=0.5))
            continue
        if x.kind == "text":
            parts.append(text_part(piece or ""))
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


def _here_spot(x: Optional[XSpot], here: Optional[dict]) -> Optional[XSpot]:
    """\"My location\" and its kin are the phone's position."""
    from .gaps import is_here
    if x is not None and is_here(x.name):
        if here:
            return XSpot(name=here["label"], city=here.get("city"), address=None)
        return XSpot(name="My location")
    return x


def _paise(rupees: Optional[float]) -> Optional[int]:
    return round(rupees * 100) if rupees and 1 <= rupees <= 10**7 else None


def to_items(ex: Extracted, inputs: list[Input], here: Optional[dict] = None) -> list[Item]:
    out = []
    for x in ex.items:
        try:
            it = Item(kind=x.kind, mode=x.mode if x.kind == "travel" else None,
                      origin=_spot(_here_spot(x.origin, here)), to=_spot(_here_spot(x.to, here)),
                      place=_spot(_here_spot(x.place, here)), start=x.start, end=x.end, carrier=x.carrier,
                      number=x.number, seat=x.seat, ref=x.ref, status=(x.status or "").lower() or None,
                      notes=x.notes, locked=x.booked, price=_paise(x.price) if x.booked else None,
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


REFINE_NOTE = """

The traveller is now answering questions about the draft plan above (the answers are the input). Give only the items
the answers add or change, each with every detail the answers settle (the time, the mode, the stay, the order of a
day's visits as separate timed items), and nothing else. Do not ask the same question again."""


async def as_text(units: list[Unit], note=None, hints: Optional[str] = None) -> list[dict]:
    """Every input as text: what a text-only model can read when no model can take the files."""
    from ..common import ocr, stt
    from ..llm.run import text_part

    parts: list[dict] = []
    for i, x, piece in units:
        name = f" ({x.name})" if x.name else ""
        if x.kind == "text":
            parts.append(text_part(f"\n--- Input {i}: text{name} ---\n{piece or ''}"))
            continue
        if x.kind == "video":
            parts.append(text_part(f"\n--- Input {i}: a shared video link{name}, which could not be watched now: "
                                   f"{x.text[:300]} ---"))
            continue
        if x.kind == "audio":
            if note:
                await note("Listening to your voice note")
            words, how = await stt.transcribe(x.data, hotwords=hints), "voice note, transcribed"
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


def _where(here: Optional[dict]) -> str:
    if not here:
        return ""
    return (f"The traveller is at {here['label']} right now (about {here['lat']:.4f}, {here['lng']:.4f}). "
            "\"Here\", \"where I am\", \"where I'm staying\" and \"my place\" mean this place: use the name "
            "\"My location\" for it as an origin, a destination or a stay.")


def _hints(base: Plan, here: Optional[dict]) -> str:
    """Place names from the plan so far, for the speech reader to spell as meant."""
    names: list[str] = []
    for it in base.items[:60]:
        for sp in (it.place, it.origin, it.to):
            if sp and sp.name and sp.name not in names:
                names.append(sp.name)
            if sp and sp.city and sp.city not in names:
                names.append(sp.city)
    if here and here.get("city"):
        names.append(here["city"])
    return ", ".join(names)[:400]


def _carry(n: int, total: int, notes: list[str], found: list[Item]) -> str:
    if n == 1:
        return ""
    lines = [f"\n\nThis is part {n} of {total} of the same shared material, read in order. What the earlier parts "
             "gave is below, as context: do not repeat those items, but add what this part says about them (a time, "
             "a seat, a stay) by giving the item again with the new detail, and use the notes to date and place "
             "what this part says."]
    if notes:
        lines.append("Notes from the earlier parts: " + " | ".join(notes[-3:])[:1400])
    if found:
        lines.append("Found so far:\n" + brief(Plan(items=found[-60:]), limit=60))
    return "\n".join(lines)


async def _read_part(batch: list[Unit], system: str, carry: str, note=None, hints: Optional[str] = None) -> Extracted:
    """One reading: a model that takes the files as they are, else the files as text on the server."""
    from ..llm import LLMError, run_json
    from ..llm.run import text_part

    parts, media = _parts(batch)
    if carry:
        parts.append(text_part(carry))
    if not media:
        return (await run_json("trip_import_text", parts, Extracted, system=system, priority="interactive")).data
    try:
        return (await run_json("trip_import", parts, Extracted, system=system, priority="interactive")).data
    except LLMError as exc:
        logger.info("trip import: files not read by a model (%s); reading them on the server", exc)
    text = await as_text(batch, note, hints)
    if carry:
        text.append(text_part(carry))
    if note:
        await note("Putting your trip together")
    return (await run_json("trip_import_text", text, Extracted, system=system + FALLBACK_NOTE,
                           priority="interactive")).data


async def read(inputs: list[Input], base: Plan, note=None, here: Optional[dict] = None,
               refine: bool = False) -> tuple[Extracted, list[Item]]:
    """Reads everything shared, in as many parts as it takes, each part told what the earlier ones found. Small
    shares are one reading (so one input fills in another); long texts and many files are read in parts."""
    from .plan import merge
    today = datetime.now(IST).strftime("%A %d %B %Y")
    system = SYSTEM.format(today=today, current=brief(base), where=_where(here))
    if refine:
        system += REFINE_NOTE
    units = units_of(inputs)
    batches = batches_of(units)
    hints = _hints(base, here)
    found: list[Item] = []
    notes: list[str] = []
    questions: list[XQuestion] = []
    votes: dict[int, list[bool]] = {}
    title: Optional[str] = None
    for n, batch in enumerate(batches, 1):
        if note and len(batches) > 1:
            await note(f"Reading part {n} of {len(batches)}")
        ex = await _read_part(batch, system, _carry(n, len(batches), notes, found), note, hints)
        part_items = to_items(ex, inputs, here)
        found.extend(part_items)
        logger.info("trip import: part %d/%d, %d inputs, %d items, %d questions", n, len(batches), len(batch),
                    len(part_items), len(ex.questions))
        if ex.context:
            notes.append(ex.context)
        title = title or ex.title
        for q in ex.questions:
            if all(q.text.strip().lower() != o.text.strip().lower() for o in questions):
                questions.append(q)
        for i in {u[0] for u in batch}:
            votes.setdefault(i, []).append(i in ex.no_trip)
    items = merge(Plan(), found)[0].items if len(batches) > 1 else found
    out = Extracted(title=title, items=[], questions=questions[:6],
                    no_trip=[i for i, v in votes.items() if v and all(v)])
    return out, items


# ------------------------------------------------------------------------------------------------------ jobs

async def job_get(job: str, uid: str) -> Optional[dict]:
    it = await kept.get(job)
    return it.data if it is not None and it.kind == KIND and it.data["uid"] == uid else None


async def latest(uid: str) -> Optional[tuple[str, dict]]:
    """Their most recent import, for a phone that lost track of it."""
    return next(((it.id, it.data) for it in await kept.of(uid, KIND, limit=1)), None)


async def _put(job: str, data: dict) -> None:
    await kept.change(job, data["status"], data, due=time.time() + LEASE_S if data["status"] == "running" else None)


def _pack(inputs: list[Input], base: Plan, here: Optional[dict], prior: Optional[dict]) -> bytes:
    """All that a reading starts from, in one piece: a line of JSON, then the files one after the other."""
    head = {"inputs": [{**asdict(i), "data": len(i.data)} for i in inputs], "base": base.model_dump(mode="json"), "here": here, "prior": prior}
    return b"\n".join([json.dumps(head, ensure_ascii=False, default=str).encode(), b"".join(i.data for i in inputs)])


def _unpack(packed: bytes) -> tuple[list[Input], Plan, Optional[dict], Optional[dict]]:
    head, _, files = packed.partition(b"\n")
    said, inputs, at_ = json.loads(head), [], 0
    for i in said["inputs"]:
        inputs.append(Input(**{**i, "data": files[at_:at_ + i["data"]]}))
        at_ += i["data"]
    return inputs, Plan.model_validate(said["base"]), said["here"], said["prior"]


def _shown(inputs: list[Input]) -> list[dict]:
    """What the screen lists while it works (names and kinds, never the files)."""
    return [{"kind": i.kind, "name": (i.name or "")[:80], "text": (i.text or "")[:120] if i.kind == "text" else ""}
            for i in inputs]


async def start(uid: str, inputs: list[Input], base: Plan, here: Optional[dict] = None,
                prior: Optional[dict] = None) -> str:
    """Starts reading [inputs] against the traveller's plan; poll job_get for the result. [prior] is the finished job
    these inputs answer (its items and questions are carried on), [here] where the traveller is."""
    job = secrets.token_urlsafe(9)
    first = {"uid": uid, "status": "running", "step": "reading", "started": time.time(), "inputs": _shown(inputs)}
    await kept.put(job, KIND, "running", first, keep_s=JOB_TTL, due=time.time() + LEASE_S,
                   files=await asyncio.to_thread(_pack, inputs, base, here, prior))
    _go(job, uid, inputs, base, here, prior)
    return job


_RUNNING: dict[str, asyncio.Task] = {}


def _go(job: str, *about: object) -> None:
    task = _RUNNING[job] = asyncio.create_task(_run(job, *about))
    task.add_done_callback(lambda _: _RUNNING.pop(job, None))


async def carry_on() -> int:
    """Imports nobody reads any more are read again, from the start; after the third time they are given up. How many it took up."""
    n = 0
    for it in await kept.take(KIND, "running", LEASE_S):
        if it.id in _RUNNING:                       # only its sign of life got lost
            continue
        uid = it.data["uid"]
        if it.tries > TRIES or not it.files:
            failed = {**it.data, "status": "failed", "error": "Saarthi was interrupted while reading these."}
            await _put(it.id, failed)
            await _tell(it.id, uid, failed)
            continue
        logger.info("trip import: %s goes on, attempt %d", it.id, it.tries)
        _go(it.id, uid, *await asyncio.to_thread(_unpack, it.files))
        n += 1
    return n


_watch: Optional[asyncio.Task] = None


def watch() -> None:
    """From the API's lifespan: looks twice a minute whether an import was left behind."""
    global _watch

    async def loop() -> None:
        while True:
            await asyncio.sleep(30)
            try:
                await carry_on()
            except Exception as exc:  # noqa: BLE001
                logger.info("trip imports: %r", exc)

    if _watch is None or _watch.done():
        _watch = asyncio.create_task(loop())


async def _alive(job: str) -> None:
    while True:
        await asyncio.sleep(LEASE_S / 3)
        try:
            await kept.alive(job, "running", LEASE_S)
        except Exception as exc:  # noqa: BLE001
            logger.info("trip import: no sign of life: %r", exc)


def _asked(ex_questions: list[XQuestion], gaps: list[dict], first: int = 1) -> list[dict]:
    """The questions for the screen: the model's own, then the gaps the plan still has."""
    out = []
    for n, q in enumerate(ex_questions, first):
        out.append({"id": f"q{n}", "text": q.text, "kind": q.kind, "options": q.options or [], "hint": q.hint})
    return out + gaps


async def _run(job: str, uid: str, inputs: list[Input], base: Plan, here: Optional[dict] = None,
               prior: Optional[dict] = None) -> None:
    """Reads and places them, with its flow recorded: which part was read as what."""
    from .. import trace
    async with trace.flow(trace.who(uid), "import", {"inputs": _shown(inputs), "text": [x.text for x in inputs if x.text][:4]}) as f:
        beat = asyncio.create_task(_alive(job))
        try:
            j = await _read_trip(job, uid, inputs, base, here, prior, f.id)
            await _put(job, j)
        finally:
            beat.cancel()
        r = j.get("result") or {}
        f.out({"text": {k: r.get(k) for k in ("changes", "questions", "missing", "unread")}, "status": j["status"], "error": j.get("error")})
    await _tell(job, uid, j)


async def _read_trip(job: str, uid: str, inputs: list[Input], base: Plan, here: Optional[dict], prior: Optional[dict], flow_id: str) -> dict:
    """What came out; on the way the phone sees how far it is."""
    from .. import db
    from ..llm import LLMError
    from . import advice, places
    from .plan import dump, merge

    state = {"uid": uid, "status": "running", "step": "reading", "started": time.time(), "inputs": _shown(inputs), "flow_id": flow_id}
    try:
        async def note(detail: str) -> None:
            await _put(job, {**state, "detail": detail})

        before = [Item.model_validate(x) for x in (prior or {}).get("items", [])]
        try:
            ex, items = await read(inputs, Plan(items=before) if prior else base, note, here, refine=bool(prior))
        except LLMError as exc:
            logger.info("trip import: %s", exc)
            return {**state, "status": "failed", "error": "Saarthi could not read these right now. Try again in a minute."}
        everything = merge(Plan(), before + items)[0].items if prior else items
        tz_today = datetime.now(IST).date()
        asked = list((prior or {}).get("asked", []))
        if not everything:
            return {**state, "status": "done", "result": {
                "plan": dump(base), "changes": [], "suggestions": [], "missing": [], "nothing": True,
                "questions": _asked(ex.questions, [])}}
        await _put(job, {**state, "step": "placing", "found": len(everything)})
        async with db.session() as s:
            missing = await places.resolve_plan(s, everything)
            plan, changes = merge(base, everything)
            if ex.title and not plan.title:
                plan.title = ex.title
            await _put(job, {**state, "step": "checking", "found": len(everything)})
            adv = await advice.advise(s, plan)
        from .gaps import questions_for
        gaps = questions_for(plan, here, tz_today, tuple(asked))
        questions = _asked([] if prior else ex.questions, gaps)
        asked += [g["id"] for g in gaps]
        logger.info("trip import: %d items, %d changes, %d questions (%d model, %d gaps)", len(everything),
                    len(changes), len(questions), len(questions) - len(gaps), len(gaps))
        return {**state, "status": "done", "items": [i.model_dump() for i in everything], "asked": asked,
                "result": {"plan": dump(plan), "base_rev": base.rev, "changes": changes, "questions": questions,
                           "suggestions": adv["suggestions"], "missing": missing, "unread": ex.no_trip,
                           "here": here and {"name": here["label"]}}}
    except Exception as exc:  # noqa: BLE001 - the phone hears that it failed instead of waiting
        logger.exception("trip import failed: %s", exc)
        return {**state, "status": "failed", "error": "Something went wrong while reading these."}


async def _tell(job: str, uid: str, j: dict) -> None:
    """A notification for a traveller who left the screen: what came out, and a tap back to it."""
    from ..common import jobs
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
