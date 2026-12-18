#!/usr/bin/env bash
# Use after build-native.sh. No serial devices are opened.
set -euo pipefail
if [[ $# -ne 2 || $2 != /* ]]; then
    echo "usage: $0 OUTPUT_FROM_BUILD_NATIVE /absolute/path/to/python" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(cd "$1" && pwd)
py=$2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$here/"*.cfg "$tmp/"
cd "$out/kalico"
printf 'STATUS\n' >"$tmp/input.gcode"
main="$out/main/out/klipper.dict"
nozzle="$out/nozzle/out/klipper.dict"
run() {
    "$py" -m klippy "$tmp/$1.cfg" -i "$tmp/input.gcode" \
        -o "$tmp/protocol" -v -d "$main" -d "nozzle_mcu=$nozzle" \
        >"$tmp/$1.log" 2>&1
}
run diagnostics || { cat "$tmp/diagnostics.log"; exit 1; }
grep -q "CS1237 starting 'nozzle_force'" "$tmp/diagnostics.log"
if run printer || ! grep -q 'commissioned-local.cfg.*does not exist' "$tmp/printer.log"; then
    cat "$tmp/printer.log" >&2
    exit 1
fi
# A calibration-only local include must still load the tracked servo guard.
# Fake probe calibration exists only in debugoutput.
cat >"$tmp/commissioned-local.cfg" <<'CONFIG'
[load_cell_probe]
counts_per_gram: 100
reference_tare_counts: 0
CONFIG
run printer || { cat "$tmp/printer.log"; exit 1; }
grep -q "CS1237 starting 'load_cell_probe'" "$tmp/printer.log"
# The tracked guard must refuse XY motion before servo initialization.
printf 'G28 X\nK_SERVO_INIT\n' >"$tmp/input.gcode"
if run printer || ! grep -q 'K2 servo protection unverified' "$tmp/printer.log" \
    || ! grep -q 'K2 servo I/O disabled in debugoutput' "$tmp/printer.log"; then
    cat "$tmp/printer.log" >&2
    exit 1
fi
printf 'STATUS\n' >"$tmp/input.gcode"

# Only the nozzle build supplies the bridge command.
nozzle=$main
if run printer || ! grep -q 'k2_uart_enable\|k2_uart_exchange' "$tmp/printer.log"; then
    cat "$tmp/printer.log" >&2
    exit 1
fi
"$py" -m unittest discover -s "$here/test" -q
printf 'PASS: K2 native debugoutput, commissioning gate and wrong-MCU rejection.\n'
