#!/usr/bin/env bash
# DRAFT, NOT YET TESTED. Set up the Raspberry Pi 4 (Raspberry Pi OS Lite 64-bit,
# Trixie: cloud-init + netplan + NetworkManager) as the reflector for the
# segmented test setup. See docs/pi-reflector-build.md and decision D-001.
#
# Runs in two stages, so it never removes the address you're logged in on:
#   stage 1 (over ssh to the setup address 192.168.100.51 on eth0):
#       sudo bash pi-reflector-setup.sh mgmt
#     -> USB adapter up as 192.168.100.50 (management). Reconnect to .50.
#   stage 2 (over ssh to 192.168.100.50):
#       sudo bash pi-reflector-setup.sh segments
#     -> eth0 becomes the 802.1Q trunk (.51 goes), VLANs 120/130, forwarding
#        off, reflector services.
#
# Packages (socat iperf3 python3) come through the laptop's apt proxy; from the
# laptop, before stage 2:
#   scripts/apt-proxy.sh start && scripts/pi-update.sh --install
#
# Network:
#   usb NIC    192.168.100.50/24 on the out-of-band management LAN
#   eth0       802.1Q trunk to the C9300X Twe1/0/1 (no IP on the untagged LAN)
#   eth0.120   10.120.0.50/24  trusted-external (VRF USERS on the switch)
#   eth0.130   10.130.0.50/24  untrust-external (VRF UNTRUST on the switch)
set -euo pipefail
MGMT_IF="${MGMT_IF:-eth1}"      # the USB Ethernet adapter's name: check `ip -br link`
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }

stage_mgmt() {
    ip link show "$MGMT_IF" >/dev/null 2>&1 \
        || { echo "no interface $MGMT_IF: plug in the USB adapter, check 'ip -br link', set MGMT_IF="; exit 1; }
    nmcli con delete mgmt >/dev/null 2>&1 || true
    nmcli con add type ethernet ifname "$MGMT_IF" con-name mgmt \
        ipv4.method manual ipv4.addresses 192.168.100.50/24 ipv4.never-default yes \
        ipv6.method link-local connection.autoconnect yes
    nmcli con up mgmt
    ip -br addr show "$MGMT_IF"
    echo
    echo "Stage 1 done. Check from the laptop:  ping 192.168.100.50"
    echo "Then reconnect:  ssh <user>@192.168.100.50  and run:  sudo bash $0 segments"
}

stage_segments() {
    # Don't cut off our own session: stage 2 removes eth0's setup address.
    case "${SSH_CONNECTION:-}" in
        *" 192.168.100.51 "*) echo "you're connected via 192.168.100.51 (eth0): reconnect to 192.168.100.50 first"; exit 1 ;;
    esac
    nmcli -t -f GENERAL.STATE con show mgmt 2>/dev/null | grep -q activated \
        || { echo "management (stage 1) isn't up: run '$0 mgmt' first"; exit 1; }

    # cloud-init owns eth0 via netplan after first boot: stop it reapplying,
    # and remove its eth0 config (backed up).
    mkdir -p /etc/cloud/cloud.cfg.d
    echo 'network: {config: disabled}' > /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg
    for f in /etc/netplan/50-cloud-init.yaml /etc/netplan/*cloud-init*.yaml; do
        [ -f "$f" ] && mv -f "$f" "/root/$(basename "$f").bak" && echo "moved $f to /root/"
    done
    netplan generate 2>/dev/null || true
    nmcli con reload
    for c in $(nmcli -t -f NAME,DEVICE con show | awk -F: '$2 == "eth0" && $1 != "trunk" {print $1}'); do
        nmcli con delete "$c" || true
    done

    # eth0: trunk (no IP) + VLAN subinterfaces, with return routes per segment.
    nmcli con delete trunk vlan120 vlan130 >/dev/null 2>&1 || true
    nmcli con add type ethernet ifname eth0 con-name trunk ipv4.method disabled ipv6.method disabled
    nmcli con add type vlan con-name vlan120 dev eth0 id 120 \
        ipv4.method manual ipv4.addresses 10.120.0.50/24 ipv4.never-default yes \
        ipv4.routes "10.20.0.0/24 10.120.0.1" ipv6.method disabled
    nmcli con add type vlan con-name vlan130 dev eth0 id 130 \
        ipv4.method manual ipv4.addresses 10.130.0.50/24 ipv4.never-default yes \
        ipv4.routes "10.30.0.0/24 10.130.0.1" ipv6.method disabled
    nmcli con up trunk; nmcli con up vlan120; nmcli con up vlan130

    # The Pi is in three networks: it must never route between them.
    cat > /etc/sysctl.d/90-reflector.conf <<'EOF'
net.ipv4.ip_forward = 0
net.ipv4.conf.all.rp_filter = 1
EOF
    sysctl --system >/dev/null

    # Reflector services (listen on all addresses).
    cat > /etc/systemd/system/reflector-udp-echo.service <<'EOF'
[Unit]
Description=UDP echo reflector on :7
After=network-online.target
[Service]
ExecStart=/usr/bin/socat -T 5 UDP4-RECVFROM:7,fork PIPE
Restart=always
[Install]
WantedBy=multi-user.target
EOF
    cat > /etc/systemd/system/reflector-http.service <<'EOF'
[Unit]
Description=HTTP reflector on :8080
After=network-online.target
[Service]
ExecStartPre=/bin/sh -c 'mkdir -p /var/www/reflector && echo reflector-ok > /var/www/reflector/index.html'
WorkingDirectory=/var/www/reflector
ExecStart=/usr/bin/python3 -m http.server 8080
Restart=always
[Install]
WantedBy=multi-user.target
EOF
    cat > /etc/systemd/system/reflector-iperf3.service <<'EOF'
[Unit]
Description=iperf3 server on :5201 (throughput tests on demand)
After=network-online.target
[Service]
ExecStart=/usr/bin/iperf3 -s
Restart=always
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now reflector-udp-echo reflector-http reflector-iperf3
    ip -br addr; ip route; ss -lntu | grep -E ':(7|8080|5201)\b' || true
    echo "Stage 2 done. Check from the switch: ping vrf USERS 10.120.0.50, ping vrf UNTRUST 10.130.0.50"
}

case "${1:-}" in
    mgmt)     stage_mgmt ;;
    segments) stage_segments ;;
    *) sed -n '2,16p' "$0"; exit 2 ;;
esac
