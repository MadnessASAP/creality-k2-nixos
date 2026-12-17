# The `creality-k2` NixOS module

`nixosModules.creality-k2` adds board support for the K2 base (F021). The
flake's reference image, `nixosConfigurations.creality-k2`
([`configurations/reference.nix`](../../configurations/reference.nix)),
enables the stock configuration, `k2-update` and the printer stack, and
logs root in automatically on the serial and panel consoles for recovery.

| File | Covers |
| --- | --- |
| `default.nix` | Options, model selection, device tree |
| `kernel.nix` | Kernel configuration |
| `images.nix` | `rootfs` and `boot` (shim) images |
| `root.nix` | Initrd and the OverlayFS root |
| `stock-config.nix` | Stock Wi-Fi, SSH and hostname |
| `printer.nix` | Kalico, Moonraker, web interface, HelixScreen |
| `camera.nix` | Chamber camera (go2rtc) |
| `slots.nix` | `k2-update` (SWUpdate) and `k2-slot` (boot slot selection) |
| `udisk.nix` | `UDISK` mount |
| `wireless.nix` | AIC8800DC driver and firmware |

## Using the module

```nix
{
  inputs.creality-k2.url = "git+https://…/creality-k2-nixos";

  outputs = { self, nixpkgs, creality-k2, ... }: {
    nixosConfigurations.printer = nixpkgs.lib.nixosSystem {
      modules = [
        creality-k2.nixosModules.creality-k2
        {
          nixpkgs.buildPlatform = "x86_64-linux"; # cross-compile
          system.stateVersion = "26.11";
          # Names the OTA image and each slot's /boot/k2-image.
          system.image.version = self.lastModifiedDate;
          # users, networking, services …
        }
      ];
    };
  };
}
```

Build the images from `config.system.build.k2Rootfs` and
`config.system.build.k2StockBoot` (the shim). For a stock OTA image of your
own system, call [`pkgs/ota`](../../pkgs/ota) with them, as `flake.nix` does.

The module imports nixpkgs' `profiles/image-based-appliance.nix`, which pulls in
the minimal profile, disables Nix and `switch-to-configuration`, and makes users
immutable. Update the device by writing a new image to the offline slot, with
`k2-update` (`services.creality-k2.update`) or by hand.

## Options

| Option | Default | Description |
| --- | --- | --- |
| `hardware.creality-k2.model` | `"f021"` | Hardware variant; selects the board device tree |
| `hardware.creality-k2.deviceTree.name` | (read-only) | DTB file name for the selected model |
| `hardware.creality-k2.wifi.enable` | `true` | Build the AIC8800DC SDIO driver and install its firmware |
| `hardware.creality-k2.udisk.enable` | `true` | Mount `UDISK` (p14) for print data |
| `hardware.creality-k2.udisk.mountPoint` | `"/mnt/UDISK"` | Where `UDISK` is mounted |
| `boot.creality-k2.root.enable` | `true` | Boot from a factory A/B slot with a persistent OverlayFS |
| `boot.creality-k2.root.dataDevice` | `"/dev/disk/by-partlabel/rootfs_data"` | ext4 partition for the overlay (p10) |
| `boot.creality-k2.root.overlayDirectory` | `".nixos-k2-overlay"` | NixOS overlay directory on the data partition |
| `boot.creality-k2.root.stockLayer.enable` | `true` | Add the stock firmware's overlay as a read-only bottom layer |
| `services.creality-k2.stockConfig.enable` | `false` | Use the stock Wi-Fi, SSH and hostname configuration |
| `services.creality-k2.stockConfig.wifi.enable` | follows `enable` and `wifi.enable` | wpa_supplicant and DHCP on `wlan0` with the stock config file |
| `services.creality-k2.stockConfig.wifi.writable` | `false`; `true` with HelixScreen | Let wpa_supplicant save network changes (`SAVE_CONFIG`) |
| `services.creality-k2.stockConfig.ssh.enable` | follows `enable` | OpenSSH with stock authorized keys and host keys |
| `services.creality-k2.stockConfig.hostname.enable` | follows `enable` | Leave `networking.hostName` empty to use the stock hostname |
| `services.creality-k2.update.enable` | `false` | Install `k2-update` and `k2-slot` |
| `services.creality-k2.update.imageDirectories` | `[ "/mnt/UDISK/updates" ]` | Where `k2-update` lists OTA images, besides USB sticks |
| `services.creality-k2.update.device` | `"/dev/mmcblk0"` | Disk holding the factory GPT |
| `services.creality-k2.printer.enable` | `false` | Run Kalico, Moonraker, a web interface and HelixScreen |
| `services.creality-k2.printer.dataDir` | `"/mnt/UDISK/kalico/printer_data"` | Moonraker data directory: config, gcodes, logs, database |
| `services.creality-k2.printer.model` | `"k2-base"` | Config tree that seeds an empty config directory |
| `services.creality-k2.printer.webInterface` | `"fluidd"` | `"fluidd"`, `"mainsail"` or `null` |
| `services.creality-k2.printer.helixscreen.enable` | `true` | Run HelixScreen on the panel |
| `services.creality-k2.printer.camera.enable` | follows `printer.enable` | Stream the chamber camera with go2rtc |
| `services.creality-k2.printer.camera.resolution` | `"1920x1080"` | H264 frame size requested from the camera |
| `services.creality-k2.printer.camera.fps` | `15` | Frame rate requested from the camera |

