"""deploy.sh and publish_release.sh against a real git repository and a fake `docker` / `curl`.

The fakes log every call. `health_fail` in the fakes directory makes the health check fail until the previous image
is tagged back (which is what a rollback does).
"""
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

HERE = Path(__file__).parent
DEPLOY = HERE / "deploy.sh"
PUBLISH = HERE / "publish_release.sh"


def _bash():
    for cand in (os.environ.get("BASH"), r"C:\Program Files\Git\bin\bash.exe", shutil.which("bash")):
        if cand and Path(cand).exists() and "System32" not in cand:
            return cand
    return None


BASH = _bash()
pytestmark = pytest.mark.skipif(BASH is None, reason="needs bash")

FAKE_DOCKER = """#!/usr/bin/env bash
echo "docker $*" >> "$FAKE_LOG"
case "$*" in
  *"image inspect"*) [ -f "$FAKE_DIR/no_images" ] && exit 1; exit 0;;
  *"tag saarthi-backend:prev"*) rm -f "$FAKE_DIR/health_fail";;
  *"exec"*"dtid_mysql"*) [ -f "$FAKE_DIR/backup_fail" ] && exit 1; echo "-- mysql dump";;
  *" build "*) [ -f "$FAKE_DIR/build_fail" ] && exit 1;;
  *"exec"*"dtid_postgres"*) echo "-- postgres dump";;
esac
exit 0
"""
FAKE_CURL = """#!/usr/bin/env bash
[ -f "$FAKE_DIR/health_fail" ] && exit 22
exit 0
"""


def git(cwd, *args):
    r = subprocess.run(["git", "-C", str(cwd), "-c", "user.name=t", "-c", "user.email=t@t", *args],
                       capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return r.stdout.strip()


class Box:
    def __init__(self, tmp):
        self.tmp = tmp
        self.origin, self.work, self.repo = tmp / "origin.git", tmp / "work", tmp / "vm" / "repo"
        self.data, self.state, self.fake = tmp / "vm" / "data", tmp / "vm" / "state", tmp / "fake"
        self.log = tmp / "calls.log"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(self.origin)], check=True)
        subprocess.run(["git", "init", "-q", "-b", "main", str(self.work)], check=True)
        git(self.work, "remote", "add", "origin", str(self.origin))
        self.fake.mkdir(parents=True)
        (self.data / "env").mkdir(parents=True)
        (self.data / "env" / "compose.env").write_text("DB_ROOT_PASSWORD=x\nPG_PASSWORD=y\n")
        (self.data / "env" / ".env.docker").write_text("A=1\n")
        (self.data / "secrets").mkdir()
        for key in ("firebase-key.json", "google-search-key.json"):
            (self.data / "secrets" / key).write_text("{}")
        for name, body in (("docker", FAKE_DOCKER), ("curl", FAKE_CURL)):
            (self.fake / name).write_text(body, newline="\n")
            (self.fake / name).chmod(0o755)
        self.log.write_text("")
        self.commit({"Backend/docker-compose.prod.yml": "v1", "Backend/server/main.py": "v1", "docs/a.md": "v1"})
        subprocess.run(["git", "clone", "-q", str(self.origin), str(self.repo)], check=True)

    def commit(self, files):
        for path, text in files.items():
            f = self.work / path
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(text)
        git(self.work, "add", "-A")
        git(self.work, "commit", "-q", "-m", "change")
        git(self.work, "push", "-q", "origin", "main")
        return git(self.work, "rev-parse", "HEAD")

    def run(self, *args, env=None):
        e = dict(os.environ)
        e.update({
            "PATH": f"{self.fake.as_posix()}{os.pathsep}{e['PATH']}",
            "FAKE_DIR": self.fake.as_posix(), "FAKE_LOG": self.log.as_posix(),
            "SAARTHI_REPO": self.repo.as_posix(), "SAARTHI_DATA": self.data.as_posix(),
            "SAARTHI_STATE": self.state.as_posix(), "PYTHON": Path(sys.executable).as_posix(), "CURL": (self.fake / "curl").as_posix(), "HEALTH_TIMEOUT": "3", "HEALTH_INTERVAL": "1",
        })
        e.update(env or {})
        return subprocess.run([BASH, DEPLOY.as_posix(), *args], capture_output=True, text=True, env=e)

    def calls(self):
        return self.log.read_text().splitlines()

    def deployed(self):
        f = self.state / "deployed_sha"
        return f.read_text().strip() if f.exists() else None


@pytest.fixture
def box(tmp_path):
    return Box(tmp_path)


