# Stock OTA image

`packages.<system>.ota` installs NixOS through the stock firmware's own USB
updater. See [INSTALL.md](../../INSTALL.md) for how to use it.

## The stock update format

The stock firmware installs updates from a USB stick with SWUpdate 2019.11.
A factory image is a SWUpdate cpio archive (`newc` with CRC, `sw-description`
first) with these members:

| Member | Content | Written to |
| --- | --- | --- |
| `kernel` | Android boot image v2 (kernel and DTB, no ramdisk) | `bootA`/`bootB` |
| `rootfs` | SquashFS root | `rootfsA`/`rootfsB` |
| `uboot` | Vendor boot package (TOC1) | the boot package area |
| `cpio_item_md5` | MD5 sums of the other members | not checked |

There are no signatures. SWUpdate verifies each member's cpio checksum, and
rejects `sha256` fields because it was built without hash support.

The stock `master-server` accepts a file on the stick if its name contains
the printer's `board` U-Boot variable and `ota_img_V<version>`. `<version>`
is the text after `ota_img_V`, up to the last `.`. It must be newer than the
`version` variable, comparing each dot-separated field as one byte, or an
older version that is still at least the model's base version. The
installer runs `swupdate -e stable,now_A_next_B` or `stable,now_B_next_A`,
chosen by `boot_partition`, which writes the slot that is not running.

## This image

The file is `CR0CN200400C10_ota_img_V9.<YY>.<MM>.<DD>.<hh>.<mm>.img`, named
for the F021 board code and the image version (the flake's commit date,
`system.image.version`). The leading `9` puts it ahead of any factory
version. For another board code, build `ota.override { board = "…"; }`.

Like a factory image, each of the two modes writes `kernel` (here the
[shim](../u-boot/README.md#factory-boot-chain)) to the spare `bootA`/`bootB`
and `rootfs` to the matching `rootfsA`/`rootfsB`. It then sets
`boot_partition`, `root_partition`, `mmc_root` (`/dev/mmcblk0p6` or `p7`)
and `version`, and clears the `swu_*` variables. It has no `uboot` member,
so boot0 and the factory U-Boot stay as they are.

The partition labels stay as they are. The other slot keeps the stock
firmware until the next update.

The image also has a `k2-manifest` member: the sha256 of `sw-description`,
`kernel` and `rootfs`. The stock SWUpdate skips members its sw-description
doesn't name, as it does `cpio_item_md5`, and relies on the per-member cpio
CRC. On NixOS, `k2-update` checks the manifest before it installs anything,
then runs the same image with SWUpdate 2026.12, picking the mode from the
slot that is actually running (see
[Updates](../../modules/creality-k2/README.md#updates)).

**The stock updater picks its mode from `boot_partition`, not from the
running slot.** If a stock slot was booted once from the U-Boot prompt, the
saved environment names the other slot, and the stock updater overwrites the
running one. A preinstall script can't guard against this: SWUpdate runs
preinstall scripts only after streamed (`installed-directly`) images are
written, in 2019.11 and in 2026.12.

## Testing without a printer

The stock root filesystem's `/sbin/swupdate` runs under `qemu-arm` user
emulation. `swupdate -c -i FILE -e stable,now_A_next_B` checks an image
without installing it. For a full install, run it in a `bwrap` sandbox with
the stock root as `/` and plain files bound at `/dev/mmcblk0` and
`/dev/by-name/{bootB,rootfsB,env,env-redund}`. Then compare the files with
the image members and read the environment with the stock `fw_printenv`.
