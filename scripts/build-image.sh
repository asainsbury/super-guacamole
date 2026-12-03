#!/usr/bin/env bash
# Container track: build the runtime image for the Catalyst 9300X (x86_64),
# smoke-test it with the code bundle from code/, scan it, and export it as a
# docker-save tar for `app-hosting install`/`upgrade` (see ship-image.sh).
#
# Needs: docker + buildx plugin (Colima is fine on Apple silicon), trivy, curl.
# Usage: scripts/build-image.sh     (VERSION=2.2 scripts/build-image.sh to bump)
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${VERSION:-2.2}"
IMAGE="hello-alpine:$VERSION"
PLATFORM="linux/amd64"
OUT="images/hello-alpine.tar"

echo "==> Building $IMAGE for $PLATFORM"
docker buildx build --platform "$PLATFORM" --provenance=false --sbom=false --build-arg APP_VERSION="$VERSION" --load -t "$IMAGE" container/

echo "==> Checking architecture"
ARCH=$(docker image inspect "$IMAGE" --format '{{.Architecture}}')
[ "$ARCH" = "amd64" ] || { echo "Expected amd64, got $ARCH" >&2; exit 1; }

echo "==> Smoke test (loader + a code bundle built from code/, as on the switch)"
# A fake SSD share under the repo (Colima only mounts the home directory).
SHARE=$(mktemp -d "$PWD/.smoke.XXXXXX")
SHARE2=$(mktemp -d "$PWD/.smoke.XXXXXX")
CID=""; APP2="hello-smoke-app-$$"; SINK="hello-smoke-sink-$$"; NET="hello-smoke-$$"
cleanup() {
    docker rm -f "$CID" "$APP2" "$SINK" >/dev/null 2>&1 || true
    docker network rm "$NET" >/dev/null 2>&1 || true
    rm -rf "$SHARE" "$SHARE2"
}
trap cleanup EXIT
CODE_VER=$(tr -d ' \t\r\n' < code/VERSION)
mkdir -p "$SHARE/bundles"
COPYFILE_DISABLE=1 tar -czf "$SHARE/bundles/code-$CODE_VER.tgz" -C code .
( cd "$SHARE/bundles" && shasum -a 256 "code-$CODE_VER.tgz" > "code-$CODE_VER.tgz.sha256" )
echo "$CODE_VER" > "$SHARE/code.version"
# The switch mounts the share noexec, so the test does too: /config is a noexec
# tmpfs, seeded from the fake share.
CID=$(docker run -d --platform "$PLATFORM" -p 18000:8000 -e CHECK_INTERVAL=2 \
      --tmpfs /config:rw,noexec,nosuid,mode=1777 -v "$SHARE:/seed:ro" "$IMAGE")
docker exec "$CID" sh -c 'cp -R /seed/. /config/ && mount | grep -q " /config .*noexec"' \
    || { echo "could not seed a noexec /config"; exit 1; }
ok=no
for i in $(seq 1 45); do
    curl -fsS http://localhost:18000/loader.txt 2>/dev/null | grep -q "^code=$CODE_VER$" \
      && curl -fsS http://localhost:18000/status.txt 2>/dev/null | grep -q "self-http .* OK" && { ok=yes; break; }
    sleep 1
done
curl -fsS http://localhost:18000/ | grep -q "Hello, World"
[ "$ok" = yes ] || { echo "smoke test failed"; docker logs "$CID"; exit 1; }
echo "    ok (image $VERSION running code $CODE_VER)"

echo "==> Smoke test 2: start counter, clean/unclean starts, events.log, syslog"
# A persistent share this time (bind mount), so state survives container restarts,
# and a UDP listener container standing in for the laptop's syslog collector.
cp -R "$SHARE/." "$SHARE2/"
docker network create "$NET" >/dev/null
docker run -d --platform "$PLATFORM" --network "$NET" --name "$SINK" --entrypoint sh "$IMAGE" \
    -c 'nc -u -l -p 5514 > /tmp/syslog' >/dev/null
docker run -d --platform "$PLATFORM" --network "$NET" --name "$APP2" -e CHECK_INTERVAL=2 \
    -e SYSLOG_TARGET="$SINK:5514" -v "$SHARE2:/config" "$IMAGE" >/dev/null
wait_event() { # pattern
    for _ in $(seq 1 45); do grep -q "$1" "$SHARE2/logs/events.log" 2>/dev/null && return 0; sleep 1; done
    echo "smoke test 2 failed: no event matching '$1'"; cat "$SHARE2/logs/events.log" 2>/dev/null
    docker logs "$APP2" 2>&1 | tail -20; exit 1
}
wait_event "info: first start #1"
docker stop -t 10 "$APP2" >/dev/null;  wait_event "info: clean stop (start #1)"
docker start "$APP2" >/dev/null;       wait_event "info: clean start #2"
docker kill "$APP2" >/dev/null         # SIGKILL: no clean-shutdown marker, like a power cut
docker start "$APP2" >/dev/null;       wait_event "warning: unclean start #3"
printf '9.9' > "$SHARE2/code.version"  # a pointer cut short (no newline) must be ignored
wait_event "warning: code.version is incomplete"
echo "$CODE_VER" > "$SHARE2/code.version"
docker exec "$APP2" grep -q "^code=$CODE_VER$" /www/loader.txt || { echo "smoke test 2 failed: code changed"; exit 1; }
docker exec "$SINK" cat /tmp/syslog | grep -q "hello-loader: info: first start #1" \
    || { echo "smoke test 2 failed: syslog not received"; docker exec "$SINK" cat /tmp/syslog; exit 1; }
sed 's/^/    /' "$SHARE2/logs/events.log"
echo "    ok"

echo "==> Vulnerability scan (fails on any vulnerability with a fix available)"
trivy image --quiet --scanners vuln --ignore-unfixed --exit-code 1 "$IMAGE"
trivy image --quiet --scanners vuln --format table "$IMAGE" | grep -E '^Total|^alpine' || true

echo "==> Exporting $OUT"
mkdir -p images
docker save "$IMAGE" -o "$OUT"
( cd images && shasum -a 256 "$(basename "$OUT")" > "$(basename "$OUT").sha256" && md5 -r "$(basename "$OUT")" > "$(basename "$OUT").md5" )
ls -lh "$OUT"
cat "$OUT.sha256" "$OUT.md5"
