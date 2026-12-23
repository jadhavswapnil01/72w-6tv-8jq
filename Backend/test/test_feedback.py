"""Thumbs (server/intel/feedback.py): the flow is copied and kept a year, one thumb stays one, nobody reaches another's."""
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest
from sqlalchemy import delete, select

from server.intel import db, feedback, trace
from server.intel.models import Feedback, Trace
from server.intel.small import hide
from server.routers.auth import _saarthi_data


@pytest.mark.asyncio
async def test_a_thumb_keeps_the_flow_behind_it(monkeypatch):
    async def people(texts):
        return [("Asha", "name")] if any("Asha" in t for t in texts) else []
    monkeypatch.setattr(hide, "people", people)
    mine, other = "test:thumb-a", "test:thumb-b"
    now = datetime.now(timezone.utc)
    async with db.session() as s:
        try:
            s.add(Trace(id="test-flow-1", user_id=trace.who(mine), feature="near", at=now, input={"kind": "pharmacy"}, state={},
                        steps=[{"name": "found", "at": 0.4, "data": None}], models=[], output="Medical shops: 3", version="dev",
                        kept_until=now + trace.KEEP))
            await s.commit()

            await feedback.give(s, mine, feedback.Said("t-1", "near", False, flow_id="test-flow-1"))
            await feedback.give(s, mine, feedback.Said("t-1", "near", False, "closed", "Asha stood before a closed door", flow_id="test-flow-1"))
            with pytest.raises(feedback.NotYours):
                await feedback.give(s, other, feedback.Said("t-2", "near", True, flow_id="test-flow-1"))
            await feedback.give(s, mine, feedback.Said("t-3", "score", True, shown={"score": 81, "for": "Asha"}))

            rows = {r.id: r for r in (await s.execute(select(Feedback).where(
                Feedback.user_id.in_([trace.who(mine), trace.who(other)])))).scalars()}
            assert sorted(rows) == ["t-1", "t-3"]
            assert (rows["t-1"].reason, rows["t-1"].text) == ("closed", "[name] stood before a closed door")
            assert rows["t-1"].flow["steps"][0]["name"] == "found" and rows["t-1"].flow["output"] == "Medical shops: 3"
            assert rows["t-1"].kept_until - rows["t-1"].at == timedelta(days=365)
            assert rows["t-3"].flow == {"shown": {"score": 81, "for": "[name]"}}
            copy = await _saarthi_data(SimpleNamespace(id=mine))         # "Download my data"
            assert [f["reason"] for f in copy["feedback"]] == ["closed", None]
            assert await feedback.forget(trace.who(mine)) == 2
        finally:
            await s.rollback()
            await s.execute(delete(Feedback).where(Feedback.user_id.in_([trace.who(mine), trace.who(other)])))
            await s.execute(delete(Trace).where(Trace.id == "test-flow-1"))
            await s.commit()
