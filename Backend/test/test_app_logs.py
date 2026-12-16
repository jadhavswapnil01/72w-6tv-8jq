"""Diagnostic log upload: accepted lines reach the output with the APPLOG prefix, abuse is refused."""
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from server.routers import app_logs


@pytest.fixture
def client(monkeypatch):
    app_logs._recent.clear()
    seen = []
    monkeypatch.setattr(app_logs, "_emit", seen.append)
    app = FastAPI()
    app.include_router(app_logs.router)
    c = TestClient(app)
    c.seen = seen
    return c


def body(**over):
    b = {"device": "abc123", "app_build": 106, "os": "Android 14", "model": "Pixel", "lines": ["one", "two"]}
    b.update(over)
    return b


def test_lines_are_written_with_the_prefix(client):
    r = client.post("/app/logs", json=body())
    assert r.status_code == 200 and r.json() == {"accepted": 2}
    assert client.seen[0].startswith("APPLOG device=abc123 build=106 ")
    assert client.seen[0].endswith("| one")


def test_control_characters_cannot_forge_a_second_line(client):
    client.post("/app/logs", json=body(lines=["a\nAPPLOG device=evil | b"]))
    assert len(client.seen) == 1 and "\n" not in client.seen[0]


def test_long_lines_are_cut(client):
    client.post("/app/logs", json=body(lines=["x" * 5000]))
    assert len(client.seen[0]) < 900


@pytest.mark.parametrize("bad", [
    body(device="has space"),
    body(device=""),
    body(lines=["x"] * (app_logs.MAX_LINES + 1)),
    {"device": "abc"},
])
def test_bad_bodies_are_refused(client, bad):
    assert client.post("/app/logs", json=bad).status_code == 422
    assert client.seen == []


def test_uploads_are_limited_per_address(client):
    codes = [client.post("/app/logs", json=body()).status_code for _ in range(app_logs.UPLOADS_PER_HOUR + 1)]
    assert codes[:-1] == [200] * app_logs.UPLOADS_PER_HOUR and codes[-1] == 429
