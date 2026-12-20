#!/bin/bash
# Upgrade to this pack's version with a backup first and a rolling restart:
# one app process at a time, so the others keep serving users.
# Usage: sudo ./upgrade.sh /path/to/current/pack   (the folder holding docker/.env)
set -euo pipefail
cd "$(dirname "$0")/.."
OLD=${1:?give the folder of the installed pack}
cp "$OLD/docker/.env" docker/.env
[ -f images.tar ] && docker load -i images.tar
C="docker compose -f docker/compose.yaml --env-file docker/.env"
mkdir -p /var/backups/{{app}}
cp docker/backup.sh docker/backup-once.sh /opt/brass/{{app}}/
# --no-deps: the database keeps running through the whole upgrade
$C run --rm --no-deps backup /bin/sh /scripts/backup-once.sh pre-upgrade-{{version}}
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
$C exec -T nginx nginx -s reload
{{worker_up}}
$C up -d --no-recreate
$C run --rm --no-deps doctor
