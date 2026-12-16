# The printer stack: Kalico (Jacob10383's K2 fork) talking to the stock MCU
# firmware over ttyS2/ttyS3/ttyS5, Moonraker, a web interface and HelixScreen
# on the built-in panel.
#
# The printer configuration is mutable and lives on UDISK. On first start it
# is seeded from Jacob10383's tree for the selected model; after that it
# belongs to the user (SAVE_CONFIG, the web interface's editor).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.creality-k2.printer;
  udisk = config.hardware.creality-k2.udisk;

  kalico = pkgs.callPackage ../../pkgs/kalico { };
  kalicoConfig = pkgs.callPackage ../../pkgs/kalico/config.nix { };
  helixscreen = pkgs.callPackage ../../pkgs/helixscreen { };

  configDir = "${cfg.dataDir}/config";
  seed = "${kalicoConfig}/${cfg.model}";
  user = config.services.moonraker.user;
  group = config.services.moonraker.group;
in
{
  options.services.creality-k2.printer = {
    enable = lib.mkEnableOption "the Kalico, Moonraker and HelixScreen printer stack";

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "${udisk.mountPoint}/kalico/printer_data";
      defaultText = lib.literalExpression ''"''${config.hardware.creality-k2.udisk.mountPoint}/kalico/printer_data"'';
      description = ''
        Moonraker's data directory: `config/`, `gcodes/`, `logs/` and the
        database. It is kept apart from the stock firmware's
        `/mnt/UDISK/printer_data`, whose configuration is for Creality's
        Klipper and doesn't work with Kalico.
      '';
    };

    model = lib.mkOption {
      type = lib.types.enum [
        "k2-base"
        "k2"
        "k2-pro"
      ];
      default = "k2-base";
      description = ''
        Configuration tree that seeds an empty config directory: `k2-base`
        (base K2, a best guess), `k2` (K2 Plus) or `k2-pro` (K2 Pro).
      '';
    };

    webInterface = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.enum [
          "fluidd"
          "mainsail"
        ]
      );
      default = "fluidd";
      description = "Web interface served on port 80, or `null` for none.";
    };

    helixscreen.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to run HelixScreen on the built-in touchscreen.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = udisk.enable || !lib.hasPrefix udisk.mountPoint cfg.dataDir;
        message = "services.creality-k2.printer.dataDir is on UDISK, which is not mounted.";
      }
    ];

    # pycurl (for Moonraker) runs curl-config from nativeBuildInputs, which
    # cross-links the build machine's libcurl. Run the target's curl-config,
    # a shell script, with the build machine's shell instead.
    nixpkgs.overlays = [
      (final: prev: {
        # nixpkgs' klipper module always installs klipper-genconf, which holds
        # the whole Kalico source tree (~230 MiB) for MCU firmware builds. The
        # K2 keeps Creality's MCU firmware and the image has no toolchain.
        klipper-genconf = final.callPackage (
          { runCommand, ... }: runCommand "klipper-genconf-disabled" { } "mkdir $out"
        ) { };

        # Only the device's packages; build-time Python (and its tests) stays stock.
        pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
          (
            _: pyPrev:
            lib.optionalAttrs (final.stdenv.hostPlatform.config != final.stdenv.buildPlatform.config) {
              # Kalico imports numpy (webhooks, extras) but does no heavy linear
              # algebra on the printer. numpy's bundled lapack_lite instead of
              # an external BLAS/LAPACK, and no test suites, keep the root slot
              # inside 300 MiB: the BLAS/LAPACK wrappers keep extra patched
              # copies of the libraries.
              numpy = pyPrev.numpy.overrideAttrs (old: {
                buildInputs = [ ];
                mesonFlags = old.mesonFlags ++ [
                  (lib.mesonOption "blas" "none")
                  (lib.mesonOption "lapack" "none")
                ];
                # site.cfg only points numpy.distutils at the external BLAS.
                preBuild = "";
                postInstall = old.postInstall + ''
                  find $out -type d -name tests -prune -exec rm -rf {} +
                '';
              });

              pycurl = pyPrev.pycurl.overrideAttrs (old: {
                preConfigure = old.preConfigure + ''
                  cat > $TMPDIR/curl-config <<CURLCONFIG
                  #!${final.buildPackages.runtimeShell}
                  exec ${final.buildPackages.runtimeShell} ${lib.getDev final.curl}/bin/curl-config "\$@"
                  CURLCONFIG
                  chmod +x $TMPDIR/curl-config
                  export PYCURL_CURL_CONFIG=$TMPDIR/curl-config
                '';
              });
            }
          )
        ];
      })
    ];

    services.klipper = {
      enable = true;
      package = kalico;
      inherit user group;
      mutableConfig = true;
      inherit configDir;
      # Only used by nixpkgs' module when printer.cfg is missing; the seed
      # service below has already copied the whole tree by then.
      configFile = "${seed}/printer.cfg";
      logFile = "${cfg.dataDir}/logs/klippy.log";
    };

    services.moonraker = {
      enable = true;
      stateDir = cfg.dataDir;
      address = "0.0.0.0";
      allowSystemControl = true;
      settings = {
        authorization = {
          trusted_clients = [
            "10.0.0.0/8"
            "127.0.0.0/8"
            "169.254.0.0/16"
            "172.16.0.0/12"
            "192.168.0.0/16"
            "FE80::/10"
            "::1/128"
          ];
          cors_domains = [
            "*.lan"
            "*.local"
            "*://localhost"
            "*://localhost:*"
            "*://my.mainsail.xyz"
            "*://app.fluidd.xyz"
          ];
        };
        # The image is the update path.
        update_manager.enable_auto_refresh = false;
      };
    };
    security.polkit.enable = true;

    # Copy the whole model tree (printer.cfg and the files it includes) into
    # an empty config directory. nixpkgs' preStart only seeds printer.cfg.
    systemd.services.k2-printer-config-seed = {
      description = "Seed the Kalico configuration for the ${cfg.model}";
      wantedBy = [ "klipper.service" ];
      before = [ "klipper.service" ];
      unitConfig.RequiresMountsFor = cfg.dataDir;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        install -d -o ${user} -g ${group} ${cfg.dataDir} ${configDir} \
          ${cfg.dataDir}/logs ${cfg.dataDir}/gcodes
        if [ ! -e ${configDir}/printer.cfg ]; then
          echo "Seeding ${configDir} from ${seed}"
          for f in ${seed}/*; do
            # Moonraker's config is generated by the NixOS module.
            [ "$(basename "$f")" = moonraker.conf ] && continue
            cp -r --no-preserve=mode,ownership "$f" ${configDir}/
          done
          chown -R ${user}:${group} ${configDir}
        fi
      '';
    };

    systemd.services.klipper = {
      requires = [ "k2-printer-config-seed.service" ];
      unitConfig.RequiresMountsFor = cfg.dataDir;
    };
    systemd.services.moonraker.unitConfig.RequiresMountsFor = cfg.dataDir;

    services.fluidd = lib.mkIf (cfg.webInterface == "fluidd") {
      enable = true;
      nginx.default = true;
    };
    services.mainsail = lib.mkIf (cfg.webInterface == "mainsail") {
      enable = true;
      nginx.default = true;
    };

    networking.firewall.allowedTCPPorts = [
      config.services.moonraker.port
    ]
    ++ lib.optional (cfg.webInterface != null) 80;

    # HelixScreen draws on /dev/fb0 and reads the Goodix touchscreen. Its
    # assets are read from the store; settings go to its state directory.
    systemd.services.helixscreen = lib.mkIf cfg.helixscreen.enable {
      description = "HelixScreen touch interface";
      wantedBy = [ "multi-user.target" ];
      wants = [ "moonraker.service" ];
      after = [
        "moonraker.service"
        "systemd-udev-settle.service"
      ];
      environment = {
        HELIX_DATA_DIR = "${helixscreen}/share/helixscreen";
        HELIX_CONFIG_DIR = "/var/lib/helixscreen";
        HELIX_DISPLAY_BACKEND = "fbdev";
        HELIX_DISABLE_AUTO_UPDATES = "1";
      };
      # Upstream's K2 release ships this preset as the first-run settings.
      preStart = ''
        if [ ! -e "$STATE_DIRECTORY/settings.json" ]; then
          install -m 600 ${helixscreen}/share/helixscreen/assets/config/presets/k2.json \
            "$STATE_DIRECTORY/settings.json"
        fi
      '';
      serviceConfig = {
        ExecStart = lib.getExe helixscreen;
        WorkingDirectory = "${helixscreen}/share/helixscreen";
        DynamicUser = true;
        StateDirectory = "helixscreen";
        SupplementaryGroups = [
          "video"
          "input"
          "tty"
        ];
        Restart = "always";
        RestartSec = 3;
      };
    };

    # HelixScreen owns the panel; boot messages still reach it through fbcon
    # before the service starts.
    systemd.services."getty@tty1".enable = lib.mkIf cfg.helixscreen.enable false;
    systemd.services."autovt@tty1".enable = lib.mkIf cfg.helixscreen.enable false;
  };
}
