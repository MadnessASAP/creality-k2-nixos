# Kalico (a Klipper fork) with Jacob10383's K2-series extras: CFS boxes,
# closed-loop motor control, PRTouch, RS485 and power-loss recovery.
#
# Built with nixpkgs' klipper derivation: only the source, the cross-build
# patch and the install steps that differ from Klipper's tree change.
{
  lib,
  stdenv,
  fetchFromGitHub,
  klipper,
  python3,
  writeShellScript,
  # Where Jacob10383's extras keep their state (CFS boxes, power-loss
  # recovery, Z tilt bias, Spoolman location). They hardcode the stock
  # firmware's data directory.
  printerDataDir ? "/mnt/UDISK/printer_data",
}:
let
  version = "0-unstable-2026-12-15";
  isCross = stdenv.hostPlatform != stdenv.buildPlatform;
in
klipper.overrideAttrs (old: {
  pname = "kalico";
  inherit version;

  src = fetchFromGitHub {
    owner = "Jacob10383";
    repo = "kalico";
    rev = "caae0773353d0bdd4867f0e4852db929c8b474d2";
    hash = "sha256-eGvi014SYLp6ho+Tv9cngOtv43Pip1SiU6U3P7lu0Ds=";
  };

  # The calibrate-shaper and canbus-query wrappers: Klipper's script Python
  # includes matplotlib (and Tk), about 90 MiB on the device, for plotting
  # that only works off the printer. Shaper calibration itself runs in klippy.
  pythonScriptWrapper = writeShellScript "kalico" ''
    ${
      (python3.withPackages (p: [
        p.numpy
        p.python-can
      ])).interpreter
    } "@out@/lib/scripts/@script@" "$@"
  '';

  # Kalico rewrote chelper's get_ffi(), so nixpkgs' Klipper patch doesn't apply.
  patches = lib.optionals isCross [ ./cross-ffi.patch ];

  postPatch = ''
    # A prebuilt module is committed. Equal store mtimes would make klippy keep
    # it instead of the one built for this host.
    rm -f chelper/c_helper.so

    substituteInPlace ./chelper/__init__*.py \
      --replace-fail 'GCC_CMD = "gcc"' 'GCC_CMD = "${stdenv.cc.targetPrefix}cc"'
  ''
  + lib.optionalString (printerDataDir != "/mnt/UDISK/printer_data") ''
    grep -rlF /mnt/UDISK/printer_data . | while read -r f; do
      substituteInPlace "$f" \
        --replace-fail /mnt/UDISK/printer_data ${lib.escapeShellArg printerDataDir}
    done
  '';

  # Kalico caches parsed cffi declarations under ~/.cache/klippy.
  preBuild = ''
    export HOME=$TMPDIR
  '';

  installPhase =
    builtins.replaceStrings
      [
        # Kalico has no Katapult submodule.
        "cp $src/lib/katapult/flashtool.py $out/lib/scripts/flash_can.py"
        # The string was built with Klipper's version.
        "echo \"${klipper.version}-NixOS\""
      ]
      [
        ""
        "echo \"${version}-NixOS\""
      ]
      old.installPhase;

  # Kalico's klippy.py imports the `klippy` package from its parent
  # directory, which is nixpkgs' verbatim source copy in lib/klippy: no built
  # c_helper.so, and the committed prebuilt one. Point it at the built tree.
  postInstall = ''
    chmod -R u+w $out/lib/klippy
    rm -rf $out/lib/klippy
    ln -s klipper $out/lib/klippy
  '';

  meta = old.meta // {
    description = "Kalico 3D printer firmware with Creality K2-series support";
    homepage = "https://github.com/Jacob10383/kalico";
  };
})
