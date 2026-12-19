"""Speech to text on the server itself (Whisper through faster-whisper, on the CPU), for when no model can hear a
voice note: a fallback that costs no quota and understands Indian English, Hindi and mixed speech.

The weights (STT_MODEL, "small" by default, about 480 MB on disk) are downloaded once into the storage volume and
loaded only when needed; the model leaves memory again after a few idle minutes. STT_MODEL=off turns it off.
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

MODEL = os.getenv("STT_MODEL", "small").strip() or "small"
ROOT = os.getenv("STT_MODEL_DIR", "/app/storage/models/stt")
IDLE_S = 300
HINT = "A travel plan in India: trains, buses, flights, hotels, places to visit, dates and times."

_lock = threading.Lock()
_model = None
_last = 0.0


def enabled() -> bool:
    if MODEL.lower() in ("off", "none", "0", "false"):
        return False
    import importlib.util
    return importlib.util.find_spec("faster_whisper") is not None


def _load():
    global _model
    if _model is None:
        from faster_whisper import WhisperModel
        t = time.monotonic()
        _model = WhisperModel(MODEL, device="cpu", compute_type="int8", cpu_threads=min(4, os.cpu_count() or 2),
                              download_root=ROOT)
        logger.info("stt: %s loaded in %.1fs", MODEL, time.monotonic() - t)
    return _model


def _unload_when_idle() -> None:
    global _model
    with _lock:
        if _model is not None and time.monotonic() - _last >= IDLE_S - 1:
            _model = None
            logger.info("stt: %s unloaded (idle)", MODEL)


def transcribe_sync(data: bytes, language: Optional[str] = None) -> str:
    global _last
    if not enabled() or not data:
        return ""
    with _lock:  # one at a time: the CPU is shared with everything else
        try:
            model = _load()
            segments, info = model.transcribe(io.BytesIO(data), language=language, beam_size=2, vad_filter=True,
                                              initial_prompt=HINT, condition_on_previous_text=False)
            text = " ".join(s.text.strip() for s in segments).strip()
            logger.info("stt: %.0fs of %s speech read", getattr(info, "duration", 0), getattr(info, "language", "?"))
        except Exception as exc:  # noqa: BLE001 - the caller says the voice note could not be heard
            logger.warning("stt: failed: %s", exc)
            text = ""
        finally:
            _last = time.monotonic()
    timer = threading.Timer(IDLE_S, _unload_when_idle)
    timer.daemon = True
    timer.start()
    return text


async def transcribe(data: bytes, language: Optional[str] = None) -> str:
    return await asyncio.to_thread(transcribe_sync, data, language)


def prefetch_sync() -> None:
    """Downloads the weights ahead of the first voice note (files only; nothing is loaded into memory)."""
    if not enabled():
        return
    try:
        from faster_whisper import download_model
        os.makedirs(ROOT, exist_ok=True)
        download_model(MODEL, cache_dir=ROOT)
        logger.info("stt: %s weights ready", MODEL)
    except Exception as exc:  # noqa: BLE001 - tried again at the first voice note
        logger.info("stt: weights not fetched yet: %s", exc)


async def prefetch(delay_s: float = 90) -> None:
    await asyncio.sleep(delay_s)
    await asyncio.to_thread(prefetch_sync)
