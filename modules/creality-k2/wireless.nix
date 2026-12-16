{ config, lib, ... }:
let
  cfg = config.hardware.creality-k2.wifi;
  radio = config.boot.kernelPackages.callPackage ../../pkgs/aic8800.nix { };
in
{
  options.hardware.creality-k2.wifi.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Whether to build and load the out-of-tree AIC8800DC SDIO driver for the
      on-board radio and install its firmware at {file}`/etc/aic8800`.
      Configuring a client for `wlan0` is left to the system.
    '';
  };

  config = lib.mkIf cfg.enable {
    boot.extraModulePackages = [ radio ];
    environment.etc."aic8800".source = "${radio.firmware}/lib/firmware/aic8800";
  };
}
