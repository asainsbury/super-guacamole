#!/usr/bin/env bash
# Set the switch clock to the laptop's UTC time. The C9300X keeps it across
# reloads and power cuts (it has no separate `clock update-calendar` command).
# The lab is air-gapped with no NTP source, so the laptop is the reference.
# The container shares the switch kernel's clock, so this fixes its log
# timestamps too. Run at the start of a lab session, or after a long power-off.
#
#   SWITCH_PASS='...' scripts/clock-sync.sh          # set, then show the offset
#   SWITCH_PASS='...' scripts/clock-sync.sh check    # show the offset only
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SWITCH_PASS:?set SWITCH_PASS}"

offset() {
    local sw; sw=$(scripts/switch-cmd.sh 'show clock' | grep -aE '^\*?[0-9]{2}:[0-9]{2}:[0-9]{2}' | tail -1 | tr -d '*')
    # e.g. "04:15:20.493 UTC Thu Dec 3 2026"
    local t; t=$(echo "$sw" | awk '{split($1,a,"."); print $4, $5, $6, a[1]}')
    local s; s=$(date -j -u -f '%b %d %Y %H:%M:%S' "$t" +%s 2>/dev/null) || { echo "could not parse switch clock: $sw"; return; }
    echo "switch: $sw   laptop: $(date -u '+%H:%M:%S %Z')   offset: $(( s - $(date -u +%s) )) s (switch - laptop)"
}

if [ "${1:-set}" = check ]; then offset; exit 0; fi
offset
NOW=$(date -u '+%H:%M:%S %b %d %Y')   # clock set hh:mm:ss Month day year
scripts/switch-cmd.sh "clock set $NOW" | grep -aiE 'invalid|error|%' || true
offset
