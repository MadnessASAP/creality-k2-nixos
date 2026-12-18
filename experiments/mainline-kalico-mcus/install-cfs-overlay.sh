#!/usr/bin/env bash
# Stage the GPLv3 CFS add-on into a disposable native Kalico build.
set -euo pipefail
if [[ $# != 2 ]]; then
    echo "usage: $0 K2_OPENKLIPPER_CHECKOUT BUILD_NATIVE_OUTPUT" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
pin=3ad2793c488885a20d40530ecd79365ebc21b066
out=$(cd "$2"/kalico && pwd)
cmp "$here/host/k2_servo.py" "$out/klippy/extras/k2_servo.py"
for extra in k2_cfs k2_cfs_bus; do
    test ! -e "$out/klippy/extras/$extra.py" || { echo "CFS overlay already exists" >&2; exit 1; }
done
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/klippy/extras"
git -C "$1" show "$pin:klippy/extras/k2_cfs.py" > "$stage/klippy/extras/k2_cfs.py"
(cd "$stage" && git apply --check "$here/cfs/kalico-adapter.patch" && git apply "$here/cfs/kalico-adapter.patch")
cp "$stage/klippy/extras/k2_cfs.py" "$here/host/k2_cfs_bus.py" "$out/klippy/extras/"
