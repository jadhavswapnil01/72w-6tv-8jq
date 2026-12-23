"""The flow of an answer (server/intel/trace.py): in order, without anyone's name or number, never in the way."""
import asyncio
from contextlib import asynccontextmanager
from datetime import timedelta

import pytest

from server.intel import trace
from server.intel.small import hide


@pytest.fixture
def kept(monkeypatch):
    """What would have been stored; names are found by a list, not by the model."""
    rows, names = [], {"Asha": "name", "अनीता": "name"}

    class Session:
        def add(self, row):
            rows.append(row)

        async def commit(self):
            pass

    @asynccontextmanager
    async def session():
        yield Session()

    async def people(texts):
        return [(n, kind) for n, kind in names.items() if any(n in t for t in texts)]
    monkeypatch.setattr(trace.intel_db, "session", session)
    monkeypatch.setattr(hide, "people", people)
    return rows


async def _over():
    """Until what runs after an answer is done."""
    while trace._STORING:
        await asyncio.gather(*trace._STORING)


@pytest.mark.asyncio
async def test_steps_keep_their_order_and_time(kept):
    async with trace.flow("u1", "chat", {"message": "ATM near me"}, app="3.3.0+190") as f:
        trace.step("look", {"intent": "near"})
        await asyncio.sleep(0.02)

        async def beside():                                    # a lookup that runs beside others belongs to it too
            trace.step("tool", {"name": "nearby_places", "result": {"places": [{"name": "SBI ATM", "m": 140}]}})
        await asyncio.create_task(beside())
        f.knew(town="Pune", trip=None)
        f.out({"text": "SBI ATM, 140 m."}, model="gemini-flash")
    trace.step("too late")                                     # no flow runs here any more
    await _over()
    row, = kept
    assert [s["name"] for s in row.steps] == ["look", "tool"] and row.steps[0]["at"] <= row.steps[1]["at"]
    assert row.steps[1]["data"]["result"]["places"][0]["m"] == 140
    assert (row.id, row.feature, row.user_id, row.app_version, row.model) == (f.id, "chat", "u1", "3.3.0+190", "gemini-flash")
    assert row.state == {"town": "Pune"} and row.took_s >= 0.02
    assert row.kept_until - row.at == timedelta(days=30)


@pytest.mark.asyncio
async def test_who_wrote_it_cannot_be_read_from_it(kept):
    async with trace.flow("u1", "chat", {"message": "I am Asha, call me on 98204 51763"}) as f:
        trace.step("tool", {"name": "remind", "args": {"text": "Asha: call back"}, "result": {"ok": True}})
        f.knew(moment="अनीताला सांगा, नंबर ९८२०४ ५१७६३")
        f.out({"text": "Done, Asha. I will call +91 98204 51763."})
    await _over()
    row, = kept
    text = str([row.input, row.state, row.steps, row.output])
    for told in ("Asha", "अनीता", "98204", "51763", "९८२०४"):
        assert told not in text
    assert row.input == {"message": "I am [name], call me on [number]"}
    assert row.state == {"moment": "[name]ला सांगा, नंबर [number]"}


@pytest.mark.asyncio
async def test_without_the_model_that_finds_names_no_words_are_kept(kept, monkeypatch):
    async def not_now(texts):
        return None
    monkeypatch.setattr(hide, "people", not_now)
    async with trace.flow("u1", "chat", {"message": "I am Asha"}) as f:
        trace.step("tool", {"name": "remind", "args": {"text": "Asha"}})
        f.out({"text": "Hello Asha"}, model="m")
    await _over()
    row, = kept
    assert "Asha" not in str([row.input, row.state, row.steps, row.output])
    assert [s["name"] for s in row.steps] == ["tool"] and row.model == "m"


@pytest.mark.parametrize("told,left", [
    ("my card 4111 1111 1111 1234", "my card [number]"),
    ("PNR 8524163790 and 852-4163790", "PNR [number] and [number]"),
    ("write to asha.k@example.in or pay asha@okhdfcbank", "write to [mail] or pay [id]"),
    ("PAN ABCPS1234K, passport N4821937", "PAN [id], passport [id]"),
    ("key AIza" + "b1" * 18, "key [key]"),
    ("https://x.in/a?token=abc123&q=fort", "https://x.in/a?token=[key]&q=fort"),
    ("Authorization: Bearer abcdefghijklmnop1234", "Authorization: [key]"),
    ("12951 leaves on 2026-12-23 at 17:00 for ₹1,250, 18.9218, 72.8347", "12951 leaves on 2026-12-23 at 17:00 for ₹1,250, 18.9218, 72.8347"),
    ("Helplines: 112, 1363, 14416. Trains 12951, 12137.", "Helplines: 112, 1363, 14416. Trains 12951, 12137."),
])
def test_numbers_and_keys_are_masked_and_nothing_else(told, left):
    assert trace.masked(told) == left


def test_a_long_result_is_cut():
    out = trace.masked({"places": [{"name": f"Cafe {i}", "about": "x" * 5000} for i in range(40)], "bad": float("nan")})
    assert len(out["places"]) == trace.MOST + 1 and out["places"][-1] == "and 28 more"
    assert len(out["places"][0]["about"]) <= trace.LONGEST + 1 and out["bad"] is None


@pytest.mark.asyncio
async def test_a_flow_never_breaks_the_answer(monkeypatch, caplog):
    @asynccontextmanager
    async def gone():
        raise OSError("no database")
        yield

    async def people(texts):
        return []
    monkeypatch.setattr(trace.intel_db, "session", gone)
    monkeypatch.setattr(hide, "people", people)
    async with trace.flow("u1", "near", {"kind": "atm"}) as f:
        f.out({"places": 3})
    await _over()
    assert "not kept" in caplog.text
    with pytest.raises(ValueError):                            # what fails in the answer still reaches its caller
        async with trace.flow("u1", "near", {}):
            raise ValueError("no such kind")
    await _over()
