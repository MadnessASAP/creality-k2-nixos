# Board support for the Creality K2 series (Allwinner T113-i).
#
# Importing this module configures the system for the board. It also imports
# the image-based appliance profile: the root slots are read-only SquashFS
# images without Nix, updated by replacing a whole slot image.
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  cfg = config.hardware.creality-k2;

  models = {
    f021 = {
      dts = ../../dts/sun8i-t113s-creality-k2.dts;
      dtb = "sun8i-t113s-creality-k2.dtb";
    };
  };
  model = models.${cfg.model};
in
{
  imports = [
    (modulesPath + "/profiles/image-based-appliance.nix")
    ./camera.nix
    ./images.nix
    ./kernel.nix
    ./printer.nix
    ./root.nix
    ./stock-config.nix
    ./slots.nix
    ./udisk.nix
    ./wireless.nix
  ];

  options.hardware.creality-k2 = {
    model = lib.mkOption {
      type = lib.types.enum (lib.attrNames models);
      default = "f021";
      description = ''
        K2-series hardware variant. `f021` is the eMMC-equipped K2 base model
        with a 480×800 MIPI DSI panel and 512 MiB DDR3.
      '';
    };

    deviceTree.name = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = model.dtb;
      defaultText = lib.literalMD "the DTB for {option}`hardware.creality-k2.model`";
      description = "File name of the board device tree blob built for the selected model.";
    };
  };

  config = {
    nixpkgs.hostPlatform = lib.mkDefault lib.systems.examples.armv7l-hf-multiplatform;

    # Nix is disabled by the appliance profile.
    nixpkgs.flake = {
      setFlakeRegistry = lib.mkDefault false;
      setNixPath = lib.mkDefault false;
    };

    boot = {
      loader.grub.enable = false;
      loader.generic-extlinux-compatible.enable = true;
      consoleLogLevel = lib.mkDefault 7;
      kernelParams = [
        "console=ttyS0,115200n8"
        "console=tty0"
        "fbcon=rotate:1" # Native portrait panel mounted in landscape.
        # A 16 bpp framebuffer: HelixScreen draws RGB565 on the K2 and would
        # otherwise convert every frame to the default 32 bpp.
        "video=DSI-1:480x800-16"
      ];
    };

    hardware.deviceTree = {
      enable = true;
      name = cfg.deviceTree.name;
      dtbSource = pkgs.buildPackages.stdenv.mkDerivation {
        name = "k2-device-tree";
        src = config.boot.kernelPackages.kernel.src;
        nativeBuildInputs = [ pkgs.buildPackages.dtc ];
        dontConfigure = true;
        dontInstall = true;
        dontFixup = true;
        buildPhase = ''
          mkdir -p "$out"
          "$CC" -E -nostdinc -undef -D__DTS__ -DK2_LINUX -x assembler-with-cpp \
            -I arch/arm/boot/dts/allwinner -I scripts/dtc/include-prefixes \
            ${model.dts} \
            | dtc -I dts -O dtb -o "$out/${cfg.deviceTree.name}"
        '';
      };
    };

    # The restart handler still works; the watchdog cannot arm the default 10-minute timer.
    systemd.settings.Manager.RebootWatchdogSec = lib.mkDefault "0";
  };
}
