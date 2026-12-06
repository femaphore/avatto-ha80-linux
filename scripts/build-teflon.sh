#!/bin/bash
# Build the NPU userspace: Mesa's Teflon TFLite delegate with the rocket driver and RK3568
# support (github.com/iav/mesa, the branch that matches the rocket module in drivers/sources.txt).
# Output: build/mesa/libteflon.so (arm64). Runs natively in an arm64 container via qemu.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
MESA_BRANCH=rk3568-test-session-20260820
mkdir -p "$HERE/build/mesa"
exec podman run --rm --platform linux/arm64 --network pasta:-4 --security-opt label=disable \
  -v "$HERE/build/mesa":/work -e MESA_BRANCH="$MESA_BRANCH" docker.io/library/debian:trixie bash -euc '
  export DEBIAN_FRONTEND=noninteractive
  apt-get -qq update
  apt-get -qq install -y --no-install-recommends git ca-certificates build-essential meson ninja-build pkg-config \
    python3 python3-mako python3-yaml python3-packaging bison flex libdrm-dev zlib1g-dev libexpat1-dev libzstd-dev >/dev/null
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
