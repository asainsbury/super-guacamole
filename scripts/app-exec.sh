#!/usr/bin/env bash
# Run shell commands inside an IOx container via
# `app-hosting connect appid <app> session` on the switch.
# Each argument is one shell command line, run in order in a single session.
#
#   SWITCH_PASS='...' scripts/app-exec.sh hello 'uname -a' 'df -h'
#
# Env: SWITCH_HOST (default 192.168.100.1), SWITCH_USER (default admin),
#      SWITCH_PASS (required), APP_TIMEOUT seconds per command (default 300).
#
# Notes:
# - BusyBox ash in the container sends a cursor-position query (ESC[6n) after
#   each prompt; this script answers it so the shell doesn't stall.
# - Command completion is detected with an end marker, not the prompt. The
#   marker pattern must come before the ESC[6n pattern: expect tries patterns
#   in order, and the ESC[6n match would otherwise swallow the marker.
set -euo pipefail

APP="${1:?usage: app-exec.sh <appid> 'cmd' ['cmd' ...]}"; shift
: "${SWITCH_PASS:?set SWITCH_PASS}"
export SWITCH_HOST="${SWITCH_HOST:-192.168.100.1}"
export SWITCH_USER="${SWITCH_USER:-admin}"
export APP_TIMEOUT="${APP_TIMEOUT:-300}"
export SWITCH_PASS APP

expect -f - -- "$@" <<'EOF' | LC_ALL=C tr -d '\r' | LC_ALL=C sed -e 's/\x1b\[[0-9;]*[A-Za-z]//g' | grep -avE 'post-quantum|store now, decrypt|openssh.com/pq|^spawn |Password:|^$'
set timeout 60
log_user 0
spawn ssh -o PubkeyAuthentication=no -o StrictHostKeyChecking=accept-new $env(SWITCH_USER)@$env(SWITCH_HOST)
expect "assword:"
send "$env(SWITCH_PASS)\r"
expect -re {#\s*$}
send "app-hosting connect appid $env(APP) session\r"
expect {
    -ex "\033\[6n" { send "\033\[1;1R" }
    -re {# $} {}
    timeout { puts "!! no container shell"; exit 1 }
}
set timeout $env(APP_TIMEOUT)
foreach c $argv {
    puts "\n\$ $c"
    send "$c; echo __E\"\"ND__\r"
    log_user 1
    expect {
        -re {\n__END__} {}
        -ex "\033\[6n" { send "\033\[1;1R"; exp_continue }
        timeout { puts "\n!! timeout: $c"; exit 1 }
    }
    log_user 0
}
send "exit\r"
expect -re {#\s*$}
send "exit\r"
expect eof
EOF
