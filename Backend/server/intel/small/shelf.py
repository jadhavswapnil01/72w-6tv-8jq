"""The shelf of small models: exact files, fetched once into the storage volume, loaded when needed, freed when idle.

Loading one takes seconds, and in most of them the whole server stands still. So where people are answered they are loaded when
the server starts, and stay as long as the machine has memory enough."""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import shutil
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Optional

from ...lazy_model import LazyModel

logger = logging.getLogger(__name__)

ROOT = Path(os.getenv("SMALL_MODELS_DIR", "/app/storage/models/small"))
HUB = "https://huggingface.co"
THREADS = 2                     # of the server's four: an answer never waits for a model to finish something else
IDLE_S = int(os.getenv("SMALL_MODELS_IDLE_S", "3600"))
SPARE_MB = 900                  # memory that stays free for everything else
ENOUGH_MB = 3000                # with so much still free, a model that nobody uses at the moment is in nobody's way


@dataclass(frozen=True)
class Weights:
    """One model as it was tested: these files, this version, checked when they arrive."""
    name: str
    repo: str
    version: str                                   # the commit, never "main"
    files: tuple[tuple[str, int, str], ...]        # path, bytes, sha256
    memory_mb: int                                 # what it takes when loaded
    licence: str
    does: str

    @property
    def folder(self) -> Path:
        return ROOT / f"{self.name}-{self.version[:8]}"

    def path(self, file: str) -> str:
        return str(self.folder / file)

    def ready(self) -> bool:
        return all((self.folder / f).is_file() and (self.folder / f).stat().st_size == size for f, size, _ in self.files)


MEANING = Weights(
    "embeddinggemma-2", "onnx-community/embeddinggemma-2-ONNX", "daa72c51243991dfcaf9f9137d2c573d8f7790c0",
    (("onnx/model_q4.onnx", 490742, "f9eeba97acddf139b8ee2ddf04bc30dceafa88de93fadf74d7644e0d61a477a9"),
     ("onnx/model_q4.onnx_data", 174028800, "c3975f2d1ab7a1878ae31a7d7a9b7804a827aff3800b60dfceafce21cac3df49"),
     ("tokenizer.json", 32170510, "4d777ef5bdc1aa36227abdfb77c3e49e7b9c892d16e1b6bda41c393504828be4")),
    520, "Apache-2.0", "What a text means, in 100 languages: reads messages, searches the guides")
GROUNDED = Weights(
    "groundedness-guard-small", "Tamarillo/groundedness-guard-small", "ca67a6f24250fd4eb35930d991139ce012978f70",
    (("onnx/model_quantized.onnx", 268341773, "53a08d434543d79180556b515feb31f0f7c1142c60adf51841253966aeb47422"),
     ("onnx/tokenizer.json", 34363284, "ba4907b8b4792f0aa5bb4108976e98cafc6b52bbc60128982b28027d5add2e5a")),
    480, "Apache-2.0", "Finds words of an answer that its facts do not support")
PEOPLE = Weights(
    "kavach", "unintellect/kavach-v1", "7ba1de3c84c221b117619b5cf21891c51446239f",
    (("onnx/model_int8.onnx", 278392967, "6896de28f39bf334541f8f54ab7c5ef68ca32d4b389ce54baa9cf28f4ded8dda"),
     ("onnx/tokenizer.json", 7749482, "6af22a5c4bc890322c365fcb77dd77c06cbb9b088ffa50db1892d5220313c495"),
     ("config.json", 4091, "8c3fa32032b32131f913bd96e7cf315175428f0483342c4e9e6a389aea3d8f0c")),
    400, "Apache-2.0", "Finds names, addresses and numbers of people, so that they can be hidden")
ALL = (MEANING, GROUNDED, PEOPLE)


def enabled() -> bool:
    if os.getenv("SMALL_MODELS", "on").strip().lower() in ("off", "0", "false", "none"):
        return False
    import importlib.util
    return all(importlib.util.find_spec(m) is not None for m in ("onnxruntime", "tokenizers", "numpy"))


