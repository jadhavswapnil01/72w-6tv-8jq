"""The developer section (server/routers/dev_v2.py): for everybody else its addresses do not exist, and what other people
asked is only read there when they sent it along with a thumb."""
import logging
import re
import sys
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import httpx
import pytest
from fastapi.routing import APIRoute
from sqlalchemy import delete

from helpers import bearer, make_tourists, purge_tourists
from server import dev_access, pulse
from server.intel import db, review, trace
from server.intel.models import Feedback, Trace
from server.routers.auth import get_mobile_hash


@pytest.mark.parametrize("setting, gets_in", [
    ("9876543210", True),                                         # as it is typed at sign-in
    (" +91 98765-43210 , 9123456789", True),
    ("09876543210", True),
    ("test-dev", True),                                           # the account itself
    ("", False), (",", False),
    ("9123456789", False),
    ("876543210", False),                                         # one digit short
    ("test-de", False),
])
def test_who_is_a_developer(setting, gets_in):
    user = SimpleNamespace(id="test-dev", mobile_hash=get_mobile_hash("+919876543210"))
    assert dev_access.allowed(user, setting=setting) is gets_in


@pytest.mark.asyncio
async def test_for_everybody_else_these_addresses_do_not_exist(monkeypatch):
    from server.main import app
    normal, dev = await make_tourists(2)
    monkeypatch.setenv("DEV_ACCOUNTS", dev)
    try:
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as http:
            routes = [(m, re.sub(r"{\w+}", "news", r.path)) for r in app.routes
                      if isinstance(r, APIRoute) and r.path.startswith("/v2/dev/") for m in r.methods]
            assert len(routes) >= 10
            nowhere = (await http.get("/v2/nowhere", headers=bearer(normal))).json()
            for method, path in routes:
                got = await http.request(method, path, headers=bearer(normal), json={})
                like = {**nowhere, "detail": nowhere["detail"].replace("/v2/nowhere", path)}
                assert (got.status_code, got.json()) == (404, like), (method, path)
            assert (await http.get("/v2/me/flags", headers=bearer(normal))).json()["dev"] is False
            assert (await http.get("/v2/me/flags", headers=bearer(dev))).json()["dev"] is True
            for path in ("overview", "jobs", "jobs/news", "flows", "speed", "feedback", "models", "errors", "guides", "switches"):
                got = await http.get(f"/v2/dev/{path}", headers=bearer(dev))
                assert got.status_code == 200, (path, got.text[:300])
            jobs = (await http.get("/v2/dev/jobs", headers=bearer(dev))).json()["jobs"]
            assert {"desk", "news", "guides"} <= {j["name"] for j in jobs}
            assert (await http.post("/v2/dev/jobs/news", headers=bearer(dev), json={"every_s": 5})).status_code == 422
            assert (await http.get("/v2/dev/jobs/nothing", headers=bearer(dev))).json()["detail"] == "No such job"
    finally:
        await purge_tourists([normal, dev])


@pytest.mark.asyncio
async def test_what_others_asked_is_read_only_when_they_sent_it():
    me, other = trace.who("test:dev"), trace.who("test:traveller")
    now = datetime.now(timezone.utc)

    def flow(id_: str, uid: str) -> Trace:
        return Trace(id=id_, user_id=uid, feature="chat", at=now, took_s=5.8, input={"message": "coffee near me"},
                     state={"lat": 18.520412, "lng": 73.856743}, version="dev", kept_until=now + timedelta(days=30),
                     steps=[{"name": "look", "at": 0.9, "data": {"intent": "near"}},
                            {"name": "tool", "at": 2.1, "data": {"name": "nearby", "took": 1.1}},
                            {"name": "words", "at": 5.8, "data": {"first": 4.9, "all": 5.7, "wait": 0.1}}],
                     models=[{"for": "chat_look", "model": "a", "at": 0.1, "took": 0.8, "how": "answered"},
                             {"for": "chat_smart", "model": "b", "at": 2.2, "took": 3.4, "how": "answered"}], model="b")
    async with db.session() as s:
        try:
            closed = flow("test-dev-closed", me)                       # names could not be hidden: kept without its contents
            closed.input, closed.state, closed.steps = trace.CLOSED, {}, [{**step, "data": None} for step in closed.steps]
            s.add_all([flow("test-dev-mine", me), flow("test-dev-other", other), closed])
            await s.commit()
            assert (await review.flow(s, me, "test-dev-mine"))["state"]["lat"] == 18.520412
            assert await review.flow(s, me, "test-dev-other") is None
            assert "test-dev-other" not in {f["id"] for f in await review.flows(s, me)}

            s.add(Feedback(user_id=other, id="t-1", place="answer", up=False, reason="far", flow_id="test-dev-other", version="dev",
                           flow={"input": {"message": "coffee near me"}, "state": {"lat": 18.520412, "lng": 73.856743}},
                           at=now, kept_until=now + timedelta(days=365)))
            await s.commit()
            assert (await review.flow(s, me, "test-dev-other"))["state"] == {"lat": 18.52, "lng": 73.857}
            group = next(g for g in await review.complaints(s) if (g["place"], g["reason"]) == ("answer", "far"))
            assert group["cases"][0]["asked"] == "coffee near me"
            key = group["cases"][0]["key"]
            assert (await review.case(s, key))["flow"]["state"]["lat"] == 18.52
            assert await review.settle(s, [key], "fixed") == 1
            assert "far" not in {g["reason"] for g in await review.complaints(s) if g["place"] == "answer"}

            parts = (await review.speed(s, now - timedelta(minutes=1)))["parts"]                # the two others were alike
            assert {p["name"]: p["middle_s"] for p in parts} == {"understood": 0.9, "looked_up": 1.2, "first_words": 2.8, "written": 0.8}
        finally:
            await s.rollback()
            await s.execute(delete(Feedback).where(Feedback.user_id == other))
            await s.execute(delete(Trace).where(Trace.id.like("test-dev-%")))
            await s.commit()


def test_an_error_is_one_line_that_says_where_and_nobodys_number():
    def broken():
        raise ValueError("no trip for +91 98200 12345\nSELECT * FROM trips")

    keeper, record = pulse.Keeper("worker"), None
    try:
        broken()
    except ValueError:
        record = logging.LogRecord("server.x", logging.ERROR, __file__, 1, "import failed for job %s", ("a1b2",), sys.exc_info())
    one = keeper.told(record)
    assert one["text"] == "import failed for job a1b2: ValueError: no trip for [number]"
    assert one["where"].endswith("broken") and one["process"] == "worker"
    record.args = ("ffff",)                                       # another job, the same mistake
    assert keeper.told(record)["id"] == one["id"]
