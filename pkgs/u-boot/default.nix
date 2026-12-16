{ buildUBoot }:

(buildUBoot {
  defconfig = "creality_k2_defconfig";
  filesToInstall = [
    "u-boot-sunxi-with-spl.bin"
    "spl/sunxi-spl.bin"
    "u-boot.bin"
    "u-boot.dtb"
    ".config"
  ];
}).overrideAttrs
  (old: {
    patches = (old.patches or [ ]) ++ [
      ./u-boot-k2-dcxo-fixup.patch
      ./u-boot-k2-env-fel.patch
      ./u-boot-k2-extlinux-path.patch
    ];
    postPatch = (old.postPatch or "") + ''
      install -m644 ${./creality_k2_defconfig} configs/creality_k2_defconfig
      install -m644 ${./creality-k2.env} board/sunxi/creality-k2.env
      install -m644 ${../../dts/sun8i-t113s-creality-k2.dts} \
        dts/upstream/src/arm/allwinner/sun8i-t113s-creality-k2.dts
    '';
  })
