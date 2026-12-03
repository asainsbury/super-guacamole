#!/usr/bin/env bash
# Container track: ship the built runtime image (scripts/build-image.sh) to
# the switch and install or upgrade the app. The running code bundle is on the
# SSD share and is not touched: the loader resumes it after the upgrade.
#   SWITCH_PASS='...' scripts/ship-image.sh            # version from the image tar
#   SWITCH_PASS='...' APPID=hello scripts/ship-image.sh
# Steps: scp tar -> usbflash1:hello-alpine-<ver>.tar, verify MD5, then
#   new app:      install -> activate -> start
#   existing app: stop -> deactivate -> upgrade -> activate -> start
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SWITCH_PASS:?set SWITCH_PASS}"
APPID="${APPID:-hello}"
TAR=images/hello-alpine.tar
VER=$(tar xOf "$TAR" manifest.json | sed -E 's/.*"RepoTags":\["[^:]+:([^"]+)".*/\1/')
DST="usbflash1:hello-alpine-$VER.tar"
MD5=$(cut -d' ' -f1 "$TAR.md5")
sw() { scripts/switch-cmd.sh "$@"; }

echo "==> Shipping hello-alpine $VER to $DST"
scripts/switch-scp.sh "$TAR" "$DST"
GOT=$(sw "verify /md5 $DST" | sed -nE 's/.*= ([0-9a-f]{32}).*/\1/p')
[ "$GOT" = "$MD5" ] || { echo "MD5 mismatch: switch=$GOT local=$MD5" >&2; exit 1; }
echo "    MD5 ok ($MD5)"

state() { sw "show app-hosting list" | awk -v a="$APPID" '$1==a {print $2}'; }
wait_state() { for _ in $(seq 1 30); do [ "$(state)" = "$1" ] && return 0; sleep 5; done; echo "timeout waiting for $1 (now: $(state))" >&2; return 1; }

S=$(state)
if [ -z "$S" ]; then
    echo "==> Installing $APPID"
    sw "app-hosting install appid $APPID package $DST" >/dev/null
else
    echo "==> Upgrading $APPID (was $S)"
    [ "$S" = RUNNING ] && sw "app-hosting stop appid $APPID" >/dev/null
    [ "$(state)" != DEPLOYED ] && sw "app-hosting deactivate appid $APPID" >/dev/null
    sw "app-hosting upgrade appid $APPID package $DST" >/dev/null
fi
wait_state DEPLOYED
sw "app-hosting activate appid $APPID" | grep -E 'state|rror'
sw "app-hosting start appid $APPID" | grep -E 'state|rror'
wait_state RUNNING
sw "show app-hosting detail appid $APPID | include State|Version|Run options"
