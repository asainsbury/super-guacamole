#!/usr/bin/env bash
# Probe a serial console: send a CR (or given text) and print what comes back.
# Usage: console-probe.sh [baud] [text] [wait-seconds]
#   DEV=/dev/cu.usbserial-XXXX console-probe.sh 9600 'show clock' 5
set -euo pipefail

DEV="${DEV:-$(ls /dev/cu.usbserial-* 2>/dev/null | head -1)}"
BAUD="${1:-9600}"
TEXT="${2:-}"
WAIT="${3:-4}"

[ -n "$DEV" ] && [ -e "$DEV" ] || { echo "No USB serial device found" >&2; exit 1; }
echo "# $DEV @ $BAUD 8N1" >&2

(
  exec 3<>"$DEV"
  stty -f "$DEV" "$BAUD" cs8 -cstopb -parenb raw -echo -crtscts clocal
  dd bs=1 count=200000 <&3 2>/dev/null & P=$!
  sleep 0.5
  printf '%s\r' "$TEXT" >&3
  sleep "$WAIT"
  kill "$P" 2>/dev/null || true
) | LC_ALL=C tr -d '\r' | LC_ALL=C cat -v
echo
