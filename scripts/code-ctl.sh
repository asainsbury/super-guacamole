#!/usr/bin/env bash
# Code track: control which code bundle the container runs.
#   SWITCH_PASS='...' scripts/code-ctl.sh <action> [args]
#
#   status          loader status (image, code, previous, worker, last event) + probe results
#   list            bundles on the SSD share and the bundles in this repo
#   activate VER    write code.version = VER and wait for the loader to switch
#   rollback        activate the previous version reported by the loader
#   logs [N]        last N lines (default 30) of loader.log and probe.log
#
# The loader checks code.version every CHECK_INTERVAL (10 s). A switch takes
# about 15-20 s: 10 s check + unpack + 5 s startup grace.
set -euo pipefail
cd "$(dirname "$0")/.."
APP_URL="${APP_URL:-http://192.168.100.20:8000}"
SCRATCH="$(mktemp -d)"; trap 'rm -rf "$SCRATCH"' EXIT
loader() { curl -fsS -m 5 "$APP_URL/loader.txt"; }
field() { loader | sed -n "s/^$1=//p"; }

act="${1:-status}"; shift || true
case "$act" in
  status)
    loader; echo; curl -fsS -m 5 "$APP_URL/status.txt" ;;
  list)
    : "${SWITCH_PASS:?set SWITCH_PASS}"
    echo "On the switch (usbflash1:iox_host_data_share/bundles):"
    scripts/switch-cmd.sh 'dir usbflash1:iox_host_data_share/bundles' | grep -aE 'code-.*\.tgz$' | awk '{print "  " $NF}'
    echo "In this repo (bundles/):"; ls bundles/*.tgz 2>/dev/null | sed 's|^|  |'
    echo "Loader: code=$(field code) previous=$(field previous)" ;;
  activate)
    : "${SWITCH_PASS:?set SWITCH_PASS}"
    VER="${1:?version}"
    echo "$VER" > "$SCRATCH/code.version"
    echo "==> Setting code.version = $VER"
    scripts/switch-scp.sh "$SCRATCH/code.version" usbflash1:iox_host_data_share/code.version
    T0=$(date +%s)
    for _ in $(seq 1 45); do
        sleep 2
        ev=$(field last_event || true)
        if [ "$(field code || true)" = "$VER" ] && [[ "$ev" == *"$VER"* ]]; then
            echo "    code $VER running after $(( $(date +%s) - T0 ))s ($ev)"; exit 0
        fi
        if [[ "$ev" == "code $VER "* ]]; then echo "    FAILED: $ev" >&2; exit 1; fi
    done
    echo "    timeout: loader reports code=$(field code), last_event=$(field last_event)" >&2; exit 1 ;;
  rollback)
    PREV=$(field previous)
    [ -n "$PREV" ] || { echo "loader reports no previous version" >&2; exit 1; }
    "$0" activate "$PREV" ;;
  logs)
    : "${SWITCH_PASS:?set SWITCH_PASS}"
    for f in loader probe; do
        scripts/switch-get.sh "usbflash1:iox_host_data_share/logs/$f.log" "$SCRATCH/$f.log" >/dev/null
        echo "== $f.log"; tail -n "${1:-30}" "$SCRATCH/$f.log"
    done ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
