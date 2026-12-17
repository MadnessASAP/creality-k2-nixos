# CI

`build.yml` builds `uboot`, `boot`, `rootfs`, `sysupdate` and `ota` on
`x86_64-linux` for pushes to `main`, pull requests and manual runs. It
uploads each as a workflow artifact of the same name, kept for 14 days.

The builds run in one job, so they share one Nix store: `sysupdate` and
`ota` reuse the `rootfs` image. Most of the cross closure is not on
cache.nixos.org (the armv7l toolchain, kernel and systemd, about 2 GB), so
the job keeps it between runs. `../scripts/export-nix-cache.sh` writes those
paths to a local binary cache, which is saved in the Actions cache, and the
next run uses it as a substituter.

The first run builds everything and can take hours. Its cache is saved even
if the build fails or times out, so a rerun continues where it stopped. The
repository's Actions cache holds 10 GB, about four of these caches; GitHub
evicts the least recently used.
