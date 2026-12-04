#!/usr/bin/env bash
# Lab observability stack, run natively on the laptop (no Docker, no VM):
#   switch container --OTLP/HTTP :4318--> otelcol --:9464--> Prometheus :9090 --> Grafana :3000
#
#   scripts/obs-stack.sh start | stop | status | test | demo [minutes] | mem | open
#   OTLP_LISTEN=127.0.0.1 scripts/obs-stack.sh start   # without the lab cable (en5)
#
# Only the OTLP port listens on the lab address (192.168.100.10); everything
# else is loopback only. Data and logs go in lab-logs/obs/ (git-ignored).
# Binaries: otelcol-contrib in ~/lab-images/otel/bin (offline copy, see
# observability/README.md); prometheus and grafana from Homebrew.
set -euo pipefail
cd "$(dirname "$0")/.."
export OBS_REPO="$PWD" OBS_DIR="$PWD/lab-logs/obs"
export OTLP_LISTEN="${OTLP_LISTEN:-192.168.100.10}"
OTELCOL="${OTELCOL:-$HOME/lab-images/otel/bin/otelcol-contrib}"
GRAFANA_HOME=/opt/homebrew/opt/grafana/share/grafana
mkdir -p "$OBS_DIR"/{otel,prometheus,grafana/data,grafana/logs,grafana/plugins,run}

pidf() { echo "$OBS_DIR/run/$1.pid"; }
running() { [ -f "$(pidf "$1")" ] && kill -0 "$(cat "$(pidf "$1")")" 2>/dev/null; }
launch() {  # name, command...
    local n=$1; shift
    running "$n" && { echo "  $n already running (pid $(cat "$(pidf "$n")"))"; return; }
    nohup "$@" >"$OBS_DIR/run/$n.out" 2>&1 &
    echo $! > "$(pidf "$n")"
}
wait_http() {  # name, url
    for _ in $(seq 1 30); do curl -sf -o /dev/null "$2" && { echo "  ok  $1"; return 0; }; sleep 1; done
    echo "  FAIL $1 didn't come up: see $OBS_DIR/run/$1.out"; tail -5 "$OBS_DIR/run/$1.out"; return 1
}
listen_addr() { cat "$OBS_DIR/run/otlp-listen" 2>/dev/null || echo "$OTLP_LISTEN"; }

# OTLP/HTTP JSON in the same shape the switch's probe (code 1.1.0) will send.
# probe.up has NO unit: a unit of "1" makes the exporter name it probe_up_ratio.
send_probes() {  # up_mgmt up_trusted up_untrust
    python3 - "$(listen_addr)" "$@" <<'EOF'
import json, random, sys, time, urllib.request
addr, ups = sys.argv[1], dict(zip(["mgmt", "trusted", "untrust"], map(int, sys.argv[2:5])))
now = str(time.time_ns())
probes = [("mgmt", "laptop-https", "tcp", "192.168.100.10:443"), ("mgmt", "pi-echo", "udp", "192.168.100.50:7"),
          ("trusted", "pi-http", "tcp", "10.120.0.50:8080"), ("trusted", "pi-echo", "udp", "10.120.0.50:7"),
          ("untrust", "pi-http", "tcp", "10.130.0.50:8080"), ("untrust", "pi-ping", "icmp", "10.130.0.50")]
def attrs(d): return [{"key": k, "value": {"stringValue": v}} for k, v in d.items()]
up, dur = [], []
for seg, name, typ, tgt in probes:
    a = attrs({"segment": seg, "probe.name": name, "probe.type": typ, "probe.target": tgt,
               "code.version": "1.1.0", "image.version": "2.3"})
    ok = ups[seg]
    up.append({"timeUnixNano": now, "asInt": str(ok), "attributes": a})
    ms = random.uniform(0.4, 3.0) * {"mgmt": 1, "trusted": 1.5, "untrust": 2}[seg] if ok else 2000.0
    dur.append({"timeUnixNano": now, "asDouble": round(ms, 2), "attributes": a})
body = {"resourceMetrics": [{"resource": {"attributes": attrs({"service.name": "hello", "host.name": "c9300x-poc"})},
        "scopeMetrics": [{"scope": {"name": "hello-probe"}, "metrics": [
            {"name": "probe.up", "gauge": {"dataPoints": up}},
            {"name": "probe.duration", "unit": "ms", "gauge": {"dataPoints": dur}}]}]}]}
req = urllib.request.Request(f"http://{addr}:4318/v1/metrics", json.dumps(body).encode(),
                             {"Content-Type": "application/json"})
print(urllib.request.urlopen(req, timeout=5).status)
EOF
}
promq() {  # query -> "labels value" lines
    curl -sG http://127.0.0.1:9090/api/v1/query --data-urlencode "query=$1" | python3 -c '
import json, sys
for r in json.load(sys.stdin)["data"]["result"]:
    print(" ".join(f"{k}={v}" for k, v in sorted(r["metric"].items())) or "-", r["value"][1])'
}

