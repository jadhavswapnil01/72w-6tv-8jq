"""flutter_check: CI fails only on test failures that are not in the known-failure baseline."""
import json
import subprocess
import sys
from pathlib import Path

CHECK = Path(__file__).with_name("flutter_check.py")


def machine(*results, suite="/home/runner/work/x/Frontend/tourist_safety/test/a_test.dart"):
    """flutter test --machine output for tests [(name, result)], one suite."""
    lines = [{"type": "suite", "suite": {"id": 0, "path": suite}}]
    for i, (name, result) in enumerate(results, start=1):
        lines.append({"type": "testStart", "test": {"id": i, "name": name, "suiteID": 0}})
        lines.append({"type": "testDone", "testID": i, "result": result, "hidden": False, "skipped": False})
    lines.append({"type": "done", "success": True})
    return "\n".join(json.dumps(x) for x in lines)


def run(tmp_path, output, baseline):
    out, base = tmp_path / "out.jsonl", tmp_path / "base.txt"
    out.write_text(output, encoding="utf-8")
    base.write_text(baseline, encoding="utf-8")
    return subprocess.run([sys.executable, str(CHECK), str(out), str(base)], capture_output=True, text=True)


def test_new_failure_fails(tmp_path):
    r = run(tmp_path, machine(("adds up", "success"), ("breaks", "failure")), "")
    assert r.returncode == 1 and "test/a_test.dart: breaks" in r.stdout


def test_baseline_failure_passes(tmp_path):
    r = run(tmp_path, machine(("breaks", "failure")), "# known\ntest/a_test.dart: breaks\n")
    assert r.returncode == 0


def test_baseline_test_that_now_passes_is_reported_not_failed(tmp_path):
    r = run(tmp_path, machine(("fixed", "success")), "test/a_test.dart: fixed\n")
    assert r.returncode == 0 and "now pass" in r.stdout


def test_a_suite_that_cannot_load_fails(tmp_path):
    out = "\n".join(json.dumps(x) for x in [
        {"type": "suite", "suite": {"id": 0, "path": "/w/Frontend/tourist_safety/test/b_test.dart"}},
        {"type": "testStart", "test": {"id": 1, "name": "loading /w/Frontend/tourist_safety/test/b_test.dart", "suiteID": 0}},
        {"type": "testDone", "testID": 1, "result": "error", "hidden": True, "skipped": False},
    ])
    r = run(tmp_path, out, "")
    assert r.returncode == 1 and "b_test.dart" in r.stdout
