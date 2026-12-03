#!/usr/bin/env bash
# Day-to-day control of the IOx app on the switch.
#   SWITCH_PASS='...' scripts/app-ctl.sh <action> [args]
#
#   configure         apply configs/app-hosting-$APPID.cfg (network, mounts, env)
#   status            list + detail + utilisation
#   start | stop      app-hosting start / stop
#   restart           stop -> start                     (same activation)
#   reapply           stop -> deactivate -> activate -> start
#                     (needed after changing app-hosting config, e.g. run-opts)
#   set-runopts N "OPTS"   set docker run-opts line N (then run reapply)
#   no-runopts N           remove docker run-opts line N (then run reapply)
#   logs [N]          last N lines (default 40) of the probe log, read in the container
#   fetch-log [file]  scp the probe log off the SSD share to the laptop
#                     (needs LOG_FILE=/config/logs/probe.log in run-opts)
#   export-tracelog   IOx's own trace bundle for the app -> usbflash1:ioxapplogs/ (for TAC)
#   probe             run one probe cycle now and print the result
#   exec 'cmd' ...    run shell commands inside the container
#   packages          list image packages on the SSD (usbflash1:hello-alpine-*.tar)
#   rollback VER      stop -> deactivate -> upgrade to usbflash1:hello-alpine-VER.tar -> activate -> start
#   uninstall         stop -> deactivate -> uninstall   (keeps app config)
#   destroy           uninstall + remove the app-hosting config block
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SWITCH_PASS:?set SWITCH_PASS}"
APPID="${APPID:-hello}"
sw() { scripts/switch-cmd.sh "$@" | grep -avE '^spawn|Password:|closed|terminal length|#exit$'; }
state() { scripts/switch-cmd.sh "show app-hosting list" | awk -v a="$APPID" '$1==a {print $2}'; }
act="${1:-status}"; shift || true

case "$act" in
  configure) L=(); while IFS= read -r l; do L+=("$l"); done < <(grep -v '^[[:space:]]*!' "configs/app-hosting-$APPID.cfg" | sed 's/^[[:space:]]*//' | grep -v '^$')
             sw "configure terminal" "${L[@]}" "end" "show running-config | section app-hosting" ;;
  status)    sw "show app-hosting list" "show app-hosting detail appid $APPID | include State|Version|Run options|IPv4" "show app-hosting utilization appid $APPID" ;;
  start)     sw "app-hosting start appid $APPID" ;;
  stop)      sw "app-hosting stop appid $APPID" ;;
  restart)   sw "app-hosting stop appid $APPID" "app-hosting start appid $APPID" ;;
  reapply)   [ "$(state)" = RUNNING ] && sw "app-hosting stop appid $APPID"
             [ "$(state)" = STOPPED ] && sw "app-hosting deactivate appid $APPID"
             sw "app-hosting activate appid $APPID" "app-hosting start appid $APPID" ;;
  set-runopts) sw "configure terminal" "app-hosting appid $APPID" "app-resource docker" "run-opts ${1:?N} \"${2:?opts}\"" "end" "show running-config | section app-hosting" ;;
  no-runopts)  sw "configure terminal" "app-hosting appid $APPID" "app-resource docker" "no run-opts ${1:?N}" "end" "show running-config | section app-hosting" ;;
  logs)      APP_TIMEOUT=60 scripts/app-exec.sh "$APPID" "tail -n ${1:-40} \${LOG_FILE:-\$CAF_APP_LOG_DIR/probe.log}" | grep -av '__E""ND__\|^/ # $' ;;
  fetch-log) scripts/switch-get.sh usbflash1:iox_host_data_share/logs/probe.log "${1:-probe.log}" ;;
  export-tracelog) sw "app-hosting move appid $APPID log to usbflash1:" "dir usbflash1:ioxapplogs" ;;
  probe)     APP_TIMEOUT=120 scripts/app-exec.sh "$APPID" "/usr/local/bin/probe.sh once" | grep -av '__E""ND__\|^/ # $' ;;
  exec)      scripts/app-exec.sh "$APPID" "$@" | grep -av '__E""ND__\|^/ # $' ;;
  packages)  sw "dir usbflash1: | include hello-alpine" ;;
  rollback)  P="usbflash1:hello-alpine-${1:?version, e.g. 1.3}.tar"
             [ "$(state)" = RUNNING ] && sw "app-hosting stop appid $APPID"
             [ "$(state)" = STOPPED ] && sw "app-hosting deactivate appid $APPID"
             sw "app-hosting upgrade appid $APPID package $P"
             for _ in $(seq 1 30); do [ "$(state)" = DEPLOYED ] && break; sleep 5; done
             sw "app-hosting activate appid $APPID" "app-hosting start appid $APPID" "show app-hosting detail appid $APPID | include State|Version" ;;
  uninstall) [ "$(state)" = RUNNING ] && sw "app-hosting stop appid $APPID"
             [ "$(state)" = STOPPED ] && sw "app-hosting deactivate appid $APPID"
             sw "app-hosting uninstall appid $APPID" ;;
  destroy)   "$0" uninstall || true
             sw "configure terminal" "no app-hosting appid $APPID" "end" ;;
  *) sed -n '2,20p' "$0"; exit 2 ;;
esac
