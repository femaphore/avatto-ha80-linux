#!/bin/bash
# ha80-files.sh SRC OUT [INIT [LIBC]]: collect the files that are specific to the HA80
# (everything in the image that does not come from the distro's packages) into OUT. INIT is
# the init system the services are written for and LIBC the C library the NPU library is
# built against: systemd and glibc (default, Debian), or openrc and musl (Alpine).
#
#   OUT/root/         tree to copy over the root filesystem
#   OUT/files.list    the files in that tree, one per line
#   OUT/version       image version (VERSION)
#   OUT/kernel.release
# build-rootfs.sh copies the tree into a new image; build-release.sh packs it, with the
# kernel and device tree, into the bundle that ha80-upgrade installs on a running system.
set -euo pipefail
umask 022
SRC=$1 OUT=$2 INIT=${3:-systemd} LIBC=${4:-glibc}
case $INIT in systemd | openrc) ;; *) echo "ha80-files.sh: INIT must be systemd or openrc" >&2; exit 2 ;; esac
case $LIBC in glibc) MESA=$SRC/build/mesa ;; musl) MESA=$SRC/build/mesa-musl ;; *) echo "ha80-files.sh: LIBC must be glibc or musl" >&2; exit 2 ;; esac
R=$OUT/root
KREL=$(cat "$SRC/build/out/kernel.release")
rm -rf "$OUT"; mkdir -p "$R"

# Kernel modules, including the out-of-tree drivers (build-modules.sh).
mkdir -p "$R/usr/lib/modules"
cp -a "$SRC/build/out/modules/lib/modules/$KREL" "$R/usr/lib/modules/"
rm -f "$R/usr/lib/modules/$KREL"/{build,source}

# Seekwave firmware from the driver repo. (The newer build in the stock image, 20251115,
# does not start with this driver: wlan0 never appears.)
mkdir -p "$R/usr/lib/firmware"
install -m 644 "$SRC"/build/drivers/swt6621s/firmware/*.bin "$SRC"/build/drivers/swt6621s/firmware/*.nvbin \
  "$R/usr/lib/firmware/"

# NPU userland: Mesa's Teflon TFLite delegate (build-teflon.sh) and the driver repo's tests.
if [ -f "$MESA/libteflon.so" ]; then
  install -D -m 644 "$MESA/libteflon.so" "$R/usr/local/lib/libteflon.so"
  mkdir -p "$R/usr/local/share/ha80-npu"
  cp -a "$SRC/build/drivers/rocket/tests" "$SRC/build/drivers/rocket/models" "$R/usr/local/share/ha80-npu/"
  rm -rf "$R/usr/local/share/ha80-npu/tests/__pycache__"
fi

# Scripts and configuration of the board, then the services for this init system.
cp -a "$SRC/board/rootfs/." "$R/"
cp -a "$SRC/init/$INIT/." "$R/"

install -m 644 "$SRC/VERSION" "$R/etc/ha80-release"
cp "$SRC/VERSION" "$OUT/version"
echo "$KREL" > "$OUT/kernel.release"
(cd "$R" && find . \( -type f -o -type l \) | sed 's|^\./||' | LC_ALL=C sort) > "$OUT/files.list"
