#!/bin/bash
# Runs inside an arm64 Debian container (see build-image.sh). Builds the Debian root
# filesystem and writes /out/root.ext4, /out/extlinux.conf and the partition UUIDs.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update
apt-get -qq install -y --no-install-recommends mmdebstrap e2fsprogs uuid-runtime curl ca-certificates kmod >/dev/null

R=/build/rootfs
KREL=$(cat /src/build/out/kernel.release)
mkdir -p /build
PKGS=systemd-sysv,udev,kmod,dbus,dbus-user-session,libpam-systemd,systemd-timesyncd,systemd-resolved
PKGS+=,network-manager,wpasupplicant,wireless-regdb,iw,rfkill,bluez,nftables,iptables
PKGS+=,openssh-server,sudo,ca-certificates,locales,tzdata
PKGS+=,iproute2,iputils-ping,curl,ethtool,usbutils,pciutils,htop,less,vim-tiny,nano,bash-completion
PKGS+=,alsa-utils,gpiod,ir-keytable,evtest,python3,python3-numpy,python3-venv,libdrm2
PKGS+=,e2fsprogs,dosfstools,fdisk,cloud-guest-utils,parted,rsync,zstd,xz-utils,file,procps,psmisc
mmdebstrap --architectures=arm64 --variant=important --components=main,non-free-firmware \
  --include="$PKGS" trixie "$R" http://deb.debian.org/debian

# --- Kernel modules, firmware -------------------------------------------------
mkdir -p "$R/usr/lib/modules"
cp -a /src/build/out/modules/lib/modules/"$KREL" "$R/usr/lib/modules/"
rm -f "$R/usr/lib/modules/$KREL"/{build,source}
chown -R 0:0 "$R/usr/lib/modules/$KREL"
depmod -b "$R/usr" "$KREL" 2>/dev/null || chroot "$R" depmod "$KREL"

