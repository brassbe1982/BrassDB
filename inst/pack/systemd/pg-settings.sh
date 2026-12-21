#!/bin/bash
# PostgreSQL settings of this pack (memory, recovery to a point in time) in
# conf.d; the database restarts only when they changed. Run by install.sh
# and upgrade.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
CONF=/etc/postgresql/{{pg_version}}/main/conf.d/{{app}}.conf
install -d /etc/postgresql/{{pg_version}}/main/conf.d
if [ {{pitr}} = 1 ]; then
  install -d -o postgres -g {{app}} -m 2750 /var/backups/{{app}}/wal /var/backups/{{app}}/base
fi
install -d /opt/brass/{{app}}
cp -r recovery systemd/backup.sh /opt/brass/{{app}}/
if ! cmp -s systemd/postgresql.conf "$CONF"; then
  install -m 644 systemd/postgresql.conf "$CONF"
  echo "PostgreSQL settings changed: restarting PostgreSQL (a few seconds)."
  systemctl restart postgresql@{{pg_version}}-main
  until runuser -u postgres -- pg_isready -q; do sleep 1; done
fi
