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
