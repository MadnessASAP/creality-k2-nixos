#!/usr/bin/env bash
# Write the build closure of the flake's packages that cache.nixos.org does not
# have into a local binary cache, for the next CI run to substitute from.
#
#   export-nix-cache.sh <dir> [package...]
#
# Only paths that exist locally are written, so this also saves the progress of
# a build that failed or timed out. The packages' own outputs change with every
# commit and are left out.
set -euo pipefail

dest=$1
shift
[ $# -gt 0 ] || set -- uboot boot rootfs sysupdate

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

installables=()
for p in "$@"; do installables+=(".#$p"); done

mapfile -t drvs < <(nix path-info --derivation "${installables[@]}")
# Outputs that were not built are simply not listed.
for i in "${installables[@]}"; do
	nix path-info "$i" 2>/dev/null || true
done | sort >"$work/top"

# Every build input and output of the packages, as far as it was built.
nix-store --query --requisites --include-outputs "${drvs[@]}" |
	grep -v '\.drv$' | sort -u >"$work/closure"
xargs nix-store --check-validity --print-invalid <"$work/closure" | sort >"$work/invalid"
comm -23 "$work/closure" "$work/invalid" | comm -23 - "$work/top" >"$work/local"

# Leave out what cache.nixos.org already serves.
sed -E 's#^/nix/store/([a-z0-9]{32})-.*#\1#' "$work/local" |
	xargs -P 32 -I{} sh -c \
		'curl -fsI -o /dev/null --retry 3 https://cache.nixos.org/{}.narinfo && echo {}' \
		>"$work/upstream" || true
grep -v -F -f "$work/upstream" "$work/local" >"$work/export" || true

count=$(wc -l <"$work/export")
echo "Exporting $count of $(wc -l <"$work/local") local closure paths to $dest"
mkdir -p "$dest"
if [ "$count" -gt 0 ]; then
	xargs nix copy --to "file://$dest?compression=zstd" <"$work/export"
fi
du -sh "$dest"
