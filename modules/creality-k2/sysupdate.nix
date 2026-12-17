# A/B root slot updates with systemd-sysupdate.
#
# systemd-sysupdate writes new rootfs images from a local directory into the
# spare factory slot (rootfsA p6 or rootfsB p7) and stores the image version
# in the slot's GPT label. At shutdown, k2-boot-select copies the newest NixOS
# slot's shim to its boot partition and points the stock U-Boot environment
# (root_partition/boot_partition, shared with the stock firmware's updater)
# at that slot.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.creality-k2.sysupdate;
  inherit (config.system.image) id version;

  # Factory slot partition numbers.
  slots = {
    A = 6;
    B = 7;
  };

  # Only the environment tools: the full ubootTools closure includes Python.
  fwEnvTools =
    pkgs.runCommand "fw-env-tools-${pkgs.ubootTools.version}"
      {
        disallowedReferences = [ pkgs.ubootTools ];
        meta.mainProgram = "fw_printenv";
      }
      ''
        install -Dm755 ${pkgs.ubootTools}/bin/fw_printenv "$out/bin/fw_printenv"
        ln -s fw_printenv "$out/bin/fw_setenv"
      '';

  sfdisk = "${pkgs.util-linux}/bin/sfdisk";
  fwPrintenv = "${fwEnvTools}/bin/fw_printenv";
  fwSetenv = "${fwEnvTools}/bin/fw_setenv";

  bootSelect = pkgs.writeShellScript "k2-boot-select" ''
    set -euo pipefail

    device=${lib.escapeShellArg cfg.device}
    prefix=${lib.escapeShellArg "${id}_"}
    current=${lib.escapeShellArg version}

    slot_part() {
      case "$1" in
        A) echo ${toString slots.A} ;;
        B) echo ${toString slots.B} ;;
        *) return 1 ;;
      esac
    }

    # Label the booted slot with its own version, so systemd-sysupdate
    # recognizes and protects it, e.g. after a manual first install.
    label_booted() {
      local slot= arg
      for arg in $(</proc/cmdline); do
        case "$arg" in
          k2.slot=*) slot="''${arg#k2.slot=}" ;;
          root=/dev/mmcblk0p6) slot=A ;;
          root=/dev/mmcblk0p7) slot=B ;;
        esac
      done
      local part label
      part=$(slot_part "$slot") || return 0
      label=$(${sfdisk} --part-label "$device" "$part")
      if [ "$label" != "$prefix$current" ]; then
        echo "Labelling booted slot $slot (p$part) $prefix$current, was '$label'"
        ${sfdisk} --no-reread --no-tell-kernel --part-label "$device" "$part" "$prefix$current"
      fi
    }

    # Point the stock U-Boot environment at the newest NixOS slot, if that
    # is newer than the running system.
    select_newest() {
      local best= bestSlot= slot part label v
      for slot in A B; do
        part=$(slot_part "$slot")
        label=$(${sfdisk} --part-label "$device" "$part") || continue
        case "$label" in
          "$prefix"*) v="''${label#"$prefix"}" ;;
          *) continue ;;
        esac
        if [[ -z "$best" || "$v" > "$best" ]]; then
          best=$v
          bestSlot=$slot
        fi
      done

      if [[ -z "$best" || ! "$best" > "$current" ]]; then
        return 0
      fi
      if [ "$(${fwPrintenv} -n root_partition 2>/dev/null || true)" = "rootfs$bestSlot" ] &&
         [ "$(${fwPrintenv} -n boot_partition 2>/dev/null || true)" = "boot$bestSlot" ]; then
        return 0
      fi
      if ! install_shim "$bestSlot"; then
        echo "Not selecting slot $bestSlot: the factory U-Boot could not start it" >&2
        return 0
      fi
      echo "Selecting slot $bestSlot ($prefix$best) for the next boot"
      printf 'boot_partition boot%s\nroot_partition rootfs%s\n' "$bestSlot" "$bestSlot" |
        ${fwSetenv} -s -
    }

    # Whether the factory boot0 at 8 KiB is active, so that the factory
    # U-Boot starts the shim in bootA/bootB rather than mainline U-Boot
    # starting NixOS directly.
    factory_boot0() {
      [ "$(dd if="$device" bs=1 skip=8196 count=8 status=none)" = eGON.BT0 ]
    }

    # Copy the slot's shim (/boot/k2-stock-boot.img in its rootfs) to its
    # boot partition: rootfsA (p6) pairs with bootA (p4), rootfsB with bootB.
    install_shim() {
      local part bootpart mnt shim rc=0
      part=$(slot_part "$1")
      bootpart=$((part - 2))
      mnt=$(mktemp -d)
      if ! mount -t squashfs -o ro "''${device}p$part" "$mnt"; then
        rmdir "$mnt"
        return 1
      fi
      shim=$mnt/boot/k2-stock-boot.img
      if [ -f "$shim" ]; then
        if ! cmp -s -n "$(stat -c %s "$shim")" "$shim" "''${device}p$bootpart"; then
          echo "Writing the shim of slot $1 to boot$1 (p$bootpart)"
          dd if="$shim" of="''${device}p$bootpart" bs=1M conv=fsync status=none || rc=1
        fi
      elif factory_boot0; then
        echo "Slot $1 has no /boot/k2-stock-boot.img" >&2
        rc=1
      fi
      umount "$mnt"
      rmdir "$mnt"
      return $rc
    }

    case "''${1:-}" in
      start) label_booted ;;
      stop) select_newest ;;
      *) echo "usage: $0 start|stop" >&2; exit 2 ;;
    esac
  '';
