{
  description = "NixOS support for the Creality K2 series 3D printers";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
  };

  outputs =
    { flake-parts, ... }@inputs:
    flake-parts.lib.mkFlake { inherit inputs; } (
      { self, ... }:
      {
        # Build systems. All packages are cross-compiled for armv7l-hf.
        systems = [
          "x86_64-linux"
          "aarch64-linux"
        ];

        flake = {
          nixosModules = {
            creality-k2 = ./modules/creality-k2;
            default = self.nixosModules.creality-k2;
          };

          overlays.default = final: _prev: {
            ubootCrealityK2 = final.callPackage ./pkgs/u-boot { };
            kalico = final.callPackage ./pkgs/kalico { };
            kalico-k2-config = final.callPackage ./pkgs/kalico/config.nix { };
            helixscreen = final.callPackage ./pkgs/helixscreen { };
          };

          nixosConfigurations.creality-k2 = inputs.nixpkgs.lib.nixosSystem {
            modules = [
              self.nixosModules.creality-k2
              ./configurations/reference.nix
              # Each commit is a newer systemd-sysupdate version.
              { system.image.version = inputs.nixpkgs.lib.mkDefault self.lastModifiedDate; }
            ];
          };
        };

        perSystem =
          { pkgs, system, ... }:
          let
            cross = pkgs.pkgsCross.armv7l-hf-multiplatform;
            reference = self.nixosConfigurations.creality-k2.extendModules {
              modules = [ { nixpkgs.buildPlatform = system; } ];
            };
          in
          {
            packages = {
              rootfs = reference.config.system.build.k2Rootfs;
              boot = reference.config.system.build.k2StockBoot;
              sysupdate = reference.config.system.build.k2SysupdateDirectory;
              uboot = cross.callPackage ./pkgs/u-boot { };
              ota = pkgs.callPackage ./pkgs/ota {
                shim = reference.config.system.build.k2StockBoot;
                rootfs = reference.config.system.build.k2Rootfs;
                inherit (reference.config.system.image) version;
              };
              kalico = cross.callPackage ./pkgs/kalico { };
              kalico-config = cross.callPackage ./pkgs/kalico/config.nix { };
              helixscreen = cross.callPackage ./pkgs/helixscreen { };
            };

            checks = self.packages.${system};

            formatter = pkgs.nixfmt-tree;

            devShells.default = pkgs.mkShell {
              packages = [ pkgs.nixfmt-tree ];
            };
          };
      }
    );
}
