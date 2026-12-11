#!/usr/bin/env bash
# Runs as root on the VM (Compute Engine "startup-script"), at every boot. The first run installs Docker and lays out
# /opt/saarthi; later runs find everything in place and finish at once. Containers restart by themselves
# (restart: unless-stopped), so nothing needs starting here.
set -euo pipefail
exec > >(tee -a /var/log/saarthi-startup.log) 2>&1

ROOT=/opt/saarthi
META=http://metadata.google.internal/computeMetadata/v1/instance/attributes
attr() { curl -fsS -H 'Metadata-Flavor: Google' "$META/$1" 2>/dev/null || true; }
REPO_SLUG="$(attr saarthi-repo)"
BUCKET="$(attr saarthi-backup-bucket)"

if [ -f "$ROOT/state/vm_ready" ]; then
  echo "SAARTHI VM READY (already set up)"
  exit 0
fi
[ -n "$REPO_SLUG" ] || { echo "The instance has no saarthi-repo metadata."; exit 1; }
export DEBIAN_FRONTEND=noninteractive

echo "== packages"
apt-get update -y
apt-get install -y ca-certificates curl git python3 gzip openssl cron

echo "== docker"
if ! command -v docker >/dev/null 2>&1; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
systemctl enable --now docker

echo "== swap (the models are large; a little swap keeps a spike from killing a container)"
if ! swapon --show | grep -q /swapfile; then
  [ -f /swapfile ] || { fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile; }
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

echo "== folders"
mkdir -p "$ROOT/state" "$ROOT/data/env" "$ROOT/data/secrets" "$ROOT/data/storage" "$ROOT/data/logs" "$ROOT/data/backups"
chmod 700 "$ROOT/data/env" "$ROOT/data/secrets"

echo "== code"
if [ ! -d "$ROOT/repo/.git" ]; then
  git clone "https://github.com/$REPO_SLUG" "$ROOT/repo"
fi

echo "== settings (passwords for the databases are made here and never leave the VM)"
if [ ! -f "$ROOT/data/env/compose.env" ]; then
  umask 077
  {
    echo "DATA_DIR=$ROOT/data"
    echo "DB_ROOT_PASSWORD=$(openssl rand -hex 24)"
    echo "PG_PASSWORD=$(openssl rand -hex 24)"
    echo "BACKUP_BUCKET=$BUCKET"
    echo "UVICORN_WORKERS=1"
  } > "$ROOT/data/env/compose.env"
fi

echo "== nightly backup"
cat > /etc/cron.d/saarthi-backup <<CRON
17 2 * * * root SAARTHI_DATA=$ROOT/data $ROOT/repo/ops/deploy/backup.sh >> $ROOT/data/logs/backup.log 2>&1
CRON
chmod 644 /etc/cron.d/saarthi-backup

touch "$ROOT/state/vm_ready"
echo "SAARTHI VM READY"
