#!/usr/bin/env bash
# Put the Pi reflector's first-boot config onto a freshly written SD card.
#
# Write the OS first (needs your password; the Imager's CLI mode stalls under
# sudo on macOS, so use dd), e.g. for /dev/disk4:
#   diskutil unmountDisk /dev/disk4
#   xz -dc ~/lab-images/raspios/<date>-raspios-trixie-arm64-lite.img.xz | sudo dd of=/dev/rdisk4 bs=4m status=progress
# Then, with the card re-inserted (macOS mounts its FAT partition as "bootfs"):
#   scripts/pi-prepare-card.sh                 # uses /Volumes/bootfs
#   scripts/pi-prepare-card.sh /Volumes/bootfs
#
# Copies onto bootfs (cloud-init reads them once, on the first boot):
#   user-data       configs/segments/pi-user-data.yaml, with the lab public key
#   network-config  configs/segments/pi-network-config.yaml (192.168.100.51)
# Lab key: ~/.ssh/lab_reflector_ed25519 (created here if missing). Never the
# personal key (decision D-002). Then checks the files and ejects the card.
set -euo pipefail
cd "$(dirname "$0")/.."
BOOT="${1:-/Volumes/bootfs}"
KEY="${LAB_KEY:-$HOME/.ssh/lab_reflector_ed25519}"

[ -f "$BOOT/cmdline.txt" ] && [ -f "$BOOT/config.txt" ] \
    || { echo "$BOOT doesn't look like a Raspberry Pi boot partition (no cmdline.txt/config.txt)"; exit 1; }
[ -f "$KEY.pub" ] || ssh-keygen -q -t ed25519 -N "" -C "lab-reflector" -f "$KEY"
PUB=$(cat "$KEY.pub")
case "$PUB" in ssh-ed25519\ *lab-reflector) ;; *) echo "$KEY.pub isn't the lab key (comment 'lab-reflector')"; exit 1 ;; esac

sed "s|LAB_PUBLIC_KEY|$PUB|" configs/segments/pi-user-data.yaml > "$BOOT/user-data"
cp configs/segments/pi-network-config.yaml "$BOOT/network-config"
[ -f "$BOOT/meta-data" ] || echo "instance-id: reflector-pi" > "$BOOT/meta-data"
sync

echo "== checks on $BOOT"
grep -q '^hostname: reflector-pi' "$BOOT/user-data" && echo "  ok  hostname reflector-pi"
grep -q 'name: labadmin' "$BOOT/user-data" && echo "  ok  user labadmin (no password, key only)"
grep -qF "$PUB" "$BOOT/user-data" && echo "  ok  lab key present"
for k in "$HOME"/.ssh/id_*.pub; do
    [ -f "$k" ] && grep -qF "$(awk '{print $2}' "$k")" "$BOOT/user-data" && { echo "  FAIL personal key $k found in user-data"; exit 1; }
done
echo "  ok  no personal keys"
grep -q '192.168.100.51/24' "$BOOT/network-config" && echo "  ok  eth0 192.168.100.51/24 (first boot)"
ls "$BOOT"/kernel*.img >/dev/null 2>&1 && echo "  ok  kernel images present"

DISK=$(diskutil info "$BOOT" | awk -F: '/Part of Whole/ {gsub(/ /,"",$2); print $2}')
[ -n "$DISK" ] && diskutil eject "/dev/$DISK" && echo "Card ejected: put it in the Pi."
echo "Login after first boot (allow ~1-2 min):  ssh -i $KEY labadmin@192.168.100.51"
