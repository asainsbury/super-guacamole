#!/usr/bin/env bash
# DRAFT, NOT YET TESTED. Set up a Raspberry Pi (Raspberry Pi OS Bookworm,
# NetworkManager) as the reflector for the segmented test setup.
# Run on the Pi as root:  sudo bash pi-reflector-setup.sh
#
# Before the lab (needs internet), install the packages:
#   sudo apt install -y socat iperf3 python3
#   (optional TWAMP-light reflector, e.g. twampy: copy its single script over)
#
# Network:
#   eth0       802.1Q trunk to the C9300X Twe1/0/1 (no IP on the untagged LAN)
#   eth0.120   10.120.0.50/24  trusted-external (VRF USERS on the switch)
#   eth0.130   10.130.0.50/24  untrust-external (VRF UNTRUST on the switch)
#   usb NIC    192.168.100.50/24 on the OOB management LAN
set -euo pipefail
MGMT_IF="${MGMT_IF:-eth1}"      # the USB Ethernet adapter's name: check `ip link`

# --- interfaces ---
nmcli con add type ethernet ifname eth0 con-name trunk ipv4.method disabled ipv6.method disabled || true
nmcli con add type vlan con-name vlan120 dev eth0 id 120 \
    ipv4.method manual ipv4.addresses 10.120.0.50/24 ipv4.never-default yes \
    ipv4.routes "10.20.0.0/24 10.120.0.1" ipv6.method disabled || true
nmcli con add type vlan con-name vlan130 dev eth0 id 130 \
    ipv4.method manual ipv4.addresses 10.130.0.50/24 ipv4.never-default yes \
    ipv4.routes "10.30.0.0/24 10.130.0.1" ipv6.method disabled || true
nmcli con add type ethernet ifname "$MGMT_IF" con-name mgmt \
    ipv4.method manual ipv4.addresses 192.168.100.50/24 ipv4.never-default yes ipv6.method disabled || true
nmcli con up trunk; nmcli con up vlan120; nmcli con up vlan130; nmcli con up mgmt

# --- the Pi must never route between segments ---
cat > /etc/sysctl.d/90-reflector.conf <<'EOF'
net.ipv4.ip_forward = 0
net.ipv4.conf.all.rp_filter = 1
EOF
sysctl --system >/dev/null

# --- reflector services (listen on all addresses) ---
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
WorkingDirectory=/var/www/reflector
ExecStartPre=/bin/sh -c 'mkdir -p /var/www/reflector && echo reflector-ok > /var/www/reflector/index.html'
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
ip -br addr; ss -lntu | grep -E ':(7|8080|5201)\b'
