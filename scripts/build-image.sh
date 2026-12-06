#!/bin/bash
# Assemble the HA80 disk image from the kernel (build-kernel.sh), the out-of-tree
# modules (build-modules.sh) and a Debian trixie root filesystem.
# Output: build/image/ha80-debian.img  (GPT: p1 FAT boot, p2 ext4 root; no loader).
#
# PUBLIC=1 builds the image to publish, build/image/ha80-base.img: nothing from private/
# goes in. Otherwise private/rootfs is copied over the root filesystem and
# private/ha80-setup.txt onto the boot partition, where the first boot applies it.
# The loader is not part of the image: sectors 64..32767 are left alone, so the image can
# be written to the eMMC (keeping the stock loader there) or to an SD card.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=$HERE/build/image
BOOT_MB=256
ROOT_MB=${ROOT_MB:-2400}
if [ "${PUBLIC:-0}" = 1 ]; then USE_PRIVATE=0; IMG=ha80-base.img; else USE_PRIVATE=1; IMG=ha80-debian.img; fi
mkdir -p "$OUT"

podman run --rm --privileged --platform linux/arm64 --network pasta:-4 \
  -v "$HERE":/src:Z,ro -v "$OUT":/out:Z -e ROOT_MB="$ROOT_MB" -e USE_PRIVATE=$USE_PRIVATE \
  docker.io/library/debian:trixie bash /src/scripts/build-rootfs.sh

cd "$OUT"
# Boot partition (FAT): kernel, device tree, extlinux config.
rm -f boot.img; truncate -s ${BOOT_MB}M boot.img
mkfs.vfat -n HA80BOOT boot.img >/dev/null
mmd -i boot.img ::extlinux ::dtbs
mcopy -i boot.img "$HERE/build/out/Image" ::Image
mcopy -i boot.img "$HERE/build/out/rk3566-avatto-ha80.dtb" ::dtbs/rk3566-avatto-ha80.dtb
mcopy -i boot.img extlinux.conf ::extlinux/extlinux.conf
mcopy -i boot.img "$HERE/boot/ha80-setup.txt.example" ::ha80-setup.txt.example
if [ $USE_PRIVATE = 1 ] && [ -f "$HERE/private/ha80-setup.txt" ]; then
  mcopy -i boot.img "$HERE/private/ha80-setup.txt" ::ha80-setup.txt
fi

# Disk image: 16 MiB reserved for the loader, then boot and root.
rm -f $IMG; truncate -s $((16 + BOOT_MB + ROOT_MB + 1))M $IMG
sfdisk -q $IMG <<PART
label: gpt
first-lba: 32768
start=32768, size=$((BOOT_MB * 2048)), type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name="ha80-boot", attrs="LegacyBIOSBootable", uuid=$(cat boot.partuuid)
start=$((32768 + BOOT_MB * 2048)), size=$((ROOT_MB * 2048)), type=B921B045-1DF0-41C3-AF44-4C6F280D3FAE, name="ha80-root", uuid=$(cat root.partuuid)
PART
dd if=boot.img of=$IMG bs=1M seek=16 conv=notrunc status=none
dd if=root.ext4 of=$IMG bs=1M seek=$((16 + BOOT_MB)) conv=notrunc status=none
sfdisk -d $IMG | tail -2
sha256sum $IMG | cut -c1-64 > $IMG.sha256
ls -lh $IMG; cat $IMG.sha256
