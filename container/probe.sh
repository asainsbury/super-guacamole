#!/bin/sh
# Endpoint prober. Reads an endpoint list, probes each entry, writes results
# to $STATUS_FILE and the app log. Re-reads the list on every cycle, so new
# config is picked up without restarting the container.
#
#   probe.sh loop    run forever, every $INTERVAL seconds (started by start.sh)
#   probe.sh once    one cycle now (for manual checks via app-hosting connect)
#
# Endpoint file format, one per line ('#' comments and blank lines ignored):
#   <name> ping <host>
#   <name> tcp  <host>:<port>
#   <name> http <url>              (2xx/3xx = OK)
#
# Config source, first match wins:
#   1. $ENDPOINTS_FILE                          explicit override
#   2. $GIT_DEST/app-config/endpoints.conf      when GIT_URL is set
#   3. $CONFIG_DIR/endpoints.conf               scp'd to the SSD share
#   4. /etc/hello/endpoints.conf                default baked into the image

CONFIG_DIR="${CONFIG_DIR:-/config}"
GIT_DEST="${GIT_DEST:-$CONFIG_DIR/repo}"
GIT_BRANCH="${GIT_BRANCH:-}"
GIT_PULL_INTERVAL="${GIT_PULL_INTERVAL:-60}"
INTERVAL="${INTERVAL:-30}"
TIMEOUT="${PROBE_TIMEOUT:-3}"
STATUS_FILE="${STATUS_FILE:-/www/status.txt}"
LAST_SUM=""
LAST_PULL=0

now_cs() { awk '{printf "%d", $1*100}' /proc/uptime; }   # centiseconds since boot
LOG_FILE="${LOG_FILE:-${CAF_APP_LOG_DIR:-/tmp}/probe.log}"
LOG_MAX_BYTES="${LOG_MAX_BYTES:-1048576}"
# The container must create the log dir itself: dirs made from IOS-XE on the
# SSD share are owned by an unmapped uid and are read-only to the container.
mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null
log() { # stdout + $LOG_FILE (IOx log dir; export with 'app-hosting move appid X log to ...')
    line="$(date -u +%FT%TZ) $*"
    echo "$line"
    echo "$line" >> "$LOG_FILE" 2>/dev/null || return 0
    if [ "$(wc -c < "$LOG_FILE")" -gt "$LOG_MAX_BYTES" ]; then mv -f "$LOG_FILE" "$LOG_FILE.1"; fi
}

git_sync() {
    [ -n "$GIT_URL" ] || return 0
    now=$(date +%s)
    [ $((now - LAST_PULL)) -ge "$GIT_PULL_INTERVAL" ] || return 0
    LAST_PULL=$now
    if [ -d "$GIT_DEST/.git" ]; then
        ref=${GIT_BRANCH:-$(git -C "$GIT_DEST" rev-parse --abbrev-ref HEAD)}
        if git -C "$GIT_DEST" fetch -q --depth 1 origin "$ref" 2>/dev/null; then
            git -C "$GIT_DEST" reset -q --hard FETCH_HEAD
        else
            log "WARN git fetch failed ($GIT_URL)"
        fi
    else
        log "git clone $GIT_URL -> $GIT_DEST"
        if [ -n "$GIT_BRANCH" ]; then b="--branch $GIT_BRANCH"; else b=""; fi
        git clone -q --depth 1 $b "$GIT_URL" "$GIT_DEST" || log "WARN git clone failed"
    fi
}

pick_config() {
    for f in "$ENDPOINTS_FILE" \
             "$( [ -n "$GIT_URL" ] && echo "$GIT_DEST/app-config/endpoints.conf")" \
             "$CONFIG_DIR/endpoints.conf" \
             /etc/hello/endpoints.conf; do
        [ -n "$f" ] && [ -r "$f" ] && { echo "$f"; return; }
    done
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
    git_sync
    cfg=$(pick_config)
    [ -n "$cfg" ] || { log "ERROR no endpoint config found"; return; }
    sum=$(md5sum "$cfg" | cut -d' ' -f1)
    if [ "$sum" != "$LAST_SUM" ]; then
        log "config loaded: $cfg (md5 $sum)"
        LAST_SUM=$sum
    fi
    rev=""
    [ -n "$GIT_URL" ] && [ -d "$GIT_DEST/.git" ] && rev=" git $(git -C "$GIT_DEST" rev-parse --short HEAD)"
    tmp="$STATUS_FILE.tmp"
    ok=0; fail=0
    {
        echo "# $(date -u +%FT%TZ) config=$cfg md5=$sum$rev"
        printf '%-20s %-5s %-40s %-5s %s\n' NAME TYPE TARGET STATE MS
        grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$cfg" | while read -r name type target _; do
            probe "$type" "$target"
            printf '%-20s %-5s %-40s %-5s %s\n' "$name" "$type" "$target" "$RESULT" "$MS"
        done
    } > "$tmp"
    mv "$tmp" "$STATUS_FILE"
    ok=$(grep -c ' OK ' "$STATUS_FILE"); fail=$(grep -c ' FAIL ' "$STATUS_FILE")
    log "probe cycle: $ok ok, $fail fail"
    grep ' FAIL ' "$STATUS_FILE" | while read -r l; do log "FAIL $l"; done
}

log_start() { log "start hello-alpine ${APP_VERSION:-unknown}, interval ${INTERVAL}s, git ${GIT_URL:-off}"; }

case "${1:-loop}" in
    once) cycle; cat "$STATUS_FILE" ;;
    loop) log_start; while true; do cycle; sleep "$INTERVAL"; done ;;
    *) echo "usage: $0 [loop|once]" >&2; exit 2 ;;
esac
