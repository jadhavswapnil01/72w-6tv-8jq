#!/usr/bin/env python3
"""Reads `flutter test --machine` output and fails only on failures that are not in the baseline.

    flutter_check.py <machine-output-file> <baseline-file>

The baseline holds one `test/<file>_test.dart: <full test name>` per line (# starts a comment): tests
that already failed before CI existed. A new failure, or a test file that cannot even load, exits 1.
"""
import json
import re
import sys
from pathlib import Path


def norm(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip()


def relative(path: str) -> str:
    path = path.replace("\\", "/")
    i = path.rfind("/test/")
    return path[i + 1:] if i >= 0 else path


def failures(machine_output: str) -> set[str]:
    suites: dict[int, str] = {}
    tests: dict[int, tuple[str, int]] = {}
    failed: set[str] = set()
    for line in machine_output.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if not isinstance(e, dict):
            continue
        kind = e.get("type")
        if kind == "suite":
            suites[e["suite"]["id"]] = relative(e["suite"]["path"])
        elif kind == "testStart":
            t = e["test"]
            tests[t["id"]] = (t["name"], t.get("suiteID", -1))
        elif kind == "testDone" and e.get("result") in ("failure", "error") and not e.get("skipped"):
            name, suite = tests.get(e["testID"], ("?", -1))
            loading = name.startswith("loading ")
            if e.get("hidden") and not loading:
                continue  # setUpAll bookkeeping, reported through the visible test that failed
            failed.add(f"{suites.get(suite, '?')}: {'could not load' if loading else norm(name)}")
    return failed


def messages(machine_output: str) -> dict[str, str]:
    """First error line of every failed test, keyed like failures() so new failures can say why they failed."""
    suites: dict[int, str] = {}
    tests: dict[int, tuple[str, int]] = {}
    out: dict[str, str] = {}
    printed: dict[int, list[str]] = {}
    for line in machine_output.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if not isinstance(e, dict):
            continue
        kind = e.get("type")
        if kind == "suite":
            suites[e["suite"]["id"]] = relative(e["suite"]["path"])
        elif kind == "testStart":
            t = e["test"]
            tests[t["id"]] = (t["name"], t.get("suiteID", -1))
        elif kind == "print":
            # The framework writes the real exception (what was expected, what was found) as print events.
            for l in str(e.get("message", "")).splitlines():
                if re.search(r"Expected|Actual|Which|following|Could not|Bad state|Exception|Error|overflow|No element|Too many|found \d", l):
                    printed.setdefault(e.get("testID"), []).append(l.strip())
        elif kind == "error":
            name, suite = tests.get(e["testID"], ("?", -1))
            key = f"{suites.get(suite, '?')}: {norm(name)}"
            detail = [l.strip() for l in str(e.get("error", "")).splitlines() if l.strip()] + printed.get(e["testID"], [])[:8]
            out.setdefault(key, " | ".join(detail)[:900])
    return out


def baseline(path: Path) -> set[str]:
    return {norm(l) for l in path.read_text(encoding="utf-8").splitlines() if l.strip() and not l.startswith("#")}


def known(entry: str, base: set[str]) -> bool:
    # Tolerate a baseline line that was cut short when it was written down.
    return any(entry == b or (len(b) > 40 and entry.startswith(b)) for b in base)


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    raw = Path(sys.argv[1]).read_text(encoding="utf-8", errors="ignore")
    current = failures(raw)
    base = baseline(Path(sys.argv[2]))
    new = sorted(f for f in current if not known(f, base))
    fixed = sorted(b for b in base if not any(f == b or (len(b) > 40 and f.startswith(b)) for f in current))
    print(f"{len(current)} failing test(s), {len(base)} in the baseline")
    if fixed:
        print(f"{len(fixed)} baseline test(s) now pass (or did not run); consider removing them from the baseline.")
    if new:
        print(f"\n{len(new)} NEW failure(s):")
        why = messages(raw)
        for f in new:
            print(f"  {f}")
            if f in why:
                print(f"      because: {why[f]}")
        return 1
    print("No new failures.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
