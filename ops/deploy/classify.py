#!/usr/bin/env python3
"""Decides how a deploy has to upgrade the server, from the list of changed files (one path per line on stdin).

Prints key=value lines for the shell:
  backend=none|code|deps   none: leave the app containers alone
                           code: rebuild the image (cached dependencies) and recreate backend, worker, scheduler
                           deps: new packages or Dockerfile: same, and the dependency layer is rebuilt
  stack=0|1                1: docker-compose.prod.yml changed: `up -d` for every service (compose recreates what differs)
  nginx=0|1                1: only the nginx config changed: reload nginx
  backup=0|1               1: database backup before the new code starts (schema or dependency changes)

--all is the first deploy on a new machine: build everything, nothing to back up yet.
"""
import sys

SCHEMA_FILES = ("schema_upgrade.py", "db.py", "models.py")
DEPS_FILES = {"Backend/Dockerfile", "Backend/Dockerfile.worker"}


def classify(paths):
    backend, stack, nginx, backup = "none", False, False, False
    for raw in paths:
        p = raw.strip().replace("\\", "/")
        if not p.startswith("Backend/"):
            continue
        name = p.rsplit("/", 1)[-1]
        if p == "Backend/docker-compose.prod.yml" or p.startswith("Backend/db/postgres/"):
            stack = True
        elif p.startswith("Backend/nginx/"):
            nginx = True
        elif p.startswith("Backend/test/") or name.endswith(".md") or name == "requirements-dev.txt":
            continue
        elif (name.startswith("requirements") and name.endswith(".txt")) or p in DEPS_FILES:
            backend, backup = "deps", True
        else:
            if backend == "none":
                backend = "code"
            if name in SCHEMA_FILES and p.startswith("Backend/server/"):
                backup = True
    return {"backend": backend, "stack": stack, "nginx": nginx, "backup": backup}


def main():
    if "--all" in sys.argv[1:]:
        plan = {"backend": "deps", "stack": True, "nginx": True, "backup": False}
    else:
        plan = classify(sys.stdin.read().splitlines())
    for key, value in plan.items():
        print(f"{key}={int(value) if isinstance(value, bool) else value}")


if __name__ == "__main__":
    main()