def deployed_first(box):
    r = box.run()
    assert r.returncode == 0, r.stdout + r.stderr
    box.log.write_text("")


def test_first_deploy_builds_and_starts_everything_and_remembers_the_version(box):
    r = box.run()
    assert r.returncode == 0, r.stdout + r.stderr
    calls = "\n".join(box.calls())
    assert "build" in calls and "up -d --remove-orphans" in calls
    assert "dtid_mysql" not in calls  # nothing to back up yet
    assert box.deployed() == git(box.work, "rev-parse", "HEAD")
    assert (box.repo / "Backend" / ".env.docker").read_text() == "A=1\n"


def test_a_change_that_only_touches_docs_leaves_the_containers_alone(box):
    deployed_first(box)
    sha = box.commit({"docs/a.md": "v2", "Frontend/x.dart": "1"})
    r = box.run()
    assert r.returncode == 0, r.stdout + r.stderr
    assert box.calls() == []
    assert box.deployed() == sha


def test_a_code_change_rebuilds_and_recreates_only_the_app_containers(box):
    deployed_first(box)
    box.commit({"Backend/server/main.py": "v2"})
    r = box.run()
    assert r.returncode == 0, r.stdout + r.stderr
    calls = "\n".join(box.calls())
    assert "build backend worker" in calls
    assert "up -d --no-deps backend worker scheduler" in calls
    assert "--remove-orphans" not in calls and "dtid_mysql" not in calls
    # nginx must look the recreated backend up again, or the health check never reaches it.
    assert calls.index("nginx -s reload") > calls.index("up -d --no-deps backend worker scheduler")


def test_a_schema_change_takes_a_backup_before_anything_is_rebuilt(box):
    deployed_first(box)
    box.commit({"Backend/server/schema_upgrade.py": "v2"})
    r = box.run()
    assert r.returncode == 0, r.stdout + r.stderr
    calls = box.calls()
    dump = next(i for i, c in enumerate(calls) if "dtid_mysql" in c)
    build = next(i for i, c in enumerate(calls) if " build " in c)
    assert dump < build
    dumps = sorted((box.data / "backups").glob("*.sql.gz"))
    assert dumps and all(f.stat().st_size > 0 for f in dumps)


def test_a_failed_backup_stops_the_deploy_before_it_changes_anything(box):
    deployed_first(box)
    old = box.deployed()
    box.commit({"Backend/server/db.py": "v2"})
    (box.fake / "backup_fail").write_text("")
    r = box.run()
    assert r.returncode != 0
    assert not any(" build " in c or " up " in c for c in box.calls())
    assert box.deployed() == old
    assert git(box.repo, "rev-parse", "HEAD") == old


def test_a_failed_build_leaves_the_running_version_and_puts_the_checkout_back(box):
    deployed_first(box)
    old = box.deployed()
    box.commit({"Backend/requirements.txt": "torch\n"})
    (box.fake / "build_fail").write_text("")
    r = box.run()
    assert r.returncode == 1, r.stdout + r.stderr
    calls = "\n".join(box.calls())
    assert " up " not in calls
    assert "tag saarthi-worker:prev saarthi-worker:local" in calls
    assert box.deployed() == old
    assert git(box.repo, "rev-parse", "HEAD") == old
    assert "did not build" in r.stdout + r.stderr


def test_only_the_seven_newest_backups_are_kept(box):
    deployed_first(box)
    backups = box.data / "backups"
    backups.mkdir(parents=True, exist_ok=True)
    for i in range(10):
        (backups / f"dtid_db-2020010{i}T000000-aaaaaaa.sql.gz").write_bytes(b"x")
    box.commit({"Backend/server/db.py": "v2"})
    assert box.run().returncode == 0
    assert len([f for f in backups.glob("dtid_db-*.sql.gz")]) == 7


def test_a_backup_writes_down_how_it_went(box):
    note = box.data / "storage" / "backup.json"

    def backup(**env):
        r = subprocess.run([BASH, (HERE / "backup.sh").as_posix()], capture_output=True, text=True, env={
            **os.environ, "PATH": f"{box.fake.as_posix()}{os.pathsep}{os.environ['PATH']}", "FAKE_DIR": box.fake.as_posix(),
            "FAKE_LOG": box.log.as_posix(), "SAARTHI_DATA": box.data.as_posix(), "PYTHON": Path(sys.executable).as_posix(),
            "CURL": (box.fake / "curl").as_posix(), **env})
        return r.returncode, json.loads(note.read_text())
    code, said = backup()
    assert (code, said["copied"], said["whole"]) == (0, "nowhere", True)
    assert backup(BACKUP_BUCKET="b")[1]["copied"] == "no"                # the machine gave no token
    (box.fake / "curl").write_text("#!/usr/bin/env bash\necho '{\"access_token\": \"t\"}'\n", newline="\n")
    assert backup(BACKUP_BUCKET="b")[1]["copied"] == "yes"
    good = json.loads(note.read_text())["at"]
    (box.fake / "backup_fail").write_text("")
    code, said = backup()
    assert code == 1 and said["at"] == good and said["failed_at"] >= good


