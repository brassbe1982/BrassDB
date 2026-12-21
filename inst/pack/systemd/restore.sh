#!/bin/bash
# Put the database back to a moment in the past, or to the last moment
# before a crash. Needs a pack built with pitr = TRUE.
# Usage: sudo ./systemd/restore.sh "2027-01-15 14:30:00"   (UTC)
#        sudo ./systemd/restore.sh latest
# The app stops during the restore. The data as it was is kept in
# /var/backups/{{app}}/pre-restore-<time>/ until you remove it.
set -euo pipefail
cd "$(dirname "$0")/.."
TARGET=${1:?'give a UTC time such as "2027-01-15 14:30:00", or latest'}
[ "$TARGET" = latest ] || [[ "$TARGET" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}(:[0-9]{2})?$ ]] || { echo "Time must look like 2027-01-15 14:30:00 (UTC)"; exit 1; }
B=/var/backups/{{app}}
PGDATA=/var/lib/postgresql/{{pg_version}}/main
ls -d "$B"/base/*Z >/dev/null 2>&1 || { echo "No base backup in $B/base: was the pack built with pitr = TRUE?"; exit 1; }
if [ "${2:-}" != "--yes" ]; then
  read -r -p "This stops {{app}} and puts its database back to $TARGET (UTC). Type RESTORE to go on: " ans
  [ "$ans" = RESTORE ] || { echo "Nothing changed."; exit 1; }
fi
ts=$(date -u +%Y%m%dT%H%M%SZ)
systemctl stop {{app}}-backup.timer {{app}}.target
systemctl stop {{app}}-worker.service 2>/dev/null || true
systemctl stop postgresql@{{pg_version}}-main
PGDATA=$PGDATA BASE_DIR=$B/base WAL_SERVER_DIR=$B/wal TARGET="$TARGET" SAFETY_DIR=$B/pre-restore-$ts \
  bash /opt/brass/{{app}}/recovery/pitr-restore.sh
systemctl start postgresql@{{pg_version}}-main
echo "Replaying the database log..."
for i in $(seq 1 1800); do
  r=$(runuser -u postgres -- psql -qAtc "SELECT pg_is_in_recovery()" 2>/dev/null || echo starting)
  [ "$r" = f ] && break; sleep 2
done
[ "$r" = f ] || { echo "PostgreSQL did not finish recovery: journalctl -u postgresql@{{pg_version}}-main"; exit 1; }
runuser -u postgres -- psql -qc "ALTER SYSTEM RESET restore_command" -c "ALTER SYSTEM RESET recovery_target_time" \
  -c "ALTER SYSTEM RESET recovery_target_action" -c "SELECT pg_reload_conf()" >/dev/null
# a new base backup at once: the restored database starts a new log timeline
runuser -u postgres -- env BASE_DIR="$B/base" WAL_DIR="$B/wal" sh /opt/brass/{{app}}/recovery/basebackup.sh
systemctl start {{app}}.target {{app}}-backup.timer
systemctl start {{app}}-worker.service 2>/dev/null || true
( cd /srv/{{app}}/current && set -a && . /etc/{{app}}/{{app}}.env && set +a && R_LIBS_SITE=/srv/{{app}}/library runuser -u {{app}} -- Rscript scripts/doctor.R ) || true
echo "Restored to $TARGET. Document files are not rolled back; run brass_analytics_refresh(full = TRUE) for the extracts."
echo "The data as it was: $B/pre-restore-$ts (remove it once you have checked the restore)."
