#!/bin/bash
# Boot a built image in QEMU with the HA80 kernel and check what does not need the board:
# the init system comes up, the first boot creates the user (from a setup file, and the
# default user with a password that must be changed), SSH and the network work, the root
# filesystem grows, and ha80-upgrade installs a bundle. The HA80 hardware (Wi-Fi, display,
# NPU, watchdog) is absent in QEMU, so those services are expected to fail there.
#   scripts/test-boot-qemu.sh [DISTRO]     the public image, build/image/<distro>/
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
DISTRO=${1:-debian}
. "$HERE/distros/$DISTRO/distro.env"
IMG=$HERE/build/image/$DISTRO/$PUBLIC_IMAGE
[ -f "$IMG" ] || { echo "no $IMG: run PUBLIC=1 scripts/build-image.sh $DISTRO" >&2; exit 1; }
W=$HERE/build/qemu/$DISTRO
rm -rf "$W"; mkdir -p "$W"

# A bundle one version ahead with a changed kernel file, for the ha80-upgrade check.
bash "$HERE/scripts/ha80-files.sh" "$HERE" "$W/stage" "$INIT" "$LIBC" >/dev/null
mkdir -p "$W/stage/boot/dtbs"
{ cat "$HERE/build/out/Image"; echo test; } > "$W/stage/boot/Image"
cp "$HERE/build/out/rk3566-avatto-ha80.dtb" "$W/stage/boot/dtbs/"
echo 99.0-test > "$W/stage/version"; echo 99.0-test > "$W/stage/root/etc/ha80-release"
tar -C "$W/stage" --owner=0 --group=0 --numeric-owner -cJf "$W/bundle.tar.xz" version kernel.release files.list boot root
rm -rf "$W/stage"

cp "$HERE/build/out/Image" "$W/Image"
ssh-keygen -q -t ed25519 -N '' -f "$W/key"
for run in setup default; do
  cp --reflink=auto "$IMG" "$W/$run.img"
  truncate -s +512M "$W/$run.img"   # room for the root filesystem to grow into
done
printf 'user=tester\nssh_key=%s\nhostname=qemubox\ntimezone=Europe/Berlin\n' "$(cat "$W/key.pub")" > "$W/ha80-setup.txt"
mcopy -i "$W/setup.img@@16M" "$W/ha80-setup.txt" ::ha80-setup.txt
APPEND=$(sed -n 's/^ *append *//p' "$HERE/build/image/$DISTRO/extlinux.conf" | sed 's/console=ttyS2,1500000 console=tty1/console=tty1 console=ttyAMA0/')   # boot log to QEMU's serial port

# QEMU runs in the kernel build container (scripts/Containerfile), native to the build host.
podman run --rm -i --network pasta:-4 -v "$W":/w:Z \
  -e APPEND="$APPEND" -e INIT="$INIT" -e ROOT_MB="$ROOT_MB" ha80-kbuild sh -eu -s <<'GUEST'
fail=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fail=1; }
SSH="ssh -q -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5"
boot() {  # image
	qemu-system-aarch64 -M virt -cpu cortex-a55 -smp 2 -m 1024 -display none -serial file:/w/$1.console \
		-kernel /w/Image -append "$APPEND" -drive file=/w/$1.img,format=raw,if=virtio \
		-netdev user,id=n,hostfwd=tcp:127.0.0.1:2222-:22 -device virtio-net-pci,netdev=n,romfile= &
	QPID=$!
}
wait_ssh() {  # ssh arguments that must succeed
	i=0
	while [ $i -lt 40 ]; do
		"$@" true 2>/dev/null && return 0
		kill -0 $QPID 2>/dev/null || return 1
		sleep 5; i=$((i + 1))
	done
	return 1
}
active() {
	case $INIT in
	systemd) $T sudo systemctl -q is-active "$1" ;;
	openrc) $T sudo rc-service "$1" status >/dev/null 2>&1 ;;
	esac
}

