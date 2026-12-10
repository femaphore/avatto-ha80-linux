#!/bin/bash
# Runs inside an arm64 Alpine container (see build-image.sh). Builds the Alpine root
# filesystem (OpenRC, musl) and writes /out/root.ext4, /out/extlinux.conf and the partition
# UUIDs. The HA80 kernel, modules and files come from the repo, not from Alpine's packages.
set -euo pipefail
apk add --no-cache -q coreutils findutils rsync e2fsprogs util-linux-misc kmod >/dev/null
. /src/scripts/rootfs-common.sh

R=/build/rootfs; export R
KREL=$(cat /src/build/out/kernel.release)
mkdir -p "$R/etc/apk"
cp /etc/apk/repositories "$R/etc/apk/repositories"

PKGS="alpine-base alpine-conf openrc busybox-openrc busybox-suid"
PKGS="$PKGS eudev udev-init-scripts udev-init-scripts-openrc kmod dbus dbus-openrc"
PKGS="$PKGS networkmanager networkmanager-wifi networkmanager-openrc networkmanager-cli wpa_supplicant wireless-regdb iw"
PKGS="$PKGS bluez bluez-openrc nftables iptables openssh-server-pam openssh-keygen sudo shadow shadow-login linux-pam bash tzdata"
PKGS="$PKGS iproute2 iputils-ping curl ethtool usbutils pciutils htop less nano bash-completion"
PKGS="$PKGS alsa-utils libgpiod ir_keytable evtest python3 py3-numpy libdrm libstdc++"
PKGS="$PKGS e2fsprogs e2fsprogs-extra dosfstools sfdisk parted cloud-utils-growpart rsync zstd xz file procps psmisc"
# mount from util-linux: busybox mount cannot use the PARTUUID= entries in fstab.
PKGS="$PKGS lsblk findmnt mount util-linux-misc chrony chrony-openrc tailscale tailscale-openrc"
# shellcheck disable=SC2086
apk --root "$R" --initdb --keys-dir /etc/apk/keys --update-cache --no-progress add $PKGS

# Alpine keeps modules and firmware in /lib, which is not merged into /usr. The HA80 files
# (and ha80-upgrade bundles) put them under /usr/lib, so link that to the real place.
mkdir -p "$R/lib/modules" "$R/lib/firmware"
ln -sfn ../../lib/modules "$R/usr/lib/modules"
ln -sfn ../../lib/firmware "$R/usr/lib/firmware"

# --- HA80 files: modules, firmware, services (ha80-files.sh) ----------------------
ha80_overlay openrc musl

# --- System configuration ---------------------------------------------------------
ha80_identity
mkdir -p "$R/etc/NetworkManager/conf.d" "$R/etc/ssh/sshd_config.d" "$R/etc/sudoers.d"
cat > "$R/etc/NetworkManager/conf.d/ha80.conf" <<'NM'
[main]
plugins=keyfile
[device]
wifi.scan-rand-mac-address=no
NM
# Members of wheel may use sudo. The file sorts before ha80-firstboot's ha80-user, whose
# NOPASSWD rule for a key-only user must come last to win.
printf '%%wheel ALL=(ALL:ALL) ALL\n' > "$R/etc/sudoers.d/00-wheel"; chmod 440 "$R/etc/sudoers.d/00-wheel"
# Access: the login user is created on the first boot (ha80-firstboot). Root has no
# password and no keys.
grep -q '^Include' "$R/etc/ssh/sshd_config" 2>/dev/null || echo 'Include /etc/ssh/sshd_config.d/*.conf' >> "$R/etc/ssh/sshd_config"
# PAM for SSH and the console login (shadow-login), so that the default user's expired
# password must be changed at the first login, as on Debian.
printf 'PermitRootLogin prohibit-password\nUsePAM yes\n' > "$R/etc/ssh/sshd_config.d/ha80.conf"
rm -f "$R"/etc/ssh/ssh_host_*
ln -sf /usr/share/zoneinfo/UTC "$R/etc/localtime"
echo UTC > "$R/etc/timezone"

# Consoles: the serial header and the HDMI screen.
sed -i -e '/^tty[2-6]::/d' -e '/^ttyS[0-9]::/d' "$R/etc/inittab"
cat >> "$R/etc/inittab" <<'INITTAB'
ttyS2::respawn:/sbin/getty -L 1500000 ttyS2 vt100
INITTAB
echo ttyS2 >> "$R/etc/securetty"

# OpenRC: run independent services in parallel (Wi-Fi bring-up takes a while).
sed -i 's/^#\?rc_parallel=.*/rc_parallel="YES"/' "$R/etc/rc.conf"

# The group that may use the NPU (see 70-ha80-npu.rules); Alpine does not ship it.
grep -q '^render:' "$R/etc/group" || chroot "$R" addgroup -S render

# The clock starts wrong by however long the box was off, so let chronyd set it in one
# step instead of drifting towards the right time.
grep -q '^makestep' "$R/etc/chrony/chrony.conf" || echo 'makestep 1.0 3' >> "$R/etc/chrony/chrony.conf"

# Services. The board has no RTC: swclock starts the clock at the last shutdown, chronyd corrects it.
rc() { chroot "$R" rc-update add "$@" >/dev/null; }
for s in devfs dmesg cgroups udev udev-trigger; do rc $s sysinit; done
for s in root localmount modules sysctl hostname bootmisc seedrng swclock syslog; do rc $s boot; done
for s in udev-postmount dbus wpa_supplicant networkmanager bluetooth sshd chronyd tailscale local \
         ha80-firstboot ha80-wireless ha80-display ha80-failsafe ha80-npu ha80-watchdog; do rc $s default; done
for s in mount-ro killprocs savecache; do rc $s shutdown; done

# TFLite runtime for the NPU tests, built for musl by scripts/build-tflite-musl.sh (there
# are no musl wheels to download). Same place as on Debian: /opt/npu-venv.
whl=$(ls /src/build/tflite-musl/tflite_runtime-*.whl 2>/dev/null | head -n 1)
if [ -f "$R/usr/local/lib/libteflon.so" ] && [ -n "$whl" ]; then
  cp "$whl" "$R/tmp/"
  chroot "$R" python3 -m venv --system-site-packages /opt/npu-venv
  chroot "$R" /opt/npu-venv/bin/pip -q install --no-index --no-deps "/tmp/$(basename "$whl")"
  rm -f "$R/tmp/$(basename "$whl")"
fi

ha80_private

# No RTC: swclock sets the clock to the time of the last shutdown, here the image build.
mkdir -p "$R/var/lib/misc"; touch "$R/var/lib/misc/openrc-shutdowntime"
rm -rf "$R"/var/cache/apk/* "$R"/var/log/*.log

ha80_boot_config
ha80_pack ha80-root
