#!/bin/sh
# Code loader and supervisor (container track).
#
# The image is only a runtime. The code that does the work is a versioned
# bundle that operators scp to the SSD share, which is mounted at /config:
#
#   /config/bundles/code-<ver>.tgz          bundle (from scripts/build-code.sh)
#   /config/bundles/code-<ver>.tgz.sha256   checksum ("<sha256>  code-<ver>.tgz")
#   /config/code.version                    the version to run, e.g. "1.0.0"
#
# Every CHECK_INTERVAL seconds the loader reads code.version. When it names a
# version that isn't running, the loader:
#   1. verifies the SHA-256 checksum and unpacks to /config/releases/<ver>
#   2. checks the bundle has an executable run.sh and a matching VERSION
#   3. stops the old worker, points /config/current at the new release, and
#      starts <release>/run.sh
#   4. if the new worker isn't alive after STARTUP_GRACE seconds, switches
#      back to the previous release and marks the version bad
# A version marked bad isn't retried until its bundle checksum or the image
# version changes (a new image may fix what made it fail).
# The loader also restarts a worker that exits, and keeps httpd running.
#
# Events (container track 2.2+). Anything an operator should know about is an
# event: container start (numbered, clean or unclean), clean stop, code
# activated / rejected / rolled back, worker or httpd restarts, and probes
# changing between OK and FAIL. Each event is
#   - appended to /config/logs/events.log and fsync'd at once, so the last
#     events before a power cut survive (plain logs can lose ~30-40 s)
#   - written to loader.log
#   - sent as RFC 3164 syslog over UDP to $SYSLOG_TARGET (host:port), if set
#     (facility user; severity info, warning or error)
# A start is "unclean" when the previous run did not leave the clean-shutdown
# marker that the TERM handler writes: power loss, switch crash, or kill.
#
# /config/bundles and code.version are written from IOS-XE (scp), so they're
# read-only to the container. Everything the loader writes (releases/, state/,
# logs/, current) it creates itself.
#
# On the switch the share is mounted noexec, so nothing on it can be executed.
# The loader therefore runs each release from a copy in the container's own
# filesystem, /opt/code/<ver>, made when the worker starts. That copy is lost
# on an image upgrade and is simply made again from /config/releases/<ver>.

SHARE="${SHARE_DIR:-/config}"
BUNDLES="$SHARE/bundles"
POINTER="$SHARE/code.version"
RELEASES="$SHARE/releases"
STATE="$SHARE/state"
CURRENT="$SHARE/current"
LOG_DIR="$SHARE/logs"
LOG_FILE="$LOG_DIR/loader.log"
LOG_MAX_BYTES="${LOG_MAX_BYTES:-1048576}"
EVENTS_FILE="$LOG_DIR/events.log"
SYSLOG_TARGET="${SYSLOG_TARGET:-}"          # e.g. 192.168.100.10:5514 (UDP)
SYSLOG_HOST="${SYSLOG_HOSTNAME:-hello}"     # hostname field in syslog lines
WWW=/www
RUN_ROOT=/opt/code
CHECK_INTERVAL="${CHECK_INTERVAL:-10}"
STARTUP_GRACE="${STARTUP_GRACE:-5}"

WORKER_PID=""
WANTED=""
LAST_EVENT="starting"
RESTARTS=0
BOOTS=0
START_KIND=""
PROBES=""
PTR_WARNED=""

mkdir -p "$RELEASES" "$STATE" "$LOG_DIR"

log() {
    line="$(date -u +%FT%TZ) loader: $*"
    echo "$line"
    echo "$line" >> "$LOG_FILE" 2>/dev/null || return 0
    sync "$LOG_FILE" 2>/dev/null
    if [ "$(wc -c < "$LOG_FILE")" -gt "$LOG_MAX_BYTES" ]; then mv -f "$LOG_FILE" "$LOG_FILE.1"; fi
}

event() { # info|warning|error message...
    lvl="$1"; shift
    case "$lvl" in error) sev=3 ;; warning) sev=4 ;; *) lvl=info; sev=6 ;; esac
    echo "$(date -u +%FT%TZ) $lvl: $*" >> "$EVENTS_FILE" 2>/dev/null && sync "$EVENTS_FILE" 2>/dev/null
    if [ "$(wc -c < "$EVENTS_FILE" 2>/dev/null || echo 0)" -gt "$LOG_MAX_BYTES" ]; then mv -f "$EVENTS_FILE" "$EVENTS_FILE.1"; fi
    log "$lvl: $*"
    if [ -n "$SYSLOG_TARGET" ]; then
        # <PRI> = facility user (1) * 8 + severity; RFC 3164 timestamp is local time.
        printf '<%d>%s %s hello-loader: %s: %s' $((8 + sev)) "$(date '+%b %e %T')" \
            "$SYSLOG_HOST" "$lvl" "$*" | nc -u -w 1 "${SYSLOG_TARGET%:*}" "${SYSLOG_TARGET##*:}" 2>/dev/null
    fi
    return 0
}

