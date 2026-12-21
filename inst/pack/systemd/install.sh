#!/bin/bash
# Native install of {{app}} {{version}} on Ubuntu 24.04 (systemd, nginx,
# PostgreSQL {{pg_version}} from Ubuntu). R packages come from the pack, so the
# R side needs no internet. Usage: sudo ./systemd/install.sh   (from the pack folder)
set -euo pipefail
cd "$(dirname "$0")/.."
PACK=$(pwd)
VERSION={{version}}
need() { command -v "$1" >/dev/null || { echo "Missing $1. Install: apt-get install -y $2"; exit 1; }; }
need Rscript r-base
need psql postgresql
need nginx nginx
need openssl openssl
need curl curl
# R packages build from source: compilers and headers
dpkg -s r-base-dev libpq-dev libssl-dev libcurl4-openssl-dev libuv1-dev libsodium-dev >/dev/null 2>&1 || {
  echo "Missing build packages. Install: apt-get install -y r-base-dev libpq-dev libssl-dev libcurl4-openssl-dev libuv1-dev libsodium-dev"; exit 1; }

id -u {{app}} >/dev/null 2>&1 || useradd --system --home /srv/{{app}} --shell /usr/sbin/nologin {{app}}
install -d -o {{app}} -g {{app}} /srv/{{app}}/releases /srv/{{app}}/library /var/backups/{{app}} {{document_root}} /srv/{{app}}/analytics
install -d -m 750 -o root -g {{app}} /etc/{{app}}
bash systemd/pg-settings.sh

if [ ! -f /etc/{{app}}/{{app}}.env ]; then
  gen() { openssl rand -hex 24; }
  OWNER=$(gen); APPPW=$(gen); BACKUP=$(gen)
  sudo -u postgres env BRASS_OWNER_PASSWORD=$OWNER BRASS_APP_PASSWORD=$APPPW BRASS_BACKUP_PASSWORD=$BACKUP POSTGRES_USER=postgres bash systemd/roles.sh
  cat > /etc/{{app}}/{{app}}.env <<ENV
BRASSDB_ENGINE=postgres
BRASSDB_PG_HOST=localhost
BRASSDB_PG_DB={{app}}
BRASSDB_PG_USER={{app}}_app
BRASSDB_PG_PASSWORD=$APPPW
BRASSDB_PG_BACKUP_USER={{app}}_backup
BRASSDB_PG_BACKUP_PASSWORD=$BACKUP
BRASS_BACKUP_PASSWORD=$BACKUP
BRASS_OWNER_PASSWORD=$OWNER
BRASSDB_POOL_MAX={{pool_max}}
BRASSDB_DOCUMENT_ROOT={{document_root}}
BRASSDB_ANALYTICS_DIR=/srv/{{app}}/analytics
BRASS_BACKUP_DIR=/var/backups/{{app}}
BRASS_APP_PROCESSES={{processes}}
BRASSDB_SECRET_KEY=$(openssl rand -hex 32)
{{extra_env}}
ENV
  chmod 640 /etc/{{app}}/{{app}}.env; chown root:{{app}} /etc/{{app}}/{{app}}.env
  echo "Secrets written to /etc/{{app}}/{{app}}.env"
fi

echo "Installing R packages from the pack..."
Rscript r-packages/install.R "$PACK/r-packages" /srv/{{app}}/library
chown -R {{app}}:{{app}} /srv/{{app}}/library

REL=/srv/{{app}}/releases/$VERSION
rm -rf "$REL"; install -d -o {{app}} -g {{app}} "$REL"
cp -a app scripts "$REL"/
chown -R {{app}}:{{app}} "$REL"
PREV=$(readlink -f /srv/{{app}}/current 2>/dev/null || true)
ln -sfn "$REL" /srv/{{app}}/current
[ -n "$PREV" ] && echo "$PREV" > /srv/{{app}}/previous_release

echo "Applying migrations as {{app}}_owner..."
set -a; . /etc/{{app}}/{{app}}.env; set +a
( cd "$REL" && R_LIBS_SITE=/srv/{{app}}/library BRASSDB_PG_USER={{app}}_owner BRASSDB_PG_PASSWORD=$BRASS_OWNER_PASSWORD Rscript scripts/migrate.R app/migrations )

cp systemd/app@.service /etc/systemd/system/{{app}}@.service
cp systemd/app.target /etc/systemd/system/{{app}}.target
cp systemd/backup.service /etc/systemd/system/{{app}}-backup.service
cp systemd/backup.timer /etc/systemd/system/{{app}}-backup.timer
{{worker_install}}
systemctl daemon-reload
systemctl enable --now {{app}}.target {{app}}-backup.timer
systemctl restart {{unit_list}}
{{worker_start}}

# Ubuntu's own default site also claims port 80 as default_server: remove its
# link (the file stays in sites-available) so the browser gets this app.
rm -f /etc/nginx/sites-enabled/default
cp systemd/nginx.conf /etc/nginx/sites-available/{{app}}.conf
ln -sfn /etc/nginx/sites-available/{{app}}.conf /etc/nginx/sites-enabled/{{app}}.conf
nginx -t && systemctl reload nginx

echo "Waiting for the app processes..."
for port in {{ports}}; do
  for i in $(seq 1 40); do curl -fsS "http://127.0.0.1:$port/" >/dev/null 2>&1 && break; sleep 3; done
  curl -fsS "http://127.0.0.1:$port/" >/dev/null || {
    echo "The app process on port $port does not answer. Its log: journalctl -u {{app}}@$port.service -n 50"
    journalctl -u {{app}}@$port.service -n 15 --no-pager || true
    exit 1; }
  echo "process $port: up"
done
# and through nginx, as a browser reaches it
page=$(curl -fsS "http://127.0.0.1:{{http_port}}/" 2>/dev/null || curl -fsSk "https://127.0.0.1:{{http_port}}/" 2>/dev/null || true)
echo "$page" | grep -qi shiny || { echo "nginx on port {{http_port}} does not serve the app. Check: nginx -T | grep -n listen"; exit 1; }
echo "nginx on port {{http_port}}: serves the app"
# a first backup now, so the server is never without one until 02:00
systemctl start {{app}}-backup.service
( cd "$REL" && R_LIBS_SITE=/srv/{{app}}/library Rscript scripts/doctor.R )
echo "{{app}} $VERSION is installed."
