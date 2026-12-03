#!/usr/bin/env bash
# Run IOS-XE commands on the switch over SSH (password auth, via expect).
# Each argument is one CLI line, sent in order in a single session.
# Confirmation prompts ([confirm], [yes/no]) are never answered automatically:
# pass the answer as the next argument (e.g. '' for Enter, 'y', 'no').
#
#   SWITCH_PASS='...' scripts/switch-cmd.sh 'show app-hosting list'
#   SWITCH_PASS='...' scripts/switch-cmd.sh 'configure terminal' 'iox' 'end'
#
# Env: SWITCH_HOST (default 192.168.100.1), SWITCH_USER (default admin),
#      SWITCH_PASS (required), SWITCH_TIMEOUT seconds per command (default 120).
set -euo pipefail

: "${SWITCH_PASS:?set SWITCH_PASS}"
export SWITCH_HOST="${SWITCH_HOST:-192.168.100.1}"
export SWITCH_USER="${SWITCH_USER:-admin}"
export SWITCH_TIMEOUT="${SWITCH_TIMEOUT:-120}"
export SWITCH_PASS

expect -f - -- "$@" <<'EOF' | LC_ALL=C tr -d '\r' | grep -avE 'post-quantum|store now, decrypt|openssh.com/pq|^$'
set timeout $env(SWITCH_TIMEOUT)
log_user 1
spawn ssh -o PubkeyAuthentication=no -o StrictHostKeyChecking=accept-new $env(SWITCH_USER)@$env(SWITCH_HOST)
expect "assword:"
send "$env(SWITCH_PASS)\r"
expect -re {[>#]\s*$}
send "terminal length 0\r"
expect -re {\n[^\n]*#\s*$}
foreach c $argv {
    send "$c\r"
    expect {
        -re {\n[^\n]*[#>]\s*$} {}
        -re {\[confirm\]\s*$|\[yes/no\]:?\s*$|\]\?\s*$} {}
        timeout { puts "\n!! timeout waiting for prompt after: $c"; exit 1 }
    }
}
send "exit\r"
expect eof
EOF
