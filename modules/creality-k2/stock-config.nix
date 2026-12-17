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
        created if missing. Unless {option}`wifi.writable` is set,
        wpa_supplicant never writes it (`update_config=0`), so the stock file
        stays in effect until it is edited from NixOS, which creates a NixOS
        copy, and `wpa_cli save_config` has no effect.

        Members of the `netdev` group may use the control socket in
        {file}`/run/wpa_supplicant/control`.
      '';
    };

    wifi.writable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether wpa_supplicant saves network changes made over its control
        socket (`SAVE_CONFIG`, from `wpa_cli` or HelixScreen). The first save
        copies the stock file into the NixOS overlay, after which changes made
        from the stock firmware no longer reach NixOS.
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
        # Not writable in nixpkgs' sense: its preStart touches the file, and any
        # write, even an atime update, copies the stock file up into the NixOS
        # overlay and hides later stock changes.
        configFile.path = wpaConfig;
        # Read after the stock file, so these settings take precedence. The
        # stock file sets update_config=1, and wpa_supplicant would otherwise
        # save on startup (for example after generating a DIK) even when
        # wifi.writable is off.
        extraConf = ''
          ctrl_interface=DIR=/run/wpa_supplicant/control GROUP=netdev
          update_config=${if cfg.wifi.writable then "1" else "0"}
        '';
      };
      users.groups.netdev = { };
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
        # network-online.target means Wi-Fi has an address. Only units that
        # pull it in wait (up to the wait-online timeout without a radio).
        linkConfig.RequiredForOnline = "routable";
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
