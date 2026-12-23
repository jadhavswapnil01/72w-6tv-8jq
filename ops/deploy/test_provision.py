"""provision.sh with real openssl and tar, and a fake docker."""
import hashlib
import io
import json
import os
import subprocess
import sys
import tarfile
import gzip
from pathlib import Path

import pytest

from test_deploy import BASH, FAKE_DOCKER  # noqa: F401  (same bash lookup and fake docker)

HERE = Path(__file__).parent
PROVISION = HERE / "provision.sh"
pytestmark = pytest.mark.skipif(BASH is None, reason="needs bash")


def _openssl():
    for cand in (r"C:\Program Files\Git\usr\bin\openssl.exe", "openssl"):
        try:
            if subprocess.run([cand, "version"], capture_output=True).returncode == 0:
                return cand
        except OSError:
            continue
    return None


OPENSSL = _openssl()


def encrypt(data: bytes, passphrase: str) -> bytes:
    r = subprocess.run([OPENSSL, "enc", "-aes-256-cbc", "-pbkdf2", "-iter", "600000", "-pass", f"pass:{passphrase}"],
                       input=data, capture_output=True)
    assert r.returncode == 0, r.stderr
    return r.stdout


def tar_gz(files: dict) -> bytes:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as t:
        for name, text in files.items():
            raw = text.encode()
            info = tarfile.TarInfo(name)
            info.size = len(raw)
            t.addfile(info, io.BytesIO(raw))
    return buf.getvalue()


class Vm:
    def __init__(self, tmp):
        self.up, self.data, self.repo, self.fake = tmp / "up", tmp / "data", tmp / "repo", tmp / "fake"
        self.log = tmp / "calls.log"
        for d in (self.up, self.data, self.repo / "Backend", self.fake):
            d.mkdir(parents=True)
        (self.fake / "docker").write_text(FAKE_DOCKER.replace(
            '*"exec"*"dtid_mysql"*) [ -f "$FAKE_DIR/backup_fail" ] && exit 1; echo "-- mysql dump";;',
            '*"count(*)"*) cat "$FAKE_DIR/tables" 2>/dev/null || echo 0;;\n  *"exec"*"dtid_mysql"*) [ -f "$FAKE_DIR/backup_fail" ] && exit 1; cat > "$FAKE_DIR/restored.sql" 2>/dev/null; echo "-- mysql dump";;'),
            newline="\n")
        (self.fake / "docker").chmod(0o755)
        (self.fake / "python3").write_text(f'#!/bin/sh\nexec "{Path(sys.executable).as_posix()}" "$@"\n', newline="\n")
        (self.fake / "python3").chmod(0o755)              # Git Bash on Windows has none
        self.log.write_text("")

    def run(self, what, stdin="", env=None):
        e = dict(os.environ)
        e.update({
            "PATH": f"{self.fake.as_posix()}{os.pathsep}{e['PATH']}", "FAKE_DIR": self.fake.as_posix(),
            "FAKE_LOG": self.log.as_posix(), "SAARTHI_UPLOAD": self.up.as_posix(), "SAARTHI_DATA": self.data.as_posix(),
            "SAARTHI_REPO": self.repo.as_posix(),
        })
        e.update(env or {})
        return subprocess.run([BASH, PROVISION.as_posix(), what], input=stdin, capture_output=True, text=True, env=e)


@pytest.fixture
def vm(tmp_path):
    if OPENSSL is None:
        pytest.skip("needs openssl")
    return Vm(tmp_path)


def _own_models(vm, model: bytes, packed: bytes) -> None:
    files = {"model.onnx": packed, "tokenizer.json": b"{}", "labels.json": b"{}"}
    card = {"version": "v2", "files": {n: hashlib.sha256(b).hexdigest() for n, b in files.items()}}
    with tarfile.open(vm.up / "own-models.tar", "w") as t:
        for name, raw in {**files, "model.onnx": model, "card.json": json.dumps(card).encode()}.items():
            info = tarfile.TarInfo(f"reader/{name}")
            info.size = len(raw)
            t.addfile(info, io.BytesIO(raw))


