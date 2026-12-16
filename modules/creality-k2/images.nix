# Flashable images for the factory eMMC layout:
# - system.build.k2Rootfs: SquashFS partition image for rootfsA (p6) or rootfsB (p7).
# - system.build.k2StockBoot: Android boot image v2 for bootA (p4) or bootB (p5),
#   for use with the factory U-Boot.
# - system.build.k2SysupdateDirectory: the rootfs as a systemd-sysupdate source
#   file, `<image id>_<image version>.squashfs`, plus SHA256SUMS.
{
  config,
  modulesPath,
  pkgs,
  ...
}:
let
  inherit (config.system.build) toplevel;
  inherit (config.system.image) id version;
  rootfsName =
    if id != null && version != null then "${id}_${version}.squashfs" else "k2-rootfs.squashfs";
  bootFiles = pkgs.buildPackages.runCommand "k2-boot-files" { } ''
    ${config.boot.loader.generic-extlinux-compatible.populateCmd} \
      -c ${toplevel} -d "$out"
  '';
  # make-squashfs.nix puts store entries at the filesystem root for ISOs.
  # The tarball helper assembles a full root with /nix/store and /boot.
  rootTarball = pkgs.buildPackages.callPackage (modulesPath + "/../lib/make-system-tarball.nix") {
    fileName = "k2-rootfs";
    contents = [
      {
        source = bootFiles;
        target = "/boot";
      }
      {
        source = pkgs.buildPackages.runCommand "k2-init-link" { } ''
          ln -s ${toplevel}/init "$out"
        '';
        target = "/init";
      }
    ];
    storeContents = [
      {
        object = toplevel;
        symlink = "none";
      }
    ];
    # This image has no on-device Nix database to populate.
    extraCommands = "rm nix-path-registration";
    compressCommand = "cat";
    compressionExtension = "";
    extraInputs = [ ];
  };
in
{
  system.build.k2StockBoot =
    pkgs.buildPackages.runCommand "k2-stock-boot.img"
      {
        nativeBuildInputs = [ pkgs.buildPackages.mkbootimg-osm0sis ];
      }
      ''
        # Match the factory bootB header and page layout. Keep the DTB's
        # declared address clear of the ramdisk and the image at 0x43000000.
        # The stock U-Boot supplies root= and init= for the selected slot.
        mkbootimg \
          --header_version 2 --pagesize 2048 --board sun8i_arm \
          --base 0x40000000 --kernel_offset 0x00008000 \
          --ramdisk_offset 0x01000000 --second_offset 0x00f00000 \
          --tags_offset 0x00000100 --dtb_offset 0x02000000 \
          --kernel ${toplevel}/kernel --ramdisk ${toplevel}/initrd \
          --dtb ${toplevel}/dtbs/${config.hardware.deviceTree.name} \
          -o "$out"

        if (( $(stat -c %s "$out") > 16 * 1024 * 1024 )); then
          echo "K2 stock boot image exceeds the 16 MiB boot slot size" >&2
          exit 1
        fi
      '';

  system.build.k2Rootfs =
    pkgs.buildPackages.runCommand rootfsName
      {
        nativeBuildInputs = [ pkgs.buildPackages.squashfsTools ];
        __structuredAttrs = true;
        unsafeDiscardReferences.out = true;
      }
      ''
        SOURCE_DATE_EPOCH=0 sqfstar -all-root -root-mode 0755 -comp gzip -b 262144 \
          -processors "$NIX_BUILD_CORES" "$out" \
          < ${rootTarball}/tarball/k2-rootfs.tar

        if (( $(stat -c %s "$out") > 300 * 1024 * 1024 )); then
          echo "K2 rootfs exceeds the 300 MiB stock slot size" >&2
          exit 1
        fi
      '';

  system.build.k2SysupdateDirectory = pkgs.buildPackages.runCommand "${rootfsName}-sysupdate" { } ''
    mkdir "$out"
    cp ${config.system.build.k2Rootfs} "$out/${rootfsName}"
    cd "$out"
    sha256sum ${rootfsName} > SHA256SUMS
  '';
}
