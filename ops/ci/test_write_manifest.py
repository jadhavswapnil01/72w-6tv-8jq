import hashlib
import json
import subprocess
import sys
from pathlib import Path

SCRIPT = Path(__file__).with_name("write_manifest.py")


def run(tmp_path, build, *, existing=None, notes="Faster chat\n\nFixes\n"):
    apk = tmp_path / "app-release.apk"
    apk.write_bytes(b"apk-bytes" * 10)
    (tmp_path / "notes.txt").write_text(notes, encoding="utf-8")
    out = tmp_path / "out"
    out.mkdir(exist_ok=True)
    if existing is not None:
        (out / "manifest.json").write_text(json.dumps({"min_build": 0, "latest": {"build": existing}}))
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--apk", str(apk), "--name", "2.1.0", "--build", str(build),
         "--notes", str(tmp_path / "notes.txt"), "--min-build", "20", "--out-dir", str(out)],
        capture_output=True, text=True), out


def test_writes_manifest_and_named_apk(tmp_path):
    r, out = run(tmp_path, 25)
    assert r.returncode == 0, r.stderr
    m = json.loads((out / "manifest.json").read_text())
    latest = m["latest"]
    assert m["min_build"] == 20 and latest["build"] == 25 and latest["name"] == "2.1.0"
    assert latest["notes"] == ["Faster chat", "Fixes"] and latest["size"] == 90
    assert latest["sha256"] == hashlib.sha256(b"apk-bytes" * 10).hexdigest()
    assert latest["file"] == "saarthi-25.apk" and (out / "saarthi-25.apk").read_bytes() == b"apk-bytes" * 10
    assert len(latest["token"]) >= 40


def test_refuses_a_build_that_is_not_newer(tmp_path):
    r, out = run(tmp_path, 25, existing=25)
    assert r.returncode == 1 and "not newer" in r.stderr
    assert not (out / "saarthi-25.apk").exists()


def test_keeps_the_published_minimum_build_when_none_is_given(tmp_path):
    apk = tmp_path / "a.apk"
    apk.write_bytes(b"x")
    (tmp_path / "n.txt").write_text("note")
    out = tmp_path / "out"
    out.mkdir()
    (out / "manifest.json").write_text(json.dumps({"min_build": 22, "latest": {"build": 24}}))
    r = subprocess.run([sys.executable, str(SCRIPT), "--apk", str(apk), "--name", "2.1.0", "--build", "25",
                        "--notes", str(tmp_path / "n.txt"), "--out-dir", str(out)], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    assert json.loads((out / "manifest.json").read_text())["min_build"] == 22
