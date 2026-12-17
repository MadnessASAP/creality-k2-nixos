# creality-k2-nixos

NixOS support for the Creality K2 series. It currently targets the
eMMC-equipped K2 base model (F021), which has a 32-bit Allwinner T113-i and
512 MiB of DDR3. The stock device tree identifies the SoC as
`allwinner,t113_i`, and the mainline board tree uses `creality,k2`. The stock
device tree confirms the UART and eMMC wiring, and the stock boot0 copies
match the dump the DRAM parameters were taken from. The build does not need
a copy of the dump. The U-Boot defconfig clears the vendor TPR13 flags that
skip rank and size detection, so mainline SPL probes the memory geometry at
boot.

## Flake outputs

| Output | Description |
| --- | --- |
| `nixosModules.creality-k2` (`default`) | Board support module |
| `nixosConfigurations.creality-k2` | Appliance system: board support, stock configuration, printer stack, console autologin |
| `packages.<system>.rootfs` | SquashFS root slot image of the reference system |
| `packages.<system>.sysupdate` | The `rootfs` image as a systemd-sysupdate source file, plus `SHA256SUMS` |
| `packages.<system>.boot` | Shim for `bootA`/`bootB`: mainline U-Boot packaged as an Android boot image for the factory U-Boot |
| `packages.<system>.uboot` | Mainline U-Boot with SPL, to replace the factory boot0 (optional) |
| `packages.<system>.ota` | Stock-firmware OTA image that installs the `rootfs` and the shim |
| `packages.<system>.kalico` | Jacob10383's K2 fork of Kalico, built with nixpkgs' `klipper` derivation |
| `packages.<system>.kalico-config` | Jacob10383's Kalico configs: `k2-base`, `k2` (K2 Plus), `k2-pro` |
| `packages.<system>.helixscreen` | HelixScreen touch UI, built from source with upstream's `k2` target |
| `overlays.default` | Adds `ubootCrealityK2`, `kalico`, `kalico-k2-config` and `helixscreen` |

`<system>` is the build machine (`x86_64-linux` or `aarch64-linux`). All
packages are cross-compiled for `armv7l-hf`.

```sh
nix build .#uboot  --out-link k2-u-boot
nix build .#rootfs --out-link k2-rootfs.squashfs
nix build .#sysupdate --out-link k2-sysupdate
nix build .#boot   --out-link k2-stock-boot.img  # the shim
nix build .#ota    --out-link k2-ota
```