def test_an_unhealthy_version_is_rolled_back_to_the_previous_images_and_code(box):
    deployed_first(box)
    old = box.deployed()
    box.commit({"Backend/server/main.py": "broken"})
    (box.fake / "health_fail").write_text("")
    r = box.run()
    assert r.returncode == 1, r.stdout + r.stderr
    assert "tag saarthi-backend:prev saarthi-backend:local" in "\n".join(box.calls())
    assert box.deployed() == old
    assert git(box.repo, "rev-parse", "HEAD") == old
    assert "rolled back" in (r.stdout + r.stderr).lower()


def test_deploying_the_version_that_is_already_running_does_nothing(box):
    deployed_first(box)
    r = box.run()
    assert r.returncode == 0 and box.calls() == []
    assert "already" in (r.stdout + r.stderr).lower()


def test_it_refuses_to_run_before_bootstrap_has_made_the_settings(box):
    (box.data / "env" / "compose.env").unlink()
    r = box.run()
    assert r.returncode != 0 and "bootstrap" in (r.stdout + r.stderr).lower()


def test_publish_release_installs_the_uploaded_apk_into_the_manifest(tmp_path):
    up, data = tmp_path / "up", tmp_path / "data"
    up.mkdir()
    (up / "saarthi.apk").write_bytes(b"apk-bytes")
    (up / "notes.txt").write_text("Faster chat\n")
    env = dict(os.environ, SAARTHI_DATA=data.as_posix(), SAARTHI_UPLOAD=up.as_posix(), PYTHON=sys.executable)
    r = subprocess.run([BASH, PUBLISH.as_posix(), "--name", "2.1.0", "--build", "120", "--min-build", "100"],
                       capture_output=True, text=True, env=env)
    assert r.returncode == 0, r.stdout + r.stderr
    m = json.loads((data / "storage" / "app_releases" / "manifest.json").read_text())
    assert m["latest"]["build"] == 120 and m["min_build"] == 100
    assert (data / "storage" / "app_releases" / "saarthi-120.apk").read_bytes() == b"apk-bytes"
    assert not (up / "saarthi.apk").exists()  # the upload is removed once published


def test_it_refuses_to_start_when_a_key_file_is_missing_because_docker_would_make_a_folder_of_it(box):
    (box.data / "secrets" / "firebase-key.json").unlink()
    r = box.run()
    assert r.returncode != 0 and "firebase-key.json" in (r.stdout + r.stderr)
    assert box.calls() == []


def test_force_rebuilds_everything_even_for_the_version_that_already_runs(box):
    deployed_first(box)
    r = box.run(env={"FORCE": "1"})
    assert r.returncode == 0, r.stdout + r.stderr
    assert "up -d --remove-orphans" in "\n".join(box.calls())


def test_rollback_redeploys_the_version_that_ran_before_the_current_one(box):
    first = box.commit({"Backend/server/main.py": "v1b"})
    assert box.run(first).returncode == 0
    second = box.commit({"Backend/server/main.py": "v2"})
    assert box.run(second).returncode == 0
    box.log.write_text("")
    r = box.run("--rollback")
    assert r.returncode == 0, r.stdout + r.stderr
    assert box.deployed() == first
    assert "build backend worker" in "\n".join(box.calls())


def test_rollback_with_no_earlier_version_says_so(box):
    deployed_first(box)
    r = box.run("--rollback")
    assert r.returncode != 0 and "no earlier" in (r.stdout + r.stderr).lower()
    assert box.calls() == []


def test_restart_restarts_only_the_app_containers_and_waits_for_health(box):
    deployed_first(box)
    r = box.run("--restart")
    assert r.returncode == 0, r.stdout + r.stderr
    calls = "\n".join(box.calls())
    assert "restart backend worker scheduler" in calls and " build " not in calls
    assert calls.index("nginx -s reload") > calls.index("restart backend worker scheduler")


def test_status_reports_the_running_version_and_changes_nothing(box):
    deployed_first(box)
    r = box.run("--status")
    assert r.returncode == 0
    assert box.deployed()[:7] in r.stdout
    assert all(" ps" in c for c in box.calls())
