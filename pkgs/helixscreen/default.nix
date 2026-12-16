# HelixScreen, a touchscreen UI for Klipper/Kalico, built with upstream's
# `k2` platform target (fbdev, evdev, K2 feature gates and font tiers).
#
# Upstream's release is a static musl binary from its own Docker toolchain.
# Here the same target is built with the Nix cross toolchain against glibc,
# linked dynamically, and its bundled libraries (LVGL, libhv, libnl,
# wpa_client, spdlog, Lua...) come from the pinned submodules.
{
  lib,
  stdenv,
  fetchFromGitHub,
  buildPackages,
  autoconf,
  automake,
  libtool,
  bison,
  flex,
  git,
  pkg-config,
  python3,
  which,
  openssl,
  zlib,
  # Printer pictures to keep, as file name globs; null keeps all 89 models.
  # The UI falls back to generic-corexy.png for any model without one.
  printerImages ? [
    "creality-k2*"
    "generic-*"
  ],
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "helixscreen";
  version = "1.1.4";

  src = fetchFromGitHub {
    owner = "prestonbrown";
    repo = "helixscreen";
    tag = "v${finalAttrs.version}";
    fetchSubmodules = true;
    hash = "sha256-HdIVMcDn+vOitxXs2eFVqoNlFhEvJqilQK92BvFe/e8=";
  };

  strictDeps = true;
  # makeFlags hold values with spaces.
  __structuredAttrs = true;
  dontConfigure = true;

  depsBuildBuild = [ buildPackages.stdenv.cc ];
  nativeBuildInputs = [
    # libnl's autogen.sh and parsers.
    autoconf
    automake
    libtool
    bison
    flex
    git
    pkg-config
    # Build scripts, and the image pre-rendering (LVGLImage.py).
    (python3.pythonOnBuildForHost.withPackages (p: [
      p.lz4
      p.pillow
      # LVGLImage.py uses Reader.asRGBA8, which later pypng releases dropped.
      (p.pypng.overridePythonAttrs rec {
        version = "0.20220715.0";
        src = p.fetchPypi {
          pname = "pypng";
          inherit version;
          hash = "sha256-c5xDO6lvB4MV3lTA25da7lN8vD4dCuTtmqsMoeQn4sE=";
        };
        patches = [ ];
        pythonImportsCheck = [ "png" ];
        doCheck = false;
      })
    ]))
    which
  ];
  buildInputs = [
    openssl
    zlib
  ];

  # The Makefile applies its submodule patches with `git apply` and keys its
  # stamps on submodule HEADs, so give each submodule a one-commit repository.
  postPatch = ''
    export HOME=$TMPDIR
    patchShebangs --build scripts lib > /dev/null
    export GIT_AUTHOR_NAME=nix GIT_AUTHOR_EMAIL=nix@localhost \
      GIT_COMMITTER_NAME=nix GIT_COMMITTER_EMAIL=nix@localhost \
      GIT_AUTHOR_DATE="1970-01-01T00:00:01Z" GIT_COMMITTER_DATE="1970-01-01T00:00:01Z"
    git config --global init.defaultBranch main
    git config --global --add safe.directory '*'
    for d in $(git config -f .gitmodules --get-regexp 'submodule\..*\.path' | cut -d' ' -f2); do
      git -C "$d" init -q
      git -C "$d" add -A -f
      git -C "$d" commit -q -m vendored
    done
    git init -q
    git add -A -f
    git commit -q -m "v${finalAttrs.version}"
  '';

  makeFlags = [
    "PLATFORM_TARGET=k2"
    "CROSS_COMPILE=${stdenv.cc.targetPrefix}"
    "SKIP_OPTIONAL_DEPS=1"
    # Dynamic against glibc instead of upstream's fully static musl link.
    "TARGET_LDFLAGS=-Wl,--gc-sections -Wl,-O2 -Wl,--as-needed -flto=auto"
    "STRIP_BINARY=yes"
  ];

  enableParallelBuilding = true;

  # scripts/check-deps.sh probes host tools by bare name (the cross
  # pkg-config is prefixed); Nix already provides every dependency.
  preBuild = ''
    mkdir -p build/k2
    touch build/k2/.deps-checked
  ''
  + lib.optionalString (printerImages != null) ''
    find assets/images/printers -maxdepth 1 -name '*.png' \
      ${lib.concatMapStringsSep " " (g: "! -name ${lib.escapeShellArg g}") printerImages} -delete
  '';

  # Upstream's package-k2 pre-renders the splash and printer images to LVGL
  # binaries, which load without decoding full-size PNGs on the device.
  postBuild = ''
    make SHELL=$SHELL gen-images gen-splash-3d-k2 gen-printer-images
  '';

  installPhase = ''
    runHook preInstall
    make install SHELL=$SHELL DESTDIR=$TMPDIR/stage "''${makeFlags[@]}"
    mkdir -p $out/share $out/bin
    cp -r $TMPDIR/stage/opt/helixscreen $out/share/helixscreen
    ln -s $out/share/helixscreen/bin/helix-screen $out/bin/helix-screen
    cp -r build/assets/images/prerendered $out/share/helixscreen/assets/images/
    cp -r build/assets/images/printers/prerendered $out/share/helixscreen/assets/images/printers/

    # Upstream's release-clean-assets: font sources compiled into the binary,
    # macOS icons and developer metadata.
    find $out/share/helixscreen/assets \( -path '*/fonts/*' \
      \( -name '*.c' -o -name '*.ttf' -o -name '*.otf' -o -name .clang-format \) \
      -o -name '*.icns' -o -name mdi-icon-metadata.json.gz \) -delete
  ''
  + ''
    runHook postInstall
  '';

  meta = {
    description = "Touchscreen interface for Klipper 3D printers, built for the Creality K2";
    homepage = "https://github.com/prestonbrown/helixscreen";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "helix-screen";
  };
})
