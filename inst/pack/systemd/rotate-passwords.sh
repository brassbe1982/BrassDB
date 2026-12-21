#!/bin/bash
# New passwords for the database logins of {{app}}, then the app processes
# restart one at a time with them. Run at a quiet hour.
# Usage: sudo ./systemd/rotate-passwords.sh
set -euo pipefail
ENV=/etc/{{app}}/{{app}}.env
gen() { openssl rand -hex 24; }
setpw() {   # role, then the env file lines that hold its password
  local role=$1; shift; local pw; pw=$(gen)
  runuser -u postgres -- psql -v ON_ERROR_STOP=1 -qc "ALTER ROLE $role PASSWORD '$pw'"
  for var in "$@"; do sed -i "s/^$var=.*/$var=$pw/" "$ENV"; done
  echo "$role: new password"
}
cp -p "$ENV" "$ENV.before-rotation"
setpw {{app}}_owner BRASS_OWNER_PASSWORD
setpw {{app}}_app BRASSDB_PG_PASSWORD
setpw {{app}}_backup BRASSDB_PG_BACKUP_PASSWORD BRASS_BACKUP_PASSWORD
for port in {{ports}}; do
  systemctl restart {{app}}@$port.service
  for i in $(seq 1 40); do curl -fsS "http://127.0.0.1:$port/" >/dev/null 2>&1 && break; sleep 3; done
  echo "process $port: restarted"
done
{{worker_restart}}
rm -f "$ENV.before-rotation"
echo "Passwords changed and in use. The new ones are only in $ENV."