check_probes() { # raise an event when a probe changes state
    [ -r "$WWW/status.txt" ] || return 0
    now=$(awk '!/^#/ && $1 != "NAME" && NF >= 4 { print $1, $4 }' "$WWW/status.txt")
    [ -n "$now" ] && [ "$now" != "$PROBES" ] || return 0
    echo "$now" | while read -r name st; do
        was=$(echo "$PROBES" | awk -v n="$name" '$1 == n { print $2 }')
        [ "$was" = "$st" ] && continue
        if [ -z "$was" ]; then
            [ "$st" = OK ] || event warning "probe $name is $st"
        elif [ "$st" = OK ]; then
            event info "probe $name recovered ($was -> OK)"
        else
            event warning "probe $name failed ($was -> $st)"
        fi
    done
    PROBES="$now"
}

read_pointer() { # print the wanted version, only if code.version is a complete line
    # IOS-XE can't rename over an existing file, so the pointer can't be replaced
    # atomically: a power cut mid-scp can leave it empty or cut short. Only a
    # newline-terminated file counts as written; anything else is ignored and
    # the current code keeps running.
    [ -s "$POINTER" ] || return 1
    [ "$(tail -c 1 "$POINTER" | od -An -tx1 | tr -d ' \n')" = "0a" ] || return 2
    tr -d ' \t\r\n' < "$POINTER"
}
current_ver() { [ -L "$CURRENT" ] && basename "$(readlink "$CURRENT")"; }
valid_ver()   { case "$1" in ""|*[!0-9A-Za-z._-]*) return 1 ;; esac; return 0; }
worker_alive() { [ -n "$WORKER_PID" ] && kill -0 "$WORKER_PID" 2>/dev/null; }
bundle_sum()  { [ -r "$BUNDLES/code-$1.tgz" ] && sha256sum "$BUNDLES/code-$1.tgz" | cut -d' ' -f1; }

write_status() {
    if worker_alive; then w="running (pid $WORKER_PID)"; else w="stopped"; fi
    {
        echo "image=${APP_VERSION:-unknown}"
        echo "code=$(current_ver)"
        echo "wanted=$WANTED"
        echo "previous=$(cat "$STATE/previous" 2>/dev/null)"
        echo "worker=$w"
        echo "worker_restarts=$RESTARTS"
        echo "last_event=$LAST_EVENT"
        echo "start=#$BOOTS $START_KIND"
        echo "syslog=${SYSLOG_TARGET:-off}"
        echo "updated=$(date -u +%FT%TZ)"
    } > "$WWW/loader.txt.tmp" && mv -f "$WWW/loader.txt.tmp" "$WWW/loader.txt"
}

stage() { # ver -> copy the release to $RUN_ROOT/<ver> (the share is noexec)
    run="$RUN_ROOT/$1"
    [ -f "$run/run.sh" ] && return 0
    mkdir -p "$RUN_ROOT"; rm -rf "$run.tmp"
    cp -R "$RELEASES/$1" "$run.tmp" && chmod -R u+rwX,go+rX "$run.tmp" \
        && find "$run.tmp" -name '*.sh' -exec chmod 0755 {} + && mv "$run.tmp" "$run"
}

start_worker() { # ver
    if ! stage "$1"; then event error "cannot stage code $1 to $RUN_ROOT"; WORKER_PID=""; return; fi
    run="$RUN_ROOT/$1"
    CODE_DIR="$run" CODE_VERSION="$1" STATUS_FILE="$WWW/status.txt" \
        LOG_FILE="$LOG_DIR/probe.log" setsid "$run/run.sh" &
    WORKER_PID=$!
    log "worker started: code $1 (pid $WORKER_PID, from $run)"
}

stop_worker() {
    if worker_alive; then
        kill -TERM -- "-$WORKER_PID" 2>/dev/null || kill -TERM "$WORKER_PID" 2>/dev/null
        i=0; while worker_alive && [ $i -lt 10 ]; do sleep 1; i=$((i + 1)); done
        worker_alive && kill -KILL -- "-$WORKER_PID" 2>/dev/null
        wait "$WORKER_PID" 2>/dev/null
        log "worker stopped (pid $WORKER_PID)"
    fi
    WORKER_PID=""
}

prepare() { # ver -> 0 if releases/<ver> is ready to run; sets ERR otherwise
    v="$1"; rel="$RELEASES/$v"
    if [ -f "$rel/run.sh" ] && [ "$(cat "$rel/VERSION" 2>/dev/null)" = "$v" ]; then
        return 0    # already unpacked and verified (e.g. a rollback)
    fi
    tgz="$BUNDLES/code-$v.tgz"
    [ -r "$tgz" ] || { ERR="bundle not found: bundles/code-$v.tgz"; return 1; }
    [ -r "$tgz.sha256" ] || { ERR="checksum not found: bundles/code-$v.tgz.sha256"; return 1; }
    want=$(cut -d' ' -f1 "$tgz.sha256"); got=$(sha256sum "$tgz" | cut -d' ' -f1)
    [ "$want" = "$got" ] || { ERR="checksum mismatch (expected $want, got $got)"; return 1; }
    tmp="$RELEASES/.$v.tmp"; rm -rf "$tmp"; mkdir -p "$tmp"
    tar xzf "$tgz" -C "$tmp" 2>/dev/null || { rm -rf "$tmp"; ERR="cannot unpack bundle"; return 1; }
    [ -f "$tmp/run.sh" ] || { rm -rf "$tmp"; ERR="bundle has no run.sh"; return 1; }
    [ "$(cat "$tmp/VERSION" 2>/dev/null)" = "$v" ] || { rm -rf "$tmp"; ERR="VERSION file does not match $v"; return 1; }
    rm -rf "$rel"; mv "$tmp" "$rel"
    log "unpacked code $v (sha256 $got)"
    return 0
}

