#!/bin/bash
# Encrypted copy of the newest backups to another disk or a network share.
# Usage: sudo ./offsite.sh <folder>    (for example a mounted USB disk)
# Copies the newest nightly database backup, the document files and, when
# recovery to a point in time is on, the newest base backup with the log
# since, as one file encrypted with AES-256. The key is made on first use in
# /etc/{{app}}/offsite.key: keep a copy of it away from the server and away
# from the backup disk, or the copies cannot be read.
# Read one back: openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 \
#   -pass file:offsite.key -in <file>.enc | tar -xz
set -euo pipefail
DEST=${1:?give the folder to copy to}
KEEP=${KEEP:-{{offsite_keep}}}
B=/var/backups/{{app}}
KEY=/etc/{{app}}/offsite.key
[ -d "$DEST" ] || { echo "Not a folder: $DEST"; exit 1; }
if [ ! -f "$KEY" ]; then
  install -d -m 750 /etc/{{app}}
  openssl rand -hex 32 > "$KEY"; chmod 600 "$KEY"
  echo "New key $KEY: copy it now to a safe place away from the server and the backup disk."
fi
items=()
dump=$(ls -1t "$B"/*-daily-*.dump 2>/dev/null | head -n 1 || true)
[ -n "$dump" ] && items+=("${dump#$B/}")
[ -d "$B/documents" ] && items+=(documents)
base=$(ls -1d "$B"/base/*Z 2>/dev/null | sort | tail -n 1 || true)
[ -n "$base" ] && items+=("${base#$B/}" wal)
[ ${#items[@]} -gt 0 ] || { echo "Nothing to copy in $B yet."; exit 1; }
out="$DEST/{{app}}-offsite-$(date -u +%Y%m%dT%H%M%SZ).tar.gz.enc"
tar -C "$B" -czf - "${items[@]}" | openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass "file:$KEY" -out "$out.part"
mv "$out.part" "$out"
sha256sum "$out" > "$out.sha256"
echo "copied: $out ($(du -h "$out" | cut -f1))"
ls -1t "$DEST"/{{app}}-offsite-*.tar.gz.enc | tail -n +$((KEEP + 1)) | while read -r f; do rm -f "$f" "$f.sha256"; echo "removed $f"; done
