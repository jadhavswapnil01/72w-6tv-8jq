"""What the public log of `diagnose` may show: no person, no address, no key."""
import os
import subprocess
from pathlib import Path

import pytest

from test_deploy import BASH, FAKE_DOCKER

HERE = Path(__file__).parent
pytestmark = pytest.mark.skipif(BASH is None, reason="needs bash")


def test_nobody_can_be_found_from_a_public_log():
    readable = ["12:34:56 GET /health 200 in 0.3 s", "15:25:42.123456 chat: answered in 17.72 s, sure to 0.93412"]
    lines = ["from 49.36.101.7 and 2401:4900:1c5a:9d2b:1:2:3:4", "mail to asha.k@example.com, call +91 98765 43210",
             "token=abc123 password: hunter2", "eyJhbGciOi.eyJzdWIiOi.c2ln",
             # where somebody is, in every way a log can say it, and who they are
             "GET /v2/near?lat=26.92391&lng=75.82671&kind=atm 200 in 0.3 s", "GET /v2/geo?q=14%20Lotus%20Lane 200",
             "{'lat': 26.9239, \"lng\": 75.8267, 'user_lon': 75.8}", "Location(latitude=26.92, longitude=75.83)",
             "prefetch: no city at 26.924,75.827", "[parameters: (75.826712, 26.923911, 500)]", "stopped at 26.92391 for long",
             "/route/v1/foot/75.82671,26.92391;75.83,26.93", "GET /tourists/DTID-1A2B3C4D5E6F7081/score 200"]
    r = subprocess.run([BASH, "-c", f". '{(HERE / 'scrub.sh').as_posix()}'; scrub"], input="\n".join(readable + lines), text=True,
                       capture_output=True)
    out = r.stdout.splitlines()
    assert out[:2] == readable, "times and codes stay readable"
    assert out[6].startswith("GET /v2/near?lat=") and out[6].endswith("200 in 0.3 s"), "what was asked and how it went, too"
    for hidden in ("49.36", "2401:", "asha", "98765", "abc123", "hunter2", "eyJ", "26.9", "75.8", "Lotus", "1A2B"):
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