in
{
  options.services.creality-k2.sysupdate = {
    enable = lib.mkEnableOption "A/B root slot updates with systemd-sysupdate" // {
      description = ''
        Whether to install root slot images with systemd-sysupdate. Images
        named `''${system.image.id}_<version>.squashfs` are taken from
        {option}`services.creality-k2.sysupdate.sourceDirectory` and written to
        the spare slot, whose GPT label then records the version. At shutdown
        the stock U-Boot environment is pointed at the newest slot. Requires
        {option}`system.image.version`.
      '';
    };

    sourceDirectory = lib.mkOption {
      type = lib.types.str;
      default = "${config.hardware.creality-k2.udisk.mountPoint}/updates";
      defaultText = lib.literalExpression ''"''${config.hardware.creality-k2.udisk.mountPoint}/updates"'';
      description = "Local directory that holds rootfs images to install.";
    };

    device = lib.mkOption {
      type = lib.types.str;
      default = "/dev/mmcblk0";
      description = "Whole-disk block device holding the factory GPT.";
    };

    partitionType = lib.mkOption {
      type = lib.types.str;
      default = "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7";
      description = ''
        GPT partition type of the root slots. Every factory partition has
        this type, so systemd-sysupdate only uses a slot whose label is
        `_empty` or matches `''${system.image.id}_<version>`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = version != null && builtins.match "[0-9]+" version != null;
        message = ''
          services.creality-k2.sysupdate needs system.image.version to be a
          fixed-width decimal number, such as a flake's lastModifiedDate.
        '';
      }
      {
        assertion = config.boot.creality-k2.root.enable;
        message = "services.creality-k2.sysupdate needs boot.creality-k2.root.enable.";
      }
    ];

    system.image.id = lib.mkDefault "nixos-k2";

    systemd.sysupdate = {
      enable = true;
      transfers."10-rootfs" = {
        Transfer.ProtectVersion = "%A";
        Source = {
          Type = "regular-file";
          Path = cfg.sourceDirectory;
          MatchPattern = "${id}_@v.squashfs";
        };
        Target = {
          Type = "partition";
          # The root is an OverlayFS, so Path=auto cannot find the disk.
          Path = cfg.device;
          MatchPartitionType = cfg.partitionType;
          MatchPattern = "${id}_@v";
          InstancesMax = 2;
        };
      };
    };

    # Create the source directory once its file system (e.g. UDISK) is mounted.
    systemd.services.systemd-sysupdate-update = {
      unitConfig.RequiresMountsFor = [ cfg.sourceDirectory ];
      serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${cfg.sourceDirectory}";
    };
    systemd.services.systemd-sysupdated = {
      unitConfig.RequiresMountsFor = [ cfg.sourceDirectory ];
      serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${cfg.sourceDirectory}";
    };

    # The stock firmware's redundant U-Boot environment.
    environment.etc."fw_env.config".text = ''
      /dev/disk/by-partlabel/env        0x0 0x20000
      /dev/disk/by-partlabel/env-redund 0x0 0x20000
    '';
    environment.systemPackages = [
      fwEnvTools
      # systemd installs systemd-sysupdate outside PATH. Use it instead of
      # `updatectl update`: systemd 262's updatectl passes a 32-bit flags
      # argument where D-Bus expects 64 bits, which fails on armv7l.
      (pkgs.runCommand "systemd-sysupdate-bin" { } ''
        mkdir -p "$out/bin"
        ln -s ${config.systemd.package}/lib/systemd/systemd-sysupdate "$out/bin/"
      '')
    ];

    systemd.services.k2-boot-select = {
      description = "Label the booted K2 slot and select the newest slot for the next boot";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      # Stop, and so select the next slot, after any running update stops.
      before = [
        "systemd-sysupdate-update.service"
        "systemd-sysupdated.service"
      ];
      path = [
        pkgs.util-linux
        pkgs.diffutils
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${bootSelect} start";
        ExecStop = "${bootSelect} stop";
      };
    };
  };
}
