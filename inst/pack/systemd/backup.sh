#!/bin/bash
# Nightly backup of {{app}} (run by {{app}}-backup.timer): pg_dump as the
# backup login, kept {{backup_keep_days}} days, a copy of new document files and, with
# recovery to a point in time on, a base backup every {{base_backup_days}} days.
set -euo pipefail
set -a; . /etc/{{app}}/{{app}}.env; set +a
B=/var/backups/{{app}}
f=$B/{{app}}-daily-$(date -u +%Y%m%dT%H%M%SZ).dump
runuser -u {{app}} -- env PGPASSWORD="$BRASS_BACKUP_PASSWORD" pg_dump -h localhost -U {{app}}_backup -d {{app}} -Fc -f "$f.part"
mv "$f.part" "$f"
echo "backup $f"
find "$B" -maxdepth 1 -name "*.dump" -mtime +{{backup_keep_days}} -delete
runuser -u {{app}} -- sh /opt/brass/{{app}}/recovery/documents-backup.sh {{document_root}} "$B/documents" || echo "document copy failed"
if [ {{pitr}} = 1 ] && [ -z "$(find "$B/base" -maxdepth 1 -name '*Z' -mtime -{{base_backup_days}} 2>/dev/null)" ]; then
  runuser -u postgres -- env BASE_DIR="$B/base" WAL_DIR="$B/wal" sh /opt/brass/{{app}}/recovery/basebackup.sh
fi
