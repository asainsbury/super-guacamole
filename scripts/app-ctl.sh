#!/usr/bin/env bash
# Day-to-day control of the IOx app on the switch.
#   SWITCH_PASS='...' scripts/app-ctl.sh <action> [args]
#
#   status            list + detail + utilisation
#   start | stop      app-hosting start / stop
#   restart           stop -> start                     (same activation)
#   reapply           stop -> deactivate -> activate -> start
#                     (needed after changing app-hosting config, e.g. run-opts)
#   set-runopts N "OPTS"   set docker run-opts line N (then run reapply)
#   no-runopts N           remove docker run-opts line N (then run reapply)
#   logs [N]          last N lines (default 40) of the probe log ($CAF_APP_LOG_DIR/probe.log)
#   export-log        copy the app's log dir to usbflash1: (then scp it off)
#   probe             run one probe cycle now and print the result
#   exec 'cmd' ...    run shell commands inside the container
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
  status)    sw "show app-hosting list" "show app-hosting detail appid $APPID | include State|Version|Run options|IPv4" "show app-hosting utilization appid $APPID" ;;
  start)     sw "app-hosting start appid $APPID" ;;
  stop)      sw "app-hosting stop appid $APPID" ;;
  restart)   sw "app-hosting stop appid $APPID" "app-hosting start appid $APPID" ;;
  reapply)   [ "$(state)" = RUNNING ] && sw "app-hosting stop appid $APPID"
             [ "$(state)" = STOPPED ] && sw "app-hosting deactivate appid $APPID"
             sw "app-hosting activate appid $APPID" "app-hosting start appid $APPID" ;;
  set-runopts) sw "configure terminal" "app-hosting appid $APPID" "app-resource docker" "run-opts ${1:?N} \"${2:?opts}\"" "end" "show running-config | section app-hosting" ;;
  no-runopts)  sw "configure terminal" "app-hosting appid $APPID" "app-resource docker" "no run-opts ${1:?N}" "end" "show running-config | section app-hosting" ;;
  logs)      APP_TIMEOUT=60 scripts/app-exec.sh "$APPID" "tail -n ${1:-40} \$CAF_APP_LOG_DIR/probe.log" | grep -av '__E""ND__\|^/ # $' ;;
  export-log) sw "app-hosting move appid $APPID log to usbflash1:" "dir usbflash1: | include log" ;;
  probe)     APP_TIMEOUT=120 scripts/app-exec.sh "$APPID" "/usr/local/bin/probe.sh once" | grep -av '__E""ND__\|^/ # $' ;;
  exec)      scripts/app-exec.sh "$APPID" "$@" | grep -av '__E""ND__\|^/ # $' ;;
  uninstall) [ "$(state)" = RUNNING ] && sw "app-hosting stop appid $APPID"
             [ "$(state)" = STOPPED ] && sw "app-hosting deactivate appid $APPID"
             sw "app-hosting uninstall appid $APPID" ;;
  destroy)   "$0" uninstall || true
             sw "configure terminal" "no app-hosting appid $APPID" "end" ;;
  *) sed -n '2,20p' "$0"; exit 2 ;;
esac
