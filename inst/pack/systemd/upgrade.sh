#!/bin/bash
# Upgrade to this pack's version: backup, migrate, then restart the app
# processes one at a time (sticky sessions move users of the restarting
# process to the others). Rollback: sudo ./systemd/rollback.sh
set -euo pipefail
cd "$(dirname "$0")/.."
PACK=$(pwd); VERSION={{version}}
# packs before BrassDB 0.12.1 had no key for authenticator secrets
grep -q '^BRASSDB_SECRET_KEY=.' /etc/{{app}}/{{app}}.env || echo "BRASSDB_SECRET_KEY=$(openssl rand -hex 32)" >> /etc/{{app}}/{{app}}.env
set -a; . /etc/{{app}}/{{app}}.env; set +a
bash systemd/pg-settings.sh
cp systemd/backup.service /etc/systemd/system/{{app}}-backup.service
systemctl daemon-reload
f=/var/backups/{{app}}/{{app}}-pre-upgrade-$VERSION-$(date -u +%Y%m%dT%H%M%SZ).dump
PGPASSWORD="$BRASS_BACKUP_PASSWORD" pg_dump -h localhost -U {{app}}_backup -d {{app}} -Fc -f "$f"
echo "Backup: $f"
Rscript r-packages/install.R "$PACK/r-packages" /srv/{{app}}/library
REL=/srv/{{app}}/releases/$VERSION
rm -rf "$REL"; install -d -o {{app}} -g {{app}} "$REL"; cp -a app scripts "$REL"/; chown -R {{app}}:{{app}} "$REL"
readlink -f /srv/{{app}}/current > /srv/{{app}}/previous_release
( cd "$REL" && R_LIBS_SITE=/srv/{{app}}/library BRASSDB_PG_USER={{app}}_owner BRASSDB_PG_PASSWORD=$BRASS_OWNER_PASSWORD Rscript scripts/migrate.R app/migrations )
ln -sfn "$REL" /srv/{{app}}/current
for port in {{ports}}; do
  systemctl restart {{app}}@$port.service
  for i in $(seq 1 40); do curl -fsS "http://127.0.0.1:$port/" >/dev/null 2>&1 && break; sleep 3; done
  curl -fsS "http://127.0.0.1:$port/" >/dev/null || { echo "Process on port $port did not come back. Run ./systemd/rollback.sh"; exit 1; }
  echo "process $port: up"
done
{{worker_restart}}
# Ubuntu's own default site also claims port 80 as default_server: remove its
# link (the file stays in sites-available) so the browser gets this app.
rm -f /etc/nginx/sites-enabled/default
cp systemd/nginx.conf /etc/nginx/sites-available/{{app}}.conf
nginx -t && systemctl reload nginx
( cd "$REL" && R_LIBS_SITE=/srv/{{app}}/library Rscript scripts/doctor.R )