mark_bad() { # ver reason
    echo "$(bundle_sum "$1") ${APP_VERSION:-unknown} $2" > "$STATE/bad-$1"
    LAST_EVENT="code $1 rejected: $2"
    event error "$LAST_EVENT"
}

is_bad() { # ver -> 0 if marked bad and neither the bundle nor the image has changed since
    [ -r "$STATE/bad-$1" ] || return 1
    [ "$(cut -d' ' -f1-2 "$STATE/bad-$1")" = "$(bundle_sum "$1") ${APP_VERSION:-unknown}" ]
}

activate() { # ver
    v="$1"; old=$(current_ver)
    log "activating code $v (current: ${old:-none})"
    if ! prepare "$v"; then mark_bad "$v" "$ERR"; return; fi
    stop_worker
    ln -sfn "releases/$v" "$CURRENT"
    start_worker "$v"
    sleep "$STARTUP_GRACE"
    if worker_alive; then
        [ -n "$old" ] && [ "$old" != "$v" ] && echo "$old" > "$STATE/previous"
        rm -f "$STATE/bad-$v"; RESTARTS=0
        LAST_EVENT="activated code $v"
        event info "$LAST_EVENT (previous: ${old:-none})"
    else
        mark_bad "$v" "worker exited within ${STARTUP_GRACE}s"
        if [ -n "$old" ] && [ "$old" != "$v" ]; then
            ln -sfn "releases/$old" "$CURRENT"
            start_worker "$old"
            LAST_EVENT="code $v failed to start; rolled back to $old"
            event error "$LAST_EVENT"
        fi
    fi
}

shutdown() {
    # Marker first: Docker sends KILL 10 s after TERM, and a missing marker
    # would make the next start look unclean.
    : > "$STATE/clean-shutdown"; sync "$STATE/clean-shutdown" 2>/dev/null
    stop_worker
    event info "clean stop (start #$BOOTS)"
    sync
    exit 0
}
trap shutdown TERM INT

# Count starts, and tell a clean restart from power loss / crash / kill.
BOOTS=$(( $(cat "$STATE/boots" 2>/dev/null || echo 0) + 1 ))
echo "$BOOTS" > "$STATE/boots.tmp" && mv -f "$STATE/boots.tmp" "$STATE/boots"
if [ "$BOOTS" -eq 1 ] && [ ! -e "$STATE/clean-shutdown" ]; then START_KIND="first"
elif [ -e "$STATE/clean-shutdown" ]; then START_KIND="clean"
else START_KIND="unclean"; fi
rm -f "$STATE/clean-shutdown"; sync

log "start: image ${APP_VERSION:-unknown}, share $SHARE, check every ${CHECK_INTERVAL}s"
if [ "$START_KIND" = unclean ]; then
    event warning "unclean start #$BOOTS: the previous run ended without a clean stop (power loss, switch crash or kill); image ${APP_VERSION:-unknown}"
else
    event info "$START_KIND start #$BOOTS: image ${APP_VERSION:-unknown}, syslog ${SYSLOG_TARGET:-off}"
fi
cur=$(current_ver)
if [ -n "$cur" ] && [ -f "$CURRENT/run.sh" ]; then
    start_worker "$cur"; LAST_EVENT="resumed code $cur"
else
    LAST_EVENT="waiting for a code bundle (scp bundles/code-<ver>.tgz + code.version)"
fi

while true; do
    pidof httpd >/dev/null || { event warning "httpd not running, restarting it"; httpd -p 8000 -h "$WWW"; }
    if WANTED=$(read_pointer); then PTR_WARNED=""
    else
        [ $? -eq 2 ] && [ -z "$PTR_WARNED" ] && { PTR_WARNED=1; event warning "code.version is incomplete (no trailing newline); ignored, keeping code $(current_ver)"; }
        WANTED=""
    fi
    if valid_ver "$WANTED" && [ "$WANTED" != "$(current_ver)" ]; then
        is_bad "$WANTED" || activate "$WANTED"
    elif [ -n "$(current_ver)" ] && ! worker_alive; then
        RESTARTS=$((RESTARTS + 1))
        event warning "worker for code $(current_ver) exited; restart #$RESTARTS"
        sleep $(( RESTARTS < 6 ? RESTARTS * 5 : 30 ))
        start_worker "$(current_ver)"
    fi
    check_probes
    write_status
    sleep "$CHECK_INTERVAL" & wait $!    # wait, so TERM is handled at once
done
