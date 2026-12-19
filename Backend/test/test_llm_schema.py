"""A schema the model API cannot enforce ("too many states") falls back to plain JSON mode (intel/llm/run.py).

    docker exec -w /app dtid_backend python -m pytest test/test_llm_schema.py -q
"""
import asyncio

from server.intel.common import cache
from server.intel.llm import run


def test_recognises_the_schema_errors():
    assert run._schema_too_big("The specified schema produces a constraint that has too many states for serving.")
    assert run._schema_too_big("Schema is too complex")
    assert not run._schema_too_big("Thinking level is not supported for this model")
    assert not run._schema_too_big("API key not valid")


def test_loose_payload_keeps_json_but_drops_the_schema(monkeypatch):
    async def off(k):
        return None
    monkeypatch.setattr(cache, "get_json", off)
    spec = run.TASKS["trip_import"]
    schema = {"type": "object", "properties": {"a": {"type": "string"}}}

    async def go(strict):
        return await run._payload("gemini-3.8-flash", [{"role": "user", "parts": [{"text": "x"}]}], None, spec,
                                  schema, None, None, None, None, strict=strict)
    strict = asyncio.run(go(True))["generationConfig"]
    loose = asyncio.run(go(False))["generationConfig"]
    assert strict["responseJsonSchema"] == schema and strict["responseMimeType"] == "application/json"
    assert "responseJsonSchema" not in loose and loose["responseMimeType"] == "application/json"


def test_the_api_gets_the_same_fields_without_the_limits():
    import json
    from server.intel.trips.extract import Extracted
    wire = run.wire_schema(Extracted)
    text = json.dumps(wire)
    for gone in ("maxLength", "maxItems", "anyOf", "$ref", '"null"'):
        assert gone not in text
    item = wire["properties"]["items"]["items"]
    assert item["properties"]["kind"]["enum"] == ["travel", "stay", "visit"]
    assert item["required"] == ["kind"]
    assert item["properties"]["origin"]["properties"]["name"]["type"] == "string"
    assert "PNR" in item["properties"]["ref"]["description"]


def test_overlong_answers_are_trimmed_not_thrown_away():
    from server.intel.trips.extract import Extracted
    raw = {"items": [{"kind": "visit", "place": {"name": "x" * 500}, "notes": "n" * 900}] * 100}
    data = Extracted.model_validate(run.fit(Extracted, raw))
    assert len(data.items) == 80
    assert len(data.items[0].place.name) == 160 and len(data.items[0].notes) == 200
