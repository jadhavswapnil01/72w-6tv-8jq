#!/usr/bin/env bash
# Fresh start for Saarthi 3.0: removes every traveller account and everything tied to one, after a full backup.
#
#   fresh_start.sh WIPE-ALL-TRAVELLERS
#
# Removed: accounts, sign-in codes, profiles (trips live inside them), emergency contacts, health records,
# groups and their members, invites and keys, mesh identities and SOS sessions, chats, messages and voice
# notes, live shares, location samples, scores, alerts, reports, blocks, ratings; Saarthi chat history,
# memory, answer cache and how its answers came about; group photos, chat media and evidence files.
# Kept: authorities (the dashboard), cities, guides and packs, places, facts, events, zones, geofences,
# cell towers and localities, settings, keys (MASTER_KEY and MOBILE_HASH_PEPPER are not touched), app releases.
#
# Runs only from Actions > fresh-start, which waits for approval in the GitHub app and asks for the phrase.
# The backup is made first and the wipe stops if it fails; services are stopped during the wipe and started
# again at the end, whatever happens.
set -euo pipefail

PHRASE="WIPE-ALL-TRAVELLERS"
if [ "${1:-}" != "$PHRASE" ]; then
  echo "Refused: type $PHRASE to confirm." >&2
  exit 2
fi

HERE="$(cd "$(dirname "$0")" && pwd)"
DATA="${SAARTHI_DATA:-/opt/saarthi/data}"
stamp="pre-fresh-start-$(date -u +%Y%m%dT%H%M%S)"

MYSQL_TABLES=(
  otp_verifications email_codes emergency_contacts health_profiles
  group_invites group_keys group_members tourist_groups
  mesh_sos_sessions mesh_identities
  chat_receipts chat_media chat_messages chat_participants chat_conversations
  live_share_sessions location_samples safety_scores alerts evidence anomaly_events
  entity_ratings user_blocks user_reports call_attempts access_logs cell_contributions
  tourists
)
PG_TABLES=(chat_turns chat_marks user_memory chat_cache traces feedback kept observations claims me_pauses me_questions tastes persona_kinds trips trip_money plan_reports)
FILE_DIRS=(chat_media group_photos evidence)
SERVICES=(dtid_backend dtid_worker dtid_scheduler)

echo "1/5 Backing up both databases ($stamp)"
"$HERE/backup.sh" "$stamp"

restart() {
  echo "5/5 Starting the services again"
  docker start "${SERVICES[@]}" >/dev/null 2>&1 || true
  # nginx asked for the backend's address once, when it started; the restarted backend can have another one (see deploy.sh).
  docker exec dtid_nginx nginx -s reload >/dev/null 2>&1 || true
}
trap restart EXIT

echo "2/5 Stopping the services that write"
docker stop "${SERVICES[@]}" >/dev/null 2>&1 || true

echo "3/5 Clearing traveller data"
mysql() { docker exec -i dtid_mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -N dtid_db' ; }
have="$(echo 'SHOW TABLES;' | mysql)"
sql="SET FOREIGN_KEY_CHECKS=0;"
for t in "${MYSQL_TABLES[@]}"; do
  if grep -qx "$t" <<<"$have"; then
    sql+=" TRUNCATE TABLE \`$t\`;"
  fi
done
sql+=" SET FOREIGN_KEY_CHECKS=1;"
echo "$sql" | mysql
echo "  accounts left: $(echo 'SELECT COUNT(*) FROM tourists;' | mysql)"

pg_have="$(docker exec dtid_postgres psql -U postgres -d geofencing_db -tAc \
  "SELECT tablename FROM pg_tables WHERE schemaname = 'public'")"
pg_list=()
for t in "${PG_TABLES[@]}"; do
  if grep -qx "$t" <<<"$pg_have"; then pg_list+=("$t"); fi
done
if [ "${#pg_list[@]}" -gt 0 ]; then
  docker exec dtid_postgres psql -U postgres -d geofencing_db -qc "TRUNCATE $(IFS=,; echo "${pg_list[*]}")"
fi

echo "4/5 Removing traveller files"
for d in "${FILE_DIRS[@]}"; do
  dir="$DATA/storage/$d"
  if [ -d "$dir" ]; then
    find "$dir" -mindepth 1 -delete
  fi
done

echo "Fresh start done. The backup $stamp is in $DATA/backups (and the bucket, when one is set)."
