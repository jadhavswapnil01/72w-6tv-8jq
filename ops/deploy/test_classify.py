import subprocess
import sys
from pathlib import Path

SCRIPT = Path(__file__).with_name("classify.py")


def plan(*paths, extra=()):
    r = subprocess.run([sys.executable, str(SCRIPT), *extra], input="\n".join(paths), capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return dict(line.split("=", 1) for line in r.stdout.split())


def test_documents_tests_app_and_workflows_do_not_touch_the_server():
    p = plan("docs/x.md", "Frontend/tourist_safety/lib/main.dart", ".github/workflows/ci.yml",
             "Backend/test/test_x.py", "Backend/README.md", "ops/deploy/deploy.sh", "Backend/requirements-dev.txt")
    assert p == {"backend": "none", "stack": "0", "nginx": "0", "backup": "0"}


def test_python_code_means_rebuild_the_image_and_recreate_only_the_app_containers():
    p = plan("Backend/server/routers/chat.py", "Backend/tourist_safety_chatbot/core/graph.py")
    assert (p["backend"], p["stack"], p["nginx"], p["backup"]) == ("code", "0", "0", "0")


def test_new_dependencies_or_a_dockerfile_mean_a_deps_rebuild_with_a_backup():
    for path in ("Backend/requirements.txt", "Backend/Dockerfile", "Backend/Dockerfile.worker"):
        p = plan(path, "Backend/server/main.py")
        assert (p["backend"], p["backup"]) == ("deps", "1"), path


def test_a_compose_change_recreates_the_stack_and_an_nginx_change_only_reloads_nginx():
    assert plan("Backend/docker-compose.prod.yml")["stack"] == "1"
    p = plan("Backend/nginx/nginx.conf")
    assert (p["nginx"], p["backend"], p["stack"]) == ("1", "none", "0")


def test_a_schema_change_takes_a_backup_first():
    for path in ("Backend/server/schema_upgrade.py", "Backend/server/db.py", "Backend/server/chat/models.py"):
        p = plan(path)
        assert (p["backend"], p["backup"]) == ("code", "1"), path


def test_the_first_deploy_builds_everything():
    p = plan(extra=["--all"])
    assert (p["backend"], p["stack"], p["nginx"], p["backup"]) == ("deps", "1", "1", "0")


def test_blank_lines_and_windows_slashes_are_tolerated():
    assert plan("", "Backend\\server\\main.py")["backend"] == "code"
