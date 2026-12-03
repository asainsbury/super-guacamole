#!/usr/bin/env bash
# Code track: package code/ as a versioned bundle for the loader.
#   scripts/build-code.sh          -> bundles/code-<code/VERSION>.tgz + .sha256
#
# Checks:
#   - code/VERSION is a valid version and no bundle exists for it yet
#     (never reuse a version; bump code/VERSION for every change)
#   - run.sh exists and is executable; all scripts pass `sh -n` under
#     BusyBox (in the pinned Alpine image, if Docker is available)
#   - probe.sh runs one cycle against endpoints.conf without errors
set -euo pipefail
cd "$(dirname "$0")/.."

VER=$(tr -d ' \t\r\n' < code/VERSION)
[[ "$VER" =~ ^[0-9A-Za-z._-]+$ ]] || { echo "bad version in code/VERSION: '$VER'" >&2; exit 1; }
OUT="bundles/code-$VER.tgz"
[ -e "$OUT" ] && { echo "$OUT already exists: bump code/VERSION (versions are never reused)" >&2; exit 1; }
[ -x code/run.sh ] || { echo "code/run.sh missing or not executable" >&2; exit 1; }

ALPINE=$(sed -n 's/^FROM //p' container/Dockerfile)
if docker info >/dev/null 2>&1; then
    echo "==> Checking scripts with BusyBox sh ($ALPINE)"
    docker run --rm --platform linux/amd64 -v "$PWD/code:/code:ro" "$ALPINE" sh -c '
        set -e
        for f in /code/*.sh; do sh -n "$f"; done
        CODE_DIR=/code STATUS_FILE=/tmp/s.txt LOG_FILE=/tmp/l.log PROBE_TIMEOUT=1 /code/probe.sh once >/dev/null
        grep -q "^# .* code='"$VER"' " /tmp/s.txt
    '
    echo "    ok"
else
    echo "==> Docker not available: syntax check only with local sh"
    for f in code/*.sh; do sh -n "$f"; done
fi

echo "==> Packaging $OUT"
mkdir -p bundles
COPYFILE_DISABLE=1 tar -czf "$OUT" --exclude '.DS_Store' -C code .
( cd bundles && shasum -a 256 "code-$VER.tgz" > "code-$VER.tgz.sha256" )
tar -tzf "$OUT" | sed 's/^/    /'
cat "$OUT.sha256"