# --- Run 1: a setup file with a user and an SSH key ---------------------------------
boot setup
T="$SSH -i /w/key tester@127.0.0.1"
if wait_ssh $T; then ok "boots, SSH with the key from ha80-setup.txt"; else
	bad "no SSH login within the time limit"; tail -40 /w/setup.console; ${T#ssh -q} -v true 2>&1 | tail -15; kill $QPID; exit 1; fi
$T sudo -n true && ok "sudo without a password for the key-only user" || bad "sudo"
$T 'sudo test -e /var/lib/ha80/firstboot.done && ! sudo test -e /boot/ha80-setup.txt' && ok "first boot done, setup file deleted" || bad "first boot state"
[ "$($T hostname)" = qemubox ] && ok "hostname from the setup file" || bad "hostname"
$T 'sudo test -f /boot/Image && sudo test -f /boot/extlinux/extlinux.conf' && ok "/boot mounted" || bad "/boot not mounted"
size=$($T df -Pm / | awk 'NR == 2 { print $2 }')
[ "$size" -gt $((ROOT_MB + 300)) ] 2>/dev/null && ok "root filesystem grew to $size MiB" || bad "root filesystem is $size MiB, did not grow"
$T 'ip -4 route show default | grep -q .' && ok "network up (NetworkManager, DHCP)" || bad "no default route"
case $INIT in systemd) sshd=ssh nm=NetworkManager ;; openrc) sshd=sshd nm=networkmanager ;; esac
for s in $sshd $nm dbus; do active $s && ok "service $s running" || bad "service $s not running"; done
$T 'test -r /usr/local/lib/ha80/init.sh && . /usr/local/lib/ha80/init.sh && [ "$HA80_INIT" = '$INIT' ]' && ok "init helper detects $INIT" || bad "init helper"
$T 'cat /etc/modules-load.d/ha80.conf | grep -qx tm16xx_spi && lsmod | grep -q "^tm16xx_spi"' && ok "tm16xx_spi loaded from modules-load.d" || bad "tm16xx_spi not loaded"
$T 'sudo modinfo swt6621s_wifi >/dev/null 2>&1' && ok "out-of-tree modules found by modinfo" || bad "modinfo swt6621s_wifi"
$T '/opt/npu-venv/bin/python -c "
try:
    import tflite_runtime.interpreter as t
except ImportError:
    from ai_edge_litert import interpreter as t
i = t.Interpreter(model_path=\"/usr/local/share/ha80-npu/models/layer-c28.tflite\"); i.allocate_tensors(); i.invoke()
" 2>/dev/null && test -f /usr/local/lib/libteflon.so' && ok "NPU userland: TFLite runs a model on the CPU, Teflon library present" || bad "NPU userland (TFLite runtime or libteflon.so)"

# ha80-upgrade with a local bundle: new version, changed kernel.
scp -q -P 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i /w/key /w/bundle.tar.xz tester@127.0.0.1:/tmp/
if $T sudo ha80-upgrade --yes /tmp/bundle.tar.xz > /w/upgrade.log 2>&1; then ok "ha80-upgrade installs a bundle"; else bad "ha80-upgrade failed"; cat /w/upgrade.log; fi
[ "$($T cat /etc/ha80-release)" = 99.0-test ] && ok "release file updated" || bad "release file"
$T 'sudo test -f /boot/Image.prev && sudo grep -q "^label ha80-previous" /boot/extlinux/extlinux.conf && [ "$(sudo grep -c "^label" /boot/extlinux/extlinux.conf)" = 2 ]' &&
	ok "previous kernel kept with its boot entry" || { bad "previous kernel entry"; $T sudo cat /boot/extlinux/extlinux.conf; }
$T 'sudo ha80-upgrade --check' >/dev/null 2>&1 && ok "ha80-upgrade --check reaches GitHub" || echo "note ha80-upgrade --check could not reach GitHub from QEMU"
$T 'sudo ha80-panel status' > /w/panel.log 2>&1 || true
grep -q "no display" /w/panel.log && ok "ha80-panel runs (reports no display in QEMU)" || { bad "ha80-panel"; cat /w/panel.log; }
$T 'sudo poweroff' || true
i=0; while kill -0 $QPID 2>/dev/null && [ $i -lt 60 ]; do sleep 2; i=$((i + 1)); done
kill -0 $QPID 2>/dev/null && { bad "did not power off"; kill $QPID; } || ok "powers off cleanly"

# --- Run 2: no setup file: default user, password must be changed -------------------
boot default
# Plain password authentication: sshpass cannot answer PAM's keyboard-interactive prompts.
P="sshpass -p ha80 ssh -tt -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5"
P="$P -o PubkeyAuthentication=no -o PreferredAuthentications=password ha80@127.0.0.1"
i=0; out=
while [ $i -lt 40 ]; do
	out=$(timeout 30 $P id 2>&1 < /dev/null) || true   # the password prompt waits for input
	echo "$out" | grep -qi "refused\|timed out\|reset by\|closed by remote" || break
	kill -0 $QPID 2>/dev/null || break
	sleep 5; i=$((i + 1))
done
if echo "$out" | grep -q "uid="; then bad "default user logs in without changing the password"
elif echo "$out" | grep -qi "expired\|change your password\|password change\|new password"; then ok "default user ha80 must change the password at first login"
else bad "default user: unexpected answer"; echo "$out" | tail -5; fi
kill $QPID 2>/dev/null || true; wait 2>/dev/null || true
[ $fail = 0 ] && echo "ALL OK" || { echo "SOME FAILED (consoles: build/qemu/*/*.console)"; exit 1; }
GUEST
