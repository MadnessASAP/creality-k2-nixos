# libubootenv: the U-Boot environment library that SWUpdate's U-Boot
# bootloader interface uses. Not in nixpkgs.
{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  zlib,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "libubootenv";
  version = "0.3.8";

  src = fetchFromGitHub {
    owner = "sbabic";
    repo = "libubootenv";
    tag = "v${finalAttrs.version}";
    hash = "sha256-vPeLSec3zkz8+392PniMDxGni8CZXVw9h+xGRyzST3c=";
  };

  nativeBuildInputs = [ cmake ];
  buildInputs = [ zlib ];
  cmakeFlags = [
    (lib.cmakeBool "BUILD_DOC" false)
    # The K2 environment is described by /etc/fw_env.config, not YAML.
    (lib.cmakeBool "NO_YML_SUPPORT" true)
  ];

  meta = {
    description = "Library to access the U-Boot environment";
    homepage = "https://github.com/sbabic/libubootenv";
    license = with lib.licenses; [
      lgpl21Plus
      mit
    ];
    platforms = lib.platforms.linux;
  };
})
