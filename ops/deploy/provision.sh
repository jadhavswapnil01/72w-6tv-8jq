#!/usr/bin/env bash
# Puts what the repository must not hold onto the VM: settings and keys, model weights, an old database.
# Files arrive in $SAARTHI_UPLOAD (default /tmp/saarthi-upload); the passphrase for encrypted ones arrives on stdin.
#   provision.sh env       env.enc       -> $DATA/env, $DATA/secrets   (settings, Firebase / search keys, ngrok details)
#   provision.sh weights   weights.tar   -> $REPO/Backend              (the geofence models; baked in by the next deploy)
#   provision.sh models    own-models.tar -> $DATA/storage/models/small/own (our own Reader and Checker; used from the next message on)
#   provision.sh database  db_dump.sql.gz.enc -> MySQL                (refuses when the database already has tables)
#   provision.sh settings  settings.tar.gz -> $DATA/env, $DATA/secrets (changed keys only; MASTER_KEY and MOBILE_HASH_PEPPER can never change)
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
  models)
    # training/pack.py made them: <job>/{card.json, model.onnx, tokenizer.json, labels.json}, the card names every file's sum.
    [ -f "$UP/own-models.tar" ] || die "$UP/own-models.tar is missing."
    own="$DATA/storage/models/small/own"
    mkdir -p "$own"
    work="$(mktemp -d "$own/.new.XXXXXX")"
    trap 'rm -rf "$work"' EXIT
    tar --force-local --no-same-owner -xf "$UP/own-models.tar" -C "$work" || die "own-models.tar is not readable."
    jobs=""
    for job in reader checker; do
      [ -d "$work/$job" ] || continue
      python3 - "$work/$job" <<'PY' || die "$job: its files are not the ones that were packed; nothing was changed."
import hashlib, json, pathlib, sys
folder = pathlib.Path(sys.argv[1])
card = json.loads((folder / "card.json").read_text(encoding="utf-8"))
sums = {f.name: hashlib.sha256(f.read_bytes()).hexdigest() for f in folder.iterdir() if f.is_file() and f.name != "card.json"}
sys.exit(sums != card["files"] or "model.onnx" not in sums)
PY
      jobs="$jobs $job"
    done
    [ -n "$jobs" ] || die "own-models.tar holds neither reader nor checker."
    for job in $jobs; do
      chmod -R a+rX "$work/$job"
      if [ -d "$own/$job" ]; then mv "$own/$job" "$work/old-$job"; fi
      mv "$work/$job" "$own/$job"
      say "$job: version $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["version"])' "$own/$job/card.json") is in place."
    done
    chmod a+rx "$own"
    rm -f "$UP/own-models.tar"
    ;;
  database)
    [ -f "$UP/db_dump.sql.gz.enc" ] || die "$UP/db_dump.sql.gz.enc is missing."
    read_pass
    tables="$(docker exec dtid_mysql sh -c "mysql -uroot -p\"\$MYSQL_ROOT_PASSWORD\" -N -e \"select count(*) from information_schema.tables where table_schema='dtid_db'\"" | tr -d '[:space:]')"
    if [ "${tables:-0}" != 0 ] && [ -z "${FORCE_DB:-}" ]; then
      # A new server creates the empty structure by itself: that does not count. Rows in `tourists` do.
      rows="$(docker exec dtid_mysql sh -c "mysql -uroot -p\"\$MYSQL_ROOT_PASSWORD\" -N -e \"select count(*) from dtid_db.tourists\"" 2>/dev/null | tr -d '[:space:]')"
      if [ "${rows:-unknown}" != 0 ]; then
        die "The database already has data ($tables tables); restoring over it is refused (set FORCE_DB=1 to take a backup and do it anyway)."
      fi
    fi
    if [ "${tables:-0}" != 0 ]; then SAARTHI_DATA="$DATA" "$HERE/backup.sh" "before-restore-$(date -u +%Y%m%dT%H%M%S)"; fi
    decrypt "$UP/db_dump.sql.gz.enc" | gunzip | docker exec -i dtid_mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" dtid_db' \
      || die "The restore failed."
    rm -f "$UP/db_dump.sql.gz.enc"
    say "Database restored."
    ;;
  settings)
    # Changed values only, sent straight from GitHub secrets over the encrypted IAP connection (no passphrase needed):
    #   env-updates.txt (KEY=value lines merged into .env.docker), firebase-key.json, google-search-key.json (replaced).
    [ -f "$UP/settings.tar.gz" ] || die "$UP/settings.tar.gz is missing."
    [ -f "$DATA/env/.env.docker" ] || die "No $DATA/env/.env.docker yet: run provision (env) first."
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    tar -xzf "$UP/settings.tar.gz" -C "$work" || die "The settings archive is not readable."
    changed=0
    if [ -s "$work/env-updates.txt" ]; then
      # These two protect data that is encrypted or hashed with them: they must stay as they are.
      for key in MASTER_KEY MOBILE_HASH_PEPPER; do
        new="$(grep -m1 "^${key}=" "$work/env-updates.txt" || true)"
        [ -n "$new" ] || continue
        old="$(grep -m1 "^${key}=" "$DATA/env/.env.docker" || true)"
        [ "$new" = "$old" ] || die "Refusing to change $key: data encrypted with it would become unreadable."
      done
      merge_settings "$work/env-updates.txt" "$DATA/env/.env.docker"
      changed=1
    fi
    for key in firebase-key.json google-search-key.json; do
      if [ -s "$work/$key" ]; then
        python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$work/$key" || die "$key is not valid JSON; nothing was changed."
        install -m 644 "$work/$key" "$DATA/secrets/$key"
        changed=1
      fi
    done
    [ "$changed" = 1 ] || die "The settings archive held nothing to change."
    say "Settings updated (values not shown). Reload them with deploy.sh --reload-settings."
    ;;
  *)
    die "usage: provision.sh env|weights|models|database|settings"
    ;;
esac
