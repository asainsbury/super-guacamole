#!/usr/bin/env bash
# Code track: copy a code bundle to the SSD share and (by default) activate it.
#   SWITCH_PASS='...' scripts/ship-code.sh [ver]       (default: code/VERSION)
#   SWITCH_PASS='...' ACTIVATE=no scripts/ship-code.sh  (upload only)
#
# Copies bundles/code-<ver>.tgz and .sha256 to usbflash1:iox_host_data_share/bundles/,
# then runs `code-ctl.sh activate <ver>`, which writes code.version and waits
# for the loader to report the new version running.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SWITCH_PASS:?set SWITCH_PASS}"
VER="${1:-$(tr -d ' \t\r\n' < code/VERSION)}"
TGZ="bundles/code-$VER.tgz"
[ -r "$TGZ" ] && [ -r "$TGZ.sha256" ] || { echo "$TGZ(.sha256) not found: run scripts/build-code.sh" >&2; exit 1; }

echo "==> Uploading code $VER"
# The bundles dir is created from IOS-XE (read-only to the container, which only reads it).
scripts/switch-cmd.sh 'dir usbflash1:iox_host_data_share/bundles' 2>/dev/null | grep -q 'Directory of' \
    || scripts/switch-cmd.sh 'mkdir usbflash1:iox_host_data_share/bundles' '' >/dev/null
scripts/switch-scp.sh "$TGZ" "usbflash1:iox_host_data_share/bundles/code-$VER.tgz"
scripts/switch-scp.sh "$TGZ.sha256" "usbflash1:iox_host_data_share/bundles/code-$VER.tgz.sha256"

if [ "${ACTIVATE:-yes}" = yes ]; then
    scripts/code-ctl.sh activate "$VER"
else
    echo "Uploaded only. Activate with: scripts/code-ctl.sh activate $VER"
fi
