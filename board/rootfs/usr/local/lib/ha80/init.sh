# Sourced by the ha80-* scripts: the few places where they have to talk to the init
# system. Services are named without a suffix ("ha80-display"); this maps them to systemd
# units or OpenRC services. Nothing else in the ha80-* scripts depends on the init system.
if [ -d /run/systemd/system ]; then
	HA80_INIT=systemd
elif command -v rc-service >/dev/null 2>&1; then
	HA80_INIT=openrc
else
	HA80_INIT=none
fi

ha80_svc_active() {
	case $HA80_INIT in
	systemd) systemctl -q is-active "$1.service" ;;
	openrc) rc-service "$1" status >/dev/null 2>&1 ;;
	*) return 1 ;;
	esac
}
ha80_svc_restart() {
	case $HA80_INIT in
	systemd) systemctl restart "$1.service" ;;
	openrc) rc-service "$1" restart ;;
	*) return 1 ;;
	esac
}
# Start the service at every boot (a service that a new release adds).
ha80_svc_enable() {
	case $HA80_INIT in
	systemd) systemctl enable "$1.service" ;;
	openrc) rc-update add "$1" default ;;
	*) return 1 ;;
	esac
}
# After service files changed on disk.
ha80_svc_reload() {
	[ "$HA80_INIT" = systemd ] && systemctl daemon-reload
	return 0
}
ha80_reboot() {
	case $HA80_INIT in
	systemd) systemctl reboot ;;
	*) reboot ;;
	esac
}
# The log of the current boot, on stdout.
ha80_bootlog() {
	case $HA80_INIT in
	systemd) journalctl -b ;;
	*) cat /var/log/messages 2>/dev/null || dmesg ;;
	esac
}
# The names of the services in a files.list (on stdin): their init files, per init system.
ha80_listed_services() {
	case $HA80_INIT in
	systemd) sed -n 's|^etc/systemd/system/\(ha80-[^/]*\)\.service$|\1|p' ;;
	openrc) sed -n 's|^etc/init\.d/\(ha80-[^/]*\)$|\1|p' ;;
	*) cat >/dev/null ;;
	esac
}
