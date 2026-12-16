#!/usr/bin/env bash
# Puts an uploaded APK (/tmp/saarthi-upload/saarthi.apk + notes.txt) where the backend serves it, and updates the manifest
# the in-app updater reads. Run on the VM by the app-release workflow:
#   publish_release.sh --name 2.1.0 --build 120 [--min-build 100]
set -euo pipefail

name="" build="" min_build=""
while [ $# -gt 0 ]; do
  case "$1" in
    --name) name="$2"; shift 2;;
    --build) build="$2"; shift 2;;
    --min-build) min_build="$2"; shift 2;;
    *) echo "unknown argument: $1" >&2; exit 2;;
  esac
done
[ -n "$name" ] && [ -n "$build" ] || { echo "usage: publish_release.sh --name X --build N [--min-build M]" >&2; exit 2; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
data="${SAARTHI_DATA:-/opt/saarthi/data}"
upload="${SAARTHI_UPLOAD:-/tmp/saarthi-upload}"
py="${PYTHON:-python3}"
out="$data/storage/app_releases"
mkdir -p "$out"

extra=()
[ -n "$min_build" ] && extra=(--min-build "$min_build")
"$py" "$here/../ci/write_manifest.py" --apk "$upload/saarthi.apk" --name "$name" --build "$build" \
  --notes "$upload/notes.txt" --out-dir "$out" "${extra[@]}"

rm -f "$upload/saarthi.apk" "$upload/notes.txt"
# keep the three newest APKs (phones only ever download the one in the manifest)
ls "$out"/saarthi-*.apk 2>/dev/null | sort -V | head -n -3 | xargs -r rm -f
echo "published $name ($build)"

# Tell phones (a push that opens the update page). A failure here never fails the release: the app still
# finds the update on its own next check.
if [ "${SAARTHI_SKIP_ANNOUNCE:-}" != "1" ] && command -v docker >/dev/null 2>&1 \
   && docker ps --format '{{.Names}}' 2>/dev/null | grep -qx dtid_backend; then
  docker exec dtid_backend python -m server.release_notify || echo "announcement not sent (the release is published)"
fi
