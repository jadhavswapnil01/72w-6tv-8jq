"""Speech to text on the server itself (Whisper through faster-whisper, on the CPU), for when no model can hear a
voice note: a fallback that costs no quota and understands Indian English, Hindi and mixed speech.

The weights (STT_MODEL, "large-v3-turbo" by default: the large-v3 decoder cut to four layers, within a hair of
large-v3's accuracy at several times its speed, about 1.6 GB on disk) are downloaded once into the storage volume and
loaded only when needed; the model leaves memory again after a few idle minutes. Until those weights are on disk the
smaller "small" model (STT_FALLBACK_MODEL) answers, so a voice note is never left waiting for a download.
STT_MODEL=large-v3 is the slowest and most exact choice; STT_MODEL=off turns speech reading off.
"""
from __future__ import annotations

import asyncio
import io
import logging
import os
import threading
import time
from typing import Optional

logger = logging.getLogger(__name__)

MODEL = os.getenv("STT_MODEL", "large-v3-turbo").strip() or "large-v3-turbo"
FALLBACK = os.getenv("STT_FALLBACK_MODEL", "small").strip() or "small"
ROOT = os.getenv("STT_MODEL_DIR", "/app/storage/models/stt")
IDLE_S = 300
HINT = "A travel plan in India: trains, buses, flights, hotels, places to visit, dates and times."

_lock = threading.Lock()
_model = None
_name = ""
_last = 0.0


def enabled() -> bool:
    if MODEL.lower() in ("off", "none", "0", "false"):
        return False
    import importlib.util
    return importlib.util.find_spec("faster_whisper") is not None


def _load():
    """The best model whose weights are on disk; if none is, the best one is downloaded now."""
    global _model, _name
    if _model is None:
        from faster_whisper import WhisperModel
        t = time.monotonic()
        threads = min(8, os.cpu_count() or 2)
        last: Optional[Exception] = None
        for name in dict.fromkeys((MODEL, FALLBACK)):
            try:
                _model = WhisperModel(name, device="cpu", compute_type="int8", cpu_threads=threads,
                                      download_root=ROOT, local_files_only=True)
                _name = name
                break
            except Exception as exc:  # noqa: BLE001 - not on disk yet: try the next one
                last = exc
        if _model is None:
            _model = WhisperModel(MODEL, device="cpu", compute_type="int8", cpu_threads=threads, download_root=ROOT)
            _name = MODEL
            logger.info("stt: first load needed a download (%r)", last)
        logger.info("stt: %s loaded in %.1fs", _name, time.monotonic() - t)
    return _model


def _unload_when_idle() -> None:
    global _model
    with _lock:
        if _model is not None and time.monotonic() - _last >= IDLE_S - 1:
            _model = None
            logger.info("stt: %s unloaded (idle)", _name)


def transcribe_sync(data: bytes, language: Optional[str] = None, hotwords: Optional[str] = None) -> str:
    """The words in [data]. [hotwords] (place names from the trip) help the model spell them as the traveller meant;
    the language is detected, so Hindi, English and a mix all work."""
    global _last
    if not enabled() or not data:
        return ""
    with _lock:  # one at a time: the CPU is shared with everything else
        try:
            model = _load()
            segments, info = model.transcribe(
                io.BytesIO(data), language=language, beam_size=5, best_of=5, vad_filter=True,
                vad_parameters={"min_silence_duration_ms": 600, "speech_pad_ms": 300}, initial_prompt=HINT,
                hotwords=(hotwords or None), condition_on_previous_text=False, word_timestamps=False)
            text = " ".join(s.text.strip() for s in segments).strip()
            logger.info("stt: %.0fs of %s speech read with %s", getattr(info, "duration", 0),
                        getattr(info, "language", "?"), _name)
        except Exception as exc:  # noqa: BLE001 - the caller says the voice note could not be heard
            logger.warning("stt: failed: %s", exc)
            text = ""
        finally:
            _last = time.monotonic()
    timer = threading.Timer(IDLE_S, _unload_when_idle)
    timer.daemon = True
    timer.start()
    return text


async def transcribe(data: bytes, language: Optional[str] = None, hotwords: Optional[str] = None) -> str:
    return await asyncio.to_thread(transcribe_sync, data, language, hotwords)


def prefetch_sync() -> None:
    """Downloads the weights ahead of the first voice note (files only; nothing is loaded into memory)."""
    if not enabled():
        return
    try:
        from faster_whisper import download_model
        os.makedirs(ROOT, exist_ok=True)
        for name in dict.fromkeys((FALLBACK, MODEL)):      # the small one first, so something works at once
            download_model(name, cache_dir=ROOT)
            logger.info("stt: %s weights ready", name)
    except Exception as exc:  # noqa: BLE001 - tried again at the first voice note
        logger.info("stt: weights not fetched yet: %s", exc)


async def prefetch(delay_s: float = 90) -> None:
    await asyncio.sleep(delay_s)
    await asyncio.to_thread(prefetch_sync)
