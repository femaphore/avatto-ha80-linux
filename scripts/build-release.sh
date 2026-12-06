#!/bin/bash
# Pack what a release publishes into build/release/<version>/:
#   ha80-base-<version>.img.xz     the public image (run PUBLIC=1 build-image.sh first)
#   ha80-update-<version>.tar.xz   the bundle ha80-upgrade installs on a running system:
#                                  kernel, device tree and the HA80 files (ha80-files.sh)
#   SHA256SUMS
set -euo pipefail
umask 022
HERE=$(cd "$(dirname "$0")/.." && pwd)
V=$(cat "$HERE/VERSION")
OUT=$HERE/build/release/$V
IMG=$HERE/build/image/ha80-base.img
[ -f "$IMG" ] || { echo "no $IMG: run PUBLIC=1 scripts/build-image.sh" >&2; exit 1; }
mkdir -p "$OUT"

STAGE=$HERE/build/update
bash "$HERE/scripts/ha80-files.sh" "$HERE" "$STAGE"
mkdir -p "$STAGE/boot/dtbs"
cp "$HERE/build/out/Image" "$STAGE/boot/Image"
cp "$HERE/build/out/rk3566-avatto-ha80.dtb" "$STAGE/boot/dtbs/"
tar -C "$STAGE" --owner=0 --group=0 --numeric-owner --sort=name -cf - version kernel.release files.list boot root \
  | xz -T0 -6 > "$OUT/ha80-update-$V.tar.xz"

xz -T0 -6 -c "$IMG" > "$OUT/ha80-base-$V.img.xz"
(cd "$OUT" && sha256sum "ha80-base-$V.img.xz" "ha80-update-$V.tar.xz" > SHA256SUMS && cat SHA256SUMS && ls -l)
