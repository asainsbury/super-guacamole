#!/usr/bin/env bash
# Copy a local file to the switch with legacy SCP (IOS-XE needs scp -O).
#   SWITCH_PASS='...' scripts/switch-scp.sh <local-file> <ios-path>
#   e.g. scripts/switch-scp.sh app-config/endpoints.conf usbflash1:iox_host_data_share/endpoints.conf
set -euo pipefail
: "${SWITCH_PASS:?set SWITCH_PASS}"
SRC="${1:?local file}"; DST="${2:?switch path, e.g. usbflash1:file}"
export SWITCH_HOST="${SWITCH_HOST:-192.168.100.1}" SWITCH_USER="${SWITCH_USER:-admin}" SWITCH_PASS SRC DST
expect -f - <<'EOF2' | LC_ALL=C tr -d '\r' | grep -aE '100%|rror|denied|No such' || true
set timeout 600
spawn scp -O -o PubkeyAuthentication=no -o StrictHostKeyChecking=accept-new $env(SRC) $env(SWITCH_USER)@$env(SWITCH_HOST):$env(DST)
expect "assword:"
send "$env(SWITCH_PASS)\r"
expect eof
catch wait r
exit [lindex $r 3]
EOF2
