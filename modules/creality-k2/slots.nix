# A/B root slots and updates, shared with the stock firmware.
#
# The factory slots keep their labels (rootfsA p6, rootfsB p7, bootA p4,
# bootB p5): the factory U-Boot loads boot_partition by name and builds the
# stock kernel's /dev/by-name from them. Updates are the same OTA image the
# stock firmware installs (pkgs/ota), or a stock firmware image, installed
# with SWUpdate into the slot that isn't running:
#
# - k2-update [IMAGE] checks an image's cpio_item_md5, runs SWUpdate with the
#   selection for the running slot, re-reads what it wrote and asks to
#   reboot. Updates only ever start by hand.
# - k2-slot [status | select A|B] shows what each slot holds and points the
#   shared U-Boot environment at one.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.creality-k2.update;

  libubootenv = pkgs.callPackage ../../pkgs/swupdate/libubootenv.nix { };
  swupdate = pkgs.callPackage ../../pkgs/swupdate { inherit libubootenv; };

  runtimeInputs = [
    libubootenv
    pkgs.coreutils
    pkgs.diffutils
    pkgs.gawk
    pkgs.gnugrep
    pkgs.gnused
    pkgs.util-linux
  ];

  k2-slot = pkgs.writeShellApplication {
    name = "k2-slot";
    inherit runtimeInputs;
    text = ''
      device=${lib.escapeShellArg cfg.device}
    ''
    + builtins.readFile ./slots/lib.sh
    + builtins.readFile ./slots/k2-slot.sh;
  };

  k2-update = pkgs.writeShellApplication {
    name = "k2-update";
    runtimeInputs = runtimeInputs ++ [ swupdate ];
    text = ''
      device=${lib.escapeShellArg cfg.device}
      image_dirs=(${lib.escapeShellArgs cfg.imageDirectories})
      usb_mount_dir=/run/k2-update
    ''
    + builtins.readFile ./slots/lib.sh
    + builtins.readFile ./slots/k2-update.sh;
  };
in
{
  options.services.creality-k2.update = {
    enable = lib.mkEnableOption "A/B root slot updates with SWUpdate" // {
      description = ''
        Whether to install `k2-update` and `k2-slot`. `k2-update` installs
        the flake's `ota` image, the same file the stock firmware installs
        from a USB stick, into the slot that isn't running. `k2-slot` shows
        and selects the boot slot. Updates only start by hand.
      '';
    };

    imageDirectories = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "${config.hardware.creality-k2.udisk.mountPoint}/updates" ];
      defaultText = lib.literalExpression ''[ "''${config.hardware.creality-k2.udisk.mountPoint}/updates" ]'';
      description = ''
        Directories where `k2-update` looks for `*_ota_img_V*.img` images,
        besides USB sticks.
      '';
    };

    device = lib.mkOption {
      type = lib.types.str;
      default = "/dev/mmcblk0";
      description = "Whole-disk block device holding the factory GPT.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.boot.creality-k2.root.enable;
        message = "services.creality-k2.update needs boot.creality-k2.root.enable.";
      }
    ];

    system.image.id = lib.mkDefault "nixos-k2";

    # The stock firmware's redundant U-Boot environment.
    environment.etc."fw_env.config".text = ''
      /dev/disk/by-partlabel/env        0x0 0x20000
      /dev/disk/by-partlabel/env-redund 0x0 0x20000
    '';

    # The OTA image names its targets as on the stock firmware:
    # /dev/by-name/bootA, /dev/by-name/rootfsB, ...
    services.udev.extraRules = ''
      SUBSYSTEM=="block", KERNEL=="${lib.removePrefix "/dev/" cfg.device}p*", ENV{ID_PART_ENTRY_NAME}=="?*", SYMLINK+="by-name/$env{ID_PART_ENTRY_NAME}"
    '';

    environment.systemPackages = [
      k2-slot
      k2-update
      libubootenv
    ];
  };
}
