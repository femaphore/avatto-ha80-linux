#!/bin/bash
# Build the HA80 kernel, device tree and in-tree modules. Run on the build host.
# Output: build/out/{Image,rk3566-avatto-ha80.dtb,modules/,kernel.release}
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
KVER=$(cat "$HERE/configs/kernel-version")
exec podman run --rm --network pasta:-4 -v "$HERE":/src:Z -w /src/build/linux-$KVER ha80-kbuild bash -euc '
  cp /src/dts/rk3566-avatto-ha80.dts arch/arm64/boot/dts/rockchip/
  grep -q rk3566-avatto-ha80 arch/arm64/boot/dts/rockchip/Makefile ||
    echo "dtb-\$(CONFIG_ARCH_ROCKCHIP) += rk3566-avatto-ha80.dtb" >> arch/arm64/boot/dts/rockchip/Makefile
  make -s defconfig
  ./scripts/kconfig/merge_config.sh -m .config /src/configs/ha80.fragment >/dev/null
  make -s olddefconfig
  make -s -j$(nproc) Image modules dtbs DTC_FLAGS=-@
  rm -rf /src/build/out/modules; mkdir -p /src/build/out
  make -s modules_install INSTALL_MOD_PATH=/src/build/out/modules INSTALL_MOD_STRIP=1
  cp arch/arm64/boot/Image arch/arm64/boot/dts/rockchip/rk3566-avatto-ha80.dtb /src/build/out/
  make -s kernelrelease > /src/build/out/kernel.release
  cp .config /src/build/out/kernel.config
  cat /src/build/out/kernel.release
'
