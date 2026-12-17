# Shared by k2-slot and k2-update. Expects $device, the whole-disk device
# holding the factory GPT, e.g. /dev/mmcblk0.
#
# The root slots keep their factory labels (rootfsA, rootfsB): the factory
# U-Boot builds the stock kernel's /dev/by-name from them. What a slot
# holds is read from the slot itself.

die() {
  echo "${0##*/}: $*" >&2
  exit 1
}

# Factory partition numbers: rootfsA is p6 and bootA p4, rootfsB p7, bootB p5.
slot_part() {
  case "$1" in
    A) echo 6 ;;
    B) echo 7 ;;
    *) return 1 ;;
  esac
}

other_slot() {
  case "$1" in
    A) echo B ;;
    B) echo A ;;
    *) return 1 ;;
  esac
}

# The slot the running system booted from, or nothing if unknown.
booted_slot() {
  local arg slot=
  for arg in $(</proc/cmdline); do
    case "$arg" in
      k2.slot=*) slot="${arg#k2.slot=}" ;;
      root=/dev/mmcblk0p6) slot=A ;;
      root=/dev/mmcblk0p7) slot=B ;;
    esac
  done
  echo "$slot"
}

# What the slot's root file system holds:
#   nixos <version>   a NixOS image with /boot/k2-image
#   nixos             an older NixOS image without it
#   stock             the stock (OpenWrt-based) firmware
#   unknown           a SquashFS that is neither
#   none              no readable SquashFS
slot_contents() {
  local part mnt result=none
  part=$(slot_part "$1")
  mnt=$(mktemp -d)
  if mount -t squashfs -o ro "${device}p$part" "$mnt" 2>/dev/null; then
    if [ -f "$mnt/boot/k2-image" ]; then
      result="nixos $(sed -n 's/^IMAGE_VERSION=//p' "$mnt/boot/k2-image")"
    elif [ -e "$mnt/boot/extlinux/extlinux.conf" ]; then
      result=nixos
    elif [ -f "$mnt/etc/openwrt_release" ]; then
      result=stock
    else
      result=unknown
    fi
    umount "$mnt"
  fi
  rmdir "$mnt"
  echo "$result"
}

describe_contents() {
  case "$1" in
    "nixos "?*) echo "NixOS ${1#nixos }" ;;
    nixos*) echo "NixOS (no version)" ;;
    stock) echo "stock firmware" ;;
    unknown) echo "unknown" ;;
    *) echo "no file system" ;;
  esac
}

# What the slot's boot partition holds. The factory U-Boot starts the
# kernel of an Android boot image there: a zImage for the stock firmware,
# mainline U-Boot for the NixOS shim.
boot_kind() {
  local dev
  dev="${device}p$(($(slot_part "$1") - 2))"
  if [ "$(dd if="$dev" bs=8 count=1 status=none)" != 'ANDROID!' ]; then
    echo "no boot image"
  elif [ "$(dd if="$dev" bs=1 skip=$((2048 + 0x24)) count=4 status=none | od -An -tx1 | tr -d ' ')" = 18286f01 ]; then
    echo "stock kernel"
  elif dd if="$dev" bs=2048 skip=1 count=512 status=none | grep -a 'U-Boot 20' >/dev/null; then
    echo "U-Boot shim"
  else
    echo "unknown"
  fi
}

# Whether the factory boot0 at 8 KiB is active, so that the factory U-Boot
# starts the shim in bootA/bootB rather than mainline U-Boot starting
# NixOS directly.
factory_boot0() {
  [ "$(dd if="$device" bs=1 skip=8196 count=8 status=none)" = eGON.BT0 ]
}

# Copy a NixOS slot's shim (/boot/k2-stock-boot.img) to its boot partition.
install_shim() {
  local part bootdev mnt shim rc=0
  part=$(slot_part "$1")
  bootdev="${device}p$((part - 2))"
  mnt=$(mktemp -d)
  if ! mount -t squashfs -o ro "${device}p$part" "$mnt"; then
    rmdir "$mnt"
    return 1
  fi
  shim=$mnt/boot/k2-stock-boot.img
  if [ -f "$shim" ]; then
    if ! cmp -s -n "$(stat -c %s "$shim")" "$shim" "$bootdev"; then
      echo "Writing the shim of slot $1 to boot$1 ($bootdev)"
      dd if="$shim" of="$bootdev" bs=1M conv=fsync status=none || rc=1
    fi
  elif factory_boot0; then
    echo "Slot $1 has no /boot/k2-stock-boot.img" >&2
    rc=1
  fi
  umount "$mnt"
  rmdir "$mnt"
  return $rc
}

# Point the shared U-Boot environment at a slot, as the stock updater does.
set_boot_env() {
  printf 'boot_partition boot%s\nroot_partition rootfs%s\nmmc_root %sp%s\n' \
    "$1" "$1" "$device" "$(slot_part "$1")" | fw_setenv -s -
}
