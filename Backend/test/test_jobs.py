"""Long jobs that outlive their screen (server/intel/common/jobs.py, the trip import's notification).

    docker exec -w /app dtid_backend python -m pytest test/test_jobs.py -q
"""
import asyncio
import sys
import types

from server.intel.common import cache, jobs
from server.intel.trips import extract


class FakeRedis:
    def __init__(self):
        self.keys = {}

    async def set(self, k, v, ex=None):
        self.keys[k] = v

    async def exists(self, k):
        return int(k in self.keys)

    async def get(self, k):
        return self.keys.get(k)


def _setup(monkeypatch):
    r = FakeRedis()
    monkeypatch.setattr(cache, "redis", lambda: r)
    sent = []

    async def send(uid, title, body, data=None, channel_id=None, tag=None, data_only=False):
        sent.append({"uid": uid, "title": title, "body": body, "data": data, "channel": channel_id, "tag": tag})
        return True

    fake = types.ModuleType("server.notifications")
    fake.send_notification_to_user = send
    monkeypatch.setitem(sys.modules, "server.notifications", fake)
    return r, sent


def test_no_push_while_the_screen_watches(monkeypatch):
    _, sent = _setup(monkeypatch)

    async def go():
        await jobs.watched("trip_import", "j1")
        assert not await jobs.finished("u1", "trip_import", "j1", title="t", body="b", route="/trip/import?job=j1")
        assert await jobs.finished("u1", "trip_import", "j2", title="t", body="b", route="/trip/import?job=j2")
    asyncio.run(go())
    assert len(sent) == 1
    assert sent[0]["data"]["type"] == "job_done" and sent[0]["data"]["route"] == "/trip/import?job=j2"
    assert sent[0]["channel"] == "saarthi_assistant" and sent[0]["tag"] == "job-j2"


def test_trip_import_says_what_came_out(monkeypatch):
    _, sent = _setup(monkeypatch)

    async def go():
        await extract._tell("a", "u1", {"status": "done", "result": {"changes": [{}, {}, {}], "questions": [{}]}})
        await extract._tell("b", "u1", {"status": "failed", "error": "Saarthi could not read these."})
        await extract._tell("c", "u1", {"status": "done", "result": {"nothing": True}})
    asyncio.run(go())
    assert sent[0]["title"] == "Your trip is read" and "3 changes" in sent[0]["body"] and "1 question" in sent[0]["body"]
    assert sent[1]["title"] == "Could not read your trip" and sent[1]["data"]["ok"] == "0"
    assert sent[2]["title"] == "Nothing to add from those"