def test_our_own_models_replace_the_old_ones_only_when_they_are_whole(vm):
    own = vm.data / "storage" / "models" / "small" / "own"
    (own / "reader").mkdir(parents=True)
    (own / "reader" / "model.onnx").write_bytes(b"old")
    _own_models(vm, b"cut off", b"new")
    r = vm.run("models")
    assert r.returncode == 1 and (own / "reader" / "model.onnx").read_bytes() == b"old", r.stdout + r.stderr
    _own_models(vm, b"new", b"new")
    r = vm.run("models")
    assert r.returncode == 0, r.stdout + r.stderr
    assert (own / "reader" / "model.onnx").read_bytes() == b"new" and "version v2" in r.stdout
    assert [p.name for p in own.iterdir()] == ["reader"], "nothing is left lying around"


def test_env_bundle_installs_settings_keys_and_merges_the_ngrok_details(vm):
    (vm.data / "env").mkdir()
    (vm.data / "env" / "compose.env").write_text("DB_ROOT_PASSWORD=keep\nNGROK_DOMAIN=old.example\n")
    bundle = tar_gz({".env.docker": "A=1\n", "firebase-key.json": '{"k":1}',
                     "compose.extra.env": "NGROK_DOMAIN=new.example\nCOMPOSE_PROFILES=tunnel\n"})
    (vm.up / "env.enc").write_bytes(encrypt(bundle, "correct horse"))
    r = vm.run("env", stdin="correct horse\n")
    assert r.returncode == 0, r.stdout + r.stderr
    assert (vm.data / "env" / ".env.docker").read_text() == "A=1\n"
    assert (vm.data / "secrets" / "firebase-key.json").read_text() == '{"k":1}'
    assert (vm.data / "secrets" / "google-search-key.json").read_text().strip() == "{}"  # absent in bundle: a stub
    compose = (vm.data / "env" / "compose.env").read_text().splitlines()
    assert "DB_ROOT_PASSWORD=keep" in compose and "NGROK_DOMAIN=new.example" in compose
    assert "NGROK_DOMAIN=old.example" not in compose and "COMPOSE_PROFILES=tunnel" in compose
    assert "correct horse" not in r.stdout + r.stderr


def test_a_wrong_passphrase_changes_nothing(vm):
    (vm.up / "env.enc").write_bytes(encrypt(tar_gz({".env.docker": "A=1\n"}), "right"))
    r = vm.run("env", stdin="wrong\n")
    assert r.returncode != 0
    assert not (vm.data / "env" / ".env.docker").exists()


def test_a_bundle_without_the_settings_file_is_refused(vm):
    (vm.up / "env.enc").write_bytes(encrypt(tar_gz({"other.txt": "x"}), "p"))
    r = vm.run("env", stdin="p\n")
    assert r.returncode != 0 and ".env.docker" in r.stdout + r.stderr


def test_weights_are_unpacked_into_the_backend_folder(vm):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w") as t:
        raw = b"weights"
        info = tarfile.TarInfo("severity_model_bert/model_weights.pt")
        info.size = len(raw)
        t.addfile(info, io.BytesIO(raw))
    (vm.up / "weights.tar").write_bytes(buf.getvalue())
    r = vm.run("weights")
    assert r.returncode == 0, r.stdout + r.stderr
    assert (vm.repo / "Backend" / "severity_model_bert" / "model_weights.pt").read_bytes() == b"weights"


def test_a_database_dump_is_restored_into_an_empty_database(vm):
    (vm.up / "db_dump.sql.gz.enc").write_bytes(encrypt(gzip.compress(b"CREATE TABLE t(a int);"), "p"))
    r = vm.run("database", stdin="p\n")
    assert r.returncode == 0, r.stdout + r.stderr
    assert (vm.fake / "restored.sql").read_text() == "CREATE TABLE t(a int);"


def test_a_database_that_already_has_tables_is_not_overwritten(vm):
    (vm.fake / "tables").write_text("12")
    (vm.up / "db_dump.sql.gz.enc").write_bytes(encrypt(gzip.compress(b"x"), "p"))
    r = vm.run("database", stdin="p\n")
    assert r.returncode != 0 and "12 tables" in r.stdout + r.stderr
    assert not (vm.fake / "restored.sql").exists()
