#!/usr/bin/env bash
# Container track: build the runtime image for the Catalyst 9300X (x86_64),
# smoke-test it with the code bundle from code/, scan it, and export it as a
# docker-save tar for `app-hosting install`/`upgrade` (see ship-image.sh).
#
# Needs: docker + buildx plugin (Colima is fine on Apple silicon), trivy, curl.
# Usage: scripts/build-image.sh     (VERSION=2.2 scripts/build-image.sh to bump)
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${VERSION:-2.1}"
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
CID=""
trap 'docker rm -f "$CID" >/dev/null 2>&1 || true; rm -rf "$SHARE"' EXIT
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

echo "==> Vulnerability scan (fails on any vulnerability with a fix available)"
trivy image --quiet --scanners vuln --ignore-unfixed --exit-code 1 "$IMAGE"
trivy image --quiet --scanners vuln --format table "$IMAGE" | grep -E '^Total|^alpine' || true

echo "==> Exporting $OUT"
mkdir -p images
docker save "$IMAGE" -o "$OUT"
( cd images && shasum -a 256 "$(basename "$OUT")" > "$(basename "$OUT").sha256" && md5 -r "$(basename "$OUT")" > "$(basename "$OUT").md5" )
ls -lh "$OUT"
cat "$OUT.sha256" "$OUT.md5"
