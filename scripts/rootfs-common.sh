# Sourced by distros/*/build-rootfs.sh, inside the arm64 build container. The steps that do
# not depend on the distro. Needs in the environment: R (root filesystem directory),
# KREL (kernel release), USE_PRIVATE, ROOT_MB, and rsync, depmod, mke2fs.

# ha80_overlay INIT LIBC: the HA80 files (ha80-files.sh) onto the root filesystem, modules indexed.
# The files use /usr/lib/modules and /usr/lib/firmware; rsync -K follows the links a distro
# without a merged /usr has there.
ha80_overlay() {
  bash /src/scripts/ha80-files.sh /src /build/ha80 "$1" "$2"
  rsync -rlptD -K /build/ha80/root/ "$R/"
  install -D -m 644 /build/ha80/files.list "$R/var/lib/ha80/files.list"
  depmod -b "$R/usr" "$KREL" 2>/dev/null || chroot "$R" depmod "$KREL"
}

# ha80_identity: host name, hosts file, partition UUIDs and fstab.
ha80_identity() {
  echo ha80 > "$R/etc/hostname"
  printf '127.0.0.1 localhost\n127.0.1.1 ha80\n::1 localhost ip6-localhost ip6-loopback\n' > "$R/etc/hosts"
  PARTUUID=$(cat /proc/sys/kernel/random/uuid); echo "$PARTUUID" > /out/root.partuuid
  BOOTUUID=$(cat /proc/sys/kernel/random/uuid); echo "$BOOTUUID" > /out/boot.partuuid
  cat > "$R/etc/fstab" <<FSTAB
PARTUUID=$PARTUUID  /      ext4  defaults,noatime,errors=remount-ro  0 1
PARTUUID=$BOOTUUID  /boot  vfat  defaults,noatime,nofail,umask=0077  0 2
tmpfs  /tmp  tmpfs  defaults,nosuid,nodev  0 0
FSTAB
  mkdir -p "$R/boot" "$R/var/lib/ha80"
}

# ha80_private: the personal overlay (private/rootfs, not in the repo), left out of public builds.
ha80_private() {
  if [ "${USE_PRIVATE:-0}" = 1 ] && [ -d /src/private/rootfs ]; then
    rsync -rlptD -K /src/private/rootfs/ "$R/"
  fi
}

# ha80_boot_config: the extlinux entry that the stock loader reads.
ha80_boot_config() {
  cat > /out/extlinux.conf <<EXT
default ha80
timeout 10
label ha80
  kernel /Image
  fdt /dtbs/rk3566-avatto-ha80.dtb
  append root=PARTUUID=$PARTUUID rw rootwait fsck.repair=yes console=ttyS2,1500000 console=tty1 loglevel=4 cma=256M
EXT
}

# ha80_pack LABEL: the ext4 image of the root filesystem.
ha80_pack() {
  rm -f /out/root.ext4
  mke2fs -q -t ext4 -L "${1:-ha80-root}" -d "$R" -E root_owner=0:0 /out/root.ext4 "${ROOT_MB}M"
  e2fsck -fn /out/root.ext4 | tail -1
  du -sh "$R" | cut -f1
}
