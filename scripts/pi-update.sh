#!/usr/bin/env bash
# Update the Pi reflector's packages through the laptop's apt proxy
# (scripts/apt-proxy.sh). Run from the laptop, with the proxy started:
#
#   scripts/apt-proxy.sh start
#   scripts/pi-update.sh                    # Pi at 192.168.100.50 (after stage 1)
#   PI=192.168.100.51 scripts/pi-update.sh  # first boot, before stage 1
#   scripts/pi-update.sh --install          # also install the reflector packages
#   scripts/apt-proxy.sh stop
#
# Over ssh with the lab key (decision D-002), it:
#   1. sets the Pi's clock from the laptop (the Pi 4 has no RTC, and apt
#      rejects repository signatures dated "in the future")
#   2. writes /etc/apt/apt.conf.d/80lab-proxy -> http://192.168.100.10:3128
#   3. apt update && apt full-upgrade (and with --install: socat iperf3 python3)
# The Pi gets no route to the internet: only apt, only via the proxy's allow-list.
set -euo pipefail
cd "$(dirname "$0")/.."
PI="${PI:-192.168.100.50}"
PROXY="${PROXY:-http://192.168.100.10:3128}"
KEY="${LAB_KEY:-$HOME/.ssh/lab_reflector_ed25519}"
PKGS=""
[ "${1:-}" = "--install" ] && PKGS="socat iperf3 python3"

scripts/apt-proxy.sh status | grep -q running \
    || { echo "apt proxy isn't running: scripts/apt-proxy.sh start"; exit 1; }

ssh -i "$KEY" -o IdentitiesOnly=yes -o ConnectTimeout=10 "labadmin@$PI" \
    sudo bash -s -- "$(date -u '+%Y-%m-%d %H:%M:%S')" "$PROXY" "$PKGS" <<'EOF'
set -euo pipefail
now="$1"; proxy="$2"; pkgs="$3"
date -u -s "$now" >/dev/null && echo "clock set: $(date)"
cat > /etc/apt/apt.conf.d/80lab-proxy <<CONF
// Lab: packages only via the laptop's apt proxy (scripts/apt-proxy.sh)
Acquire::http::Proxy "$proxy";
Acquire::https::Proxy "$proxy";
CONF
echo "apt proxy: $proxy"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get -y full-upgrade
[ -z "$pkgs" ] || apt-get install -y $pkgs
apt-get -y autoremove
[ -f /var/run/reboot-required ] && echo "REBOOT REQUIRED (kernel/firmware updated): sudo reboot" || echo "no reboot needed"
EOF
