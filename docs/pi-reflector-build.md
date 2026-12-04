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

This is the method actually used (2026-12-04). It needs **no** Imager customisation, and keeps the login isolated ([D-002](decisions.md#d-002-isolated-lab-login-on-the-pi)).

1. **Download and verify the image.** Raspberry Pi OS Lite 64-bit, Trixie. Used: `2026-12-03-raspios-trixie-arm64-lite.img.xz`, SHA-256 `3a4800abdda8e8fe9da73ae838f92a92ce0026d39929725425bdb3beca3bc533`.
   ```sh
   mkdir -p ~/lab-images/raspios && cd ~/lab-images/raspios
   U=$(curl -sIL -o /dev/null -w '%{url_effective}' https://downloads.raspberrypi.com/raspios_lite_arm64_latest)
   curl -fLO "$U" && curl -fLO "$U.sha256" && shasum -a 256 -c "$(basename "$U").sha256"
   ```
   The copy is kept in `~/lab-images/raspios/`, outside Downloads and outside the repo. To rebuild a card, skip the download and start at step 2. Re-check it first with `shasum -a 256 -c *.sha256` in that folder.
2. **Find the card and unmount it.** On 2026-12-04 it was `disk4`, a 31.3 GB "Verbatim SD", the only external removable disk. **Check every time:** writing to the wrong disk destroys it.
   ```sh
   diskutil list external
   diskutil unmountDisk /dev/disk4
   ```
3. **Write the OS.** This needs your Mac password. Use `dd`, because Raspberry Pi Imager's `--cli` mode stalled under `sudo` on macOS: it never started writing.
   ```sh
   xz -dc ~/lab-images/raspios/2026-12-03-raspios-trixie-arm64-lite.img.xz | sudo dd of=/dev/rdisk4 bs=4m status=progress
   ```
   If macOS says the disk isn't readable afterwards, click **Ignore**: that's the Linux root partition.
4. **Add the first-boot config.** Re-insert the card if `bootfs` isn't mounted, then run:
   ```sh
   scripts/pi-prepare-card.sh
   ```
   It writes `user-data` (from [pi-user-data.yaml](../configs/segments/pi-user-data.yaml), with the lab public key) and `network-config` (from [pi-network-config.yaml](../configs/segments/pi-network-config.yaml): `192.168.100.51/24` on eth0). It checks there's no personal key on the card, then ejects it.

cloud-init applies both files **once**, on the first boot.

**No internet on the Pi.** It gets packages through the laptop's apt proxy; see [Updating packages](#updating-packages). Python is already in the image, so the HTTP reflector works without any install.

**Alternative: the Imager GUI.** Write the OS with Raspberry Pi Imager (v2+), with no customisation, then run step 4. Imager v1.x is reported to ignore customisation on Trixie.

## 2. First login in the lab

1. Cable the Pi's built-in port to the laptop, directly or through the unmanaged switch. The laptop stays on `192.168.100.10`.
2. Run `ssh -i ~/.ssh/lab_reflector_ed25519 labadmin@192.168.100.51`. Allow 1–2 minutes for the first boot, since cloud-init runs then.
3. Fallback if `.51` doesn't answer: run `ssh -i ~/.ssh/lab_reflector_ed25519 labadmin@reflector-pi.local` over a direct cable. This uses IPv6 link-local and mDNS, and depends on `avahi-daemon` running on the Pi, which isn't confirmed for Trixie Lite.
4. Update and install the reflector packages (`socat`, `iperf3`) through the laptop's proxy. From the laptop, run `scripts/apt-proxy.sh start`, then `PI=192.168.100.51 scripts/pi-update.sh --install`, then `scripts/apt-proxy.sh stop`. See [Updating packages](#updating-packages).
5. Copy the setup script across: `scp -i ~/.ssh/lab_reflector_ed25519 configs/segments/pi-reflector-setup.sh labadmin@192.168.100.51:`.

## 3. Configure in two stages

Stage 2 turns `eth0` into the VLAN trunk and **removes `.51`**. Management therefore moves to the USB adapter first.

| Stage | Logged in on | Command | Result |
|---|---|---|---|
| 1 | `192.168.100.51` (eth0) | `sudo bash pi-reflector-setup.sh mgmt` | USB adapter up as `192.168.100.50`. If it isn't `eth1`, set `MGMT_IF=` (check with `ip -br link`) |
| — | — | From the laptop: `ping 192.168.100.50`, then reconnect: `ssh -i ~/.ssh/lab_reflector_ed25519 labadmin@192.168.100.50` | — |
| 2 | `192.168.100.50` (USB) | `sudo bash pi-reflector-setup.sh segments` | Stops cloud-init managing the network; eth0 becomes the trunk with `eth0.120` (`10.120.0.50`) and `eth0.130` (`10.130.0.50`); return routes; `ip_forward=0`; reflector services on :7, :8080, :5201 |

Stage 2 refuses to run while you're connected through `.51`, and refuses if stage 1 isn't up.

## 4. Check

- `ip -br addr`: `eth1` has `192.168.100.50`; `eth0.120` and `eth0.130` have their addresses; `eth0` has none.
- `sysctl net.ipv4.ip_forward` → `0`.
- `systemctl status reflector-udp-echo reflector-http reflector-iperf3`: all active.
- From the switch, once [switch-segments.cfg](../configs/segments/switch-segments.cfg) is applied: `ping vrf USERS 10.120.0.50` and `ping vrf UNTRUST 10.130.0.50`.
- Then the D-001 checklist and the test plan in [test-setup-segments.md](test-setup-segments.md).

## Updating packages

The Pi stays air-gapped: it has no default route and no NAT. The laptop runs a small **apt proxy** ([tinyproxy](https://tinyproxy.github.io/)) on its lab address, and fetches from the internet over its own Wi-Fi. The Pi's apt is pointed at that proxy, and nothing else on the Pi can get out.

| Control | Setting |
|---|---|
| Listens on | `192.168.100.10:3128` only: the lab interface, not Wi-Fi |
| Accepts | `192.168.100.50` and `.51` only (the Pi) |
| Forwards to | only [allow-domains.txt](../configs/lab-apt-proxy/allow-domains.txt): `deb.debian.org`, `security.debian.org`, `archive.raspberrypi.com`. Everything else gets `403` |
| HTTPS | `CONNECT` to port 443 only |
| Laptop routing | macOS IP forwarding stays **off**; `apt-proxy.sh start` refuses to run if it's on |
| Runs | only while you update: start it, update, stop it |

Config: [tinyproxy.conf.in](../configs/lab-apt-proxy/tinyproxy.conf.in). The rendered config and log go in `lab-logs/apt-proxy/`, which is git-ignored.

From the laptop, with the lab cable in and Wi-Fi on:

```sh
scripts/apt-proxy.sh start      # needs 192.168.100.10 on the lab interface
scripts/apt-proxy.sh test       # Debian 200, Raspberry Pi 200, example.com 403
scripts/pi-update.sh            # Pi at .50; first boot: PI=192.168.100.51 scripts/pi-update.sh --install
scripts/apt-proxy.sh log        # what the Pi fetched, and anything refused
scripts/apt-proxy.sh stop
```

`pi-update.sh` logs in with the lab key ([D-002](decisions.md#d-002-isolated-lab-login-on-the-pi)) and does three things:

1. **Sets the Pi's clock from the laptop.** The Pi 4 has no battery-backed clock. Without NTP it boots with a stale time, and apt rejects repository signatures that seem to be from the future.
2. **Writes `/etc/apt/apt.conf.d/80lab-proxy`**, which points `Acquire::http::Proxy` and `Acquire::https::Proxy` at `http://192.168.100.10:3128`.
3. **Runs `apt-get update` and `full-upgrade`.** With `--install`, it also installs `socat`, `iperf3` and `python3`. It tells you if a reboot is needed.

To add a repository, add its host to `allow-domains.txt` (as an anchored regex) and restart the proxy.

## Build log

| Date | What | Result |
|---|---|---|
| 2026-12-04 | Pi 4 Model B 4 GB bought | — |
| 2026-12-04 | Image downloaded: `2026-12-03-raspios-trixie-arm64-lite.img.xz` | SHA-256 verified |
| 2026-12-04 | Tried Raspberry Pi Imager v2.0.11.1 `--cli` with `--cloudinit-userdata`/`--cloudinit-networkconfig` | Stalled: without root it waits idle; under `sudo` it never started writing. Switched to `dd` |
| 2026-12-04 | Login decision D-002: `labadmin`, lab-only key `~/.ssh/lab_reflector_ed25519`, no password | Key created on the laptop |
| 2026-12-04 | SD card (Verbatim 32 GB, `disk4`) written with `dd` | Done: `bootfs` 537 MB (FAT) and root 2.6 GB (Linux) partitions |
| 2026-12-04 | `scripts/pi-prepare-card.sh` run, card ejected | All checks ok: hostname `reflector-pi`, user `labadmin` (key only), lab key present, no personal keys, eth0 `192.168.100.51/24`, kernel images present |
| 2026-12-04 | Image and checksum moved to `~/lab-images/raspios/` (kept for rebuilds) | SHA-256 re-verified |
| 2026-12-04 | Apt proxy (`scripts/apt-proxy.sh`), tested on the laptop's loopback, because the lab cable wasn't in | `deb.debian.org` 200, `archive.raspberrypi.com` 200, `example.com` 403 (refused by the filter) |
| — | First boot and first login | Next: `ssh -i ~/.ssh/lab_reflector_ed25519 labadmin@192.168.100.51` |