def free_mb() -> Optional[int]:
    """Memory the machine can still give, None where that cannot be read."""
    try:
        with open("/proc/meminfo") as f:
            for line in f:
                if line.startswith("MemAvailable:"):
                    return int(line.split()[1]) // 1024
    except OSError:
        pass
    return None


class NotNow(Exception):
    """The model cannot be used at the moment: its files are not here yet, or memory is short."""


def _room_for(name: str, memory_mb: int) -> None:
    free = free_mb()
    if free is not None and free < memory_mb + SPARE_MB:
        raise NotNow(f"{name}: only {free} MB of memory free")


def open_model(onnx: Path | str, tokenizer: Path | str):
    """(session, tokenizer) on this server's share of the processor."""
    import onnxruntime as ort
    from tokenizers import Tokenizer
    options = ort.SessionOptions()
    options.intra_op_num_threads, options.inter_op_num_threads = THREADS, 1
    options.add_session_config_entry("session.intra_op.allow_spinning", "0")
    return (ort.InferenceSession(str(onnx), options, providers=["CPUExecutionProvider"]), Tokenizer.from_file(str(tokenizer)))


def load(w: Weights, onnx: str, tokenizer: str):
    if not w.ready():
        raise NotNow(f"{w.name}: files not here yet")
    _room_for(w.name, w.memory_mb)
    return open_model(w.path(onnx), w.path(tokenizer))


_all: list[tuple[LazyModel, Callable[[], bool]]] = []
_answers_here = False           # people are answered by this process: the server, not a worker
_LOADER = ThreadPoolExecutor(1, "models")


def lazy(load: Callable, name: str, wanted: Callable[[], bool]) -> LazyModel:
    """A model, loaded at its first use or by [warm] when it is [wanted], and freed after an idle hour if memory is short."""
    m = LazyModel(load, idle_s=IDLE_S, name=name, stays=lambda: _answers_here and (free_mb() or 0) >= ENOUGH_MB)
    _all.append((m, wanted))
    return m


def warm() -> None:
    """Loads, beside everything else, what answers need and is not in memory: not when the first words are out already."""
    def ahead(m: LazyModel) -> None:
        try:
            m.get()
        except Exception as exc:  # noqa: BLE001 - tried again when it is needed; an answer works without it
            logger.info("small models: not loaded ahead: %s", str(exc)[:200])
    for m, wanted in _all:
        if not m.loaded and wanted():
            _LOADER.submit(ahead, m)


def model(w: Weights, onnx: str, tokenizer: str = "tokenizer.json", wanted: Optional[Callable[[], bool]] = None) -> LazyModel:
    """(session, tokenizer) of [w]; see [lazy]."""
    return lazy(lambda: load(w, onnx, tokenizer), w.name, wanted or (lambda: enabled() and w.ready()))


# ---- our own: taught on our own computer (training/), brought to the server as a pack --------------------------------
OWN = ("reader", "checker", "reader-phone", "news")


def _own(job: str) -> Path:
    return ROOT / "own" / job


def has_own(job: str) -> bool:
    return (_own(job) / "card.json").is_file()


