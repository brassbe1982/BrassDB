#!/bin/bash
# Install {{app}} {{version}} with Docker Compose on a clean server.
# Usage: sudo ./install.sh        (from the pack folder)
set -euo pipefail
cd "$(dirname "$0")/.."
PACK=$(pwd)
[ -f images.tar ] && docker load -i images.tar
mkdir -p /var/backups/{{app}}
# files the long-running services mount live outside the pack folder, so the
# next pack's upgrade does not recreate the database or nginx containers
install -d /opt/brass/{{app}}
cp -r docker/initdb docker/nginx.conf docker/backup.sh docker/backup-once.sh recovery /opt/brass/{{app}}/
[ {{pitr}} = 1 ] && install -d -o 999 -g 999 -m 700 /var/backups/{{app}}/wal
if [ ! -f docker/.env ]; then
  gen() { openssl rand -hex 24; }
  sed -e "s/@OWNER@/$(gen)/" -e "s/@APP@/$(gen)/" -e "s/@BACKUP@/$(gen)/" -e "s/@SUPER@/$(gen)/" -e "s/@SECRET@/$(openssl rand -hex 32)/" docker/env.template > docker/.env
  chmod 600 docker/.env
  echo "Passwords written to $PACK/docker/.env (keep it safe, keep it out of git)."
fi
docker compose -f docker/compose.yaml --env-file docker/.env up -d db
echo "Waiting for PostgreSQL..."
until docker compose -f docker/compose.yaml --env-file docker/.env exec -T db pg_isready -U postgres >/dev/null 2>&1; do sleep 2; done
sleep 3
[ {{pitr}} = 1 ] && ./docker/pitr-setup.sh
docker compose -f docker/compose.yaml --env-file docker/.env run --rm migrate
docker compose -f docker/compose.yaml --env-file docker/.env up -d
echo "Waiting for the app processes..."
C="docker compose -f docker/compose.yaml --env-file docker/.env"
for s in {{app_services}}; do
  for i in $(seq 1 60); do
    st=$(docker inspect -f '{{.State.Health.Status}}' "$($C ps -q "$s")" 2>/dev/null || echo starting)
    [ "$st" = healthy ] && break; sleep 3
  done
  [ "$st" = healthy ] || { echo "$s did not become healthy. Its log: $C logs --tail 50 $s"; $C logs --tail 15 "$s" || true; exit 1; }
  echo "$s: up"
done
docker compose -f docker/compose.yaml --env-file docker/.env run --rm doctor
echo "{{app}} {{version}} is running on port {{http_port}}."
