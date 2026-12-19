#!/bin/sh
# Daily pg_dump as the backup login (BYPASSRLS), keep {{backup_keep_days}} days.
set -eu
mkdir -p /backups
while true; do
  /bin/sh /scripts/backup-once.sh daily || echo "backup failed $(date -u)"
  find /backups -name '*.dump' -mtime +{{backup_keep_days}} -delete
  sleep 86400
done
