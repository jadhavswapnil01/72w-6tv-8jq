#!/usr/bin/env bash
# Puts what the repository must not hold onto the VM: settings and keys, model weights, an old database.
# Files arrive in $SAARTHI_UPLOAD (default /tmp/saarthi-upload); the passphrase for encrypted ones arrives on stdin.
#   provision.sh env       env.enc       -> $DATA/env, $DATA/secrets   (settings, Firebase / search keys, ngrok details)
#   provision.sh weights   weights.tar   -> $REPO/Backend              (the geofence models; baked in by the next deploy)
#   provision.sh database  db_dump.sql.gz.enc -> MySQL                (refuses when the database already has tables)
# env.enc / db_dump.sql.gz.enc: `openssl enc -aes-256-cbc -pbkdf2 -iter 600000` of a .tar.gz / .sql.gz (see make_storage_bundle.py).
set -euo pipefail

REPO="${SAARTHI_REPO:-/opt/saarthi/repo}"
DATA="${SAARTHI_DATA:-/opt/saarthi/data}"
UP="${SAARTHI_UPLOAD:-/tmp/saarthi-upload}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
what="${1:-}"

say() { printf '[provision] %s\n' "$*"; }
die() { say "$*"; exit 1; }

pass=""
read_pass() { IFS= read -r pass || true; [ -n "$pass" ] || die "No passphrase on stdin."; }
decrypt() { printf '%s\n' "$pass" | openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -in "$1" -pass stdin; }

# Replaces KEY=value lines of $2 (a settings file) by those of $1, keeping every other line.
merge_settings() {
  local extra="$1" target="$2" key
  touch "$target"
  while IFS= read -r line; do
    [ -n "$line" ] && [[ "$line" != \#* ]] || continue
    key="${line%%=*}"
    grep -v "^${key}=" "$target" > "$target.tmp" || true
    mv "$target.tmp" "$target"
    printf '%s\n' "$line" >> "$target"
  done < "$extra"
  chmod 600 "$target"
}

case "$what" in
  env)
    [ -f "$UP/env.enc" ] || die "$UP/env.enc is missing."
    read_pass
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    decrypt "$UP/env.enc" | tar -xz -C "$work" || die "Could not decrypt env.enc (wrong passphrase?)."
    [ -f "$work/.env.docker" ] || die "The bundle has no .env.docker."
    mkdir -p "$DATA/env" "$DATA/secrets"
    chmod 700 "$DATA/env" "$DATA/secrets"
    install -m 600 "$work/.env.docker" "$DATA/env/.env.docker"
    [ -f "$work/.env.local" ] && install -m 600 "$work/.env.local" "$DATA/env/.env.local"
    for key in firebase-key.json google-search-key.json; do
      if [ -f "$work/$key" ]; then install -m 644 "$work/$key" "$DATA/secrets/$key"; else echo '{}' > "$DATA/secrets/$key"; chmod 644 "$DATA/secrets/$key"; fi
    done
    [ -f "$work/compose.extra.env" ] && merge_settings "$work/compose.extra.env" "$DATA/env/compose.env"
    say "Settings installed. Run a deploy for them to take effect."
    ;;
  weights)
    [ -f "$UP/weights.tar" ] || die "$UP/weights.tar is missing."
    [ -d "$REPO/Backend" ] || die "$REPO/Backend does not exist."
    tar --force-local -xf "$UP/weights.tar" -C "$REPO/Backend"
    rm -f "$UP/weights.tar"
    say "Model weights placed in $REPO/Backend. Deploy again (force) to bake them into the image."
    ;;
  database)
    [ -f "$UP/db_dump.sql.gz.enc" ] || die "$UP/db_dump.sql.gz.enc is missing."
    read_pass
    tables="$(docker exec dtid_mysql sh -c "mysql -uroot -p\"\$MYSQL_ROOT_PASSWORD\" -N -e \"select count(*) from information_schema.tables where table_schema='dtid_db'\"" | tr -d '[:space:]')"
    if [ "${tables:-0}" != 0 ] && [ -z "${FORCE_DB:-}" ]; then
      die "The database already has $tables tables; restoring over it is refused (set FORCE_DB=1 to take a backup and do it anyway)."
    fi
    if [ "${tables:-0}" != 0 ]; then SAARTHI_DATA="$DATA" "$HERE/backup.sh" "before-restore-$(date -u +%Y%m%dT%H%M%S)"; fi
    decrypt "$UP/db_dump.sql.gz.enc" | gunzip | docker exec -i dtid_mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" dtid_db' \
      || die "The restore failed."
    rm -f "$UP/db_dump.sql.gz.enc"
    say "Database restored."
    ;;
  *)
    die "usage: provision.sh env|weights|database"
    ;;
esac
