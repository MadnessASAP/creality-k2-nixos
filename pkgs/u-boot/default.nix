# Mainline U-Boot for the K2.
#
# chain = false: SPL and U-Boot, written at 128 KiB in place of the factory
# boot0 (u-boot-sunxi-with-spl.bin).
# chain = true: U-Boot alone (u-boot.bin), chainloaded by the factory boot0
# and U-Boot from bootA/bootB.
{
  lib,
  buildUBoot,
  chain ? false,
}:

let
  defconfig = if chain then "creality_k2_chain_defconfig" else "creality_k2_defconfig";
in
(buildUBoot {
  inherit defconfig;
  # binman's sunxi image needs the SPL; build U-Boot itself.
  extraMakeFlags = lib.optional chain "u-boot.bin";
  filesToInstall =
    if chain then
      [
        "u-boot.bin"
        "u-boot.map"
        ".config"
      ]
    else
      [
        "u-boot-sunxi-with-spl.bin"
        "spl/sunxi-spl.bin"
        "u-boot.bin"
        "u-boot.dtb"
        ".config"
      ];
}).overrideAttrs
  (old: {
    pname = if chain then "uboot-creality-k2-chain" else old.pname;
    patches = (old.patches or [ ]) ++ [
      ./u-boot-k2-dcxo-fixup.patch
      ./u-boot-k2-env-fel.patch
      ./u-boot-k2-extlinux-path.patch
      ./u-boot-k2-chain-boot-device.patch
    ];
    postPatch =
      (old.postPatch or "")
      + ''
        install -m644 ${./creality_k2_defconfig} configs/creality_k2_defconfig
        install -m644 ${./creality-k2.env} board/sunxi/creality-k2.env
        install -m644 ${../../dts/sun8i-t113s-creality-k2.dts} \
          dts/upstream/src/arm/allwinner/sun8i-t113s-creality-k2.dts
      ''
      + lib.optionalString chain ''
        cat ${./creality_k2_defconfig} ${./creality_k2_chain.config} \
          > configs/creality_k2_chain_defconfig
        install -m644 ${./creality-k2-chain.env} board/sunxi/creality-k2-chain.env
      '';
  })
