# avatto-ha80-linux

This repository builds Linux images for the Avatto HA80, a Rockchip RK3566 box sold
with Home Assistant OS. The board is marked `RK3566-4D64-347-V1.0` and has 4 GB of RAM
and a 32 GB eMMC.

The board support is independent of the distro: a mainline Linux 7.3 kernel with its own
device tree, the out-of-tree drivers, the vendor Wi-Fi firmware and the `ha80-*` tools.
Two distros are built on it:

| Distro | Init | Image | State |
| --- | --- | --- | --- |
| Debian 13 (trixie) | systemd | `ha80-base-<version>.img.xz` | used on the box since 7.3.7 |
| Alpine 3.22 | OpenRC | `ha80-alpine-<version>.img.xz` | boots on the box from an SD card: Ethernet, the display and NPU inference work, the Wi-Fi and Bluetooth drivers load and Wi-Fi scans; joining a Wi-Fi network, Bluetooth pairing and a watchdog reset are untested |

It does not replace the box's bootloader. The stock U-Boot on the eMMC starts the
system from an SD card or from the eMMC. Everything below applies to both images unless
it says otherwise. The NPU userland is in both: Mesa Teflon is built once per C library,
and the TFLite runtime is Google's `ai-edge-litert` wheel on Debian and a `tflite_runtime`
wheel built from source for musl on Alpine, where no wheel is published.

## What works

| Part | State |
| --- | --- |
| HDMI video (1080p console) | works |
| Wi-Fi (Seekwave SWT6621S) | works |
| Bluetooth | the controller comes up; pairing is untested |
| USB ports | work as hosts; nothing tested at USB 3 speed |
| Front display (clock, power, LAN, Wi-Fi icons) | works |
| NPU | works with the open `rocket` driver and Mesa Teflon |
| GPU (Panfrost) | the driver loads; no desktop tested |
| HDMI and optical audio | the sound cards appear; playback is untested |
| Ethernet | works |
| IR receiver | registers as `rc0`; untested with a remote |
| Hardware watchdog | works |

Wi-Fi, Bluetooth, the front display and the NPU use out-of-tree drivers.
[`drivers/sources.txt`](drivers/sources.txt) pins their versions. The Wi-Fi and
Bluetooth firmware is the vendor's binary from the driver repository.

## Install on an SD card

1. Write the image to an SD card:
   ```
   xz -dc ha80-base-7.3.7-5.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
   ```
