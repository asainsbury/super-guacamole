#!/usr/bin/env bash
# Lab apt proxy on the laptop: lets the air-gapped Pi download packages, and
# nothing else. tinyproxy listens on the laptop's lab address (192.168.100.10:3128),
# accepts only the Pi, and forwards only to the Debian / Raspberry Pi package
# domains in configs/lab-apt-proxy/allow-domains.txt. Start it for an update
# session, stop it afterwards. The laptop needs internet (e.g. Wi-Fi) at the time.
#
#   scripts/apt-proxy.sh start | stop | status | test | log [N]
#   LISTEN=127.0.0.1 scripts/apt-proxy.sh start    # test without the lab cable
#
# Runtime files (rendered config, log, pid) go in lab-logs/apt-proxy/ (git-ignored).
# macOS IP forwarding must stay off (sysctl net.inet.ip.forwarding = 0): the
# proxy is the only path out, and only for apt.
set -euo pipefail
cd "$(dirname "$0")/.."
LISTEN="${LISTEN:-192.168.100.10}"
PORT=3128
DIR="$PWD/lab-logs/apt-proxy"
CONF="$DIR/tinyproxy.conf"
PIDF="$DIR/tinyproxy.pid"
mkdir -p "$DIR"

running() { [ -f "$PIDF" ] && kill -0 "$(cat "$PIDF")" 2>/dev/null; }
proxy_bin() { command -v tinyproxy || echo /opt/homebrew/opt/tinyproxy/bin/tinyproxy; }

case "${1:-status}" in
  start)
    running && { echo "already running (pid $(cat "$PIDF")) on $LISTEN:$PORT"; exit 0; }
    [ -x "$(proxy_bin)" ] || brew install tinyproxy
    [ "$(sysctl -n net.inet.ip.forwarding)" = 0 ] \
        || { echo "macOS IP forwarding is ON: the lab wouldn't be isolated. Turn it off first."; exit 1; }
    ifconfig | grep -q "inet $LISTEN " \
        || { echo "no interface has $LISTEN (lab cable plugged in? en5 = 192.168.100.10). For a local test: LISTEN=127.0.0.1"; exit 1; }
    cp configs/lab-apt-proxy/allow-domains.txt "$DIR/allow-domains.txt"
    sed -e "s|@LISTEN@|$LISTEN|" -e "s|@DIR@|$DIR|g" -e "s|@ALLOW_FILE@|$DIR/allow-domains.txt|" \
        configs/lab-apt-proxy/tinyproxy.conf.in > "$CONF"
    nohup "$(proxy_bin)" -d -c "$CONF" >"$DIR/stdout.log" 2>&1 &
    echo $! > "$PIDF"; sleep 1
    running || { echo "tinyproxy failed to start:"; tail -5 "$DIR/stdout.log" "$DIR/tinyproxy.log" 2>/dev/null; exit 1; }
    echo "apt proxy running (pid $(cat "$PIDF")) on $LISTEN:$PORT; allowed: $(tr '\n' ' ' < "$DIR/allow-domains.txt")"
    echo "Pi: Acquire::http::Proxy \"http://$LISTEN:$PORT\";  (set by pi-reflector-setup.sh mgmt)" ;;
  stop)
    running && kill "$(cat "$PIDF")" && echo "apt proxy stopped" || echo "not running"; rm -f "$PIDF" ;;
  status)
    running && echo "running (pid $(cat "$PIDF")) on $(awk '/^Listen/{print $2}' "$CONF"):$PORT" || echo "not running" ;;
  test)
    running || { echo "not running"; exit 1; }
    L=$(awk '/^Listen/{print $2}' "$CONF")
    ok=$(curl -s -o /dev/null -w '%{http_code}' -m 15 -x "http://$L:$PORT" http://deb.debian.org/debian/dists/trixie/Release)
    rpi=$(curl -s -o /dev/null -w '%{http_code}' -m 15 -x "http://$L:$PORT" http://archive.raspberrypi.com/debian/dists/trixie/Release)
    deny=$(curl -s -o /dev/null -w '%{http_code}' -m 15 -x "http://$L:$PORT" http://example.com/)
    echo "deb.debian.org          $ok   (expect 200)"
    echo "archive.raspberrypi.com $rpi   (expect 200)"
    echo "example.com             $deny   (expect 403: not on the allow-list)"
    [ "$ok" = 200 ] && [ "$rpi" = 200 ] && [ "$deny" = 403 ] ;;
  log) tail -n "${2:-30}" "$DIR/tinyproxy.log" ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
