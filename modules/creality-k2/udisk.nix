# The factory UDISK partition (p14) holds print data such as G-code files.
{ config, lib, ... }:
let
  cfg = config.hardware.creality-k2.udisk;
in
{
  options.hardware.creality-k2.udisk = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to mount the factory `UDISK` partition for print data.";
    };

    mountPoint = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/UDISK";
      description = "Where to mount `UDISK`. The default matches the stock firmware.";
    };
  };

  config = lib.mkIf cfg.enable {
    fileSystems.${cfg.mountPoint} = {
      device = "/dev/disk/by-partlabel/UDISK";
      fsType = "ext4";
      options = [
        "noatime"
        "nofail"
      ];
    };
  };
}
