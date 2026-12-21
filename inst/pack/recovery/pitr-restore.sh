#!/bin/bash
# Puts a stopped database's data folder back to TARGET from the newest base
# backup finished before it, and sets recovery to replay the archived log up
# to TARGET. The database server is started by the caller. The data folder
# as it was is moved to SAFETY_DIR first, and its newest log files are
# reused, so "latest" loses nothing that reached the disk.
# Environment: PGDATA, BASE_DIR, WAL_SERVER_DIR (archive as the server sees
# it), TARGET ("latest" or a UTC time "YYYY-MM-DD HH:MM:SS"), SAFETY_DIR.
set -euo pipefail
: "${PGDATA:?}" "${BASE_DIR:?}" "${WAL_SERVER_DIR:?}" "${TARGET:?}" "${SAFETY_DIR:?}"
pick=""
for d in $(ls -1d "$BASE_DIR"/*Z 2>/dev/null | sort -r); do
  f=$(cat "$d/finished" 2>/dev/null || echo "")
  [ -z "$f" ] && continue
  if [ "$TARGET" = latest ] || [[ "$f" < "$TARGET" ]]; then pick=$d; break; fi
done
[ -n "$pick" ] || { echo "No base backup finished before $TARGET."; ls -1 "$BASE_DIR"; exit 1; }
echo "Base backup: $pick (finished $(cat "$pick/finished") UTC)"
mkdir -p "$SAFETY_DIR"
shopt -s dotglob nullglob
mv "$PGDATA"/* "$SAFETY_DIR"/
echo "The data as it was is in $SAFETY_DIR (remove it once the restore is checked)."
tar -xzf "$pick/base.tar.gz" -C "$PGDATA"
mkdir -p "$PGDATA/pg_wal"
[ -f "$pick/pg_wal.tar.gz" ] && tar -xzf "$pick/pg_wal.tar.gz" -C "$PGDATA/pg_wal"
# log files that never reached the archive
for w in "$SAFETY_DIR"/pg_wal/[0-9A-F]*; do
  [ -f "$w" ] && [ ! -e "$PGDATA/pg_wal/${w##*/}" ] && cp "$w" "$PGDATA/pg_wal/"
done
{
  echo "restore_command = 'gunzip -c $WAL_SERVER_DIR/%f.gz > %p'"
  [ "$TARGET" = latest ] || echo "recovery_target_time = '$TARGET+00'"
  echo "recovery_target_action = 'promote'"
} >> "$PGDATA/postgresql.auto.conf"
touch "$PGDATA/recovery.signal"
chown -R postgres:postgres "$PGDATA"
chmod 700 "$PGDATA"
echo "Ready: start the database to replay the log to $TARGET."
