# U-Boot for the Creality K2

`default.nix` builds mainline U-Boot (nixpkgs' `buildUBoot`) in two
variants, from the same board device tree and patches:

| Variant | Output | Defconfig | Default command | Used by |
| --- | --- | --- | --- | --- |
| `chain = true` | `u-boot.bin` | `creality_k2_defconfig` + `creality_k2_chain.config` | `run boot-chain` | the `boot` shim, installed by `ota` (default) |
| `chain = false` | `u-boot-sunxi-with-spl.bin` | `creality_k2_defconfig` | `run boot-auto` | `packages.uboot`, replacing the factory boot0 (optional) |

| Patch | Purpose |
| --- | --- |
| `u-boot-k2-dcxo-fixup.patch` | Supply the 24 MHz DCXO frequency when the slot's K2 DTB omits it |
| `u-boot-k2-env-fel.patch` | Read the eMMC environment when booted over USB FEL |
| `u-boot-k2-extlinux-path.patch` | Resolve `../nixos/` paths in `extlinux.conf` on SquashFS |
| `u-boot-k2-chain-boot-device.patch` | Without an SPL, boot from eMMC, ignoring the vendor boot0's header in SRAM |

## Factory boot chain

By default NixOS boots behind the factory loaders. The BROM starts the
factory boot0 at 8 KiB. boot0 starts OP-TEE 3.7 and the factory U-Boot
(2018.07) from the vendor boot package. The factory U-Boot loads the Android
boot image in `boot_partition` to 0x43000000 and starts its kernel at
0x40008000. For a NixOS slot, that kernel is the shim's mainline U-Boot,
linked at 0x40008000 and built without an SPL:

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
  firmware, which needs the factory U-Boot. Interrupt it on UART to run
  `boot-a-nixos` or `boot-b-nixos` instead.

The shim (`config.system.build.k2StockBoot`) uses the stock boot image's
header layout: v2, 2 KiB pages, kernel at 0x40008000, DTB at 0x41156a00. The
factory U-Boot requires a DTB in the image but passes its own to the kernel,
so the shim's DTB is never used; mainline U-Boot loads the slot's DTB from
`extlinux.conf`.

Tested on one F021 with firmware 1.1.8.3: factory boot0 → OP-TEE → factory
U-Boot → shim → NixOS, with both CPUs, Wi-Fi, the panel and Kalico working.

## Mainline SPL (optional)

`packages.uboot` replaces the whole factory chain, including OP-TEE. Nothing
in this flake installs it, and the stock firmware does not boot reliably
behind it.

The board's DRAM parameters were taken from a factory boot0 dump. The
stock boot0 copies on the board match that dump. The defconfig clears the
vendor TPR13 flags that skip rank and size detection, so mainline SPL probes
the memory geometry at boot. The build does not need a copy of the dump.

The package holds `u-boot-sunxi-with-spl.bin` (the combined image), plus
`sunxi-spl.bin`, `u-boot.bin`, `u-boot.dtb` and `.config` for bring-up and
inspection. U-Boot reads `boot_partition` and `root_partition` from the
factory environment and ignores everything else in it. It never writes the
environment.

### Bring-up

Use UART0 at 115200 8N1. If the board is in USB FEL mode, test the combined
image in RAM first. Check DRAM detection and that U-Boot can read the eMMC
partition table (`mmc1` in U-Boot, `mmcblk0` in Linux). `boot-auto` boots
the slot named by `root_partition`. To select a different boot path,
interrupt autoboot and run one of these commands:

| Command | Boot files | Root filesystem |
| --- | --- | --- |
| `run boot-auto` | the slot named by `root_partition`, then the other | p6 or p7 |
| `run boot-a` | stock or NixOS, whichever `rootfsA` holds | p6 |
| `run boot-b` | stock or NixOS, whichever `rootfsB` holds | p7 |
| `run boot-a-nixos` | extlinux in `rootfsA` | p6 |
| `run boot-b-nixos` | extlinux in `rootfsB` | p7 |
| `run boot-a-stock` | vendor Android image in `bootA` | p6 |
| `run boot-b-stock` | vendor Android image in `bootB` | p7 |

A slot with `/etc/openwrt_release` boots the stock firmware; any other slot
boots NixOS. The commands are built into the default environment, and
running one does not change the factory environment. They address slots by
partition number, so they work whatever the slot labels are. Each stock
command expects a matching OpenWrt root filesystem and a Creality Android v2
boot image with no ramdisk. Before starting Linux, it enables the eMMC
controller in the in-RAM copy of the vendor DTB. There is no boot counting
or automatic rollback.

On the tested F021, stock B reached OpenWrt under mainline SPL and U-Boot
but reset during startup. The same slot stayed up under the factory U-Boot.

### Factory loader recovery

The factory eMMC user area has boot0 copies at 8 KiB and 128 KiB, and the
vendor boot package at 12 MiB (and a newer one at 16 MiB + 16 KiB). Before
replacing the factory loader, back up the eMMC user area through the end of
`env-redund` and the secondary GPT, and verify the backup against hashes
read from the board. On the F021 with this layout, the combined mainline
image fits at 128 KiB, before the vendor boot package. Disabling the factory
boot0 signature (`eGON.BT0`) at 8 KiB then makes the BROM fall through to it.
Keep the backup off the device so you can restore it from a FEL-loaded
U-Boot, which also reads the environment from the eMMC.
