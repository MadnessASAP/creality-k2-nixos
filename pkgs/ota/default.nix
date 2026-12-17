# An OTA image that the stock K2 firmware installs from a USB stick, to move
# a stock printer to NixOS, and that k2-update installs on NixOS.
#
# The format is the factory one: a SWUpdate (2019.11) cpio archive in the
# "newc with CRC" format, with sw-description first. The stock master-server
# picks a file from the USB stick whose name contains the `board` U-Boot
# variable and `ota_img_V<version>`, if <version> is newer than the
# installed one. local_ota_update.sh then runs SWUpdate with
# `stable,now_A_next_B` or `stable,now_B_next_A`, which installs into the
# slot that isn't running.
#
# Like a factory image it writes `kernel` to the spare bootA/bootB and
# `rootfs` to the matching rootfsA/rootfsB, then points the U-Boot
# environment at that slot. The `kernel` is the shim: mainline U-Boot,
# which the factory boot0 and U-Boot start like a stock kernel, and which
# boots NixOS from the slot. Unlike a factory image it doesn't write the
# vendor U-Boot package; boot0 and the factory U-Boot stay as they are.
{
  lib,
  runCommand,
  cpio,
  rootfs,
  # The shim for bootA/bootB (system.build.k2StockBoot).
  shim,
  # Sortable decimal date, e.g. 20261216065145 (system.image.version).
  version,
  # The `board` U-Boot variable of the target printer (F021: CR0CN200400C10).
  board ? "CR0CN200400C10",
}:
let
  # master-server packs each version field into one byte of a 64-bit number,
  # so keep every field below 256. 20261216065145 -> 9.26.12.16.6.51; the
  # leading 9 sorts after any factory 1.x release.
  d = i: n: toString (lib.toIntBase10 (builtins.substring i n version));
  otaVersion =
    assert builtins.match "[0-9]{14}" version != null;
    "9.${d 2 2}.${d 4 2}.${d 6 2}.${d 8 2}.${d 10 2}";
  fileName = "${board}_ota_img_V${otaVersion}.img";

  slot =
    { to, part }:
    ''
      images: (
          {
              filename = "kernel";
              device = "/dev/by-name/boot${to}";
              installed-directly = true;
          },
          {
              filename = "rootfs";
              device = "/dev/by-name/rootfs${to}";
              installed-directly = true;
          }
      );
      bootenv: (
          { name = "swu_mode"; value = ""; },
          { name = "boot_partition"; value = "boot${to}"; },
          { name = "root_partition"; value = "rootfs${to}"; },
          { name = "mmc_root"; value = "/dev/mmcblk0p${toString part}"; },
          { name = "swu_next"; value = "reboot"; },
          { name = "version"; value = "${otaVersion}"; }
      );
    '';

  # The stock SWUpdate has no hash support and rejects sha256 fields; it
  # checks each member's cpio CRC instead.
  swDescription = ''
    software =
    {
        version = "${otaVersion}";
        description = "NixOS for the Creality K2 (${version})";

        stable = {
            /* Running slot A: install into slot B. */
            now_A_next_B = {
    ${slot {
      to = "B";
      part = 7;
    }}
            };

            /* Running slot B: install into slot A. */
            now_B_next_A = {
    ${slot {
      to = "A";
      part = 6;
    }}
            };
        };

        bootenv: (
            { name = "swu_param"; value = ""; },
            { name = "swu_software"; value = ""; },
            { name = "swu_mode"; value = ""; },
            { name = "swu_version"; value = ""; }
        );
    }
  '';
in
runCommand "k2-ota-${otaVersion}"
  {
    nativeBuildInputs = [ cpio ];
    inherit swDescription;
    passAsFile = [ "swDescription" ];
    passthru = { inherit otaVersion fileName swDescription; };
  }
  ''
    mkdir work
    cd work

    cp "$swDescriptionPath" sw-description
    cp ${shim} kernel
    cp ${rootfs} rootfs

    # Factory images list each member's MD5; nothing on the stock firmware
    # checks it, but keep the layout.
    md5sum sw-description kernel rootfs > cpio_item_md5
    # k2-update checks these before installing anything. The stock SWUpdate
    # skips members that sw-description doesn't name, and relies on the
    # per-member cpio CRC.
    sha256sum sw-description kernel rootfs > k2-manifest

    files="sw-description kernel rootfs cpio_item_md5 k2-manifest"
    chmod 0644 $files
    touch -d @1 $files
    mkdir "$out"
    printf '%s\n' $files |
      cpio --quiet -o -H crc --owner=0:0 --reproducible > "$out/${fileName}"
  ''
