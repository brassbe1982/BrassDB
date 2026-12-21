#!/bin/bash
# What recovery to a point in time needs in the running database: the backup
# login may take base backups over the compose network. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."
C="docker compose -f docker/compose.yaml --env-file docker/.env"
install -d -o 999 -g 999 -m 700 /var/backups/{{app}}/wal
$C exec -T db psql -U postgres -v ON_ERROR_STOP=1 -qc "ALTER ROLE {{app}}_backup REPLICATION"
$C exec -T db sh -c 'grep -q "^host replication {{app}}_backup " "$PGDATA/pg_hba.conf" || echo "host replication {{app}}_backup all scram-sha-256" >> "$PGDATA/pg_hba.conf"'
$C exec -T db psql -U postgres -qAtc "SELECT pg_reload_conf()" >/dev/null
echo "recovery to a point in time: on (log archive /var/backups/{{app}}/wal, base backups /var/backups/{{app}}/base)"
