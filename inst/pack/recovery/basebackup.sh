#!/bin/sh
# Base backup for recovery to a point in time, then pruning: the newest
# KEEP base backups are kept, with the archived database log (WAL) they need;
# older base backups and log files are removed, so the archive never fills
# the disk. Runs in the backup container (Docker) or as postgres (native).
# Environment: BASE_DIR, WAL_DIR, KEEP (default {{base_keep}}), and PGHOST,
# PGUSER, PGPASSWORD for pg_basebackup when not on the local socket.
set -eu
BASE_DIR=${BASE_DIR:?}; WAL_DIR=${WAL_DIR:?}; KEEP=${KEEP:-{{base_keep}}}
ts=$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$BASE_DIR"
rm -rf "$BASE_DIR"/*.part
pg_basebackup -D "$BASE_DIR/$ts.part" -Ft -z -X fetch --checkpoint=fast
date -u '+%Y-%m-%d %H:%M:%S' > "$BASE_DIR/$ts.part/finished"
mv "$BASE_DIR/$ts.part" "$BASE_DIR/$ts"
echo "base backup $BASE_DIR/$ts"
# keep the newest KEEP
n=0
for d in $(ls -1d "$BASE_DIR"/*Z 2>/dev/null | sort -r); do
  n=$((n + 1))
  [ "$n" -gt "$KEEP" ] && rm -rf "$d" && echo "removed old base backup $d"
done
# log files older than the oldest kept base backup are no longer needed
oldest=$(ls -1d "$BASE_DIR"/*Z | sort | head -n 1)
wal=$(tar -xzOf "$oldest/base.tar.gz" backup_label | sed -n 's/^START WAL LOCATION: .*(file \([0-9A-F]*\))$/\1/p')
[ -n "$wal" ] && pg_archivecleanup -x .gz "$WAL_DIR" "$wal"
echo "log kept from $wal"
