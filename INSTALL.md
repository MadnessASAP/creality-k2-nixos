# Installing NixOS on the Creality K2

> [!CAUTION]
> **This is VERY EXPERIMENTAL.** It is only known to install and boot on a
> single K2 base printer (F021, board `CR0CN200400C10`) running stock firmware
> 1.1.8.3. Don't install it on a printer you can't afford to have out of
> service.

## What you need

- A K2 base (F021) running stock firmware 1.1.8.3.
- A FAT-formatted USB stick.
- The `ota` file: download the `ota` artifact from a CI run, or build it with
  `nix build .#ota --out-link k2-ota`.
- Recommended: a 3.3 V UART adapter on the board's debug UART (115200 8N1),
  for watching the boot and for recovery.

## What the installer changes

The stock firmware keeps two A/B slots and runs from one of them. The update
writes only the other slot and the boot settings:

- the shim to the spare `bootA` (p4) or `bootB` (p5),
- the NixOS `rootfs` to the matching `rootfsA` (p6) or `rootfsB` (p7),
- `boot_partition`, `root_partition`, `mmc_root` and `version` in the U-Boot
  environment (`env`, `env-redund`).

It does not write boot0, OP-TEE, the factory U-Boot, the partition table or
the running stock slot, so the stock firmware stays installed. NixOS keeps
its own state next to stock's on `rootfs_data` (p10), and its printer data in
`/mnt/UDISK/kalico` on `UDISK` (p14). The stock firmware's own files are left
as they are.

## Installing from the stock firmware

1. Copy the `.img` file to the root of the USB stick. Keep its name: the
   stock firmware only accepts a file whose name carries the board code
   and a version newer than the installed one.
2. Plug the stick into the printer and start the firmware update from the
   printer's screen.
3. The printer installs the update and reboots. On UART you'll see the
   factory U-Boot, then mainline U-Boot 2026.10, then Linux.
4. HelixScreen starts its first-time setup on the panel.

## First boot

- **Network.** If the stock firmware had Wi-Fi set up, NixOS uses the same
  network. Otherwise connect from HelixScreen. SSH (root) accepts the stock
  firmware's authorized keys, and the hostname is the stock one. See
  [Stock configuration](modules/creality-k2/README.md#stock-configuration).
- **Web interface.** Fluidd on port 80; Moonraker on port 7125.
- **Printer configuration.** Kalico starts with Jacob10383's `k2-base`
  configuration, copied to `/mnt/UDISK/kalico/printer_data/config` and editable
  from Fluidd. It is a **best guess** for the K2 base. Check it before
  printing.
- **Console.** root is logged in automatically on the UART and panel
  consoles, for recovery.

The other slot still holds the stock firmware, under its factory label. To
let NixOS use it for updates instead, label it `_empty`, for example
`sfdisk --part-label /dev/mmcblk0 6 _empty` if NixOS runs from p7. After
that, the stock firmware is gone from that slot once an update writes it.
See [Updates](modules/creality-k2/README.md#updates).

## Installing by hand

From a root shell on the stock firmware or on NixOS:

1. Write `rootfs` with `dd` to the slot that isn't booted, and `boot` (the
   shim) to the matching `bootA`/`bootB`.
2. Point the environment at that slot:
   `printf 'boot_partition bootB\nroot_partition rootfsB\nmmc_root /dev/mmcblk0p7\n' | fw_setenv -s -`
   (or the `A` names and `p6`).
3. Reboot. The first NixOS boot labels its slot `nixos-k2_<version>`.

## Returning to the stock firmware

The stock slot is untouched until you label it `_empty` and an update
overwrites it. To boot it again from NixOS:

1. Restore the factory labels, because stock finds its partitions by label:
   `sfdisk --part-label /dev/mmcblk0 6 rootfsA` and
   `sfdisk --part-label /dev/mmcblk0 7 rootfsB`.
2. Point the environment at the stock slot, for slot A:
   `printf 'boot_partition bootA\nroot_partition rootfsA\nmmc_root /dev/mmcblk0p6\n' | fw_setenv -s -`
3. Reboot.

If the stock slot was overwritten, install a factory OTA image from the
stock firmware's update files, or write its `kernel` and `rootfs` members to
a slot by hand.

## Recovery

If NixOS doesn't come up, use the UART. To boot a slot once without changing
the environment:

1. Interrupt the factory U-Boot (it waits about 5 seconds) and type
   `setenv boot_partition bootB; setenv root_partition rootfsB; setenv mmc_root /dev/mmcblk0p7; run bootcmd`.
   The factory U-Boot prints nothing after its board setup, so you type
   without seeing a prompt. Use the `A` names and `p6` for slot A. A stock
   slot boots straight from the factory U-Boot.
2. For a NixOS slot, interrupt mainline U-Boot (2 seconds) and run
   `run boot-b-nixos` or `run boot-a-nixos`. It reads `root_partition` from
   the eMMC, not from the factory U-Boot's memory.

See [`pkgs/u-boot`](pkgs/u-boot/README.md) for the boot chain.
