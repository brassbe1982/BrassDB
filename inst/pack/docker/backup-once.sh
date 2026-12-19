#!/bin/sh
set -eu
f="/backups/{{app}}-${1:-manual}-$(date -u +%Y%m%dT%H%M%SZ).dump"
PGPASSWORD="$BRASS_BACKUP_PASSWORD" pg_dump -h db -U {{app}}_backup -d {{app}} -Fc -f "$f.part"
mv "$f.part" "$f"
echo "backup $f"
