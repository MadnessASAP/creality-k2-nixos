# Use the stock firmware's configuration, visible through the stock OverlayFS
# layer (see root.nix), for Wi-Fi, SSH and the hostname. Changes made from
# NixOS copy up into the NixOS overlay and do not affect the stock firmware.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.creality-k2.stockConfig;
  sshCfg = config.services.openssh;

  wpaConfig = "/etc/wifi/wpa_supplicant/wpa_supplicant.conf";
  # Host key types the stock dropbear server generates.
  dropbearKeyTypes = [
    "ed25519"
    "rsa"
  ];
  importedHostKeys = lib.filter (k: lib.elem (k.type or null) dropbearKeyTypes) sshCfg.hostKeys;
in
{
  options.services.creality-k2.stockConfig = {
    enable = lib.mkEnableOption "use of the stock firmware's Wi-Fi, SSH and hostname configuration";

    wifi.enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.enable && config.hardware.creality-k2.wifi.enable;
      defaultText = lib.literalExpression "config.services.creality-k2.stockConfig.enable && config.hardware.creality-k2.wifi.enable";
      description = ''
        Whether to run wpa_supplicant on `wlan0` with the stock
        {file}`${wpaConfig}` and configure `wlan0` for DHCP. The file is
        created if missing. wpa_supplicant never writes it (`update_config=0`),
        so the stock file stays in effect until it is edited from NixOS, which
        creates a NixOS copy. `wpa_cli save_config` has no effect.
      '';
    };

    ssh.enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.enable;
      defaultText = lib.literalExpression "config.services.creality-k2.stockConfig.enable";
      description = ''
        Whether to enable OpenSSH with key-only root login, accept the stock
        {file}`/etc/dropbear/authorized_keys` for root, and import the stock
        dropbear host keys when no OpenSSH host key of that type exists.
      '';
    };

    hostname.enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.enable;
      defaultText = lib.literalExpression "config.services.creality-k2.stockConfig.enable";
      description = ''
        Whether to use the stock {file}`/etc/hostname` by leaving
        {option}`networking.hostName` empty.
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.wifi.enable || cfg.ssh.enable || cfg.hostname.enable) {
      assertions = [
        {
          assertion = config.boot.creality-k2.root.enable && config.boot.creality-k2.root.stockLayer.enable;
          message = "services.creality-k2.stockConfig requires boot.creality-k2.root.stockLayer.enable.";
        }
      ];
    })

    (lib.mkIf cfg.wifi.enable {
      networking.supplicant.wlan0 = {
        # Not writable: any write, even an atime update, copies the stock file
        # up into the NixOS overlay and hides later stock changes. The stock
        # file stays authoritative until it is edited from NixOS.
        configFile.path = wpaConfig;
        # Read after the stock file, so these settings take precedence. The
        # stock file sets update_config=1, and wpa_supplicant would otherwise
        # save on startup (for example after generating a DIK).
        extraConf = ''
          ctrl_interface=/run/wpa_supplicant/control
          update_config=0
        '';
      };
      systemd.services.supplicant-wlan0 = {
        preStart = lib.mkBefore ''
          if [ ! -e ${wpaConfig} ]; then
            install -d -m 0755 ${dirOf wpaConfig}
            (umask 077 && touch ${wpaConfig})
          fi
          # nixpkgs' wpa_cli looks for daemon sockets in control/ and binds
          # its client socket in client/.
          install -d -m 0770 /run/wpa_supplicant/client
        '';
        # Start on device discovery so a missing radio does not delay the boot.
        wantedBy = lib.mkForce [ "sys-subsystem-net-devices-wlan0.device" ];
      };
      systemd.network.networks."30-wlan0" = {
        matchConfig.Name = "wlan0";
        networkConfig.DHCP = "yes";
        linkConfig.RequiredForOnline = "no";
      };
    })

    (lib.mkIf cfg.ssh.enable {
      services.openssh = {
        enable = true;
        settings = {
          PermitRootLogin = lib.mkDefault "prohibit-password";
          PasswordAuthentication = lib.mkDefault false;
          KbdInteractiveAuthentication = lib.mkDefault false;
        };
        # Scope the stock dropbear keys to root.
        extraConfig = lib.mkAfter ''
          Match User root
            AuthorizedKeysFile ${toString sshCfg.authorizedKeysFiles} /etc/dropbear/authorized_keys
        '';
      };

      systemd.services.k2-stock-ssh-host-keys = {
        description = "Import stock dropbear SSH host keys";
        wantedBy = [ "sshd-keygen.service" ];
        before = [ "sshd-keygen.service" ];
        serviceConfig.Type = "oneshot";
        path = [
          pkgs.dropbear
          sshCfg.package
        ];
        script = lib.concatMapStrings (k: ''
          src=/etc/dropbear/dropbear_${k.type}_host_key
          dst=${lib.escapeShellArg k.path}
          if [ ! -s "$dst" ] && [ -s "$src" ]; then
            install -d -m 0755 "$(dirname "$dst")"
            (umask 077 && dropbearconvert dropbear openssh "$src" "$dst.tmp")
            ssh-keygen -y -f "$dst.tmp" > "$dst.pub.tmp"
            mv "$dst.pub.tmp" "$dst.pub"
            mv "$dst.tmp" "$dst"
          fi
        '') importedHostKeys;
      };
    })

    (lib.mkIf cfg.hostname.enable {
      networking.hostName = lib.mkDefault "";
    })
  ];
}
