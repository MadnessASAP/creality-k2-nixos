# The `creality-k2` NixOS module

`nixosModules.creality-k2` adds board support for the K2 base (F021). The
flake's reference image, `nixosConfigurations.creality-k2`
([`configurations/reference.nix`](../../configurations/reference.nix)),
enables the stock configuration, systemd-sysupdate and the printer stack, and
logs root in automatically on the serial and panel consoles for recovery.

| File | Covers |
| --- | --- |
| `default.nix` | Options, model selection, device tree |
| `kernel.nix` | Kernel configuration |
| `images.nix` | `rootfs`, `sysupdate` and `boot` (shim) images |
| `root.nix` | Initrd and the OverlayFS root |
| `stock-config.nix` | Stock Wi-Fi, SSH and hostname |
| `printer.nix` | Kalico, Moonraker, web interface, HelixScreen |
| `sysupdate.nix` | systemd-sysupdate and boot slot selection |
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
          # Needed by services.creality-k2.sysupdate.
          system.image.version = self.lastModifiedDate;
          # users, networking, services …
        }
      ];
    };
  };
}
```

Build the images from `config.system.build.k2Rootfs`,
`config.system.build.k2SysupdateDirectory` and
`config.system.build.k2StockBoot` (the shim). For a stock OTA image of your
own system, call [`pkgs/ota`](../../pkgs/ota) with them, as `flake.nix` does.

The module imports nixpkgs' `profiles/image-based-appliance.nix`, which pulls in
the minimal profile, disables Nix and `switch-to-configuration`, and makes users
immutable. Update the device by writing a new image to the offline slot, with
`services.creality-k2.sysupdate` or by hand.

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
| `services.creality-k2.sysupdate.enable` | `false` | Install root slot images with systemd-sysupdate and select the boot slot |
| `services.creality-k2.sysupdate.sourceDirectory` | `"/mnt/UDISK/updates"` | Directory to install images from |
| `services.creality-k2.sysupdate.device` | `"/dev/mmcblk0"` | Disk holding the factory GPT |
| `services.creality-k2.sysupdate.partitionType` | factory type | GPT type of the root slots |
| `services.creality-k2.printer.enable` | `false` | Run Kalico, Moonraker, a web interface and HelixScreen |
| `services.creality-k2.printer.dataDir` | `"/mnt/UDISK/kalico/printer_data"` | Moonraker data directory: config, gcodes, logs, database |
| `services.creality-k2.printer.model` | `"k2-base"` | Config tree that seeds an empty config directory |
| `services.creality-k2.printer.webInterface` | `"fluidd"` | `"fluidd"`, `"mainsail"` or `null` |
| `services.creality-k2.printer.helixscreen.enable` | `true` | Run HelixScreen on the panel |

## Images

- `k2Rootfs` is a read-only, gzip-compressed SquashFS containing
  `/boot/extlinux/extlinux.conf`, the kernel, initrd, board DTB, the shim
  (`/boot/k2-stock-boot.img`) and the NixOS store closure. It is a
  **partition image** for either `rootfsA` (p6) or `rootfsB` (p7). The build
  fails if it exceeds the factory 300 MiB slot size. With
  `system.image.version` set, the file is named
  `<system.image.id>_<version>.squashfs`.
- `k2SysupdateDirectory` holds the `rootfs` image under that name, plus
  `SHA256SUMS`, ready to copy into the update source directory.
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
enables the printer UARTs with the factory pin assignments. It also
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
or p7 by partition number, since systemd-sysupdate renames the slots. The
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

`services.creality-k2.sysupdate` installs new root images with
systemd-sysupdate. The reference image enables it, with the commit date of
this flake (`self.lastModifiedDate`) as `system.image.version`. A dirty tree
keeps the last commit's date, so commit before building an update.

**Slot labels.** systemd-sysupdate keeps each slot's version in its GPT label:

| Label | Meaning |
| --- | --- |
| `nixos-k2_<version>` | A NixOS slot, managed by systemd-sysupdate |
| `_empty` | A free slot that systemd-sysupdate may write |
| `rootfsA`, `rootfsB` | Factory labels, e.g. a stock slot. Never touched. |

Every factory partition has the same GPT type, so only these labels decide
which slots systemd-sysupdate may write. At boot, `k2-boot-select` labels
the booted slot `nixos-k2_<its version>` if it isn't already, so the running
slot is always recognized and protected.

**Boot slot.** The factory U-Boot loads `boot_partition` (`bootA` or
`bootB`). For a NixOS slot, that holds the shim, whose mainline U-Boot boots
the slot named by `root_partition` (see
[the factory boot chain](../../pkgs/u-boot/README.md#factory-boot-chain)).
Both U-Boots share the factory environment in `env` (p2) and `env-redund`
(p3) with the stock firmware, and the mainline one reads only
`root_partition` and `boot_partition` from it. Stock's own updater switches
slots through the same variables, so either system can hand the printer over
to the other.

At shutdown, `k2-boot-select` finds the newest `nixos-k2_*` slot. If it is
newer than the running system, it copies that slot's
`/boot/k2-stock-boot.img` to the matching `bootA`/`bootB` if it differs, and
points `root_partition` and `boot_partition` at it with `fw_setenv`. While
the factory boot0 is active, it won't select a slot without a shim. It never
switches to an older slot, so manual rollbacks and stock updates stay in
place.

**Installing an update:**

```sh
nix build .#sysupdate --out-link k2-sysupdate
scp k2-sysupdate/*.squashfs root@printer:/mnt/UDISK/updates/
ssh root@printer systemd-sysupdate update
ssh root@printer systemctl reboot
```

systemd-sysupdate only writes a slot labelled `_empty`, so after the first
install, label the stock slot `_empty` (see [INSTALL.md](../../INSTALL.md#first-boot)).

`systemd-sysupdate list` shows the installed and available versions. The
daily `systemd-sysupdate-update.timer` also installs new images from the
directory, but doesn't reboot. `updatectl list` and `updatectl check` work,
but `updatectl update` fails with "Invalid argument" on the K2: systemd 262's
`updatectl` passes a 32-bit flags argument where D-Bus expects 64 bits.

**Rolling back.** To boot the other slot from Linux:

```sh
printf 'boot_partition bootA\nroot_partition rootfsA\n' | fw_setenv -s -
```

To stop systemd-sysupdate from counting a bad slot as the newest, set its
label to `_empty` (for p7: `sfdisk --part-label /dev/mmcblk0 7 _empty`).
Never set the booted slot's label to `_empty`. To boot the other slot once,
see [Recovery](../../INSTALL.md#recovery).
