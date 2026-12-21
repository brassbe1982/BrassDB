#!/bin/sh
# Copies new document files into the backup folder. Stored files never
# change (each is named by its hash), so only new ones are copied.
# Usage: documents-backup.sh <document store> <backup folder>
set -eu
SRC=${1:?}; DEST=${2:?}
[ -d "$SRC/objects" ] || { echo "no documents yet in $SRC"; exit 0; }
mkdir -p "$DEST"
cd "$SRC"
find objects -type f | while read -r f; do
  [ -e "$DEST/$f" ] && continue
  mkdir -p "$DEST/${f%/*}"
  cp "$f" "$DEST/$f.part" && mv "$DEST/$f.part" "$DEST/$f"
done
echo "documents copied to $DEST/objects ($(find "$DEST/objects" -type f | wc -l) files)"