## Images

- `k2Rootfs` is a read-only, gzip-compressed SquashFS containing
  `/boot/extlinux/extlinux.conf`, the kernel, initrd, board DTB, the shim
  (`/boot/k2-stock-boot.img`) and the NixOS store closure. It is a
  **partition image** for either `rootfsA` (p6) or `rootfsB` (p7). The build
  fails if it exceeds the factory 300 MiB slot size. With
  `system.image.version` set, the file is named
  `<system.image.id>_<version>.squashfs`. `/boot/k2-image` records
  `IMAGE_ID` and `IMAGE_VERSION`, so `k2-slot` and `k2-update` can tell
  what a slot holds.
- `k2StockBoot` is the shim for `bootA` (p4) or `bootB` (p5); see
  [`pkgs/u-boot`](../../pkgs/u-boot/README.md#factory-boot-chain). The build
  fails if it exceeds the factory 16 MiB boot slot size.

## Kernel

The kernel starts from Linux's `sunxi_defconfig`. UART, eMMC, GPT, SquashFS,
ext4, and OverlayFS support are built in, so the initrd can mount the root
without loading kernel modules. Wi-Fi, Ethernet, USB peripherals, touch input,
and firewall modules load from the rootfs after switch-root. Two local
patches in [`patches/`](../../patches) make the display work: one fixes the
D1 DSI module clock, and one adds the F021's ST7701 panel.

The board device tree, [`dts/sun8i-t113s-creality-k2.dts`](../../dts),
enables the printer UARTs with the factory pin assignments and both USB
ports: the OTG port as a host port for the chamber camera (VBUS on PF3), and
the second EHCI/OHCI pair. It also
declares OP-TEE's PSCI and reserves OP-TEE's memory, since the factory boot
chain leaves OP-TEE resident.

## Root filesystem

The initrd assembles the root from three OverlayFS layers:

```
upper   rootfs_data:/.nixos-k2-overlay/upper   read-write NixOS state, shared by both slots
lower   rootfsA (p6) or rootfsB (p7)           read-only NixOS SquashFS image
lower   rootfs_data:/upper                     read-only stock firmware overlay
```

`rootfs_data` (p10) is the ext4 partition the stock firmware mounts at
`/overlay`. Stock keeps its own `upper/` and `work/` directories there, and
NixOS keeps its state in the sibling `.nixos-k2-overlay/`. Changes and
deletions made through the NixOS root are visible when booting either NixOS
slot. They are not visible to the stock firmware.

The stock layer is at the bottom, so the NixOS image wins when both contain a
path. Stock whiteouts have nothing below them to hide. Stock files that the
image does not contain appear at their usual paths. The first time NixOS
changes one, OverlayFS copies it into the NixOS upper directory and the stock
original stays as it was. To mask a stock file, delete or overwrite it from
NixOS. After NixOS copies a file up, later changes made to it by the stock
firmware are hidden. Delete the copy in `.nixos-k2-overlay/upper` to see the
stock version again. If `rootfs_data` has no `upper/` directory, or
`boot.creality-k2.root.stockLayer.enable` is off, an empty layer takes its
place.

The persistent journal is limited to 16 MiB, since `rootfs_data` is only about
238 MiB. `UDISK` (p14) is mounted at `/mnt/UDISK` for print data such as
G-code files.

Earlier builds kept the NixOS overlay in `.nixos-k2-overlay` on `UDISK`. That
directory is no longer used and can be deleted.

Mainline U-Boot passes `k2.slot=A` or `k2.slot=B`, and the initrd mounts p6
or p7 by partition number. The
initrd also accepts the stock command line: `root=/dev/mmcblk0p6` selects A
and `root=/dev/mmcblk0p7` selects B. An explicit `k2.slot` takes precedence.
The initrd provides the stock `rdinit=/rdinit` path and the root image
provides `init=/init`.

## Stock configuration

`services.creality-k2.stockConfig.enable` points NixOS services at the stock
files that show through the stock layer:

| File | Use |
| --- | --- |
| `/etc/wifi/wpa_supplicant/wpa_supplicant.conf` | wpa_supplicant config for `wlan0`, which then uses DHCP. Created if missing. wpa_supplicant never writes it. |
| `/etc/dropbear/authorized_keys` | Extra authorized keys for root. |
| `/root/.ssh/authorized_keys` | Root's authorized keys, by the default OpenSSH path. |
| `/etc/dropbear/dropbear_{ed25519,rsa}_host_key` | Converted to OpenSSH host keys if those don't exist yet, so NixOS keeps stock's SSH host identity. |
| `/etc/hostname` | Hostname. NixOS leaves `networking.hostName` empty. |

Changes made from NixOS, such as `hostnamectl set-hostname` or editing these
files, go to a NixOS copy that masks the stock file from then on. Unless
`wifi.writable` is set, wpa_supplicant runs with `update_config=0`, so it
never creates that copy itself, and `wpa_cli save_config` has no effect; edit
the file to change Wi-Fi networks for NixOS only. With `wifi.writable` (the
default when HelixScreen runs), networks saved from HelixScreen or `wpa_cli`
create that copy. The control socket is in `/run/wpa_supplicant/control`,
which nixpkgs' `wpa_cli` uses by default, and is open to the `netdev` group.
The `sockets` directory under `/etc/wifi/wpa_supplicant` belongs to the stock
firmware and is not used.

## Printer stack

`services.creality-k2.printer` runs the printer software:

- [Kalico](https://github.com/Jacob10383/kalico) from Jacob10383's
  [K2 custom firmware](https://github.com/Jacob10383/k2-plus-custom-firmware)
  project, as `services.klipper`. It drives the stock Creality MCU firmware,
  so nothing is flashed: the main MCU on `ttyS2`, the toolhead MCU on `ttyS3`
  and the RS485 bus (CFS, closed-loop motors) on `ttyS5`, all at 230400 baud.
- nixpkgs' Moonraker on port 7125, trusting private networks, with system
  control (service restarts, reboot) through polkit.
- Fluidd (default) or Mainsail on port 80.
- [HelixScreen](https://github.com/prestonbrown/helixscreen) on the panel,
  with its fbdev backend and the Goodix touchscreen. Its settings live in
  `/var/lib/helixscreen` on the persistent overlay. Its self-updater is
  disabled; updates come with the image. It manages Wi-Fi through
  wpa_supplicant's control socket. The framebuffer is 16 bpp to match its
  RGB565 rendering.

The configuration is mutable and lives in `<dataDir>/config`. When that
directory has no `printer.cfg`, `k2-printer-config-seed.service` copies in the
tree for `model`, pointing its `/mnt/UDISK/printer_data` paths (such as
`[virtual_sdcard]`) at `dataDir`. After that the files belong to you:
`SAVE_CONFIG`, the web interface's editor and later images never overwrite
them. To reseed, move `printer.cfg` away and restart `klipper`. Moonraker's
own configuration is generated by the NixOS module.

The `k2-base` tree, from Jacob10383's `k2-base-combo` branch, is a **best
guess** for the base K2, derived from the K2 Pro configs. Check it before
printing. The stock firmware's `/mnt/UDISK/printer_data` is left alone: its
configuration is for Creality's Klipper and does not work with Kalico.

## Camera

The chamber camera is a UVC camera on the SoC's OTG port, which the device
tree runs as a host port. It encodes H264 itself; the stock firmware streams
that at 1920x1080 and 15 fps over WebRTC. `printer.camera` does the same with
[go2rtc](https://github.com/AlexxIT/go2rtc), without transcoding:

- udev links the camera's capture node to `/dev/k2-camera`;
- go2rtc reads H264 from it as the `chamber` stream, only while someone
  watches. Its API listens on `127.0.0.1:1984` and serves only the WebRTC,
  MSE and snapshot endpoints (`api.allow_paths`), with no web UI;
- nginx proxies `/webcam/` on port 80 to that API, so WebRTC signalling uses
  the web interface's port. The media flows over port 8555 (TCP and UDP);
- Moonraker announces it as `[webcam chamber]` with `service: webrtc-go2rtc`,
  so Fluidd, Mainsail and other Moonraker clients find it without setup.

Snapshots (`/webcam/api/frame.jpeg?src=chamber`, used for timelapses and
thumbnails) decode one H264 keyframe with ffmpeg. `v4l2-ctl` is installed to
inspect the camera:
`v4l2-ctl -d /dev/k2-camera --list-formats-ext`.

## Wi-Fi

With `hardware.creality-k2.wifi.enable`, the on-board AIC8800DC appears as
`wlan0` once the driver loads from the rootfs. `stockConfig.wifi.enable` runs a
client with the stock configuration. Without it, configure `wlan0` yourself
with `networking.wireless`, `networking.supplicant`, or `systemd.network`.

## Display and touch

The F021's native 480×800 ST7701 panel uses two-lane MIPI DSI. Linux DRM and
fbcon are built in and show boot messages in landscape once the panel is
initialized. `ttyS0` remains the primary console. Neither U-Boot drives the
display, so U-Boot output goes to UART only. The prototype backlight supports
on/off only.

The Goodix GT911 touchscreen is on I²C3 at `0x14` and appears as a Linux input
event device. A graphical session can use the `DSI-1` DRM connector and the
Goodix input device, but needs to set its own display and touch rotation.
With `services.creality-k2.printer` enabled, HelixScreen takes the panel; it
starts with upstream's K2 preset (`display.rotate = 270`), which can be changed
in its settings or in `/var/lib/helixscreen/settings.json`.

## Updates

`services.creality-k2.update` installs `k2-update` and `k2-slot`. Updates
use the flake's `ota` image, the same file the stock firmware installs from
a USB stick (see [`pkgs/ota`](../../pkgs/ota/README.md)), and only ever
start by hand. The reference image enables it, with the commit date of this
flake (`self.lastModifiedDate`) as `system.image.version`. A dirty tree
keeps the last commit's date, so commit before building an update.

**Slot labels.** The partitions keep their factory names (`bootA`, `bootB`,
`rootfsA`, `rootfsB`): the factory U-Boot loads `boot_partition` by name,
and builds the stock kernel's `/dev/by-name` from them. NixOS gets the same
`/dev/by-name` links from a udev rule. What a slot holds is read from the
slot itself: `/boot/k2-image` for NixOS, `/etc/openwrt_release` for stock.

**Installing an update.** Copy the image (this flake's `ota` image, or a
Creality stock firmware image) to `/mnt/UDISK/updates` or to a USB
stick, then run `k2-update`:

```sh
nix build .#ota --out-link k2-ota
scp k2-ota/*.img root@printer:/mnt/UDISK/updates/
ssh root@printer k2-update        # lists the images found
ssh -t root@printer k2-update /mnt/UDISK/updates/CR0CN200400C10_ota_img_V9….img
```

`k2-update` with no argument lists the images in `/mnt/UDISK/updates` and on
USB sticks, which it mounts read-only under `/run/k2-update`. FAT and ext4
sticks work; the kernel has no exFAT support. With an image, it:

1. Checks every member against the MD5 sums in the image's `cpio_item_md5`,
   which both stock and NixOS images carry, so a corrupt or truncated file
   never reaches a slot.
2. If the image carries a factory U-Boot package (`uboot`, stock images
   only), compares it with the installed one at 16400 KiB. If they differ,
   it stops: that firmware may depend on its own U-Boot. `--ignore-uboot`
   installs it anyway. SWUpdate here never writes the factory U-Boot: it
   accepts the `awuboot` member and discards it.
3. Takes the running slot from the kernel command line, never from the
   U-Boot environment, and installs into the other one. It refuses to replace
   the stock firmware unless given `--overwrite-stock`.
4. Runs SWUpdate with the image's `stable,now_A_next_B` or `now_B_next_A`
   selection. That writes the `kernel` (the shim, or the stock kernel) to the
   boot partition, the `rootfs` to the root partition, and points
   `boot_partition` and `root_partition` at the new slot.
5. Re-reads both partitions against the MD5 sums and sets `mmc_root`, which
   stock images leave to the stock updater, then asks to reboot (`--reboot`
   reboots without asking).

It doesn't look at Klipper or Moonraker, so it works when they are broken,
and it doesn't stop a running print.

**Choosing the boot slot.** `k2-slot` shows both slots: what each holds,
what its boot partition holds, which slot is booted (`*`) and which the
environment selects next (`>`). It warns if a slot has lost its factory
label. `k2-slot select A` (or `B`) selects a slot for the next boot. For a
NixOS slot it first copies the slot's shim to its boot partition. A stock
slot needs a stock kernel in its boot partition. It sets `boot_partition`,
`root_partition` and `mmc_root`, like the stock updater. Nothing changes the
selection behind your back.

```console
# k2-slot
SLOT   ROOT CONTENTS                 BOOT
A*>    p6   NixOS 20261217043029     bootA (p4): U-Boot shim
B      p7   stock firmware           bootB (p5): stock kernel

* booted (A), > next boot: boot_partition=bootA root_partition=rootfsA
# k2-slot select B
```

**Rolling back.** `k2-slot select` the other slot and reboot. To boot a slot
once without changing the selection, see
[Recovery](../../INSTALL.md#recovery).
