#!/bin/bash
# Put the database back to a moment in the past, or to the last moment
# before a crash. Needs a pack built with pitr = TRUE.
# Usage: sudo ./docker/restore.sh "2027-01-15 14:30:00"   (UTC)
#        sudo ./docker/restore.sh latest
# The app stops during the restore. The data as it was is kept in
# /var/backups/{{app}}/pre-restore-<time>/ until you remove it.
set -euo pipefail
cd "$(dirname "$0")/.."
TARGET=${1:?'give a UTC time such as "2027-01-15 14:30:00", or latest'}
[ "$TARGET" = latest ] || [[ "$TARGET" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}(:[0-9]{2})?$ ]] || { echo "Time must look like 2027-01-15 14:30:00 (UTC)"; exit 1; }
C="docker compose -f docker/compose.yaml --env-file docker/.env"
B=/var/backups/{{app}}
ls -d "$B"/base/*Z >/dev/null 2>&1 || { echo "No base backup in $B/base: was the pack built with pitr = TRUE?"; exit 1; }
if [ "${2:-}" != "--yes" ]; then
  read -r -p "This stops {{app}} and puts its database back to $TARGET (UTC). Type RESTORE to go on: " ans
  [ "$ans" = RESTORE ] || { echo "Nothing changed."; exit 1; }
fi
ts=$(date -u +%Y%m%dT%H%M%SZ)
$C stop {{app_services}} {{worker_service}} backup
$C stop db
docker run --rm -v {{app}}_pgdata:/var/lib/postgresql/data -v "$B":/backups -v /opt/brass/{{app}}/recovery:/recovery:ro \
  -e PGDATA=/var/lib/postgresql/data -e BASE_DIR=/backups/base -e WAL_SERVER_DIR=/wal -e TARGET="$TARGET" \
  -e SAFETY_DIR=/backups/pre-restore-$ts postgres:{{pg_version}} bash /recovery/pitr-restore.sh
$C up -d --no-deps db
echo "Replaying the database log..."
for i in $(seq 1 1800); do
  r=$($C exec -T db psql -U postgres -qAtc "SELECT pg_is_in_recovery()" 2>/dev/null || echo starting)
  [ "$r" = f ] && break; sleep 2
done
[ "$r" = f ] || { echo "The database did not finish recovery: $C logs --tail 50 db"; exit 1; }
$C exec -T db psql -U postgres -qc "ALTER SYSTEM RESET restore_command" -c "ALTER SYSTEM RESET recovery_target_time" \
  -c "ALTER SYSTEM RESET recovery_target_action" -c "SELECT pg_reload_conf()" >/dev/null
$C exec -T db psql -U postgres -d {{app}} -qAtc "SELECT 'database back at ' || now()"
# a new base backup at once: the restored database starts a new log timeline
$C run --rm --no-deps backup sh -c 'BASE_DIR=/backups/base WAL_DIR=/backups/wal /bin/sh /recovery/basebackup.sh'
$C up -d --no-recreate
$C run --rm --no-deps doctor || true
echo "Restored to $TARGET. Document files are not rolled back; run brass_analytics_refresh(full = TRUE) for the extracts."
echo "The data as it was: $B/pre-restore-$ts (remove it once you have checked the restore)."
