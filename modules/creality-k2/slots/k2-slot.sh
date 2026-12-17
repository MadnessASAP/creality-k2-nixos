# k2-slot: show the root slots, and select the slot for the next boot.

usage() {
  echo "usage: k2-slot [status | select A|B]" >&2
  exit 2
}

show_status() {
  local booted bootEnv rootEnv next='' slot part label marks contents
  local -a warnings=()
  booted=$(booted_slot)
  bootEnv=$(fw_printenv -n boot_partition 2>/dev/null || true)
  rootEnv=$(fw_printenv -n root_partition 2>/dev/null || true)
  case "$rootEnv" in
    rootfsA) next=A ;;
    rootfsB) next=B ;;
  esac

  printf '%-6s %-4s %-24s %s\n' SLOT ROOT CONTENTS BOOT
  for slot in A B; do
    part=$(slot_part "$slot")
    contents=$(slot_contents "$slot")
    marks=
    if [ "$slot" = "$booted" ]; then marks+="*"; fi
    if [ "$slot" = "$next" ]; then marks+=">"; fi
    printf '%-6s %-4s %-24s %s\n' "$slot$marks" "p$part" \
      "$(describe_contents "$contents")" "boot$slot (p$((part - 2))): $(boot_kind "$slot")"

    label=$(sfdisk --part-label "$device" "$part" 2>/dev/null || echo "?")
    if [ "$label" != "rootfs$slot" ]; then
      warnings+=("p$part is labelled '$label', but the factory U-Boot and the stock updater expect rootfs$slot: sfdisk --part-label $device $part rootfs$slot")
    fi
  done
  echo
  echo "* booted (${booted:-unknown}), > next boot: boot_partition=${bootEnv:-unset} root_partition=${rootEnv:-unset}"
  if [ -n "$next" ] && [ "$bootEnv" != "boot$next" ]; then
    warnings+=("boot_partition and root_partition name different slots")
  fi
  local w
  for w in "${warnings[@]}"; do
    echo "Warning: $w" >&2
  done
}

select_slot() {
  local slot contents
  case "${1:-}" in
    A | a) slot=A ;;
    B | b) slot=B ;;
    *) usage ;;
  esac
  contents=$(slot_contents "$slot")

  case "$contents" in
    nixos*)
      install_shim "$slot" || die "cannot install the shim of slot $slot"
      ;;
    stock)
      [ "$(boot_kind "$slot")" = "stock kernel" ] ||
        die "boot$slot does not hold a stock kernel"
      ;;
    *)
      die "slot $slot holds no NixOS or stock system ($(describe_contents "$contents"))"
      ;;
  esac

  set_boot_env "$slot"
  echo "Selected slot $slot ($(describe_contents "$contents")) for the next boot"
}

case "${1:-status}" in
  status) show_status ;;
  select) select_slot "${2:-}" ;;
  *) usage ;;
esac
