#!/bin/bash
# Stage Malcolm for an offline kali-purple image: its source at the release scripts/malcolm.sh pins, and
# every container image its docker-compose.yml uses, saved as one gzipped docker archive (Malcolm's own
# appliance packager does the same). Run on a host WITH a docker daemon (the image build is a chroot and
# has none); `make malcolm-bundle` and `make kali-purple-bundle` call this.
# Output: <overlay-dir>/opt/malcolm-bundle/ (git-ignored, about 7 GB; the pull needs about 15 GB free).
#
# usage: malcolm-bundle.sh <overlay-dir>
# env:   DOCKER_PLATFORM  default linux/amd64, matching `make kali-purple`. Malcolm publishes arm64
#                         images too; set linux/arm64 for an arm64 image.
set -euo pipefail

OUT=${1:?usage: malcolm-bundle.sh <overlay-dir>}
here=$(cd "$(dirname "$0")" && pwd)
# One source of truth for the release: the build script's pins.
pin() { sed -n "s/^$1=\"\${$1:-\(.*\)}\"\$/\1/p" "$here/malcolm.sh"; }
MALCOLM_REPO=$(pin MALCOLM_REPO)
MALCOLM_REF=$(pin MALCOLM_REF)
MALCOLM_COMMIT=$(pin MALCOLM_COMMIT)
if [ -z "$MALCOLM_REPO" ] || [ -z "$MALCOLM_REF" ] || [ -z "$MALCOLM_COMMIT" ]; then
  echo "could not read the Malcolm pins from $here/malcolm.sh" >&2
  exit 1
fi
PLATFORM="${DOCKER_PLATFORM:-linux/amd64}"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone --depth 1 --branch "$MALCOLM_REF" "$MALCOLM_REPO" "$tmp/src"
test "$(git -C "$tmp/src" rev-parse HEAD)" = "$MALCOLM_COMMIT"

mapfile -t images < <(awk '$1 == "image:" {print $2}' "$tmp/src/docker-compose.yml" | sort -u)
if [ "${#images[@]}" -eq 0 ]; then
  echo "no images in Malcolm's docker-compose.yml" >&2
  exit 1
fi
for image in "${images[@]}"; do
  docker pull --platform "$PLATFORM" "$image"
done

rm -rf "$OUT"
mkdir -p "$OUT/opt/malcolm-bundle/images"
git -C "$tmp/src" archive --format=tar --prefix=malcolm/ HEAD | tar -x -C "$OUT/opt/malcolm-bundle"
docker save "${images[@]}" | gzip -1 > "$OUT/opt/malcolm-bundle/images/malcolm-images.tar.gz"
printf '%s %s %s\n' "$MALCOLM_REPO" "$MALCOLM_REF" "$MALCOLM_COMMIT" > "$OUT/opt/malcolm-bundle/BUNDLE_SOURCE"
du -sh "$OUT/opt/malcolm-bundle" "$OUT/opt/malcolm-bundle/images"/* >&2
