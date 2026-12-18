"""The backend at rest: no busy loops, no ML models in memory until something needs them."""
import asyncio
import json
import subprocess
import sys
import time

import pytest

from server.lazy_model import LazyModel
from server.routers.sse_stream import pubsub_events


# ── SSE: wait for Redis instead of spinning ─────────────────────────────────────

class FakePubSub:
    """Behaves like redis.asyncio PubSub.get_message: timeout 0 (the default) returns at once."""

    def __init__(self, messages=()):
        self.messages = list(messages)
        self.calls = 0

    async def get_message(self, ignore_subscribe_messages=False, timeout=0.0):
        self.calls += 1
        if self.messages:
            return self.messages.pop(0)
        if timeout:
            await asyncio.sleep(timeout)
        return None


class FakeRequest:
    def __init__(self, open_for_s):
        self.until = time.monotonic() + open_for_s

    async def is_disconnected(self):
        return time.monotonic() >= self.until


async def _drain(gen):
    return [e async for e in gen]


@pytest.mark.asyncio
async def test_an_idle_stream_waits_for_redis_instead_of_spinning():
    pubsub = FakePubSub()
    await _drain(pubsub_events(FakeRequest(0.3), pubsub, ping_interval=30, wait_s=0.2))
    assert pubsub.calls <= 3, f"polled Redis {pubsub.calls} times in 0.3 s"


@pytest.mark.asyncio
async def test_messages_become_events_and_filtered_ones_are_skipped():
    msgs = [
        {"type": "message", "channel": "dash", "data": json.dumps({"event": "sos_alert", "data": {"id": 1}})},
        {"type": "message", "channel": "dash", "data": json.dumps({"event": "new_geofence", "data": {"id": 2}})},
    ]
    events = await _drain(pubsub_events(
        FakeRequest(0.1), FakePubSub(msgs), ping_interval=30, wait_s=0.05,
        accept=lambda channel, event: event != "sos_alert",
    ))
    assert events == [{"event": "new_geofence", "data": json.dumps({"id": 2})}]


@pytest.mark.asyncio
async def test_a_quiet_stream_still_pings():
    events = await _drain(pubsub_events(FakeRequest(0.25), FakePubSub(), ping_interval=0.1, wait_s=0.05))
    assert any(e["event"] == "ping" for e in events)


# ── Models: loaded on first use, freed when idle ────────────────────────────────

def test_a_lazy_model_loads_once_on_first_use_and_frees_itself_when_idle():
    loads = []
    clock = [1000.0]
    m = LazyModel(lambda: loads.append(1) or object(), idle_s=600, clock=lambda: clock[0])
    assert not m.loaded and loads == []
    first = m.get()
    assert m.get() is first and loads == [1]
    clock[0] += 599
    assert not m.release_if_idle() and m.loaded
    clock[0] += 2
    assert m.release_if_idle() and not m.loaded
    assert m.get() is not first and loads == [1, 1]


def test_a_failed_load_is_retried_next_time():
    attempts = []

    def flaky():
        attempts.append(1)
        if len(attempts) == 1:
            raise RuntimeError("weights missing")
        return "model"

    m = LazyModel(flaky, idle_s=600)
    with pytest.raises(RuntimeError):
        m.get()
    assert m.get() == "model"


def _imports(code):
    out = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, timeout=300, cwd="/app")
    assert out.returncode == 0, out.stderr[-2000:]
    return out.stdout.strip().splitlines()[-1]


def test_the_incident_analyzer_needs_no_ml_framework():
    assert _imports(
        "import sys, server.geofencing.analyzer as a\n"
        "print(a.estimate('Chain snatching near the lake'), a.estimate('Ganesh visarjan procession'),"
        " 'torch' in sys.modules, 'transformers' in sys.modules)"
    ) == "(0.65, 300) (0.25, 700) False False"


def test_importing_face_recognition_loads_no_model():
    assert _imports(
        "import sys, server.face_recognition_utils as f; print(f.face_recognition_manager.loaded, 'torch' in sys.modules)"
    ) == "False False"


def test_starting_the_server_loads_no_ml_framework_and_models_can_still_load_later():
    assert _imports(
        "import sys, server.main\n"
        "heavy = sorted(m for m in ('torch', 'transformers', 'sklearn', 'scipy', 'pandas') if m in sys.modules)\n"
        "from transformers import DistilBertConfig\n"
        "print(heavy, DistilBertConfig.__name__)"
    ) == "[] DistilBertConfig"