# Seekwave firmware from the driver repo. (The newer build in the stock image, 20251115,
# does not start with this driver: wlan0 never appears.)
FW="$R/usr/lib/firmware"
mkdir -p "$FW"
install -m 644 /src/build/drivers/swt6621s/firmware/*.bin /src/build/drivers/swt6621s/firmware/*.nvbin "$FW/"

# NPU userland: Mesa's Teflon TFLite delegate (build-teflon.sh) and the driver repo's tests.
# Run them with TEFLON_PATH=/usr/local/lib/libteflon.so /opt/npu-venv/bin/python tests/mob.py.
if [ -f /src/build/mesa/libteflon.so ]; then
  install -D -m 644 /src/build/mesa/libteflon.so "$R/usr/local/lib/libteflon.so"
  mkdir -p "$R/usr/local/share/ha80-npu"
  cp -a /src/build/drivers/rocket/tests /src/build/drivers/rocket/models "$R/usr/local/share/ha80-npu/"
  rm -rf "$R/usr/local/share/ha80-npu/tests/__pycache__"
  chown -R 0:0 "$R/usr/local/share/ha80-npu"
fi

# --- Repo overlay --------------------------------------------------------------
cp -a /src/rootfs/. "$R/"
chown -R 0:0 "$R/etc/modprobe.d" "$R/etc/systemd" "$R/usr/local/sbin"
echo tm16xx_spi > "$R/etc/modules-load.d/ha80.conf"   # no module alias for "wxicore,aip1628"
chroot "$R" systemctl enable ha80-wireless ha80-npu ha80-display ha80-firstboot ha80-failsafe >/dev/null 2>&1

# --- System configuration ------------------------------------------------------
echo ha80 > "$R/etc/hostname"
printf '127.0.0.1 localhost\n127.0.1.1 ha80\n::1 localhost ip6-localhost ip6-loopback\n' > "$R/etc/hosts"
PARTUUID=$(uuidgen); echo "$PARTUUID" > /out/root.partuuid
BOOTUUID=$(uuidgen); echo "$BOOTUUID" > /out/boot.partuuid
cat > "$R/etc/fstab" <<FSTAB
PARTUUID=$PARTUUID  /      ext4  defaults,noatime,errors=remount-ro  0 1
PARTUUID=$BOOTUUID  /boot  vfat  defaults,noatime,nofail,umask=0077  0 2
tmpfs  /tmp  tmpfs  defaults,nosuid,nodev  0 0
FSTAB
mkdir -p "$R/boot" "$R/var/log/journal" "$R/var/lib/ha80"
echo 'en_US.UTF-8 UTF-8' > "$R/etc/locale.gen"; chroot "$R" locale-gen >/dev/null
echo 'LANG=en_US.UTF-8' > "$R/etc/default/locale"
ln -sf /usr/share/zoneinfo/UTC "$R/etc/localtime"

cat > "$R/etc/NetworkManager/conf.d/ha80.conf" <<'NM'
[main]
plugins=keyfile
[device]
wifi.scan-rand-mac-address=no
NM
chroot "$R" systemctl enable NetworkManager systemd-resolved systemd-timesyncd ssh bluetooth >/dev/null 2>&1
ln -sf ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"

# Tailscale from its own apt repository (not joined to a tailnet by the build).
curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.noarmor.gpg -o "$R/usr/share/keyrings/tailscale-archive-keyring.gpg"
echo 'deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] https://pkgs.tailscale.com/stable/debian trixie main' \
  > "$R/etc/apt/sources.list.d/tailscale.list"
cp /etc/resolv.conf /build/resolv.conf
rm -f "$R/etc/resolv.conf"; cp /build/resolv.conf "$R/etc/resolv.conf"
chroot "$R" apt-get -qq update
chroot "$R" apt-get -qq install -y --no-install-recommends tailscale >/dev/null
# TFLite runtime for the NPU tests (not packaged in Debian).
if [ -f "$R/usr/local/lib/libteflon.so" ]; then
  chroot "$R" python3 -m venv --system-site-packages /opt/npu-venv
  chroot "$R" /opt/npu-venv/bin/pip -q install --no-cache-dir ai-edge-litert
fi
rm -f "$R/etc/resolv.conf"; ln -sf ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"

# Access: the login user is created on the first boot (ha80-firstboot), from
# /boot/ha80-setup.txt or with a default password that must be changed. Root has no
# password and no keys.
printf 'PermitRootLogin prohibit-password\n' > "$R/etc/ssh/sshd_config.d/ha80.conf"
rm -f "$R"/etc/ssh/ssh_host_*

# Personal overlay (private/rootfs, not in the repo), left out of public builds.
if [ "${USE_PRIVATE:-0}" = 1 ] && [ -d /src/private/rootfs ]; then
  cp -a --no-preserve=ownership /src/private/rootfs/. "$R/"
fi

# No RTC on this board: start the clock at the image build time until NTP answers.
touch "$R/usr/lib/clock-epoch"
chroot "$R" apt-get clean
rm -rf "$R"/var/lib/apt/lists/* "$R"/var/log/*.log "$R/etc/machine-id"
: > "$R/etc/machine-id"

# --- Boot config -----------------------------------------------------------------
cat > /out/extlinux.conf <<EXT
default ha80
timeout 10
label ha80
  kernel /Image
  fdt /dtbs/rk3566-avatto-ha80.dtb
  append root=PARTUUID=$PARTUUID rw rootwait fsck.repair=yes console=ttyS2,1500000 console=tty1 loglevel=4 cma=256M
EXT

# --- Filesystem image --------------------------------------------------------------
rm -f /out/root.ext4
mke2fs -q -t ext4 -L ha80-root -d "$R" -E root_owner=0:0 /out/root.ext4 "${ROOT_MB}M"
e2fsck -fn /out/root.ext4 | tail -1
du -sh "$R" | cut -f1
