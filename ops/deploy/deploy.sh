#!/usr/bin/env bash
# Upgrades the running stack to a git version, the way that version's changes need, and undoes it if the server does not
# come back healthy.   deploy.sh [<commit or branch>]      (default: origin/main)
#
#   1. one deploy at a time (lock)            5. backup the databases when the change touches the schema or packages
#   2. fetch, check the version out           6. keep the running images as :prev, rebuild what changed, start it
#   3. work out what changed (classify.py)    7. wait for /health; on failure put :prev and the old code back
#   4. nothing for the server? just record it   (FORCE=1 deploys even the version that already runs, building everything)
#
# Paths can be overridden (tests do): SAARTHI_REPO, SAARTHI_DATA, SAARTHI_STATE, HEALTH_URL, HEALTH_TIMEOUT, HEALTH_INTERVAL, PYTHON, CURL.
set -euo pipefail

REPO="${SAARTHI_REPO:-/opt/saarthi/repo}"
DATA="${SAARTHI_DATA:-/opt/saarthi/data}"
STATE="${SAARTHI_STATE:-/opt/saarthi/state}"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:8080/health}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-300}"
HEALTH_INTERVAL="${HEALTH_INTERVAL:-5}"
PY="${PYTHON:-python3}"
CURL="${CURL:-curl}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=deploy
case "${1:-}" in --rollback|--restart|--status|--logs|--reload-settings) MODE="${1#--}"; shift;; esac
TARGET="${1:-origin/main}"

say() { printf '[deploy %s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }

[ -f "$DATA/env/compose.env" ] || { say "No $DATA/env/compose.env: run ops/gcp/bootstrap.sh first."; exit 1; }
# Docker would make an empty folder for a missing key file and then refuse to start: stop before that.
for needed in "$DATA/env/.env.docker" "$DATA/secrets/firebase-key.json" "$DATA/secrets/google-search-key.json"; do
  [ -f "$needed" ] || { say "Missing $needed: run the provision workflow (settings) first."; exit 1; }
done
mkdir -p "$STATE" "$DATA/backups"

if [ "$MODE" = status ]; then
  say "Running version: $(cat "$STATE/deployed_sha" 2>/dev/null || echo none)"
  say "Before that:     $(cat "$STATE/previous_sha" 2>/dev/null || echo none)"
  (cd "$REPO/Backend" && docker compose -f docker-compose.prod.yml --env-file "$DATA/env/compose.env" ps)
  say "Newest backups: $(ls "$DATA/backups" 2>/dev/null | sort | tail -2 | tr '\n' ' ')"
  exit 0
fi

if [ "$MODE" = logs ]; then
  # A health report for diagnosing from a phone. The workflow log of a public repository is public, so only
  # error-like lines are shown and anything that looks like a person or a credential is hidden first.
  # shellcheck source=ops/deploy/scrub.sh
  . "$HERE/scrub.sh"
  say "Running version: $(cat "$STATE/deployed_sha" 2>/dev/null || echo none)   before: $(cat "$STATE/previous_sha" 2>/dev/null || echo none)"
  say "Containers"; compose ps
  say "Memory and CPU per container"; docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}' 2>&1 | head -20
  say "Memory and swap"; free -m 2>&1 | head -3
  say "Disk"; df -h / "$DATA" 2>&1 | awk '!seen[$0]++'
  say "Newest backups: $(ls "$DATA/backups" 2>/dev/null | sort | tail -3 | tr '\n' ' ')"
  say "Health: $("$CURL" -s -o /dev/null -w '%{http_code}' --max-time 5 "$HEALTH_URL" 2>/dev/null || echo unreachable)"
  for svc in backend worker scheduler nginx; do
    say "Recent problems in $svc (last 60 error-like lines, personal details and keys hidden)"
    compose logs --no-color --tail 2000 "$svc" 2>&1 | grep -iE 'error|exception|traceback|critical|warn|fail|unhealthy|refused|timeout' | tail -60 | scrub || true
  done
  exit 0
fi

if command -v flock >/dev/null 2>&1; then
  exec 9>"$STATE/deploy.lock"
  flock -w 600 9 || { say "Another deploy has held the lock for 10 minutes."; exit 1; }
fi

compose() { (cd "$REPO/Backend" && docker compose -f docker-compose.prod.yml --env-file "$DATA/env/compose.env" "$@"); }

# nginx looks up "backend" once, when it loads its config. A recreated (or restarted) backend container can come
# back on another address, and nginx would keep sending every request, the health check included, to the old one.
# A reload makes it look the name up again; call it after anything that recreates or restarts the backend.
refresh_proxy() { compose exec -T nginx nginx -s reload >/dev/null 2>&1 || true; }

install_env() {
  [ -f "$DATA/env/.env.docker" ] && install -m 600 "$DATA/env/.env.docker" "$REPO/Backend/.env.docker"
  [ -f "$DATA/env/.env.local" ] && install -m 600 "$DATA/env/.env.local" "$REPO/Backend/.env.local"
  return 0
}

healthy() {
  local deadline=$((SECONDS + HEALTH_TIMEOUT))
  while [ "$SECONDS" -lt "$deadline" ]; do
    "$CURL" -fsS --max-time 5 -o /dev/null "$HEALTH_URL" 2>/dev/null && return 0
    sleep "$HEALTH_INTERVAL"
  done
  return 1
}

if [ "$MODE" = reload-settings ]; then
  say "Recreating backend, worker and scheduler so they read the new settings"
  install_env
  compose up -d --force-recreate --no-deps backend worker scheduler
  refresh_proxy
  healthy || { say "The server did not become healthy with the new settings. Check the values and run provision (settings) again."; exit 1; }
  say "New settings are live."
  exit 0
