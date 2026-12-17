# k2-update: install a K2 OTA image (the same file the stock firmware
# installs from a USB stick) into the slot that isn't running.
#
# Expects $image_dirs (an array of directories to list images from) and
# $usb_mount_dir, besides what lib.sh expects.

usage() {
  cat >&2 <<'USAGE'
usage: k2-update [--reboot] [--overwrite-stock] [--ignore-uboot] [IMAGE]

With no IMAGE, list the OTA images in the update directories and on USB
sticks. With IMAGE, check it, install it into the slot that isn't running
and select that slot for the next boot. IMAGE is a NixOS image built by
this flake or a Creality stock firmware image.

  --reboot           reboot after a successful install without asking
  --overwrite-stock  allow replacing the stock firmware in the other slot
  --ignore-uboot     install an image whose factory U-Boot differs from the
                     installed one; the installed U-Boot is kept
USAGE
  exit 2
}

# Mount USB stick partitions read-only, so their images can be listed.
mount_usb() {
  local dev name
  for dev in /dev/sd[a-z] /dev/sd[a-z][0-9]*; do
    [ -b "$dev" ] || continue
    findmnt -rn -S "$dev" >/dev/null && continue
    name=${dev#/dev/}
    mkdir -p "$usb_mount_dir/$name"
    if ! mount -o ro "$dev" "$usb_mount_dir/$name" 2>/dev/null; then
      rmdir "$usb_mount_dir/$name"
    fi
  done
}

list_images() {
  local dir f
  local -a found=() usb=()
  mount_usb
  # Wherever USB stick partitions are mounted, by us or by hand.
  mapfile -t usb < <(findmnt -rn -o SOURCE,TARGET | awk '$1 ~ "^/dev/sd" { print $2 }')
  for dir in "${image_dirs[@]}" "${usb[@]}"; do
    [ -d "$dir" ] || continue
    for f in "$dir"/*_ota_img_V*.img; do
      [ -f "$f" ] && found+=("$f")
    done
  done
  if [ "${#found[@]}" -eq 0 ]; then
    echo "No *_ota_img_V*.img images in ${image_dirs[*]} or on a USB stick" >&2
    return 1
  fi
  printf '%s\n' "${found[@]}" | sort -u
}

# Offsets and sizes of the image's cpio members ("newc" or "newc with
# CRC"), and the MD5 of each member listed in its cpio_item_md5.
declare -A member_offset=() member_size=() member_hash=()

read_bytes() {
  dd if="$1" iflag=skip_bytes,count_bytes skip="$2" count="$3" bs=4M status=none
}

member() {
  read_bytes "$image" "${member_offset[$1]}" "${member_size[$1]}"
}

index_image() {
  local pos=0 hdr name namesize filesize data total first=
  total=$(stat -c %s "$image")
  while :; do
    hdr=$(read_bytes "$image" "$pos" 110)
    [ "${#hdr}" -eq 110 ] || die "$image: truncated cpio archive"
    case "${hdr:0:6}" in
      070701 | 070702) ;;
      *) die "$image: not a cpio (newc) archive" ;;
    esac
    filesize=$((16#${hdr:54:8}))
    namesize=$((16#${hdr:94:8}))
    name=$(read_bytes "$image" $((pos + 110)) $((namesize - 1)))
    data=$(((pos + 110 + namesize + 3) & ~3))
    [ "$name" = 'TRAILER!!!' ] && break
    first=${first:-$name}
    member_offset[$name]=$data
    member_size[$name]=$filesize
    pos=$(((data + filesize + 3) & ~3))
    [ "$pos" -le "$total" ] || die "$image: truncated at $name"
  done
  [ "$first" = sw-description ] || die "$image: sw-description is not the first member"
}

# Check every member against cpio_item_md5, which factory images and this
# flake's images both carry. It guards against corrupted files, not against
# tampering.
verify_image() {
  local hash name got
  [ -n "${member_offset[cpio_item_md5]-}" ] || die "$image has no cpio_item_md5"
  while read -r hash name; do
    [ -n "${member_offset[$name]-}" ] || die "$image: $name is in cpio_item_md5 but missing"
    member_hash[$name]=$hash
  done < <(member cpio_item_md5)
  for name in sw-description kernel rootfs; do
    [ -n "${member_hash[$name]-}" ] || die "$image: cpio_item_md5 does not list $name"
  done
  for name in "${!member_hash[@]}"; do
    echo "Checking $name (${member_size[$name]} bytes)"
    got=$(member "$name" | md5sum | cut -d' ' -f1)
    [ "$got" = "${member_hash[$name]}" ] || die "$image: $name is corrupt (md5 $got)"
  done
}

# The factory U-Boot package (TOC1, "sunxi-package"). boot0 loads it from
# 16400 KiB, with a backup copy at 12288 KiB.
uboot_offset=$((16400 * 1024))

uboot_version() {
  grep -a -o 'U-Boot 20[^)]*)' | head -n 1 || true
}

# Stock images carry a factory U-Boot package, which our SWUpdate discards
# (the "awuboot" handler is Allwinner's). Refuse an image whose package
# differs from the installed one: that firmware may depend on its U-Boot.
# This runs before SWUpdate, which writes kernel and rootfs before it gets
# to the uboot member.
check_uboot() {
  local size have want
  [ -n "${member_offset[uboot]-}" ] || return 0
  size=${member_size[uboot]}
  [ "$(member uboot | head -c 13)" = sunxi-package ] ||
    die "$image: the uboot member is not a sunxi-package"
  [ "$(read_bytes "$device" "$uboot_offset" 13)" = sunxi-package ] ||
    die "no factory U-Boot package at 16400 KiB on $device"
  if cmp -s <(member uboot) <(read_bytes "$device" "$uboot_offset" "$size"); then
    echo "The image's factory U-Boot matches the installed one"
    return 0
  fi
  want=$(member uboot | uboot_version) || true
  have=$(read_bytes "$device" "$uboot_offset" "$size" | uboot_version) || true
  if [ "$ignore_uboot" = 0 ]; then
    die "$image ships a different factory U-Boot (${want:-unknown}) than the installed one (${have:-unknown}); pass --ignore-uboot to install it anyway with the installed U-Boot"
  fi
  echo "Warning: keeping the installed factory U-Boot (${have:-unknown}); the image ships ${want:-unknown}" >&2
}

# Re-read what SWUpdate wrote and compare it with the image.
verify_written() {
  local target=$1 name dev got
  for name in kernel rootfs; do
    case "$name" in
      kernel) dev="${device}p$(($(slot_part "$target") - 2))" ;;
      rootfs) dev="${device}p$(slot_part "$target")" ;;
    esac
    blockdev --flushbufs "$dev"
    got=$(read_bytes "$dev" 0 "${member_size[$name]}" | md5sum | cut -d' ' -f1)
    [ "$got" = "${member_hash[$name]}" ] || die "$dev does not match $name after the install"
  done
}

reboot=0
overwrite_stock=0
ignore_uboot=0
image=
while [ $# -gt 0 ]; do
  case "$1" in
    --reboot) reboot=1 ;;
    --overwrite-stock) overwrite_stock=1 ;;
    --ignore-uboot) ignore_uboot=1 ;;
    -h | --help) usage ;;
    -*) usage ;;
    *)
      [ -z "$image" ] || usage
      image=$1
      ;;
  esac
  shift
done

if [ -z "$image" ]; then
  list_images
  exit 0
fi
[ -f "$image" ] || die "$image: no such file"

# The running slot comes from the kernel command line, never from the
# U-Boot environment: a slot booted once from the U-Boot prompt leaves the
# environment naming the other slot.
booted=$(booted_slot)
[ -n "$booted" ] || die "cannot tell which slot is running"
target=$(other_slot "$booted")
selection="stable,now_${booted}_next_${target}"

index_image
verify_image
[[ "$(member sw-description)" == *"now_${booted}_next_${target}"* ]] ||
  die "$image has no now_${booted}_next_${target} selection"
check_uboot

contents=$(slot_contents "$target")
if [ "$contents" = stock ] && [ "$overwrite_stock" = 0 ]; then
  die "slot $target holds the stock firmware; pass --overwrite-stock to replace it"
fi

echo "Installing $image into slot $target (replacing: $(describe_contents "$contents"))"
install -d -m 0700 /run/swupdate
# -m: don't set SWUpdate's update-state variable, which the factory U-Boot
# doesn't know. The transaction marker stays, as with the stock SWUpdate.
TMPDIR=/run/swupdate/ swupdate -m -e "$selection" -i "$image" ||
  die "SWUpdate failed; the U-Boot environment still selects the running slot"

verify_written "$target"
[ "$(fw_printenv -n root_partition)" = "rootfs$target" ] ||
  die "SWUpdate did not select slot $target"
# Stock images don't set mmc_root, the stock kernel's root device; the
# stock updater does. NixOS ignores it.
fw_setenv mmc_root "${device}p$(slot_part "$target")"
echo "Installed $(describe_contents "$(slot_contents "$target")") into slot $target; it boots next"

if [ "$reboot" = 1 ]; then
  systemctl reboot
elif [ -t 0 ]; then
  read -r -p "Reboot now? [y/N] " answer
  case "$answer" in
    [yY]*) systemctl reboot ;;
  esac
fi
