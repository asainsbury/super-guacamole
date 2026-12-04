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
   mkdir -p ~/Downloads/rpi && cd ~/Downloads/rpi
   U=$(curl -sIL -o /dev/null -w '%{url_effective}' https://downloads.raspberrypi.com/raspios_lite_arm64_latest)
   curl -fLO "$U" && curl -fLO "$U.sha256" && shasum -a 256 -c "$(basename "$U").sha256"
   ```
2. **Find the card and unmount it.** On 2026-12-04 it was `disk4`, a 31.3 GB "Verbatim SD", the only external removable disk. **Check every time:** writing to the wrong disk destroys it.
   ```sh
   diskutil list external
   diskutil unmountDisk /dev/disk4
   ```
3. **Write the OS.** This needs your Mac password. Use `dd`, because Raspberry Pi Imager's `--cli` mode stalled under `sudo` on macOS: it never started writing.
   ```sh
   xz -dc ~/Downloads/rpi/2026-12-03-raspios-trixie-arm64-lite.img.xz | sudo dd of=/dev/rdisk4 bs=4m status=progress
   ```
   If macOS says the disk isn't readable afterwards, click **Ignore**: that's the Linux root partition.
4. **Add the first-boot config.** Re-insert the card if `bootfs` isn't mounted, then run:
   ```sh
   scripts/pi-prepare-card.sh
   ```
   It writes `user-data` (from [pi-user-data.yaml](../configs/segments/pi-user-data.yaml), with the lab public key) and `network-config` (from [pi-network-config.yaml](../configs/segments/pi-network-config.yaml): `192.168.100.51/24` on eth0). It checks there's no personal key on the card, then ejects it.

cloud-init applies both files **once**, on the first boot.

**No internet on first boot.** The static `.51` address means `apt install socat iperf3` needs internet added later: for example, a temporary DHCP connection with `nmtui`, or the Mac's Internet Sharing over Ethernet. Python is already in the image, so the HTTP reflector works without it.

**Alternative: the Imager GUI.** Write the OS with Raspberry Pi Imager (v2+), with no customisation, then run step 4. Imager v1.x is reported to ignore customisation on Trixie.

## 2. First login in the lab

1. Cable the Pi's built-in port to the laptop, directly or through the unmanaged switch. The laptop stays on `192.168.100.10`.
2. Run `ssh -i ~/.ssh/lab_reflector_ed25519 labadmin@192.168.100.51`. Allow 1–2 minutes for the first boot, since cloud-init runs then.
3. Fallback if `.51` doesn't answer: run `ssh -i ~/.ssh/lab_reflector_ed25519 labadmin@reflector-pi.local` over a direct cable. This uses IPv6 link-local and mDNS, and depends on `avahi-daemon` running on the Pi, which isn't confirmed for Trixie Lite.
4. Copy the setup script across: `scp -i ~/.ssh/lab_reflector_ed25519 configs/segments/pi-reflector-setup.sh labadmin@192.168.100.51:`.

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

## Build log

| Date | What | Result |
|---|---|---|
| 2026-12-04 | Pi 4 Model B 4 GB bought | — |
| 2026-12-04 | Image downloaded: `2026-12-03-raspios-trixie-arm64-lite.img.xz` | SHA-256 verified |
| 2026-12-04 | Tried Raspberry Pi Imager v2.0.11.1 `--cli` with `--cloudinit-userdata`/`--cloudinit-networkconfig` | Stalled: without root it waits idle; under `sudo` it never started writing. Switched to `dd` |
| 2026-12-04 | Login decision D-002: `labadmin`, lab-only key `~/.ssh/lab_reflector_ed25519`, no password | Key created on the laptop |
| 2026-12-04 | SD card (Verbatim 32 GB, `disk4`) written with `dd` | Done: `bootfs` 537 MB (FAT) and root 2.6 GB (Linux) partitions |
| 2026-12-04 | `scripts/pi-prepare-card.sh` run, card ejected | All checks ok: hostname `reflector-pi`, user `labadmin` (key only), lab key present, no personal keys, eth0 `192.168.100.51/24`, kernel images present |
| — | First boot and first login | Next: `ssh -i ~/.ssh/lab_reflector_ed25519 labadmin@192.168.100.51` |
