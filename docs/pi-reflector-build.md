# Raspberry Pi reflector: build record

How the Pi reflector for the segmented test setup is built, from a blank SD card to running services, without a screen or keyboard. Hardware decision: [D-001](decisions.md#d-001-pi-reflector-with-two-network-interfaces-option-b). Addresses: [lab-addressing.md](lab-addressing.md). Status: **hardware bought, not yet built or tested.**

## Hardware

| Item | Choice | Status |
|---|---|---|
| Board | **Raspberry Pi 4 Model B, 4 GB** | Bought (2026-12-04) |
| Power | Official Raspberry Pi 15 W USB-C supply | To buy |
| Storage | microSD, 32 GB+, A2 | To buy |
| Management NIC | USB 3 gigabit Ethernet adapter, Realtek RTL8153 (or ASIX AX88179), in a blue USB 3 port | To buy |
| Case | 3D-printed in PETG, with a 30 mm fan or heatsinks. Candidates: [Malolo's snap-fit](https://printables.com/model/4074-malolos-screw-less-snap-fit-raspberry-pi-4-model-b), [no-supports case](https://printables.com/model/185142-raspberry-pi-4-case). Leave the Ethernet, USB 3 and microSD openings clear | To print |

Melbourne suppliers checked on 2026-12-04: Jaycar (XC9100, in-store pickup), Core Electronics (delivery).

## OS

**Raspberry Pi OS Lite (64-bit)**, current release, based on **Debian 13 "Trixie"**. It's headless, with no desktop. It sets itself up on first boot with **cloud-init**. Networking is netplan rendered into NetworkManager; confirm with `nmcli general status` on first boot.

## 1. Write the SD card (on the Mac)

1. Use a **current Raspberry Pi Imager (v2 or later)**. Older v1.x versions are reported to silently ignore customisation on Trixie.
2. Choose Raspberry Pi 4, then **Raspberry Pi OS Lite (64-bit)**. In the OS customisation, set:
   - hostname `reflector-pi`
   - your user, with an **SSH public key** (or a password)
   - **SSH enabled**
   - locale and timezone
   - **no Wi-Fi**
3. Choose one of these for the first boot:
   - **A. At home, with internet (recommended first).** Leave `network-config` as the Imager wrote it (DHCP). Boot on your home network and run `ssh <user>@reflector-pi.local`. Then:
     ```sh
     sudo apt update && sudo apt full-upgrade -y && sudo apt install -y socat iperf3 python3
     ```
     Before taking it to the lab, set the setup address with `sudo nmtui` (eth0, manual, `192.168.100.51/24`, no gateway). You can also reflash and use B, but that loses the installed packages.
   - **B. Straight into the lab, with no internet.** Before the first boot, re-insert the card and copy the static setup address onto the boot partition:
     ```sh
     cp configs/segments/pi-network-config.yaml /Volumes/bootfs/network-config
     ```
     cloud-init applies this **once**, on the first boot. The packages then have to be brought over offline.

## 2. First login in the lab

1. Cable the Pi's built-in port to the laptop, directly or through the unmanaged switch. The laptop stays on `192.168.100.10`.
2. Run `ssh <user>@192.168.100.51`.
3. Fallback if `.51` doesn't answer: run `ssh <user>@reflector-pi.local` over a direct cable. This uses IPv6 link-local and mDNS, and depends on `avahi-daemon` running on the Pi, which isn't confirmed for Trixie Lite.
4. Copy the setup script across: `scp configs/segments/pi-reflector-setup.sh <user>@192.168.100.51:`.

## 3. Configure in two stages

Stage 2 turns `eth0` into the VLAN trunk and **removes `.51`**. Management therefore moves to the USB adapter first.

| Stage | Logged in on | Command | Result |
|---|---|---|---|
| 1 | `192.168.100.51` (eth0) | `sudo bash pi-reflector-setup.sh mgmt` | USB adapter up as `192.168.100.50`. If it isn't `eth1`, set `MGMT_IF=` (check with `ip -br link`) |
| — | — | From the laptop: `ping 192.168.100.50`, then reconnect: `ssh <user>@192.168.100.50` | — |
| 2 | `192.168.100.50` (USB) | `sudo bash pi-reflector-setup.sh segments` | Stops cloud-init managing the network; eth0 becomes the trunk with `eth0.120` (`10.120.0.50`) and `eth0.130` (`10.130.0.50`); return routes; `ip_forward=0`; reflector services on :7, :8080, :5201 |

Stage 2 refuses to run while you're connected through `.51`, and refuses if stage 1 isn't up.

## 4. Check

- `ip -br addr`: `eth1` has `192.168.100.50`; `eth0.120` and `eth0.130` have their addresses; `eth0` has none.
- `sysctl net.ipv4.ip_forward` → `0`.
- `systemctl status reflector-udp-echo reflector-http reflector-iperf3`: all active.
- From the switch, once [switch-segments.cfg](../configs/segments/switch-segments.cfg) is applied: `ping vrf USERS 10.120.0.50` and `ping vrf UNTRUST 10.130.0.50`.
- Then the D-001 checklist and the test plan in [test-setup-segments.md](test-setup-segments.md).

## Build log

| Date | What | Result |
|---|---|---|
| 2026-12-04 | Pi 4 Model B 4 GB bought | — |
