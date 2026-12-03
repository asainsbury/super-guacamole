#!/usr/bin/env bash
# Push the endpoint list to the SSD share; the container picks it up on its
# next probe cycle (no restart). Only used when the app runs without GIT_URL.
#   SWITCH_PASS='...' scripts/push-config.sh [file]   (default app-config/endpoints.conf)
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="${1:-app-config/endpoints.conf}"
scripts/switch-scp.sh "$SRC" usbflash1:iox_host_data_share/endpoints.conf
echo "Pushed $SRC (md5 $(md5 -q "$SRC")). Check: curl http://192.168.100.20:8000/status.txt"
