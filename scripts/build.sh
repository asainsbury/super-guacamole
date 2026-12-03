#!/usr/bin/env bash
# Build the hello-world image for the Catalyst 9300X (x86_64), scan it,
# and export it as a docker-save tar for `app-hosting install`.
#
# Needs: docker + buildx plugin (Colima is fine on Apple silicon), trivy, curl.
# Usage: scripts/build.sh            (VERSION=1.4 scripts/build.sh to bump)
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.3}"
IMAGE="hello-alpine:$VERSION"
PLATFORM="linux/amd64"
OUT="images/hello-alpine.tar"

echo "==> Building $IMAGE for $PLATFORM"
docker buildx build --platform "$PLATFORM" --provenance=false --sbom=false --build-arg APP_VERSION="$VERSION" --load -t "$IMAGE" container/

echo "==> Checking architecture"
ARCH=$(docker image inspect "$IMAGE" --format '{{.Architecture}}')
[ "$ARCH" = "amd64" ] || { echo "Expected amd64, got $ARCH" >&2; exit 1; }

echo "==> Smoke test"
CID=$(docker run -d --platform "$PLATFORM" -p 18000:8000 "$IMAGE")
trap 'docker rm -f "$CID" >/dev/null 2>&1 || true' EXIT
for i in $(seq 1 20); do curl -fsS http://localhost:18000/ 2>/dev/null | grep -q "Hello, World" && break; sleep 1; done
curl -fsS http://localhost:18000/ | grep -q "Hello, World"
docker logs "$CID" 2>&1 | grep -q "Hello, World"
for i in $(seq 1 45); do curl -fsS http://localhost:18000/status.txt 2>/dev/null | grep -q "self-http .* OK" && break; sleep 1; done
curl -fsS http://localhost:18000/status.txt | grep -q "self-http .* OK"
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
