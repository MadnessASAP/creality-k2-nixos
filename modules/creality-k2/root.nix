# Root filesystem layout for the factory A/B eMMC slots. The OverlayFS layers are:
#
#   upper   <rootfs_data>/<overlayDirectory>/upper   NixOS state, shared by both slots
#   lower   rootfsA (p6) or rootfsB (p7)              read-only NixOS SquashFS image
#   lower   <rootfs_data>/upper                       stock firmware's overlay, read-only
#
# The stock layer is at the bottom, so the NixOS image wins on conflicts and
# stock whiteouts have nothing beneath them to hide. NixOS writes copy up into
# its own upper directory; the stock configuration is never modified.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.boot.creality-k2.root;

  layers = "/run/initramfs/k2";
  lower = "${layers}/lower";
  stock = "${layers}/stock";
  data = "${layers}/data";
  overlay = "${data}/${cfg.overlayDirectory}";
in
{
  options.boot.creality-k2.root = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether to boot from a factory `rootfsA`/`rootfsB` slot with a
        persistent OverlayFS on the shared `rootfs_data` partition. The slot comes from the
        `k2.slot=A|B` kernel parameter, or from the stock `root=` argument. Slots
        are addressed by partition number (p6 and p7), since
        systemd-sysupdate keeps image versions in their GPT labels.
        When disabled, the system must define its own root filesystem.
      '';
    };

    dataDevice = lib.mkOption {
      type = lib.types.str;
      default = "/dev/disk/by-partlabel/rootfs_data";
      description = ''
        ext4 block device holding the NixOS OverlayFS upper and work
        directories. The default is the factory `rootfs_data` partition (p10),
        which both slots share and which the stock firmware uses as `/overlay`.
      '';
    };

    stockLayer.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether to add the stock firmware's overlay (`upper/` on
        {option}`boot.creality-k2.root.dataDevice`) as the bottom, read-only
        OverlayFS layer. Stock configuration such as
        {file}`/etc/wifi/wpa_supplicant/wpa_supplicant.conf`,
        {file}`/etc/dropbear/authorized_keys` and {file}`/etc/hostname` then
        appears at its usual path. NixOS changes copy up into the NixOS upper
        directory and leave the stock files intact. If the partition has no
        `upper/` directory, an empty layer is used instead.
      '';
    };

    overlayDirectory = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9._-][A-Za-z0-9._/-]*";
      default = ".nixos-k2-overlay";
      description = ''
        Directory, relative to the root of {option}`boot.creality-k2.root.dataDevice`,
        that holds the NixOS `upper` and `work` OverlayFS directories. It must
        not be, or be inside, the stock firmware's `upper` or `work` directory. It may contain
        only letters, digits, `.`, `_`, `-` and `/`, since it appears in mount options.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.kernelParams = [
      "rw"
      # Expanded by U-Boot's extlinux parser.
      "k2.slot=\${k2_slot}"
    ];
    boot.initrd = {
      # The kernel has the complete eMMC-to-overlay path built in.
      includeDefaultModules = false;
      availableKernelModules = lib.mkForce [ ];
      services.lvm.enable = false;
      compressor = "xz";
      compressorArgs = lib.mkForce [
        "-9e"
        "--check=crc32"
      ];
      systemd = {
        package = pkgs.systemdMinimal;
        suppressedUnits = [
          "systemd-bsod.service"
          "systemd-vconsole-setup.service"
        ];
        suppressedStorePaths = [
          "${pkgs.systemdMinimal}/lib/systemd/systemd-bsod"
          "${pkgs.systemdMinimal}/lib/systemd/systemd-vconsole-setup"
        ];
      };
    };

    assertions = [
      {
        assertion =
          let
            top = lib.head (lib.splitString "/" cfg.overlayDirectory);
          in
          !(lib.elem top [
            "upper"
            "work"
            "."
            ".."
          ]);
        message = "boot.creality-k2.root.overlayDirectory must not overlap the stock firmware's upper/ or work/ directories.";
      }
    ];

    # The persistent journal shares the small rootfs_data partition with stock.
    services.journald.settings.Journal.SystemMaxUse = lib.mkDefault "16M";

    fileSystems."/" = {
      device = "overlay";
      fsType = "overlay";
      options = [ "rw" ];
    };

    # OverlayFS layer options are only set on the initial mount. Do not put
    # them in the stage-2 fstab, where systemd would try to reapply them.
    boot.initrd.systemd.root = null;
    # The native sysroot.mount below owns the initrd root. With stock root=
    # arguments, a second root entry in the initrd fstab trips the generator.
    boot.initrd.systemd.managerEnvironment.SYSTEMD_SYSROOT_FSTAB = lib.mkForce "/dev/null";
    boot.initrd.systemd.services.initrd-parse-etc.environment.SYSTEMD_SYSROOT_FSTAB =
      lib.mkForce "/dev/null";
    # The stock bootloader passes rdinit=/rdinit and init=/init.
    boot.initrd.systemd.contents."/rdinit".source = config.boot.initrd.systemd.contents."/init".source;
    boot.initrd.systemd.mounts = [
      {
        what = "overlay";
        where = "/sysroot";
        type = "overlay";
        options = lib.concatStringsSep "," [
          "rw"
          "lowerdir=${lower}:${stock}"
          "upperdir=${overlay}/upper"
          "workdir=${overlay}/work"
          "index=off"
          "metacopy=off"
          "redirect_dir=off"
        ];
        requiredBy = [ "initrd-root-fs.target" ];
        before = [ "initrd-root-fs.target" ];
        unitConfig.DefaultDependencies = false;
      }
    ];

    boot.initrd.systemd.services.k2-root-layers = {
      description = "Mount the selected K2 rootfs and rootfs_data overlay layers";
      requiredBy = [ "sysroot.mount" ];
      before = [ "sysroot.mount" ];
      after = [ "systemd-udevd.service" ];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [
        config.boot.initrd.systemd.package
        config.boot.initrd.systemd.package.util-linux
        pkgs.coreutils
      ];
      script = ''
        slot=
        rootDevice=
        for arg in $(cat /proc/cmdline); do
          case "$arg" in
            k2.slot=*) slot="''${arg#k2.slot=}" ;;
            root=*) rootDevice="''${arg#root=}" ;;
          esac
        done
        case "$slot" in
          A) rootDevice=/dev/mmcblk0p6 ;;
          B) rootDevice=/dev/mmcblk0p7 ;;
          "")
            case "$rootDevice" in
              /dev/mmcblk0p6|/dev/mmcblk0p7) ;;
              *) echo "Expected root=/dev/mmcblk0p6 or root=/dev/mmcblk0p7" >&2; exit 1 ;;
            esac
            ;;
          *) echo "Expected k2.slot=A or k2.slot=B" >&2; exit 1 ;;
        esac

        dataDevice=${lib.escapeShellArg cfg.dataDevice}
        udevadm wait --timeout=30 "$rootDevice" "$dataDevice"
        install -d -m 0755 ${lower} ${data} ${stock}
        mount -t squashfs -o ro "$rootDevice" ${lower}
        mount -t ext4 -o rw,noatime "$dataDevice" ${data}
        if ${lib.boolToString cfg.stockLayer.enable} && [ -d ${data}/upper ]; then
          mount --bind ${data}/upper ${stock}
          mount -o remount,bind,ro ${stock}
        else
          mount -t tmpfs -o ro,mode=0755,size=4k none ${stock}
        fi
        install -d -m 0700 ${overlay} ${overlay}/work
        # OverlayFS takes the merged root directory's permissions from upper.
        install -d -m 0755 ${overlay}/upper
      '';
    };
  };
}
