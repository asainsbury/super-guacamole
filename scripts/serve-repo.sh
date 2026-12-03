#!/usr/bin/env bash
# Serve this repo read-only over git:// on the lab network so the container
# can clone/fetch app-config/ (the lab is air-gapped, so the laptop is the
# git server). Foreground; Ctrl-C to stop.
#   scripts/serve-repo.sh            -> git://192.168.100.10/super-guacamole
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
LISTEN="${LISTEN:-192.168.100.10}"
echo "Serving $REPO as git://$LISTEN/$(basename "$REPO") (branch: $(git -C "$REPO" branch --show-current))"
exec git daemon --reuseaddr --export-all --informative-errors \
    --base-path="$(dirname "$REPO")" --listen="$LISTEN" --port=9418 "$REPO"
