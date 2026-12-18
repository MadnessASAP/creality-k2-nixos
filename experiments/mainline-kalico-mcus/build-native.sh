#!/usr/bin/env bash
# Build host overlay and per-board raw apps from a pinned upstream checkout.
# Writes only to a new output directory. Requires git, GNU make, a host
# compiler, arm-none-eabi GCC/newlib and an absolute Kalico Python path.
set -euo pipefail
if [[ $# -ne 3 || $2 != /* ]]; then
    echo "usage: $0 KALICO_GIT_CHECKOUT /absolute/path/to/python NEW_OUTPUT_DIR" >&2
    exit 2
fi
pin=d13618c659f49b1a9235c80a5b16fc4cc6967952
here=$(cd "$(dirname "$0")" && pwd)
kalico=$(cd "$1" && pwd)
py=$2
mkdir "$3"
out=$(cd "$3" && pwd)
src="$out/kalico"
mkdir "$src"
git -C "$kalico" archive "$pin" | tar -xf - -C "$src"
cd "$src"
printf "%s\n" "k2-native-${pin:0:12}" > klippy/.version
for patch in "$here"/patches/*.patch; do
    git apply --check "$patch"
    git apply "$patch"
done
cp "$here/host/k2_servo.py" klippy/extras/
for board in main nozzle; do
    board_dir="$out/$board"
    mkdir "$board_dir"
    cp "$here/firmware/$board.config" "$board_dir/.config"
    make KCONFIG_CONFIG="$board_dir/.config" OUT="$board_dir/out/" PYTHON="$py" olddefconfig
    make KCONFIG_CONFIG="$board_dir/.config" OUT="$board_dir/out/" PYTHON="$py" -j4
done

"$py" - "$out" <<'PY'
import json
from pathlib import Path
import struct
import sys

root = Path(sys.argv[1])
for name, sp, rom in (
    ("main", 0x20010000, 500 * 1024), ("nozzle", 0x20008000, 116 * 1024)
):
    path = root / name / "out"
    image = (path / "klipper.bin").read_bytes()
    actual_sp, reset = struct.unpack_from("<II", image)
    assert actual_sp == sp and reset & 1 and 0x08003214 <= reset < 0x08003000 + len(image)
    assert len(image) <= rom and image[0x200:0x214] == b"\xff" * 20
    table = json.loads((path / "klipper.dict").read_text())
    cfg, cmds = table["config"], table["commands"]
    assert cfg["CLOCK_FREQ"] == 120_000_000 and cfg["SERIAL_BAUD"] == 230400
    assert set(cfg["RESERVE_PINS_serial"].split(",")) == {"PA2", "PA3"}
    assert "k2_servo_hold timeout_ms=%hu" in cmds
    assert any(k.startswith("config_cs1237 ") for k in cmds)
    assert ("k2_uart_exchange token=%u timeout_ms=%c data=%*s" in cmds) == (name == "nozzle")
    assert (cfg.get("RESERVE_PINS_k2_motor_uart") == "PB10,PB11") == (name == "nozzle")
    print(f"{name}: {len(image)} bytes, SP={actual_sp:#010x}, reset={reset:#010x}")
PY
