#!/usr/bin/env bash
# Lab syslog collector on the laptop: receives UDP syslog from the switch
# (IOS-XE `logging host`) and from the container's loader (SYSLOG_TARGET),
# and appends each message to lab-logs/syslog.log with the laptop's receive
# time and the sender's IP.
#
#   scripts/syslog-collector.sh start | stop | status | tail [N] | follow
#
# Listens on UDP 5514 (not 514, so it needs no root). The file is the record
# that survives a power cut of the switch: the switch's own log buffer doesn't.
# lab-logs/ is git-ignored. Rotates at 10 MB (one old file kept).
set -euo pipefail
cd "$(dirname "$0")/.."
PORT="${SYSLOG_PORT:-5514}"
DIR="lab-logs"; LOG="$DIR/syslog.log"; PIDF="$DIR/collector.pid"
mkdir -p "$DIR"

running() { [ -f "$PIDF" ] && kill -0 "$(cat "$PIDF")" 2>/dev/null; }

case "${1:-status}" in
  start)
    running && { echo "already running (pid $(cat "$PIDF")), writing $LOG"; exit 0; }
    nohup python3 -I -u - "$PORT" "$LOG" >"$DIR/collector.out" 2>&1 <<'PY' &
import socket, sys, os, datetime
port, path = int(sys.argv[1]), sys.argv[2]
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("0.0.0.0", port))
while True:
    data, (ip, _) = s.recvfrom(8192)
    msg = data.decode("utf-8", "replace").strip().replace("\n", " ")
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")[:-4] + "Z"
    with open(path, "a") as f:
        f.write(f"{now} {ip} {msg}\n")
    if os.path.getsize(path) > 10 * 1024 * 1024:
        os.replace(path, path + ".1")
PY
    echo $! > "$PIDF"; sleep 1
    running || { echo "collector failed to start:"; cat "$DIR/collector.out"; exit 1; }
    echo "collector running (pid $(cat "$PIDF")) on udp/$PORT, writing $LOG" ;;
  stop)
    running && kill "$(cat "$PIDF")" && echo stopped || echo "not running"; rm -f "$PIDF" ;;
  status)
    running && echo "running (pid $(cat "$PIDF")) on udp/$PORT, $(wc -l < "$LOG" 2>/dev/null || echo 0) lines in $LOG" \
            || echo "not running" ;;
  tail)   tail -n "${2:-30}" "$LOG" ;;
  follow) tail -f "$LOG" ;;
  *) sed -n '2,11p' "$0"; exit 2 ;;
esac