2. To set a user, SSH key or Wi-Fi network before the first boot, copy
   `ha80-setup.txt.example` to `ha80-setup.txt` on the card's first partition
   (`HA80BOOT`) and fill it in. See [First boot](#first-boot). This step is optional.
3. Put the card in the box and power it on. The stock bootloader starts from the SD
   card when one is present. The first boot takes about a minute. The front display
   shows the time once the system is up.

Without the card, the box boots whatever is on its eMMC.

## First boot

Without a setup file the image creates the user `ha80` with the password `ha80` and
makes you change it at the first login. SSH is on. The image has no Wi-Fi network
configured, so use Ethernet, an HDMI screen and keyboard, or a setup file.

The first boot reads `ha80-setup.txt` on the boot partition once and then deletes it.
Every line is optional:

```
user=me
password=...            # plain text, or a hash from mkpasswd
ssh_key=ssh-ed25519 ... # repeat for more keys
hostname=ha80
timezone=Europe/Berlin
wifi_ssid=...
wifi_password=...
ethernet_mac=aa:bb:cc:dd:ee:ff
```

With an `ssh_key`, SSH accepts keys only. With a key and no password, `sudo` does not
ask for one. The root account has no password.

## Install on the eMMC

Boot the box from the SD card, log in and run:

```
sudo ha80-install-emmc
```

The script asks for confirmation, then erases the eMMC, creates a boot and a root
partition and copies the running system onto them, including users and settings. It
leaves the stock bootloader in front of the first partition in place and compares its
checksum before and after.

The install replaces the stock Home Assistant OS. Back up the eMMC first if you may
want that system back. Afterwards power off, remove the card and power on.

Do not write the image file to the eMMC as a whole, because that overwrites the
bootloader.

## Upgrade

```
sudo ha80-upgrade
```

The command downloads the latest release's upgrade bundle from GitHub, checks it
against the release's `SHA256SUMS` and installs it. `ha80-upgrade --check` only shows
the installed and the latest version. Reboot afterwards.

The bundle holds the parts of the image that do not come from the distro's packages:
the kernel, device tree, modules, Wi-Fi firmware, the NPU library and the
`ha80-*` scripts and services. Users, settings and the distro's packages stay as they
are. Upgrade those with `apt` or `apk`. There are two bundles, one for systemd and glibc
(Debian) and one for OpenRC and musl (Alpine), and the command picks the one that matches
the running system.

When the kernel or device tree changes, the command keeps the previous pair on the
boot partition and adds a boot menu entry `ha80-previous` for it. The bootloader does
not fall back to that entry by itself if the new kernel hangs. Recover by booting
from an SD card.

Images before 7.3.7-3 do not have the command. Get it once with:

```
curl -fsSL https://raw.githubusercontent.com/femaphore/avatto-ha80-linux/master/board/rootfs/usr/local/sbin/ha80-upgrade | sudo sh -s -- --yes
```

## Front display

The display shows the time, a blinking colon, and LAN and Wi-Fi icons. The LAN icon
follows the link. The Wi-Fi icon shows its inner arc when connected and its outer arc
as well when the signal is -65 dBm or stronger. `ha80-panel` sets the display by hand:

```
sudo ha80-panel text "HELLO"          # more than four characters scroll
sudo ha80-panel icon power blink 200  # power, lan, wifi, colon: on, off, blink, auto
sudo ha80-panel icon wifi low         # inner arc only
sudo ha80-panel brightness 3          # 0 to 8
sudo ha80-panel auto                  # back to the clock and automatic icons
ha80-panel status
```

`text` and `clear` replace the clock until `ha80-panel auto` or a reboot.

## NPU

The NPU driver loads about 30 seconds after boot and appears as `/dev/accel/accel0`.
The image includes a TFLite runtime and the driver's tests:

```
cd /usr/local/share/ha80-npu
TEFLON_PATH=/usr/local/lib/libteflon.so /opt/npu-venv/bin/python tests/suite.py models/layer-c28.tflite
```

MobileNet v1 (224, quantised) runs in about 5 ms on the NPU and 112 ms on the CPU.

That timing is from the Debian image. On Alpine the same command uses the musl builds of
Teflon and TFLite (2.19, with XNNPACK's KleidiAI backend left out); the test above passes
on the box, but it has not been timed there.

## Build

The build host needs `podman`, `qemu-user-static` with binfmt for arm64, `mtools`,
`sfdisk` and `zstd`.

```
podman build -t ha80-kbuild scripts/                     # kernel build and QEMU test container
mkdir -p build && tar -C build -xf linux-7.3.7.tar.xz   # from kernel.org
scripts/build-kernel.sh
scripts/fetch-drivers.sh
scripts/build-modules.sh
scripts/build-teflon.sh glibc                            # NPU library for Debian
scripts/build-teflon.sh musl                             # NPU library for Alpine
scripts/build-tflite-musl.sh                             # TFLite runtime for Alpine, from source (slow)
PUBLIC=1 scripts/build-image.sh debian                   # build/image/debian/ha80-base.img
PUBLIC=1 scripts/build-image.sh alpine                   # build/image/alpine/ha80-alpine-base.img
scripts/test-boot-qemu.sh debian && scripts/test-boot-qemu.sh alpine
scripts/build-release.sh                                 # build/release/<version>/
```

`build-kernel.sh` clears the installed modules, so run `build-modules.sh` after it
every time.

`scripts/test-boot-qemu.sh <distro>` boots a public image in QEMU with the HA80 kernel
and checks what does not need the board: the first boot (user from a setup file, and the
default user who must change the password), SSH, the network, the grown root filesystem
and `ha80-upgrade` with a test bundle. It takes a few minutes per distro.

Without `PUBLIC=1` the image build also applies a personal overlay from `private/`,
which is not in the repository. It copies `private/rootfs/` over the root filesystem
and `private/ha80-setup.txt` onto the boot partition.

## Layout

- `configs/` holds the kernel version and the config fragment merged over the arm64
  defconfig.
- `dts/` holds the board's device tree, derived from mainline `rk3566-box-demo`.
- `drivers/` holds the pinned out-of-tree driver sources and the patches against them.
- `board/rootfs/` holds the files every distro gets: the `ha80-*` scripts, the module
  blacklist and the module to load at boot. The scripts talk to the init system only through
  `usr/local/lib/ha80/init.sh`.
- `init/systemd/` and `init/openrc/` hold the services for each init system: Wi-Fi,
  NPU, display, first boot, failsafe and the watchdog.
- `distros/<name>/` holds one distro: `distro.env` (base image, init system, image
  names) and `build-rootfs.sh`, which builds the root filesystem. Steps that do not
  depend on the distro are in `scripts/rootfs-common.sh`.
- `boot/` holds the files for the boot partition.
- `scripts/` holds the build scripts.
- `VERSION` is the version of the next release.

## Adding a distro

Make `distros/<name>/` with a `distro.env` (copy Debian's or Alpine's) and a
`build-rootfs.sh` that runs in the distro's arm64 container image and:

1. installs the distro's packages, with an init system, udev, NetworkManager, Bluetooth,
   SSH, sudo, a `mount` that understands `PARTUUID=` and the tools the `ha80-*` scripts
   call (`useradd`, `usermod`, `chpasswd`, `chage`, `growpart`, `resize2fs`, `sfdisk`,
   `partprobe`, `lsblk`, `findmnt`, `rsync`, `curl`, `iw`, `flock`);
2. calls `ha80_overlay <systemd|openrc>` (from `rootfs-common.sh`), which copies the HA80
   files in and indexes the modules;
3. enables the `ha80-*` services (`ha80-firstboot`, `ha80-wireless`, `ha80-display`,
   `ha80-failsafe`, `ha80-npu`, and `ha80-watchdog` on OpenRC), then calls
   `ha80_identity`, `ha80_private`, `ha80_boot_config` and `ha80_pack`.

Then run `scripts/test-boot-qemu.sh <name>`. A distro with another init system needs
its own `init/<name>/` and a case in
`board/rootfs/usr/local/lib/ha80/init.sh`.

## Board notes

- The device tree holds the logic rail (`vdd_logic`) at 950 mV. The bootloader leaves
  it at 1100 mV, and at that voltage the box computes wrong results under load.
- A service loads the Wi-Fi modules 20 seconds after boot. Loaded earlier, the chip
  does not start.
- The stock bootloader tries the SD card first and has no fallback if a kernel on
  the card hangs.

## Licence

The build scripts and the files under `board/`, `init/`, `distros/` and `boot/` are under the MIT licence
([`LICENSES/MIT.txt`](LICENSES/MIT.txt)). The kernel config fragment, the driver
patches and `drivers/tm16xx.Kbuild` are under GPL-2.0-only
([`LICENSES/GPL-2.0-only.txt`](LICENSES/GPL-2.0-only.txt)). The device tree keeps the
licence of the mainline file it derives from, GPL-2.0-or-later or MIT, as its header
says. The images themselves contain Debian or Alpine, the Linux kernel, the pinned out-of-tree
drivers and the vendor's Wi-Fi firmware, each under its own licence.
