"""One step of work on a guide, written down as it goes on: its stages, how long each took, which models it asked for how much,
and what the guide had more afterwards. The developer section shows it (kb/backstage.py)."""
from __future__ import annotations

import logging
import time
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Any, AsyncIterator, Optional

from .. import db
from ..llm import quota
from ..models import KbStep

logger = logging.getLogger(__name__)


def _plain(got: Any) -> Any:
    """What a stage reports, short enough to keep: numbers and short words."""
    if isinstance(got, dict):
        return {k: _plain(v) for k, v in list(got.items())[:12] if isinstance(v, (int, float, str, bool, dict)) or v is None}
    if isinstance(got, list):
        return len(got)
    return got[:160] if isinstance(got, str) else got


class Step:
    def __init__(self, city_id: int, why: Optional[str] = None, section: Optional[str] = None, asked: Optional[int] = None):
        self.city_id, self.why, self.section, self.id = city_id, why, section, asked
        self.stages: list[dict] = []
        self._begun = time.monotonic()

    async def _keep(self, **values) -> None:
        """In a session of its own: the builder's may be in the middle of something, and a record never stops the work."""
        try:
            async with db.session() as s:
                row = await s.get(KbStep, self.id) if self.id else None
                if row is None:
                    row = KbStep(city_id=self.city_id, at=datetime.now(timezone.utc), why=self.why, section=self.section, stages=[], gained={})
                    s.add(row)
                for k, v in {"stages": [dict(x) for x in self.stages], **values}.items():
                    setattr(row, k, v)
                await s.commit()
                self.id = row.id
        except Exception as exc:  # noqa: BLE001
            logger.warning("kb step of %s not kept: %s", self.city_id, str(exc).splitlines()[0][:200] if str(exc) else type(exc).__name__)

    async def begin(self) -> "Step":
        await self._keep(state="running", at=datetime.now(timezone.utc))
        return self

    @asynccontextmanager
    async def stage(self, name: str) -> AsyncIterator[dict]:
        """The work of one stage happens inside; what it brought goes into the dict that is handed out, as "got"."""
        begun, before = time.monotonic(), quota.SPENT.get()
        row = {"stage": name, "at": round(begun - self._begun, 1), "took_s": None, "models": {}}
        self.stages.append(row)
        await self._keep()
        quota.SPENT.set(spent := {})
        told: dict = {}
        try:
            yield told
        finally:
            quota.SPENT.set(before)
            row.update(took_s=round(time.monotonic() - begun, 1), models=spent, got=_plain(told.get("got")))
            await self._keep()

    async def end(self, gained: dict, error: Optional[str] = None) -> None:
        await self._keep(state="failed" if error else "done", took_s=round(time.monotonic() - self._begun, 1), gained=gained, error=error)
