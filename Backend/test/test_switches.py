"""Switches (server/switches.py): what is not finished yet is there for the developer's accounts only, until it is for everyone."""
from types import SimpleNamespace as N

import pytest
import pytest_asyncio
from fastapi import HTTPException
from sqlalchemy import delete

from server import switches
from server.intel import db
from server.intel.models import SwitchChoice
from server.intel.small import grounded, reader, shelf
from server.routers import dev_v2

DEV, TRAVELLER = N(id="test-dev", mobile_hash="x"), N(id="test-traveller", mobile_hash="y")


@pytest_asyncio.fixture
async def new_thing(monkeypatch):
    """One that is only declared, as every switch is at first."""
    monkeypatch.setenv("DEV_ACCOUNTS", DEV.id)
    monkeypatch.setitem(switches.ALL, "test_thing", switches.Switch("test_thing", "A new thing", "It does something new.", lacks=lambda: "Its model is missing"))

    async def forget():
        async with db.session() as s:
            await s.execute(delete(SwitchChoice).where(SwitchChoice.name == "test_thing"))
            await s.commit()
        monkeypatch.setattr(switches, "_chosen", {})
        monkeypatch.setattr(switches, "_read_at", None)
    await forget()
    yield "test_thing"
    await forget()


async def has(user, name) -> bool:
    await switches.begin(user)
    return switches.on(name) and name in (await dev_v2.flags(user))["on"]


@pytest.mark.asyncio
async def test_off_for_everyone_on_for_the_developer_on_for_all_when_released(new_thing):
    assert await has(DEV, new_thing) and not await has(TRAVELLER, new_thing)            # nobody chose yet
    await dev_v2.change_switch(new_thing, dev_v2.SwitchIn(who="nobody"))
    assert not await has(DEV, new_thing) and not await has(TRAVELLER, new_thing)
    await dev_v2.change_switch(new_thing, dev_v2.SwitchIn(who="everyone"))
    assert await has(DEV, new_thing) and await has(TRAVELLER, new_thing)
    switches._chosen, switches._read_at = {}, None                                      # the server starts again
    assert await has(TRAVELLER, new_thing)
    row = next(x for x in (await dev_v2.all_switches())["switches"] if x["name"] == new_thing)
    assert (row["who"], row["usual"], row["lacks"]) == ("everyone", "developers", "Its model is missing") and row["changed_at"]
    with pytest.raises(HTTPException) as no:
        await dev_v2.change_switch("test_nothing", dev_v2.SwitchIn(who="everyone"))
    assert no.value.status_code == 404


@pytest.mark.asyncio
async def test_without_the_database_the_usual_counts(new_thing, monkeypatch):
    def away():
        raise OSError("no database")
    monkeypatch.setattr(db, "session", away)
    assert await has(DEV, new_thing) and not await has(TRAVELLER, new_thing)
    monkeypatch.undo()


@pytest.mark.asyncio
async def test_our_own_models_answer_only_those_they_are_switched_on_for(monkeypatch):
    monkeypatch.setenv("DEV_ACCOUNTS", DEV.id)
    monkeypatch.setattr(shelf, "enabled", lambda: True)
    monkeypatch.setattr(shelf, "has_own", lambda job: True)
    monkeypatch.setattr(switches, "_chosen", {})
    monkeypatch.setattr(switches, "_read_at", None)
    for user, own in ((DEV, True), (TRAVELLER, False)):
        await switches.begin(user)
        assert (reader.ready(), grounded.own_ready()) == (own, own)
