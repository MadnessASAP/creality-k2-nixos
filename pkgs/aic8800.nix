{
  fetchFromGitHub,
  gitMinimal,
  kernel,
  kernelModuleMakeFlags,
  stdenv,
}:
stdenv.mkDerivation {
  pname = "aic8800-sdio";
  version = "5a7b23b";

  src = fetchFromGitHub {
    owner = "radxa-pkg";
    repo = "aic8800";
    rev = "5a7b23b5e0b4f984718dedfa92bb4d85fa94be73";
    hash = "sha256-F/j0bSJ4LSeIALufni8xbg1R5epdvpX4SN3tV085bg8=";
  };

  outputs = [
    "out"
    "firmware"
  ];
  nativeBuildInputs = kernel.moduleBuildDependencies ++ [ gitMinimal ];
  hardeningDisable = [ "pic" ];
  enableParallelBuilding = true;

  postPatch = ''
    # Use Radxa's DKMS patch order, keeping only changes to the SDIO driver.
    while read -r patch; do
      git apply --include='src/SDIO/**' "debian/patches/$patch"
    done < debian/patches/series
    substituteInPlace src/SDIO/driver_fw/driver/aic8800/aic8800_bsp/Makefile \
      --replace-fail /lib/firmware/aic8800_fw/SDIO /etc/aic8800
  '';

  makeFlags = kernelModuleMakeFlags ++ [
    "-C"
    "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
    "CONFIG_AIC8800_BTLPM_SUPPORT=n"
  ];

  preBuild = ''
    makeFlagsArray+=("M=$PWD/src/SDIO/driver_fw/driver/aic8800")
  '';
  buildFlags = [ "modules" ];
  installFlags = [ "INSTALL_MOD_PATH=${placeholder "out"}" ];
  installTargets = [ "modules_install" ];
  postInstall = ''
    install -Dm644 -t "$firmware/lib/firmware/aic8800/aic8800DC" \
      src/SDIO/driver_fw/fw/aic8800DC/*
  '';
}
