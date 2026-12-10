#!/bin/bash
# Build the NPU userspace: Mesa's Teflon TFLite delegate with the rocket driver and RK3568
# support (github.com/iav/mesa, the branch that matches the rocket module in drivers/sources.txt).
#   scripts/build-teflon.sh [glibc|musl]     default: glibc
# Output: build/mesa/libteflon.so (glibc, built in Debian) or build/mesa-musl/libteflon.so
# (musl, built in Alpine). Runs natively in an arm64 container via qemu.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
MESA_BRANCH=rk3568-test-session-20260820
LIBC=${1:-glibc}
case $LIBC in
glibc)
  OUT=$HERE/build/mesa IMAGE=docker.io/library/debian:trixie
  DEPS='export DEBIAN_FRONTEND=noninteractive
    apt-get -qq update
    apt-get -qq install -y --no-install-recommends git ca-certificates build-essential meson ninja-build pkg-config \
      python3 python3-mako python3-yaml python3-packaging bison flex libdrm-dev zlib1g-dev libexpat1-dev libzstd-dev >/dev/null' ;;
musl)
  OUT=$HERE/build/mesa-musl IMAGE=docker.io/library/alpine:3.22
  DEPS='apk add --no-cache -q git build-base meson ninja-build pkgconf python3 py3-mako py3-yaml py3-packaging \
      bison flex libdrm-dev zlib-dev expat-dev zstd-dev linux-headers >/dev/null' ;;
*) echo "usage: build-teflon.sh [glibc|musl]" >&2; exit 2 ;;
esac
mkdir -p "$OUT"
exec podman run --rm --platform linux/arm64 --network pasta:-4 --security-opt label=disable \
  -v "$OUT":/work -e MESA_BRANCH="$MESA_BRANCH" "$IMAGE" sh -euc "$DEPS"'
  cd /work
  [ -d mesa/.git ] || git clone -q --depth 1 -b "$MESA_BRANCH" https://github.com/iav/mesa mesa
  git -C mesa rev-parse HEAD > mesa.commit
  cd mesa
  [ -d build ] || meson setup build --buildtype=release -Dgallium-drivers=rocket -Dvulkan-drivers= -Dteflon=true \
    -Dplatforms= -Dglx=disabled -Degl=disabled -Dgbm=disabled -Dopengl=false -Dgles1=disabled -Dgles2=disabled \
    -Dllvm=disabled -Dvideo-codecs=
  ninja -C build src/gallium/targets/teflon/libteflon.so
  cp build/src/gallium/targets/teflon/libteflon.so /work/libteflon.so
  ls -la /work/libteflon.so
'
