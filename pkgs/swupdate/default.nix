# SWUpdate, built to install the K2 OTA image on NixOS: the same image
# the stock firmware's SWUpdate 2019.11 installs. Not in nixpkgs.
{
  lib,
  stdenv,
  buildPackages,
  fetchFromGitHub,
  callPackage,
  pkg-config,
  python3,
  which,
  json_c,
  libconfig,
  zlib,
  libubootenv ? callPackage ./libubootenv.nix { },
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "swupdate";
  version = "2026.12.1";

  src = fetchFromGitHub {
    owner = "sbabic";
    repo = "swupdate";
    tag = finalAttrs.version;
    hash = "sha256-qmB7gbwyyv7UMY/NnvyIU9ZBQBmZTpoRzj4HU2LSTNM=";
  };

  # Kconfig and fixdep are built for the build machine.
  depsBuildBuild = [ buildPackages.stdenv.cc ];
  nativeBuildInputs = [
    pkg-config
    python3
    which
  ];
  buildInputs = [
    json_c
    libconfig
    libubootenv
    zlib
  ];

  # Makefile.deps assumes every optional library is present; name the ones
  # this build uses.
  env =
    lib.genAttrs [
      "HAVE_GPGME"
      "HAVE_LIBARCHIVE"
      "HAVE_LIBBLKID"
      "HAVE_LIBBTRFS"
      "HAVE_LIBCRYPTO"
      "HAVE_LIBCURL"
      "HAVE_LIBEBGENV"
      "HAVE_LIBEXT2FS"
      "HAVE_LIBFDISK"
      "HAVE_LIBGPIOD"
      "HAVE_LIBMTD"
      "HAVE_LIBRSYNC"
      "HAVE_LIBSELINUX"
      "HAVE_LIBSSL"
      "HAVE_LIBSYSTEMD"
      "HAVE_LIBTEGRABOOT_TOOLS"
      "HAVE_LIBUBI"
      "HAVE_LIBWEBSOCKETS"
      "HAVE_LIBZEROMQ"
      "HAVE_LUA"
      "HAVE_LZ4"
      "HAVE_MBEDTLS"
      "HAVE_P11KIT"
      "HAVE_URIPARSER"
      "HAVE_WOLFSSL"
      "HAVE_XZ"
      "HAVE_ZCK"
      "HAVE_ZSTD"
    ] (_: "n")
    // {
      HAVE_LINUX = "y";
      HAVE_LIBUBOOTENV = "y";
      HAVE_ZLIB = "y";
    };

  # Accept stock images' "awuboot" member (the factory U-Boot package) and
  # discard it.
  patches = [ ./awuboot-dummy.patch ];

  postPatch = ''
    cp ${./k2_defconfig} configs/k2_defconfig
    patchShebangs scripts
  '';

  configurePhase = ''
    runHook preConfigure
    make k2_defconfig
    runHook postConfigure
  '';

  makeFlags = [
    "CROSS_COMPILE=${stdenv.cc.targetPrefix}"
    "PREFIX=${placeholder "out"}"
    "V=1"
  ];
  enableParallelBuilding = true;

  meta = {
    description = "Software update framework for embedded Linux";
    homepage = "https://github.com/sbabic/swupdate";
    license = lib.licenses.gpl2Only;
    platforms = lib.platforms.linux;
    mainProgram = "swupdate";
  };
})
