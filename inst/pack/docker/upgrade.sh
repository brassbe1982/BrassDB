#!/bin/bash
# Upgrade to this pack's version with a backup first and a rolling restart:
# one app process at a time, so the others keep serving users.
# Usage: sudo ./upgrade.sh /path/to/current/pack   (the folder holding docker/.env)
set -euo pipefail
cd "$(dirname "$0")/.."
OLD=${1:?give the folder of the installed pack}
cp "$OLD/docker/.env" docker/.env
# packs before BrassDB 0.12.1 had no key for authenticator secrets
grep -q '^BRASSDB_SECRET_KEY=.' docker/.env || echo "BRASSDB_SECRET_KEY=$(openssl rand -hex 32)" >> docker/.env
[ -f images.tar ] && docker load -i images.tar
C="docker compose -f docker/compose.yaml --env-file docker/.env"
mkdir -p /var/backups/{{app}}
cp -r docker/backup.sh docker/backup-once.sh recovery /opt/brass/{{app}}/
# --no-deps: the database keeps running through the whole upgrade
$C run --rm --no-deps backup /bin/sh /scripts/backup-once.sh pre-upgrade-{{version}}
# services whose settings changed in this pack (database settings, recovery
# to a point in time, TLS, log limits) are recreated; the others keep running
changed() { [ "$($C config --hash "$1" | cut -d' ' -f2)" != "$(docker inspect -f '{{index .Config.Labels "com.docker.compose.config-hash"}}' "$($C ps -q "$1")" 2>/dev/null)" ]; }
[ {{pitr}} = 1 ] && install -d -o 999 -g 999 -m 700 /var/backups/{{app}}/wal
if changed db; then
  echo "Database settings changed: restarting the database (a few seconds)."
  $C up -d --no-deps db
  until $C exec -T db pg_isready -U postgres >/dev/null 2>&1; do sleep 2; done
fi
[ {{pitr}} = 1 ] && ./docker/pitr-setup.sh
$C run --rm --no-deps migrate
for s in {{app_services}}; do
  $C up -d --no-deps "$s"
  for i in $(seq 1 60); do
    st=$(docker inspect -f '{{.State.Health.Status}}' "$($C ps -q "$s")" 2>/dev/null || echo starting)
    [ "$st" = healthy ] && break; sleep 3
  done
  [ "$st" = healthy ] || { echo "$s did not become healthy: stop and run rollback (see PACK.md)"; exit 1; }
done
cp docker/nginx.conf /opt/brass/{{app}}/nginx.conf
if changed nginx; then $C up -d --no-deps nginx; else $C exec -T nginx nginx -s reload; fi
changed backup && $C up -d --no-deps backup
{{worker_up}}
$C up -d --no-recreate
$C run --rm --no-deps doctor
