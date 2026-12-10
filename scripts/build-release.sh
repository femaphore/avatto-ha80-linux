#!/bin/bash
# Pack what a release publishes into build/release/<version>/:
#   ha80-base-<version>.img.xz      the public image of each distro in distros/
#   ha80-alpine-<version>.img.xz    (run PUBLIC=1 scripts/build-image.sh <distro> first)
#   ha80-update-<version>.tar.xz          the bundles ha80-upgrade installs on a running
#   ha80-update-<version>-openrc.tar.xz   system, for systemd and for OpenRC: kernel,
#                                         device tree and the HA80 files (ha80-files.sh)
#   SHA256SUMS
# DISTROS="debian" limits the images to those distros.
set -euo pipefail
umask 022
HERE=$(cd "$(dirname "$0")/.." && pwd)
V=$(cat "$HERE/VERSION")
OUT=$HERE/build/release/$V
DISTROS=${DISTROS:-$(cd "$HERE/distros" && ls)}
mkdir -p "$OUT"
files=()

for distro in $DISTROS; do
  . "$HERE/distros/$distro/distro.env"
  img=$HERE/build/image/$distro/$PUBLIC_IMAGE
  [ -f "$img" ] || { echo "no $img: run PUBLIC=1 scripts/build-image.sh $distro" >&2; exit 1; }
  xz -T0 -6 -c "$img" > "$OUT/$RELEASE_NAME-$V.img.xz"
  files+=("$RELEASE_NAME-$V.img.xz")
done

# The systemd bundle is built for glibc (Debian), the OpenRC one for musl (Alpine).
for flavor in systemd:glibc openrc:musl; do
  init=${flavor%:*}
  stage=$HERE/build/update-$init
  bash "$HERE/scripts/ha80-files.sh" "$HERE" "$stage" "$init" "${flavor#*:}"
  mkdir -p "$stage/boot/dtbs"
  cp "$HERE/build/out/Image" "$stage/boot/Image"
  cp "$HERE/build/out/rk3566-avatto-ha80.dtb" "$stage/boot/dtbs/"
  if [ $init = systemd ]; then name=ha80-update-$V.tar.xz; else name=ha80-update-$V-$init.tar.xz; fi
  tar -C "$stage" --owner=0 --group=0 --numeric-owner --sort=name -cf - version kernel.release files.list boot root \
    | xz -T0 -6 > "$OUT/$name"
  files+=("$name")
done

(cd "$OUT" && sha256sum "${files[@]}" > SHA256SUMS && cat SHA256SUMS && ls -l)