The `rootfs` image is meant to be written to a `rootfsA` or `rootfsB` slot as
is. It enables `services.creality-k2.stockConfig`, so it joins the Wi-Fi
network, accepts the SSH keys, and uses the hostname already configured in the
stock firmware (see [Stock configuration](#stock-configuration)). It installs
updates with systemd-sysupdate (see [Updates](#updates)). root is logged
in automatically on the serial and panel consoles for recovery. To add
services, build your own system with the module.

### CI

`.github/workflows/build.yml` builds `uboot`, `boot`, `rootfs`,
`sysupdate` and `ota` on `x86_64-linux` for pushes to `main`, pull requests and manual
runs. It uploads each as a workflow artifact of the same name, kept for 14
days.

The builds run in one job, so they share one Nix store. Most of the
cross closure is not on cache.nixos.org (the armv7l toolchain, kernel and
systemd, about 2 GB), so the job keeps it between runs:
`.github/scripts/export-nix-cache.sh` writes those paths to a local binary
cache, which is saved in the Actions cache. The next run uses it as a
substituter. The first run builds everything and can take hours. Its cache is
saved even if the build fails or times out, so a rerun continues where it
stopped. The repository's Actions cache holds 10 GB, about four of these
caches; GitHub evicts the least recently used.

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
`config.system.build.k2StockBoot`.

The module imports nixpkgs' `profiles/image-based-appliance.nix`, which pulls in
the minimal profile, disables Nix and `switch-to-configuration`, and makes users
immutable. Update the device by writing a new image to the offline slot, with
`services.creality-k2.sysupdate` or by hand.

### Options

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

- `boot` is the shim for `bootA` (p4) or `bootB` (p5): an Android boot
  image v2 in the stock header layout whose kernel is mainline U-Boot,
  built without an SPL. The factory boot0 and U-Boot start it like a stock
  kernel, and it boots NixOS from the matching rootfs slot (see
  [Factory boot chain](#factory-boot-chain)). The rootfs carries its own
  copy as `/boot/k2-stock-boot.img`.
- `uboot/u-boot-sunxi-with-spl.bin` is the combined mainline sunxi image,
  an optional replacement for the factory boot0. The package also includes `sunxi-spl.bin`, `u-boot.bin`, `u-boot.dtb`, and
  `.config` for bring-up and inspection. U-Boot reads `boot_partition` and
  `root_partition` from the factory environment and ignores everything else
  in it (see [Updates](#updates)). It never writes the environment.
- `rootfs` is a read-only, gzip-compressed SquashFS containing
  `/boot/extlinux/extlinux.conf`, the kernel, initrd, board DTB, and the NixOS
  store closure. It is a **partition image** for either `rootfsA` (p6) or
  `rootfsB` (p7). The build fails if it exceeds the factory 300 MiB slot size.
  With `system.image.version` set, the file is named
  `<system.image.id>_<version>.squashfs`.
- `sysupdate` is a directory holding the `rootfs` image under that name, plus
  `SHA256SUMS`, ready to copy into the update source directory.

The kernel starts from Linux's `sunxi_defconfig`. UART, eMMC, GPT, SquashFS,
ext4, and OverlayFS support are built in, so the initrd can mount the root
without loading kernel modules. Wi-Fi, Ethernet, USB peripherals, touch input,
and firewall modules load from the rootfs after switch-root.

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

U-Boot passes `k2.slot=A` or `k2.slot=B`, and the initrd mounts p6 or p7 by
partition number, since systemd-sysupdate renames the slots. The initrd also
accepts the stock command line: `root=/dev/mmcblk0p6` selects A and
`root=/dev/mmcblk0p7` selects B. An explicit `k2.slot` takes precedence.
The initrd provides the stock `rdinit=/rdinit` path and the root image provides
`init=/init`.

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
  The board device tree enables those UARTs with the factory pin assignments.
- nixpkgs' Moonraker on port 7125, trusting private networks, with system
  control (service restarts, reboot) through polkit.
- Fluidd (default) or Mainsail on port 80.
- [HelixScreen](https://github.com/prestonbrown/helixscreen) on the panel,
  with its fbdev backend and the Goodix touchscreen. Its settings live in
  `/var/lib/helixscreen` on the persistent overlay. Its self-updater is
  disabled; updates come with the image. It manages Wi-Fi through
  wpa_supplicant's control socket. The framebuffer is
  16 bpp to match its RGB565 rendering.

The configuration is mutable and lives in `<dataDir>/config`. When that
directory has no `printer.cfg`, `k2-printer-config-seed.service` copies in the
tree for `model`, pointing its `/mnt/UDISK/printer_data` paths (such as
`[virtual_sdcard]`) at `dataDir`. After that the files belong to you: `SAVE_CONFIG`, the web
interface's editor and later images never overwrite them. To reseed, move
`printer.cfg` away and restart `klipper`. Moonraker's own configuration is
generated by the NixOS module.

The `k2-base` tree, from Jacob10383's `k2-base-combo` branch, is a **best
guess** for the base K2, derived from the K2 Pro configs. Check it before
printing. The stock firmware's `/mnt/UDISK/printer_data` is left alone: its
configuration is for Creality's Klipper and does not work with Kalico.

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
the slot named by `root_partition`; see [Factory boot chain](#factory-boot-chain).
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
interrupt the factory U-Boot on UART and run
`setenv boot_partition bootB; setenv root_partition rootfsB; run bootcmd`
(or the `A` names). The factory U-Boot prints nothing after its board setup:
type blind. Then interrupt the mainline U-Boot and run `run boot-b-nixos`,
since it reads `root_partition` from the eMMC, not from the factory
U-Boot's memory.

**First install from the stock firmware.** Copy the file in
`packages.<system>.ota` to the root of a FAT-formatted USB stick, plug it into
the printer and install it as a firmware update from the printer's screen.
See [Stock OTA image](#stock-ota-image).

**First install by hand.** From the stock firmware or NixOS:

1. Write `packages.<system>.rootfs` with `dd` to a slot that isn't booted,
   and `packages.<system>.boot` (the shim) to the matching `bootA`/`bootB`.
2. Point the environment at that slot with `fw_setenv`, as above. Once
   booted, the slot labels itself.
3. Label the other slot `_empty` to let systemd-sysupdate use it. A slot left
   with its factory label, such as a stock slot, is never written.

### Stock OTA image

The stock firmware installs updates from a USB stick with SWUpdate 2019.11.
A factory image is a SWUpdate cpio archive (`newc` with CRC, `sw-description`
first) with `kernel`, `rootfs` and `uboot` members. The stock `master-server`
accepts a file whose name contains the printer's `board` U-Boot variable and
`ota_img_V<version>`, if `<version>` is newer than the `version` variable.
Each dot-separated field of a version counts as one byte. The installer runs
`stable,now_A_next_B` or `stable,now_B_next_A`, writing the slot that is not
running.

`packages.<system>.ota` holds `CR0CN200400C10_ota_img_V9.<YY>.<MM>.<DD>.<hh>.<mm>.img`,
named for the F021 board code and the image's commit date. For another
board code, build `ota.override { board = "…"; }`. Like a factory image, it
writes `kernel` (here the shim) to the spare `bootA`/`bootB` and `rootfs` to
the matching `rootfsA`/`rootfsB`, then points `boot_partition`,
`root_partition` and `mmc_root` at that slot and sets `version`. It has no
`uboot` member, so boot0 and the factory U-Boot stay as they are.

The stock SWUpdate has no hash support and rejects `sha256` fields. It
verifies each member's cpio checksum. The first NixOS boot labels its slot.
The other slot keeps the stock firmware and its factory label, so
systemd-sysupdate doesn't write it; label it `_empty` to use it for updates.

To return to the stock firmware, restore the factory labels
`rootfsA`/`rootfsB` with `sfdisk --part-label`, because the stock firmware
finds its partitions by label, and point `boot_partition`,
`root_partition` and `mmc_root` at the stock slot.

## Factory boot chain

By default NixOS boots behind the factory loaders: the BROM starts the
factory boot0 at 8 KiB, which starts OP-TEE 3.7 and the factory U-Boot
(2018.07) from the vendor boot package. The factory U-Boot loads the Android
boot image in `boot_partition` to 0x43000000 and starts its kernel at
0x40008000. For a NixOS slot, that kernel is the shim's mainline U-Boot,
linked at 0x40008000 and built without an SPL (`pkgs/u-boot` with
`chain = true`):

- OP-TEE leaves the CPU non-secure, so U-Boot keeps its early stack in DRAM
  and does not switch to non-secure mode or install its own PSCI. Linux uses
  OP-TEE's PSCI 1.0 through the board DTB's `psci` node, which brings up the
  second core.
- The board DTB reserves 0x41900000–0x41ffffff for OP-TEE, as the factory
  U-Boot does.
- It ignores the SPL header in SRAM, which is the vendor boot0's, and reads
  the environment from the eMMC.
- `run boot-chain`, the default, boots NixOS from the slot named by
  `root_partition`, with no fallback: the other slot may hold the stock
  firmware, which needs the factory U-Boot.

The factory U-Boot requires a DTB in the boot image and passes its own to
the kernel; the shim's DTB and the one passed in are both ignored.

## Bring-up

For initial bring-up, use UART0 at 115200 8N1. If the board is in USB FEL mode,
test the combined U-Boot image in RAM. Check DRAM detection and that U-Boot can
read the eMMC partition table (`mmc1` in U-Boot, `mmcblk0` in Linux). Mainline
U-Boot runs `boot-auto`, which boots the slot named by `root_partition` (see
[Updates](#updates)). To select a different boot path, interrupt autoboot on
UART and run one of these commands:

| Command | Boot files | Root filesystem |
| --- | --- | --- |
| `run boot-auto` | the slot named by `root_partition`, then the other | p6 or p7 |
| `run boot-a` | stock or NixOS, whichever `rootfsA` holds | p6 |
| `run boot-b` | stock or NixOS, whichever `rootfsB` holds | p7 |
| `run boot-a-nixos` | extlinux in `rootfsA` | p6 |
| `run boot-b-nixos` | extlinux in `rootfsB` | p7 |
| `run boot-a-stock` | vendor Android image in `bootA` | p6 |
| `run boot-b-stock` | vendor Android image in `bootB` | p7 |

These commands are built into the default environment. Running one does not
change the factory environment; U-Boot cannot save it. The commands address
slots by partition number, so they work whatever the slot labels are. Each stock command
expects a matching OpenWrt root filesystem and a Creality Android v2 boot image
with no ramdisk. Before starting Linux, it enables the eMMC controller in the
in-RAM copy of the vendor DTB. There is no boot counting or automatic
rollback.

On the tested F021, stock B reached OpenWrt under mainline U-Boot but reset
during startup. The same slot stayed up under the factory U-Boot. Keep the
factory loader backup for stock recovery.

Mainline U-Boot resolves the `../nixos/` paths in the extlinux config on
SquashFS, and supplies the 24 MHz DCXO frequency when the slot's K2 DTB
omits it.

With the factory loaders in place, these commands are only available from
the shim's U-Boot, and only `boot-a-nixos` and `boot-b-nixos` are in its
environment.

### Wi-Fi

With `hardware.creality-k2.wifi.enable`, the on-board AIC8800DC appears as
`wlan0` once the driver loads from the rootfs. `stockConfig.wifi.enable` runs a
client with the stock configuration. Without it, configure `wlan0` yourself
with `networking.wireless`, `networking.supplicant`, or `systemd.network`.

### Display and touch

The F021's native 480×800 ST7701 panel uses two-lane MIPI DSI. Linux DRM and
fbcon are built in and show boot messages in landscape once the panel is
initialized. `ttyS0` remains the primary console. The mainline U-Boot has no
video driver for this display path, so its output goes to UART only. The
prototype backlight supports on/off only.

The Goodix GT911 touchscreen is on I²C3 at `0x14` and appears as a Linux input
event device. A graphical session can use the `DSI-1` DRM connector and the
Goodix input device, but needs to set its own display and touch rotation.
With `services.creality-k2.printer` enabled, HelixScreen takes the panel; it
starts with upstream's K2 preset (`display.rotate = 270`), which can be changed
in its settings or in `/var/lib/helixscreen/settings.json`.

### Factory loader recovery

Neither the OTA image nor systemd-sysupdate writes the loaders. This section
applies only if you replace the factory boot0 with `uboot`.

The factory eMMC user area has boot0 copies at 8 KiB and 128 KiB, and the
vendor boot package at 12 MiB. Before replacing the factory loader, back up the
eMMC user area through the end of `env-redund` and the secondary GPT, and
verify the backup against hashes read from the board. On the F021 with this
verified factory layout, the combined mainline image fits at 128 KiB, before
the vendor boot package. Also keep a copy of `env` and `env-redund`, which
the stock firmware and NixOS both write with `fw_setenv`. U-Boot started over
USB FEL also reads the environment from the eMMC. Read it back before disabling the factory boot0
signature at 8 KiB. Keep the backup off the device so you can restore it from a
FEL-loaded U-Boot. The build does not flash or repartition the printer.
