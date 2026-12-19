#!/bin/bash
# Go back to the previous release's code. The database keeps the new
# migrations; to undo those too, restore the pre-upgrade backup (PACK.md).
set -euo pipefail
PREV=$(cat /srv/{{app}}/previous_release)
ln -sfn "$PREV" /srv/{{app}}/current
systemctl restart {{unit_list}}
echo "Back on $PREV"