fi

if [ "$MODE" = restart ]; then
  say "Restarting backend, worker and scheduler"
  compose restart backend worker scheduler
  refresh_proxy
  healthy || { say "The server did not become healthy after the restart."; exit 1; }
  say "Restarted."
  exit 0
fi
if [ "$MODE" = rollback ]; then
  TARGET="$(cat "$STATE/previous_sha" 2>/dev/null || true)"
  [ -n "$TARGET" ] || { say "There is no earlier version to roll back to."; exit 1; }
  say "Rolling back to ${TARGET:0:7}"
fi

# ---- 2. the version to deploy
git -C "$REPO" fetch --quiet origin
NEW="$(git -C "$REPO" rev-parse --verify "$TARGET^{commit}")"
OLD="$(cat "$STATE/deployed_sha" 2>/dev/null || true)"
if [ "$NEW" = "$OLD" ] && [ -z "${FORCE:-}" ]; then
  say "Version ${NEW:0:7} is already deployed."
  exit 0
fi
git -C "$REPO" checkout --quiet --force --detach "$NEW"
install_env

# ---- 3. what changed
if [ -n "$OLD" ] && [ -z "${FORCE:-}" ] && git -C "$REPO" cat-file -e "$OLD^{commit}" 2>/dev/null; then
  PLAN="$(git -C "$REPO" diff --name-only "$OLD" "$NEW" | "$PY" "$HERE/classify.py")"
else
  PLAN="$("$PY" "$HERE/classify.py" --all)"
fi
backend=none stack=0 nginx=0 backup=0
eval "$PLAN"
say "Changes ${OLD:0:7}..${NEW:0:7}: backend=$backend stack=$stack nginx=$nginx backup=$backup"

# ---- 4. nothing for the server
if [ "$backend" = none ] && [ "$stack" = 0 ] && [ "$nginx" = 0 ]; then
  echo "$NEW" > "$STATE/deployed_sha"
  say "Nothing in this change needs the server; recorded ${NEW:0:7}."
  exit 0
fi

# ---- 5. backup (a failed backup stops everything: nothing has been changed yet)
if [ "$backup" = 1 ]; then
  stamp="$(date -u +%Y%m%dT%H%M%S)-${NEW:0:7}"
  say "Backing up the databases ($stamp)"
  if ! SAARTHI_DATA="$DATA" "$HERE/backup.sh" "$stamp"; then
    say "The backup failed; nothing was changed."
    git -C "$REPO" checkout --quiet --force --detach "${OLD:-$NEW}"
    install_env
    exit 1
  fi
fi

# ---- 6. keep what runs now, rebuild, start
for image in saarthi-backend saarthi-worker; do
  if docker image inspect "$image:local" >/dev/null 2>&1; then docker tag "$image:local" "$image:prev"; fi
done

rollback() {
  say "The new version did not become healthy. Last lines of the backend log:"
  compose logs --tail 60 backend 2>&1 | sed 's/^/    /' || true
  if [ -z "$OLD" ]; then
    say "This was the first deploy; there is nothing to roll back to."
    return 1
  fi
  say "Rolling back to ${OLD:0:7}"
  for image in saarthi-backend saarthi-worker; do
    docker tag "$image:prev" "$image:local" 2>/dev/null || true
  done
  git -C "$REPO" checkout --quiet --force --detach "$OLD"
  install_env
  compose up -d --no-build --remove-orphans
  refresh_proxy
  if healthy; then say "Rolled back to ${OLD:0:7}; the server is healthy again."; else say "Rolled back, but the server is still not healthy: look at the logs."; fi
  return 1
}

# A failed build changes nothing that runs, but the checkout must go back too: settings and restart work from it, and
# would otherwise start the new compose file on the old images. An image one target finished before another failed is
# put back as well.
build_failed() {
  say "The new version did not build; the running version ${OLD:0:7} was not touched."
  for image in saarthi-backend saarthi-worker; do
    docker tag "$image:prev" "$image:local" 2>/dev/null || true
  done
  git -C "$REPO" checkout --quiet --force --detach "${OLD:-$NEW}"
  install_env
  exit 1
}

if [ "$stack" = 1 ] || [ "$backend" != none ]; then
  say "Building the images"
  echo "${NEW:0:7}" > "$REPO/Backend/server/VERSION"     # stands beside every answer the server records (intel/trace.py)
  compose build backend worker || build_failed
fi
if [ "$stack" = 1 ]; then
  # The database image (PostGIS + pgvector) is built here, not pulled; a cached build takes seconds.
  compose build postgres || build_failed
fi
if [ "$stack" = 1 ]; then
  say "Starting every service"
  compose up -d --remove-orphans
elif [ "$backend" != none ]; then
  say "Recreating backend, worker and scheduler"
  compose up -d --no-deps backend worker scheduler
fi
# Always after a backend recreate (see refresh_proxy), and for an nginx config change.
if [ "$nginx" = 1 ] || [ "$stack" = 1 ] || [ "$backend" != none ]; then
  refresh_proxy
fi

# ---- 7. health
say "Waiting for $HEALTH_URL"
if healthy; then
  [ -n "$OLD" ] && echo "$OLD" > "$STATE/previous_sha"
  echo "$NEW" > "$STATE/deployed_sha"
  docker image prune -f >/dev/null 2>&1 || true
  say "Deployed ${NEW:0:7}."
  exit 0
fi
rollback || exit 1