case "${1:-status}" in
  start)
    [ -x "$OTELCOL" ] || { echo "no collector at $OTELCOL: see observability/README.md (offline copy)"; exit 1; }
    command -v prometheus >/dev/null && [ -d "$GRAFANA_HOME" ] || { echo "brew install prometheus grafana"; exit 1; }
    ifconfig | grep -q "inet $OTLP_LISTEN " \
        || { echo "no interface has $OTLP_LISTEN (lab cable in? en5). Without it: OTLP_LISTEN=127.0.0.1 $0 start"; exit 1; }
    echo "$OTLP_LISTEN" > "$OBS_DIR/run/otlp-listen"
    pw="$OBS_DIR/grafana/admin-password"
    [ -f "$pw" ] || { openssl rand -hex 12 > "$pw"; chmod 600 "$pw"; }
    echo "== starting"
    GOMEMLIMIT=80MiB launch otelcol "$OTELCOL" --config "$OBS_REPO/observability/otelcol.yaml"
    launch prometheus prometheus --config.file="$OBS_REPO/observability/prometheus.yml" \
        --storage.tsdb.path="$OBS_DIR/prometheus" --storage.tsdb.retention.time=7d \
        --storage.tsdb.retention.size=500MB --web.listen-address=127.0.0.1:9090
    GOMEMLIMIT=120MiB GF_SECURITY_ADMIN_PASSWORD="$(cat "$pw")" launch grafana /opt/homebrew/opt/grafana/bin/grafana server \
        --config "$OBS_REPO/observability/grafana/grafana.ini" --homepath "$GRAFANA_HOME" \
        cfg:default.paths.data="$OBS_DIR/grafana/data" cfg:default.paths.logs="$OBS_DIR/grafana/logs" \
        cfg:default.paths.plugins="$OBS_DIR/grafana/plugins" \
        cfg:default.paths.provisioning="$OBS_REPO/observability/grafana/provisioning"
    wait_http otelcol http://127.0.0.1:8888/metrics
    wait_http prometheus http://127.0.0.1:9090/-/ready
    wait_http grafana http://127.0.0.1:3000/api/health
    echo "OTLP in:   http://$OTLP_LISTEN:4318/v1/metrics"
    echo "Grafana:   http://127.0.0.1:3000  (view without login; admin password in $pw)"
    echo "Prometheus http://127.0.0.1:9090" ;;
  stop)
    for n in grafana prometheus otelcol; do
        running "$n" && kill "$(cat "$(pidf "$n")")" && echo "  stopped $n" || echo "  $n not running"
        rm -f "$(pidf "$n")"
    done ;;
  status)
    for n in otelcol prometheus grafana; do
        running "$n" && echo "  $n running (pid $(cat "$(pidf "$n")"))" || echo "  $n not running"
    done
    echo "  OTLP listening on $(listen_addr):4318" ;;
  mem)
    total=0
    for n in otelcol prometheus grafana; do
        running "$n" || { echo "  $n not running"; continue; }
        kb=$(ps -o rss= -p "$(cat "$(pidf "$n")")" | tr -d ' ')
        total=$((total + kb)); printf "  %-11s %4d MB\n" "$n" $((kb / 1024))
    done
    printf "  %-11s %4d MB\n" total $((total / 1024)) ;;
  test)
    echo "== send one cycle (all segments up), wait for a scrape"
    echo "  OTLP POST -> HTTP $(send_probes 1 1 1)"
    sleep 20
    echo "== Prometheus: probes up, by segment (expect mgmt 2, trusted 2, untrust 2)"
    promq 'sum by (segment) (probe_up)'
    echo "== Prometheus: scrape targets"
    promq 'up'
    echo "== Grafana"
    curl -s http://127.0.0.1:3000/api/health | tr -d '\n '; echo
    curl -s 'http://127.0.0.1:3000/api/search?query=Lab' | python3 -c 'import json,sys; [print("  dashboard:", d["title"], d["url"]) for d in json.load(sys.stdin)]'
    echo "== File record"
    wc -l "$OBS_DIR/otel/metrics.jsonl" ;;
  demo)
    # Fake probe cycles every 10 s; trusted fails for a minute in the middle,
    # so the dashboard shows a failure and the recovery.
    mins="${2:-5}"; n=$((mins * 6))
    echo "sending $n cycles over $mins min (trusted DOWN for cycles $((n/2))-$((n/2+5)))"
    for i in $(seq 1 "$n"); do
        t=1; [ "$i" -ge $((n / 2)) ] && [ "$i" -le $((n / 2 + 5)) ] && t=0
        send_probes 1 "$t" 1 >/dev/null; sleep 10
    done; echo done ;;
  open) open http://127.0.0.1:3000 ;;
  *) sed -n '2,11p' "$0"; exit 2 ;;
esac