def card(job: str) -> Optional[dict]:
    """What is written about our own model for [job], or None when there is none."""
    try:
        return json.loads((_own(job) / "card.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def own_file(job: str) -> Path:
    return _own(job) / "model.onnx"


def own_pack(job: str, memory_mb: int) -> Path:
    """The folder of our own model for [job], once its files are the ones its card names and there is memory for it."""
    folder = _own(job)
    try:
        card = json.loads((folder / "card.json").read_text(encoding="utf-8"))
        for name, sha256 in card["files"].items():
            with open(folder / Path(name).name, "rb") as f:
                if hashlib.file_digest(f, "sha256").hexdigest() != sha256:
                    raise NotNow(f"{job}: {name} is not the file that was packed")
    except (OSError, ValueError, KeyError) as exc:
        raise NotNow(f"{job}: no whole pack here ({str(exc)[:80]})") from exc
    _room_for(job, memory_mb)
    return folder


def _own_state(job: str) -> dict:
    out = {"name": f"saarthi-{job}", "loaded": job in _loaded(), "does": {"reader": "What a message asks for, and what it says", "checker":
           "Finds words of an answer that its facts do not support", "reader-phone": "The Reader for phones without internet. They load it from here",
           "news": "What a local story means for a visitor"}[job],
           "licence": "ours", "ready": has_own(job), "mb": 0}
    if out["ready"]:
        if about := card(job):
            out |= {"mb": about.get("mb", 0), "version": about.get("version"), "licence": about.get("base") or "ours"}
        else:
            out["ready"] = False
    return out


def _fetch_file(w: Weights, file: str, size: int, sha256: str) -> None:
    import httpx
    target = w.folder / file
    if target.is_file() and target.stat().st_size == size:
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    part = target.with_name(f"{target.name}.part{os.getpid()}")
    digest = hashlib.sha256()
    try:
        with httpx.stream("GET", f"{HUB}/{w.repo}/resolve/{w.version}/{file}", follow_redirects=True,
                          timeout=httpx.Timeout(30, read=120)) as r, open(part, "wb") as out:
            r.raise_for_status()
            for block in r.iter_bytes(1 << 20):
                digest.update(block)
                out.write(block)
        if digest.hexdigest() != sha256:
            raise ValueError(f"{file} is not the file that was tested")
        os.replace(part, target)
    finally:
        part.unlink(missing_ok=True)


def fetch(w: Weights) -> bool:
    """The model's files into the storage volume. True when they are all there."""
    if w.ready():
        return True
    need = sum(size for _, size, _ in w.files)
    ROOT.mkdir(parents=True, exist_ok=True)
    if shutil.disk_usage(ROOT).free < need + 2_000_000_000:
        logger.warning("small models: no room for %s (%d MB)", w.name, need // 1_000_000)
        return False
    started = time.monotonic()
    for file, size, sha256 in w.files:
        _fetch_file(w, file, size, sha256)
    logger.info("small models: %s fetched, %d MB in %.0f s", w.name, need // 1_000_000, time.monotonic() - started)
    for old in ROOT.glob(f"{w.name}-*"):                   # an earlier version of the same model
        if old != w.folder and old.is_dir():
            shutil.rmtree(old, ignore_errors=True)
    return w.ready()


def prepare() -> None:
    """Everything a first question needs: the files, and what is learned from the examples. Slow; not in the event loop."""
    if not enabled():
        logger.info("small models: switched off")
        return
    from . import heads
    for w in ALL:
        try:
            fetch(w)
        except Exception as exc:  # noqa: BLE001 - tried again at the next start; the server works without them
            logger.info("small models: %s not fetched: %s", w.name, str(exc)[:200])
    if MEANING.ready():
        heads.learn_all()


async def prefetch(delay_s: float = 45) -> None:
    """For a process that answers people, once at its start."""
    global _answers_here
    from ... import switches
    _answers_here = True
    await switches.look()                                       # they say which of our own are used at all
    warm()                                                      # what is here already, before the first one asks
    await asyncio.sleep(delay_s)
    await asyncio.to_thread(prepare)
    warm()


def _loaded() -> set[str]:
    return {m.name for m, _ in _all if m.loaded}


def state() -> list[dict]:
    """For the developer section: ready, when its files are here; loaded, when it is in the memory of this process."""
    return [{"name": w.name, "does": w.does, "licence": w.licence, "ready": w.ready(), "loaded": w.name in _loaded(),
             "mb": sum(s for _, s, _ in w.files) // 1_000_000} for w in ALL] + [_own_state(job) for job in OWN]
