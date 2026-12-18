#!/usr/bin/env bash
# Use after installing the pinned CFS overlay. No serial I/O in debugoutput.
set -euo pipefail
if [[ $# != 2 || $2 != /* ]]; then
    echo "usage: $0 BUILD_NATIVE_OUTPUT /absolute/path/to/python" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(cd "$1" && pwd)
py=$2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$here/"*.cfg "$tmp/"
mkdir "$tmp/gcodes"
cat >"$tmp/commissioned-local.cfg" <<'CFG'
[load_cell_probe]
counts_per_gram: 100
reference_tare_counts: 0
CFG
printf '[virtual_sdcard]\npath: %s/gcodes\n' "$tmp" >"$tmp/cfs-local.cfg"
printf 'STATUS\n' >"$tmp/test.gcode"
cd "$out/kalico"
run() {
    "$py" -m klippy "$tmp/printer-cfs.cfg" -i "$tmp/test.gcode" \
        -o "$tmp/protocol" -v -d "$out/main/out/klipper.dict" \
        -d "nozzle_mcu=$out/nozzle/out/klipper.dict" >"$tmp/klippy.log" 2>&1
}
run || { cat "$tmp/klippy.log"; exit 1; }
printf 'CFS_CONNECT\n' >"$tmp/test.gcode"
if run || ! grep -q 'K2 servo I/O disabled in debugoutput' "$tmp/klippy.log"; then
    cat "$tmp/klippy.log"; exit 1
fi
printf 'STATUS\n' >"$tmp/test.gcode"
printf '\n[k2_cfs]\nallow_actuation: true\n' >>"$tmp/cfs-local.cfg"
if run || ! grep -q 'CFS cutter/purge/wipe route is outside XY limits' "$tmp/klippy.log"; then
    cat "$tmp/klippy.log"; exit 1
fi
cat >>"$tmp/cfs-local.cfg" <<'CFG'

[stepper_x]
position_min: -12
[stepper_y]
position_max: 296.5
CFG
run || { cat "$tmp/klippy.log"; exit 1; }
"$py" -m unittest discover -s "$here/test" -q
echo 'PASS: CFS profile, no serial in debugoutput, and service-range guard.'
# Exercise the adapted upstream T command entry point with stubbed hardware.
"$py" - <<'PY'
from types import SimpleNamespace
from klippy.extras.k2_cfs import K2CFS

cfs = K2CFS.__new__(K2CFS)
cfs.fitted = True
cfs._printing = lambda: True
calls = []
cfs.gcode = SimpleNamespace(create_gcode_command=lambda name, line, args: (name, args))
cfs.cmd_CFS_TOOLCHANGE = calls.append
cfs._select_tool(None, 'C')
assert calls == [('CFS_TOOLCHANGE', {'SLOT': 'C', 'TOOL': '2'})], calls
print("PASS: T2 dispatches the CFS slot-C transaction while printing.")
PY
