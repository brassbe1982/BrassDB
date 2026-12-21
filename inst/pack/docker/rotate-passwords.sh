#!/bin/bash
# New passwords for the database logins, then the services restart one at a
# time with them. Run at a quiet hour. Usage: sudo ./docker/rotate-passwords.sh
set -euo pipefail
cd "$(dirname "$0")/.."
C="docker compose -f docker/compose.yaml --env-file docker/.env"
gen() { openssl rand -hex 24; }
cp docker/.env "docker/.env.before-rotation"; chmod 600 docker/.env.before-rotation
for pair in POSTGRES_PASSWORD:postgres BRASS_OWNER_PASSWORD:{{app}}_owner BRASS_APP_PASSWORD:{{app}}_app BRASS_BACKUP_PASSWORD:{{app}}_backup; do
  var=${pair%%:*}; role=${pair#*:}; pw=$(gen)
  # the database service keeps the first values (used only when it was created)
  grep -q "^BRASS_INIT_$var=" docker/.env || echo "BRASS_INIT_$var=$(grep "^$var=" docker/.env | cut -d= -f2-)" >> docker/.env
  $C exec -T db psql -U postgres -v ON_ERROR_STOP=1 -qc "ALTER ROLE $role PASSWORD '$pw'"
  sed -i "s/^$var=.*/$var=$pw/" docker/.env
  echo "$role: new password"
done
for s in {{app_services}}; do
  $C up -d --no-deps "$s"
  for i in $(seq 1 60); do
    st=$(docker inspect -f '{{.State.Health.Status}}' "$($C ps -q "$s")" 2>/dev/null || echo starting)
    [ "$st" = healthy ] && break; sleep 3
  done
  echo "$s: $st"
done
$C up -d --no-deps {{worker_service}} backup
rm -f docker/.env.before-rotation
$C run --rm --no-deps doctor
echo "Passwords changed and in use. The new ones are only in docker/.env."
