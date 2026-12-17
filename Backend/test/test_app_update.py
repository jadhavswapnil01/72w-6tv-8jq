"""App update endpoints: what the version check says and who may download the APK."""
import json

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from server.routers import app_update

TOKEN = "t" * 43


@pytest.fixture
def releases(tmp_path, monkeypatch):
    monkeypatch.setattr(app_update, "RELEASES_DIR", tmp_path)
    return tmp_path


@pytest.fixture
def client(releases):
    app = FastAPI()
    app.include_router(app_update.router)
    return TestClient(app)


def publish(releases, build=25, min_build=0, file="saarthi-25.apk", token=TOKEN, body=b"APK-BYTES"):
    (releases / file).write_bytes(body) if "/" not in file and ".." not in file else None
    (releases / "manifest.json").write_text(json.dumps({
        "min_build": min_build,
        "latest": {"build": build, "name": "2.1.0", "notes": ["Faster chat", "Fixes"], "sha256": "ab" * 32,
                   "size": len(body), "file": file, "token": token},
    }), encoding="utf-8")


def test_no_release_published_means_no_update(client):
    j = client.get("/app/version", params={"build": 20}).json()
    assert j["update_available"] is False and j["required"] is False and j["url"] is None


def test_older_build_is_offered_the_latest_without_revealing_the_file_path(client, releases):
    publish(releases)
    r = client.get("/app/version", params={"build": 20})
    j = r.json()
    assert j["update_available"] is True and j["required"] is False
    assert j["latest_build"] == 25 and j["latest_name"] == "2.1.0" and j["notes"] == ["Faster chat", "Fixes"]
    assert j["url"] == f"/app/download/{TOKEN}" and j["sha256"] == "ab" * 32 and j["size"] == 9
    assert "saarthi-25.apk" not in r.text and str(releases) not in r.text


def test_current_build_gets_nothing(client, releases):
    publish(releases)
    body = client.get("/app/version", params={"build": 25}).json()
    assert body["update_available"] is False
    # Still says what this version brought, for the update page.
    assert body["recent"][0] == {"build": 25, "name": "2.1.0", "notes": ["Faster chat", "Fixes"]}


def test_build_below_the_minimum_must_update(client, releases):
    publish(releases, min_build=22)
    assert client.get("/app/version", params={"build": 21}).json()["required"] is True
    assert client.get("/app/version", params={"build": 22}).json()["required"] is False


def test_download_needs_the_release_token(client, releases):
    publish(releases)
    ok = client.get(f"/app/download/{TOKEN}")
    assert ok.status_code == 200 and ok.content == b"APK-BYTES"
    assert ok.headers["content-type"] == "application/vnd.android.package-archive"
    assert client.get("/app/download/" + "x" * 43).status_code == 404


def test_a_manifest_pointing_outside_the_releases_folder_serves_nothing(client, releases):
    publish(releases, file="../secret.txt")
    assert client.get(f"/app/download/{TOKEN}").status_code == 404
