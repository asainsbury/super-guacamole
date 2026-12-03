#!/usr/bin/env bash
# Copy a file from the switch to the laptop with legacy SCP.
#   SWITCH_PASS='...' scripts/switch-get.sh <ios-path> <local-file>
#   e.g. scripts/switch-get.sh usbflash1:iox_host_data_share/logs/probe.log probe.log
set -euo pipefail
: "${SWITCH_PASS:?set SWITCH_PASS}"
SRC="${1:?switch path}"; DST="${2:?local file}"
export SWITCH_HOST="${SWITCH_HOST:-192.168.100.1}" SWITCH_USER="${SWITCH_USER:-admin}" SWITCH_PASS SRC DST
expect -f - <<'EOF2' | LC_ALL=C tr -d '\r' | grep -aE '100%|rror|denied|No such' || true
set timeout 600
spawn scp -O -o PubkeyAuthentication=no -o StrictHostKeyChecking=accept-new $env(SWITCH_USER)@$env(SWITCH_HOST):$env(SRC) $env(DST)
expect "assword:"
send "$env(SWITCH_PASS)\r"
expect eof
catch wait r
exit [lindex $r 3]
EOF2
