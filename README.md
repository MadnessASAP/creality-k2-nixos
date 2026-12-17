# creality-k2-nixos

NixOS for the Creality K2 3D printer. A Nix flake cross-builds a NixOS image
for the K2 base model (F021: Allwinner T113-i, 512 MiB DDR3, eMMC). The image
runs Kalico, Moonraker, Fluidd and HelixScreen on the printer's own board,
and streams the chamber camera with go2rtc.
It installs from a USB stick through the stock firmware's updater, into the
spare A/B slot, and leaves the stock firmware and bootloaders in place.

> [!CAUTION]
> **This is VERY EXPERIMENTAL.** It is only known to install and boot on a
> single K2 base printer (F021, board `CR0CN200400C10`) running stock firmware
> 1.1.8.3. Other models, boards and firmware versions are untested. The Kalico
> printer configuration for the K2 base is a best guess; check it before
> printing. Have a UART connection and a way back to stock before you try it.

See [INSTALL.md](INSTALL.md) to install it.

## What's in the image

| Software | Version | Source |
| --- | --- | --- |
| NixOS, systemd | 27.05, systemd 262 | [nixpkgs](https://github.com/NixOS/nixpkgs) `nixos-unstable`, pinned in `flake.lock` |
| Linux | 6.18 | nixpkgs' mainline kernel, `sunxi_defconfig`, with two local patches in [`patches/`](patches) (D1 DSI clock, F021 ST7701 panel) and the board device tree in [`dts/`](dts) |
| U-Boot | 2026.10 | nixpkgs' mainline U-Boot with local patches and configs in [`pkgs/u-boot`](pkgs/u-boot) |
| AIC8800DC Wi-Fi driver and firmware | `5a7b23b` | [radxa-pkg/aic8800](https://github.com/radxa-pkg/aic8800), SDIO driver with its Debian patches |
| Kalico | `caae077` | [Jacob10383/kalico](https://github.com/Jacob10383/kalico), the K2 fork from the [K2 custom firmware](https://github.com/Jacob10383/k2-plus-custom-firmware) project, built with nixpkgs' `klipper` derivation |
| Kalico printer configs | `3f30133` | Jacob10383/kalico: `config/k2-base` (from the `k2-base-combo` branch, a best guess), `k2` and `k2-pro` |
| Moonraker | 0.10.0 | nixpkgs |
| Fluidd (or Mainsail) | 1.36.2 | nixpkgs |
| go2rtc | 1.10.0 | nixpkgs, H264 passthrough from the chamber camera |
| HelixScreen | 1.1.4 | [prestonbrown/helixscreen](https://github.com/prestonbrown/helixscreen), built from source with upstream's `k2` target |

Not replaced: the factory boot0, OP-TEE and U-Boot, which start the image,
and the Creality MCU firmware, which Kalico drives as it is.

## Artifacts

All packages are cross-compiled for `armv7l-hf` from `x86_64-linux` or
`aarch64-linux`. CI builds these on every push and uploads them as workflow
artifacts (see [`.github/workflows`](.github/workflows/README.md)).

| Package | What it is |
| --- | --- |
| `ota` | Stock-firmware update file, `CR0CN200400C10_ota_img_V9.<YY>.<MM>.<DD>.<hh>.<mm>.img`. Install it from a USB stick on the stock firmware, or with `k2-update` on NixOS, to put NixOS in the spare slot. It writes the `rootfs` and the `boot` shim, and nothing else. See [`pkgs/ota`](pkgs/ota/README.md). |
| `rootfs` | The NixOS root: a read-only SquashFS partition image for `rootfsA` (p6) or `rootfsB` (p7), at most 300 MiB, with the kernel, initrd and DTB under `/boot`. |
| `uboot` | Mainline U-Boot with SPL, an **optional** replacement for the factory boot0. The default install does not use it. See [`pkgs/u-boot`](pkgs/u-boot/README.md). |
| `boot` | The shim for `bootA`/`bootB`: mainline U-Boot packaged as a stock-style Android boot image, which the factory U-Boot starts in place of a kernel. Included in `ota` and in `rootfs`. |

```sh
nix build .#ota    --out-link k2-ota
nix build .#rootfs --out-link k2-rootfs.squashfs
nix build .#uboot  --out-link k2-u-boot
```

The flake also provides `nixosModules.creality-k2` for building your own
system, `nixosConfigurations.creality-k2` (the reference image above),
`packages.{kalico,kalico-config,helixscreen}`, and `overlays.default`.

## Documentation

- [INSTALL.md](INSTALL.md): first install, first boot, returning to stock,
  recovery.
- [`modules/creality-k2`](modules/creality-k2/README.md): using the module,
  options, root filesystem, stock configuration, printer stack, updates.
- [`pkgs/u-boot`](pkgs/u-boot/README.md): the factory boot chain, the shim,
  mainline SPL bring-up and factory loader recovery.
- [`pkgs/ota`](pkgs/ota/README.md): the stock update format.
- [`pkgs/swupdate`](pkgs/swupdate/README.md): SWUpdate for `k2-update`.
- [`.github/workflows`](.github/workflows/README.md): CI and its Nix cache.

## License

[MIT](LICENSE). The packaged software keeps its own licenses.
