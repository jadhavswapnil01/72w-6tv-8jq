#!/usr/bin/env bash
# Dumps both databases into $SAARTHI_DATA/backups (the 7 newest of each kept) and, when BACKUP_BUCKET is set in
# compose.env, copies the dumps to that bucket (the VM's own identity is used; no key file). How it went is written into
# $SAARTHI_DATA/storage/backup.json, for the developer section (server/pulse.py).
#   backup.sh [stamp]       exits 1 only when the MySQL dump fails (guides and areas can be rebuilt)
set -euo pipefail

DATA="${SAARTHI_DATA:-/opt/saarthi/data}"
PY="${PYTHON:-python3}"
CURL="${CURL:-curl}"
stamp="${1:-$(date -u +%Y%m%dT%H%M%S)}"
dir="$DATA/backups"
mkdir -p "$dir"

bucket="${BACKUP_BUCKET:-}"
if [ -z "$bucket" ] && [ -f "$DATA/env/compose.env" ]; then
  bucket="$(grep -E '^BACKUP_BUCKET=' "$DATA/env/compose.env" | tail -1 | cut -d= -f2- || true)"
fi

upload() {
  local file="$1" token
  token="$("$CURL" -fsS -H 'Metadata-Flavor: Google' \
    'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token' \
    | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')" || return 1
  "$CURL" -fsS -X POST -H "Authorization: Bearer $token" -H 'Content-Type: application/gzip' --data-binary "@$file" \
    "https://storage.googleapis.com/upload/storage/v1/b/$bucket/o?uploadType=media&name=$(basename "$file")" -o /dev/null
}

mysql_file="$dir/dtid_db-$stamp.sql.gz"
pg_file="$dir/geofencing_db-$stamp.sql.gz"

# note <copied: yes|no|nowhere> | failed        a backup that failed leaves the word about the last good one
note() {
  "$PY" - "$DATA/storage/backup.json" "$1" "$mysql_file" "$pg_file" <<'PY' || echo "Could not write down how the backup went." >&2
import json, os, sys, time
path, how, *files = sys.argv[1:]
if how == "failed":
    try:
        with open(path) as f:
            said = json.load(f)
    except (OSError, ValueError):
        said = {}
    said["failed_at"] = int(time.time())
else:
    sizes = [os.path.getsize(f) for f in files if os.path.exists(f)]
    said = {"at": int(time.time()), "mb": round(sum(sizes) / 1e6, 1), "whole": len(sizes) == len(files), "copied": how}
os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path + ".tmp", "w") as f:
    json.dump(said, f)
os.replace(path + ".tmp", path)
PY
}

if ! docker exec dtid_mysql sh -c 'mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" --single-transaction --routines dtid_db' \
      | gzip > "$mysql_file"; then
  rm -f "$mysql_file"
  note failed
  echo "The MySQL backup failed." >&2
  exit 1
fi
if ! docker exec dtid_postgres pg_dump -U postgres geofencing_db | gzip > "$pg_file"; then
  rm -f "$pg_file"
  echo "The geofence database backup failed (continuing: it can be rebuilt)." >&2
fi

for prefix in dtid_db geofencing_db; do
  ls "$dir/$prefix-"*.sql.gz 2>/dev/null | sort | head -n -7 | xargs -r rm -f
done

copied=nowhere
if [ -n "$bucket" ]; then
  copied=yes
  for f in "$mysql_file" "$pg_file"; do
    [ -f "$f" ] || continue
    upload "$f" || { copied=no; echo "Could not copy $(basename "$f") to gs://$bucket (the local copy is kept)." >&2; }
  done
fi
note "$copied"
echo "Backup $stamp done."
