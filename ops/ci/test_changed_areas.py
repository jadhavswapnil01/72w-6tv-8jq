import subprocess
import sys
from pathlib import Path

SCRIPT = Path(__file__).with_name("changed_areas.py")


def run(*paths, args=()):
    r = subprocess.run([sys.executable, str(SCRIPT), *args], input="\n".join(paths), capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return dict(line.split("=") for line in r.stdout.split())


def test_ops_only_change_runs_no_heavy_job():
    assert run("ops/gcp/bootstrap.sh", ".github/workflows/deploy.yml") == {"backend": "false", "flutter": "false", "kotlin": "false"}


def test_server_deploy_files_are_checked_by_ops_not_by_the_backend_tests():
    assert run("Backend/docker-compose.prod.yml", "Backend/nginx/nginx.conf", "Backend/README.md")["backend"] == "false"


def test_backend_code_runs_backend_tests_only():
    assert run("Backend/server/routers/auth.py") == {"backend": "true", "flutter": "false", "kotlin": "false"}
    assert run("Backend/docker-compose.yml")["backend"] == "true"


def test_app_code_runs_flutter_but_not_kotlin():
    assert run("Frontend/tourist_safety/lib/main.dart") == {"backend": "false", "flutter": "true", "kotlin": "false"}


def test_native_android_change_runs_kotlin_too():
    r = run("Frontend/tourist_safety/packages/saarthi_core/android/src/main/kotlin/A.kt")
    assert r["flutter"] == "true" and r["kotlin"] == "true"
    assert run("Frontend/tourist_safety/android/app/build.gradle.kts")["kotlin"] == "true"


def test_the_ci_file_itself_runs_everything_and_unknown_base_runs_everything():
    assert set(run(".github/workflows/ci.yml").values()) == {"true"}
    assert set(run(args=["--all"]).values()) == {"true"}


def test_nothing_changed_runs_nothing():
    assert set(run().values()) == {"false"}
