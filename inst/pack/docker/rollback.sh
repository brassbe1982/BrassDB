#!/bin/bash
# Run from the folder of the release to go back to (its image must still be
# loaded: docker images brass/{{app}}). App processes go back one at a time;
# the database keeps the newer migrations: to undo those, restore the
# pre-upgrade backup from /var/backups/{{app}} (PACK.md).
set -euo pipefail
cd "$(dirname "$0")/.."
NEW=${1:?give the folder of the pack being rolled back, which holds docker/.env}
cp "$NEW/docker/.env" docker/.env
C="docker compose -f docker/compose.yaml --env-file docker/.env"
for s in {{app_services}}; do
  $C up -d --no-deps "$s"
  for i in $(seq 1 60); do
    st=$(docker inspect -f '{{.State.Health.Status}}' "$($C ps -q "$s")" 2>/dev/null || echo starting)
    [ "$st" = healthy ] && break; sleep 3
  done
done
cp docker/nginx.conf /opt/brass/{{app}}/nginx.conf
$C exec -T nginx nginx -s reload
{{worker_up}}
echo "Back on {{version}}"
