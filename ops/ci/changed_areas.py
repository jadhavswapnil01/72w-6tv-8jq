#!/usr/bin/env python3
"""Decides which ci jobs a change needs, from the changed file paths (one per line on stdin).
Prints backend=true|false, flutter=true|false and kotlin=true|false for $GITHUB_OUTPUT.
`--all` (used when the base commit is unknown) turns every job on. A job that is switched off is shown as
"skipped" in the pull request, which counts as passing."""
import re
import sys

CI_FILE = ".github/workflows/ci.yml"
# Files under Backend/ that the backend tests never touch: the production compose file and nginx are checked by
# the `ops` job, and notes have no effect.
BACKEND_IGNORED = re.compile(r"^Backend/(docker-compose\.prod\.yml|nginx/)|\.md$")
RULES = {
    "backend": lambda p: (p.startswith("Backend/") and not BACKEND_IGNORED.search(p))
    or p in ("ops/ci/ci.settings", CI_FILE),
    "flutter": lambda p: p.startswith("Frontend/") or p.startswith("ops/ci/flutter_check")
    or p == "ops/ci/baseline-flutter-failures.txt" or p == CI_FILE,
    "kotlin": lambda p: re.match(r"^Frontend/tourist_safety/(android/|packages/|pubspec\.)", p) is not None
    or p == CI_FILE,
}


def areas(paths):
    paths = [p.strip().replace("\\", "/") for p in paths if p.strip()]
    return {name: any(rule(p) for p in paths) for name, rule in RULES.items()}


def main():
    result = {k: True for k in RULES} if "--all" in sys.argv[1:] else areas(sys.stdin.read().splitlines())
    for key, value in result.items():
        print(f"{key}={'true' if value else 'false'}")


if __name__ == "__main__":
    main()
