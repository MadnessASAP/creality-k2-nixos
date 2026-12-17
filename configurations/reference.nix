# The flake's appliance image: board support, the stock firmware's Wi-Fi, SSH
# and hostname configuration from rootfs_data, A/B updates with k2-update
# from /mnt/UDISK/updates or a USB stick, the Kalico/Moonraker/HelixScreen
# printer stack, and root autologin on the serial console for recovery.
{ lib, ... }:
{
  nixpkgs.buildPlatform = lib.mkDefault "x86_64-linux";

  services.creality-k2.stockConfig.enable = true;
  services.creality-k2.update.enable = true;
  services.creality-k2.printer.enable = true;

  # Physical console access is the recovery path when the network is unusable.
  services.getty.autologinUser = "root";
  # The appliance profile makes users immutable, and root has no password.
  users.allowNoPasswordLogin = true;

  system.stateVersion = "26.11";
}
