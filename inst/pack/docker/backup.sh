#!/bin/sh
# Every night: pg_dump as the backup login (BYPASSRLS), kept {{backup_keep_days}} days,
# and a copy of new document files. With recovery to a point in time on
# (PITR=1), also a base backup every {{base_backup_days}} days, with pruning.
set -eu
mkdir -p /backups
while true; do
  /bin/sh /scripts/backup-once.sh daily || echo "backup failed $(date -u)"
  find /backups -maxdepth 1 -name '*.dump' -mtime +{{backup_keep_days}} -delete
  /bin/sh /recovery/documents-backup.sh /documents /backups/documents || echo "document copy failed $(date -u)"
  if [ "${PITR:-0}" = 1 ] && [ -z "$(find /backups/base -maxdepth 1 -name '*Z' -mtime -{{base_backup_days}} 2>/dev/null)" ]; then
    BASE_DIR=/backups/base WAL_DIR=/backups/wal /bin/sh /recovery/basebackup.sh || echo "base backup failed $(date -u)"
  fi
  sleep 86400
done
