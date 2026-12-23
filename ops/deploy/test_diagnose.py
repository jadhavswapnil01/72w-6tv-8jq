"""What the public log of `diagnose` may show: no person, no address, no key."""
import os
import subprocess
from pathlib import Path

import pytest

from test_deploy import BASH, FAKE_DOCKER

HERE = Path(__file__).parent
pytestmark = pytest.mark.skipif(BASH is None, reason="needs bash")


def test_nobody_can_be_found_from_a_public_log():
    lines = ["12:34:56 GET /health 200 in 0.3 s", "from 49.36.101.7 and 2401:4900:1c5a:9d2b:1:2:3:4",
             "mail to asha.k@example.com, call +91 98765 43210", "token=abc123 password: hunter2", "eyJhbGciOi.eyJzdWIiOi.c2ln"]
    r = subprocess.run([BASH, "-c", f". '{(HERE / 'scrub.sh').as_posix()}'; scrub"], input="\n".join(lines), text=True, capture_output=True)
    out = r.stdout.splitlines()
    assert out[0] == lines[0], "times and codes stay readable"
    for hidden in ("49.36", "2401:", "asha", "98765", "abc123", "hunter2", "eyJ"):
        assert hidden not in r.stdout, hidden


def test_it_says_which_models_are_there(tmp_path):
    own = tmp_path / "data" / "storage" / "models" / "small" / "own" / "reader"
    own.mkdir(parents=True)
    (own / "card.json").write_text('{\n "job": "reader",\n "version": "1977cff5c32b"\n}')
    (own.parents[1] / "embeddinggemma-2").mkdir()
    (tmp_path / "repo" / "Backend").mkdir(parents=True)
    fake = tmp_path / "fake"
    fake.mkdir()
    (fake / "docker").write_text(FAKE_DOCKER, newline="\n")
    (fake / "docker").chmod(0o755)
    env = {**os.environ, "PATH": f"{fake.as_posix()}{os.pathsep}{os.environ['PATH']}", "FAKE_DIR": fake.as_posix(),
           "FAKE_LOG": (tmp_path / "log").as_posix(), "SAARTHI_DATA": (tmp_path / "data").as_posix(),
           "SAARTHI_REPO": (tmp_path / "repo").as_posix()}
    r = subprocess.run([BASH, (HERE / "diagnose.sh").as_posix(), "backend", "5", "10"], capture_output=True, text=True, env=env)
    assert "small models: embeddinggemma-2 | our reader: 1977cff5c32b | our checker: not here" in r.stdout, r.stdout + r.stderr
