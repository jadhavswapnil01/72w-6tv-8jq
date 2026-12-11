#!/usr/bin/env bash
# Dumps both databases into $SAARTHI_DATA/backups (the 7 newest of each kept) and, when BACKUP_BUCKET is set in
# compose.env, copies the dumps to that bucket (the VM's own identity is used; no key file).
#   backup.sh [stamp]       exits 1 only when the MySQL dump fails (the geofence database can be rebuilt)
set -euo pipefail

DATA="${SAARTHI_DATA:-/opt/saarthi/data}"
PY="${PYTHON:-python3}"
stamp="${1:-$(date -u +%Y%m%dT%H%M%S)}"
dir="$DATA/backups"
mkdir -p "$dir"

bucket="${BACKUP_BUCKET:-}"
if [ -z "$bucket" ] && [ -f "$DATA/env/compose.env" ]; then
  bucket="$(grep -E '^BACKUP_BUCKET=' "$DATA/env/compose.env" | tail -1 | cut -d= -f2- || true)"
fi

upload() {
  local file="$1" token
  token="$(curl -fsS -H 'Metadata-Flavor: Google' \
    'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token' \
    | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')" || return 1
  curl -fsS -X POST -H "Authorization: Bearer $token" -H 'Content-Type: application/gzip' --data-binary "@$file" \
    "https://storage.googleapis.com/upload/storage/v1/b/$bucket/o?uploadType=media&name=$(basename "$file")" -o /dev/null
}

mysql_file="$dir/dtid_db-$stamp.sql.gz"
if ! docker exec dtid_mysql sh -c 'mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" --single-transaction --routines dtid_db' \
      | gzip > "$mysql_file"; then
  rm -f "$mysql_file"
  echo "The MySQL backup failed." >&2
  exit 1
fi
pg_file="$dir/geofencing_db-$stamp.sql.gz"
if ! docker exec dtid_postgres pg_dump -U postgres geofencing_db | gzip > "$pg_file"; then
  rm -f "$pg_file"
  echo "The geofence database backup failed (continuing: it can be rebuilt)." >&2
fi

for prefix in dtid_db geofencing_db; do
  ls "$dir/$prefix-"*.sql.gz 2>/dev/null | sort | head -n -7 | xargs -r rm -f
done

if [ -n "$bucket" ]; then
  for f in "$mysql_file" "$pg_file"; do
    [ -f "$f" ] || continue
    upload "$f" || echo "Could not copy $(basename "$f") to gs://$bucket (the local copy is kept)." >&2
  done
fi
echo "Backup $stamp done."
