#!/usr/bin/env bash
# Read-only look at the running server, for debugging without a laptop. Nothing is changed.
#   diagnose.sh <service|all> <minutes> <max-lines> [base64 of a search pattern]
# Without a pattern only error-like lines are shown. With one, every matching line of the window is shown
# (case-insensitive extended regex). Personal details and keys are hidden before anything is printed, because
# the workflow log of a public repository is public.
set -euo pipefail

REPO="${SAARTHI_REPO:-/opt/saarthi/repo}"
DATA="${SAARTHI_DATA:-/opt/saarthi/data}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=ops/deploy/scrub.sh
. "$HERE/scrub.sh"

die() { printf '[diagnose] %s\n' "$*"; exit 1; }
compose() { (cd "$REPO/Backend" && docker compose -f docker-compose.prod.yml --env-file "$DATA/env/compose.env" "$@"); }

service="${1:-all}"; minutes="${2:-60}"; lines="${3:-100}"; encoded="${4:-}"
case "$service" in all|backend|worker|scheduler|nginx|db|redis|redis_cache|postgres|ganache|ipfs) ;; *) die "unknown service: $service";; esac
[[ "$minutes" =~ ^[0-9]+$ ]] && [ "$minutes" -ge 1 ] && [ "$minutes" -le 1440 ] || die "minutes must be 1 to 1440"
[[ "$lines" =~ ^[0-9]+$ ]] && [ "$lines" -ge 1 ] && [ "$lines" -le 300 ] || die "max-lines must be 1 to 300"

pattern=""
if [ -n "$encoded" ]; then pattern="$(printf '%s' "$encoded" | base64 -d 2>/dev/null)" || die "the search pattern was not valid"; fi
if [ "${#pattern}" -gt 200 ]; then die "the search pattern is longer than 200 characters"; fi
shown="$pattern"
[ -n "$pattern" ] || { pattern='error|exception|traceback|critical|warn|fail|unhealthy|refused|timeout'; shown="(error-like lines)"; }

# Room on the machine: small models and guides need it.
free -m 2>/dev/null | awk '/^Mem:/ {printf "[diagnose] memory: %s MB, %s MB available\n", $2, $7}' || true
df -BM --output=avail / 2>/dev/null | awk 'NR==2 {printf "[diagnose] disk: %s free\n", $1}' || true
small="$DATA/storage/models/small"
if [ -d "$small" ]; then
  have="$(find "$small" -mindepth 1 -maxdepth 1 -type d ! -name own ! -name heads -printf '%f ' 2>/dev/null || true)"
  for job in reader checker news; do
    version="$(grep -om1 '"version": "[^"]*"' "$small/own/$job/card.json" 2>/dev/null | cut -d'"' -f4 || true)"
    have="$have| our $job: ${version:-not here} "
  done
  printf '[diagnose] small models: %s\n' "$have"
fi
if [ "$service" = all ]; then services="backend worker scheduler nginx"; else services="$service"; fi
printf '[diagnose] last %s min, up to %s lines per service, matching: %s\n' "$minutes" "$lines" "$shown"
for svc in $services; do
  printf '\n===== %s =====\n' "$svc"
  if ! raw="$(compose logs --no-color --since "${minutes}m" "$svc" 2>&1)"; then
    echo "(could not read the logs of $svc)"; printf '%s\n' "$raw" | head -3 | scrub; continue
  fi
  out="$(printf '%s\n' "$raw" | { timeout 20 grep -iE -- "$pattern" 2>&1 || true; } | tail -n "$lines")"
  if [ -z "$out" ]; then echo "(no matching lines)"; else printf '%s\n' "$out" | scrub; fi
done
