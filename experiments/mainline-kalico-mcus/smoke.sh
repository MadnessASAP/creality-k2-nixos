#!/bin/sh
# Validate against the compiled MCU command dictionary without serial I/O.
set -eu
if [ "$#" -ne 2 ]; then
    echo "usage: $0 KALICO_CHECKOUT HOST_PYTHON" >&2
    exit 2
fi
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
kalico=$(CDPATH= cd -- "$1" && pwd)
py=$2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
cp "$here/"*.cfg "$tmp/"
cd "$kalico"
cp "$here/dictionary-test.config" "$tmp/firmware.config"
make KCONFIG_CONFIG="$tmp/firmware.config" OUT="$tmp/out/" olddefconfig
make KCONFIG_CONFIG="$tmp/firmware.config" OUT="$tmp/out/" PYTHON="$py" -j4
dict="$tmp/out/klipper.dict"
printf 'STATUS\n' >"$tmp/status.gcode"

run() {
    "$py" -m klippy "$tmp/$1.cfg" -i "$tmp/status.gcode" \
        -o "$tmp/protocol" -v -d "$dict" -d "nozzle_mcu=$dict" \
        >"$tmp/$1.log" 2>&1
}

run diagnostics || { cat "$tmp/diagnostics.log"; exit 1; }
grep -q "CS1237 starting 'nozzle_force' measurements" "$tmp/diagnostics.log" || { cat "$tmp/diagnostics.log"; exit 1; }
if run printer || ! grep -q 'commissioned-local.cfg.*does not exist' "$tmp/printer.log"; then
    echo "printer.cfg did not fail closed on its missing local include" >&2
    cat "$tmp/printer.log" >&2
    exit 1
fi

# Only in this disposable debugoutput directory. Never install this
# fixture or mistake its artificial calibration for a real measurement.
cat >"$tmp/commissioned-local.cfg" <<'EOF'
[load_cell_probe]
counts_per_gram: 100
reference_tare_counts: 0
EOF
run printer || { cat "$tmp/printer.log"; exit 1; }
grep -q "CS1237 starting 'load_cell_probe' measurements" "$tmp/printer.log" || { cat "$tmp/printer.log"; exit 1; }
printf 'PASS: diagnostic and candidate configs configure both MCU dictionaries and start CS1237 in debugoutput; uncommissioned candidate is rejected.\n'
