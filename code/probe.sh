#!/bin/sh
# Endpoint prober (code track). Probes each endpoint in $ENDPOINTS_FILE and
# writes the results to $STATUS_FILE and $LOG_FILE.
#
#   probe.sh loop    run forever, every $INTERVAL seconds (started by run.sh)
#   probe.sh once    one cycle now, printed to stdout (manual checks)
#
# Endpoint file format, one per line ('#' comments and blank lines ignored):
#   <name> ping <host>
#   <name> tcp  <host>:<port>
#   <name> http <url>              (2xx/3xx = OK)

CODE_DIR="${CODE_DIR:-$(cd "$(dirname "$0")" && pwd)}"
CODE_VERSION="${CODE_VERSION:-$(cat "$CODE_DIR/VERSION" 2>/dev/null)}"
ENDPOINTS_FILE="${ENDPOINTS_FILE:-$CODE_DIR/endpoints.conf}"
INTERVAL="${INTERVAL:-30}"
TIMEOUT="${PROBE_TIMEOUT:-3}"
STATUS_FILE="${STATUS_FILE:-/tmp/status.txt}"
LOG_FILE="${LOG_FILE:-/tmp/probe.log}"
LOG_MAX_BYTES="${LOG_MAX_BYTES:-1048576}"

mkdir -p "$(dirname "$LOG_FILE")" "$(dirname "$STATUS_FILE")" 2>/dev/null

now_cs() { awk '{printf "%d", $1*100}' /proc/uptime; }   # centiseconds since boot
log() {
    line="$(date -u +%FT%TZ) probe[$CODE_VERSION]: $*"
    echo "$line"
    echo "$line" >> "$LOG_FILE" 2>/dev/null || return 0
    if [ "$(wc -c < "$LOG_FILE")" -gt "$LOG_MAX_BYTES" ]; then mv -f "$LOG_FILE" "$LOG_FILE.1"; fi
}

probe() { # type target -> sets RESULT, MS
    t0=$(now_cs)
    case "$1" in
        ping) ping -c 1 -W "$TIMEOUT" "$2" >/dev/null 2>&1 ;;
        tcp)  nc -z -w "$TIMEOUT" "${2%:*}" "${2##*:}" </dev/null >/dev/null 2>&1 ;;
        http) wget -q -T "$TIMEOUT" -O /dev/null "$2" >/dev/null 2>&1 ;;
        *)    false ;;
    esac
    rc=$?
    MS=$(( ($(now_cs) - t0) * 10 ))
    if [ $rc -eq 0 ]; then RESULT=OK; else RESULT=FAIL; fi
}

cycle() {
    [ -r "$ENDPOINTS_FILE" ] || { log "ERROR endpoint file not found: $ENDPOINTS_FILE"; return; }
    sum=$(md5sum "$ENDPOINTS_FILE" | cut -d' ' -f1)
    tmp="$STATUS_FILE.tmp"
    {
        echo "# $(date -u +%FT%TZ) code=$CODE_VERSION endpoints=$ENDPOINTS_FILE md5=$sum"
        printf '%-20s %-5s %-40s %-5s %s\n' NAME TYPE TARGET STATE MS
        grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$ENDPOINTS_FILE" | while read -r name type target _; do
            probe "$type" "$target"
            printf '%-20s %-5s %-40s %-5s %s\n' "$name" "$type" "$target" "$RESULT" "$MS"
        done
    } > "$tmp"
    mv -f "$tmp" "$STATUS_FILE"
    ok=$(grep -c ' OK ' "$STATUS_FILE"); fail=$(grep -c ' FAIL ' "$STATUS_FILE")
    log "probe cycle: $ok ok, $fail fail"
    grep ' FAIL ' "$STATUS_FILE" | while read -r l; do log "FAIL $l"; done
}

case "${1:-loop}" in
    once) cycle >/dev/null; cat "$STATUS_FILE" ;;
    loop) log "start: endpoints $ENDPOINTS_FILE, interval ${INTERVAL}s"
          trap 'log "stopping"; exit 0' TERM INT
          while true; do cycle; sleep "$INTERVAL" & wait $!; done ;;
    *) echo "usage: $0 [loop|once]" >&2; exit 2 ;;
esac
