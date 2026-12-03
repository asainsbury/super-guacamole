#!/bin/sh
# Code bundle entrypoint, started by the image's loader with:
#   CODE_DIR      this release's directory (/config/releases/<ver>)
#   CODE_VERSION  this bundle's version
#   STATUS_FILE   where to write probe results (served at :8000/status.txt)
#   LOG_FILE      log file on the SSD share (/config/logs/probe.log)
# It must keep running: if it exits within the loader's grace period the
# version is rejected and the previous one restored.
exec "$CODE_DIR/probe.sh" loop
