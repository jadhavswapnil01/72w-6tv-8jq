import io
import os
import subprocess
import sys
import tarfile
from pathlib import Path

import pytest

SCRIPT = Path(__file__).with_name("make_storage_bundle.py")


def _openssl():
    for cand in (r"C:\Program Files\Git\usr\bin\openssl.exe", "openssl"):
        try:
            if subprocess.run([cand, "version"], capture_output=True).returncode == 0:
                return cand
        except OSError:
            continue


OPENSSL = _openssl()
pytestmark = pytest.mark.skipif(OPENSSL is None, reason="needs openssl")


def project(tmp):
    b = tmp / "proj" / "Backend"
    (b / "secrets").mkdir(parents=True)
    (b / "severity_model_bert").mkdir()
    (b / "severity_model_bert" / "model_weights.pt").write_bytes(b"sev")
    (b / "radius_model_bert").mkdir()
    (b / "radius_model_bert" / "model_weights.pt").write_bytes(b"rad")
    (b / "category_encoder.pkl").write_bytes(b"enc")
    (b / ".env.docker").write_text("SECRET_A=1\n")
    (b / "secrets" / "fb-original.json").write_text('{"fb":1}')
    (b / "secrets" / "gs-original.json").write_text('{"gs":1}')
    (b / "docker-compose.yml").write_text(
        "      - ./secrets/fb-original.json:/app/firebase-key.json:ro\n"
        "      - ./secrets/gs-original.json:/app/google-search-key.json:ro\n")
    return tmp / "proj"


def run(root, out, *extra, passphrase="pw one two"):
    env = dict(os.environ, BUNDLE_PASSPHRASE=passphrase, OPENSSL=OPENSSL)
    return subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), "--out", str(out), *extra],
                          capture_output=True, text=True, env=env)


def decrypt(path, passphrase="pw one two"):
    r = subprocess.run([OPENSSL, "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "600000", "-pass", f"pass:{passphrase}",
                        "-in", str(path)], capture_output=True)
    assert r.returncode == 0, r.stderr
    return r.stdout


def test_bundle_holds_weights_and_an_encrypted_settings_archive_the_vm_can_read(tmp_path):
    root, out = project(tmp_path), tmp_path / "out"
    r = run(root, out, "--ngrok-domain", "x.example", "--ngrok-token", "tok123")
    assert r.returncode == 0, r.stdout + r.stderr
    names = tarfile.open(out / "weights.tar").getnames()
    assert {"severity_model_bert/model_weights.pt", "radius_model_bert/model_weights.pt", "category_encoder.pkl"} <= set(names)
    t = tarfile.open(fileobj=io.BytesIO(decrypt(out / "env.enc")), mode="r:gz")
    assert set(t.getnames()) == {".env.docker", "firebase-key.json", "google-search-key.json", "compose.extra.env"}
    assert t.extractfile("firebase-key.json").read() == b'{"fb":1}'
    extra = t.extractfile("compose.extra.env").read().decode()
    assert "NGROK_DOMAIN=x.example" in extra and "NGROK_AUTHTOKEN=tok123" in extra and "COMPOSE_PROFILES=tunnel" in extra


def test_the_summary_never_prints_secret_values_or_the_passphrase(tmp_path):
    r = run(project(tmp_path), tmp_path / "out", "--ngrok-domain", "x.example", "--ngrok-token", "tok123")
    text = r.stdout + r.stderr
    assert "tok123" not in text and "pw one two" not in text and "SECRET_A" not in text
    assert "env.enc" in text and "weights.tar" in text


def test_a_missing_settings_file_stops_instead_of_making_a_bundle_the_vm_would_reject(tmp_path):
    root = project(tmp_path)
    (root / "Backend" / ".env.docker").unlink()
    r = run(root, tmp_path / "out")
    assert r.returncode != 0 and ".env.docker" in r.stdout + r.stderr
    assert not (tmp_path / "out" / "env.enc").exists()


def test_the_output_folder_must_be_outside_the_project(tmp_path):
    root = project(tmp_path)
    r = run(root, root / "bundle")
    assert r.returncode != 0 and "outside" in (r.stdout + r.stderr).lower()


def test_an_existing_bundle_is_not_overwritten_without_force(tmp_path):
    root, out = project(tmp_path), tmp_path / "out"
    assert run(root, out).returncode == 0
    assert run(root, out).returncode != 0
    assert run(root, out, "--force").returncode == 0
