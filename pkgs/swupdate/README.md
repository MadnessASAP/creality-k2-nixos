# SWUpdate

[SWUpdate](https://github.com/sbabic/swupdate) 2026.12.1 and
[libubootenv](https://github.com/sbabic/libubootenv) 0.3.8, neither of which
is in nixpkgs. `k2-update` (see
[Updates](../../modules/creality-k2/README.md#updates)) runs it to install the
flake's [`ota`](../ota/README.md) image, the file the stock SWUpdate 2019.11
installs, and factory images.

`k2_defconfig` and one patch keep what these images need and nothing else:

- the libconfig parser for `sw-description`,
- the `raw` handler for the `installed-directly` `kernel` and `rootfs`
  members,
- the bootloader handler, with the U-Boot interface on libubootenv and
  `/etc/fw_env.config`, for the `bootenv` section,
- an `awuboot` handler (`awuboot-dummy.patch`) for factory images' `uboot`
  member. Allwinner's handler, from its Tina SDK, rewrites the factory
  U-Boot package; this one reads the member and discards it, so the factory
  U-Boot the shim relies on stays as it is. `k2-update` refuses an image
  whose U-Boot differs from the installed one,

with no web server, downloader, Lua, compression or signature support. The
image has no sha256 fields because the stock SWUpdate rejects them;
`k2-update` checks its `cpio_item_md5` instead.

libubootenv also provides the `fw_printenv` and `fw_setenv` that `k2-slot`
uses.

Check an image on the build machine without installing it:

```sh
nix build --impure --expr 'with import <nixpkgs> {}; callPackage ./pkgs/swupdate {}'
TMPDIR=$(mktemp -d)/ result/bin/swupdate -c -e stable,now_A_next_B -i CR0CN200400C10_ota_img_V….img
```
