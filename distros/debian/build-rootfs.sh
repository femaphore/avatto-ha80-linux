#!/bin/bash
# Runs inside an arm64 Debian container (see build-image.sh). Builds the Debian root
# filesystem and writes /out/root.ext4, /out/extlinux.conf and the partition UUIDs.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update
apt-get -qq install -y --no-install-recommends mmdebstrap e2fsprogs uuid-runtime curl ca-certificates kmod rsync >/dev/null
. /src/scripts/rootfs-common.sh

R=/build/rootfs; export R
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

# --- HA80 files: modules, firmware, NPU userland, services (ha80-files.sh) -------
ha80_overlay systemd glibc
chroot "$R" systemctl enable ha80-wireless ha80-npu ha80-display ha80-firstboot ha80-failsafe >/dev/null 2>&1

# --- System configuration ------------------------------------------------------
ha80_identity
mkdir -p "$R/var/log/journal"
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
ha80_private

# No RTC on this board: start the clock at the image build time until NTP answers.
touch "$R/usr/lib/clock-epoch"
chroot "$R" apt-get clean
rm -rf "$R"/var/lib/apt/lists/* "$R"/var/log/*.log "$R/etc/machine-id"
: > "$R/etc/machine-id"

# --- Boot config and filesystem image -----------------------------------------------
ha80_boot_config
ha80_pack
