"""Trip import when no model can read the files: OCR and speech-to-text on the server, then a text model
(server/intel/trips/extract.py read / as_text).

    docker exec -w /app dtid_backend python -m pytest test/test_trip_fallback.py -q
"""
import asyncio

from server.intel import llm
from server.intel.common import ocr, stt
from server.intel.llm.run import LLMError, LLMResult
from server.intel.trips import extract
from server.intel.trips.plan import Plan


def _inputs():
    return [extract.Input(kind="image", data=b"img", mime="image/jpeg", name="ticket.jpg"),
            extract.Input(kind="pdf", data=b"pdf", mime="application/pdf", name="hotel.pdf"),
            extract.Input(kind="audio", data=b"wav", mime="audio/wav", name="Voice note"),
            extract.Input(kind="text", text="Day 2 Doddabetta")]


def test_files_become_text_for_a_text_model_when_no_model_takes_them(monkeypatch):
    calls, notes = [], []

    async def run_json(task, parts, schema, system=None, priority=None):
        calls.append((task, parts, system))
        if task == "trip_import":
            raise LLMError("every model refused")
        return LLMResult(data=extract.Extracted(items=[extract.XItem(
            kind="travel", mode="train", origin=extract.XSpot(name="Mettupalayam", city="Mettupalayam"),
            to=extract.XSpot(name="Udhagamandalam", city="Ooty"), start="2026-12-24T07:10", input=1)]),
            text="", model="gemma")

    async def image_text(data):
        return "NILGIRI EXPRESS 12671 PNR 4512345678"

    async def pdf_text(data):
        return "Lakeview Hotel check-in 24 Dec"

    async def transcribe(data, language=None, hotwords=None):
        return "then we take the toy train to Ooty"

    async def note(detail):
        notes.append(detail)

    monkeypatch.setattr(llm, "run_json", run_json)
    monkeypatch.setattr(ocr, "image_text", image_text)
    monkeypatch.setattr(ocr, "pdf_text", pdf_text)
    monkeypatch.setattr(stt, "transcribe", transcribe)

    ex, items = asyncio.run(extract.read(_inputs(), Plan(), note))
    assert [c[0] for c in calls] == ["trip_import", "trip_import_text"]
    text = "\n".join(p["text"] for p in calls[1][1])
    assert "photo, text read by OCR (ticket.jpg)" in text and "PNR 4512345678" in text
    assert "Lakeview Hotel" in text and "toy train to Ooty" in text and "Day 2 Doddabetta" in text
    assert "OCR" in calls[1][2]                     # the text model is told to expect OCR mistakes
    assert "Listening to your voice note" in notes and notes[-1] == "Putting your trip together"
    assert len(items) == 1 and items[0].mode == "train" and items[0].source == "photo"


def test_an_unreadable_file_is_said_so(monkeypatch):
    async def empty(data, language=None):
        return ""
    monkeypatch.setattr(ocr, "image_text", empty)
    parts = asyncio.run(extract.as_text(extract.units_of([extract.Input(kind="image", data=b"x", mime="image/png")])))
    assert "nothing could be read" in parts[0]["text"]


def test_the_model_path_is_tried_first(monkeypatch):
    seen = []

    async def run_json(task, parts, schema, system=None, priority=None):
        seen.append(task)
        return LLMResult(data=extract.Extracted(), text="", model="lite")

    async def boom(data, language=None):
        raise AssertionError("OCR must not run when a model read the files")

    monkeypatch.setattr(llm, "run_json", run_json)
    monkeypatch.setattr(ocr, "image_text", boom)
    asyncio.run(extract.read(_inputs()[:1], Plan()))
    assert seen == ["trip_import"]
