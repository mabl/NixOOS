# shellcheck shell=bash
# vm-x86: the OOS system of configurations/qemu-x86.nix in QEMU with KVM (`nix run .#vm-x86`, checks.vm-x86).
# Sourced by the run script (nix/pkgs/vm-x86.nix: the app, the checks' test variants), which sets before `main "$@"`:
#   IMAGE    the card image (.img.zst)      LAYOUT  its layout.json
#   MACHINE  QEMU's machine arguments       SDCARD  the SD card arguments, @CARD@ for the card file
#
# The card is a writable copy of the card image in the state folder, kept from one start to the next (/oos, installed
# updates). There is no U-Boot: before every start this script plays the loader. It takes kernel, initramfs and
# command line from the boot image in oos-image (oos-rollback when oos-image holds no image with a valid id) and starts
# them with QEMU's direct kernel boot. The serial console is the third port (ttyS2), as on the scope: oos-ui sends the
# front panel's LED frames to ttyS0. The display has the scope's 1024x600; oos-ui takes the keyboard and the mouse (a
# relative one: OOS takes no absolute pointer that is not a touch screen; in the window Ctrl-Alt-G lets it go). A reboot of the guest ends QEMU (-no-reboot) and starts it again from the card,
# so an update OOS installed is what runs next; a power-off (or Ctrl-A x) ends the script. Not emulated: U-Boot's start
# counter and its rollback after starts that never reached user space.

usage() {
  cat << EOF
usage: vm-x86 [--state-dir DIR] [--reset] [--window | --headless] [--web-port N] [--scpi-port N] [--hislip-port N]
              [--ssh-port N] [-- QEMU ARGUMENTS...]
The whole OOS system (the MHO900's userland, family mho) natively on x86_64 in QEMU with KVM.
  --state-dir DIR  the writable card and the console log (default \$XDG_STATE_HOME/oos-vm-x86, or
                   \$HOME/.local/state/oos-vm-x86); the card is made from the image at the first start
  --reset          make the card afresh from the image (its /oos and installed updates are lost)
  --window         the display in a window, scaled to the window's size (the default with DISPLAY or WAYLAND_DISPLAY
                   set)
  --headless       no display; the serial console only
  --web-port N     host port for OOS's web remote (guest 8080; default 18080)
  --scpi-port N    host port for SCPI (guest 5555; default 15555)
  --hislip-port N  host port for HiSLIP (guest 4880; default 14880)
  --ssh-port N     host port for SSH (guest 22; default 10022; OOS's SSH server is off until switched on)
The ports listen on 127.0.0.1 only. The serial console is this terminal: Ctrl-A x ends QEMU, Ctrl-A c its monitor.
EOF
}

die() {
  echo "vm-x86: $*" >&2
  exit 1
}

# the partition NAME of the layout: "START SIZE" in sectors
part() {
  jq -r --arg n "$1" '.partitions[] | select(.name == $n) | "\(.start) \(.size)"' "$LAYOUT"
}

# the boot image in partition NAME of CARD, unpacked into DIR, an empty folder (kernel, ramdisk, cmdline.txt);
# false when it holds none with a valid id
unpack_slot() {
  local card=$1 name=$2 dir=$3 start size
  read -r start size < <(part "$name")
  [ -n "$start" ] || die "the layout has no partition $name"
  dd if="$card" of="$dir/slot.img" bs=512 skip="$start" count="$size" status=none
  oos-bootimg info "$dir/slot.img" > "$dir/info.txt" 2>&1 || return 1
  oos-bootimg unpack "$dir/slot.img" "$dir" > /dev/null 2>&1 || return 1
  rm -f "$dir/slot.img"
}

# a folder of this run's own for the unpacked boot images (mktemp), removed when the script ends; nothing else is
# ever deleted
WORK=
cleanup() {
  if [ -n "$WORK" ]; then rm -rf "$WORK"; fi
}

main() {
  # GTK shows the guest 1:1 by default: a window the compositor sizes otherwise (tiling, HiDPI scaling) would show
  # only part of OOS's 1024x600 screen. zoom-to-fit scales it to the window, keeping its proportions.
  local gtk=gtk,zoom-to-fit=on
  local state="${XDG_STATE_HOME:-$HOME/.local/state}/oos-vm-x86" reset=0 display=none
  local web=18080 scpi=15555 hislip=14880 ssh=10022
  if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
    display=$gtk
  fi
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help)
        usage
        exit 0
        ;;
      --state-dir)
        state="${2:?--state-dir needs a folder}"
        shift
        ;;
      --reset) reset=1 ;;
      --window) display=$gtk ;;
      --headless) display=none ;;
      --web-port)
        web="${2:?}"
        shift
        ;;
      --scpi-port)
        scpi="${2:?}"
        shift
        ;;
      --hislip-port)
        hislip="${2:?}"
        shift
        ;;
      --ssh-port)
        ssh="${2:?}"
        shift
        ;;
      --)
        shift
        break
        ;;
      *)
        usage >&2
        exit 2
        ;;
    esac
    shift
  done

  mkdir -p "$state"
  local card="$state/card.img"
  if [ "$reset" = 1 ] || [ ! -e "$card" ]; then
    echo "vm-x86: making the card $card from $IMAGE"
    rm -f "$card.new"
    zstd -dq "$IMAGE" -o "$card.new"
    chmod u+w "$card.new"
    # QEMU's SD card wants a power of two
    local bytes=$(($(jq -r .totalSectors "$LAYOUT") * 512)) size=1
    while [ "$size" -lt "$bytes" ]; do size=$((size * 2)); done
    truncate -s "$size" "$card.new"
    # the backup GPT to the new end of the disk, as on a larger card
    sgdisk -e "$card.new" > /dev/null
    mv "$card.new" "$card"
  fi

  local accel=(-accel kvm -cpu host)
  if [ ! -r /dev/kvm ] || [ ! -w /dev/kvm ]; then
    echo "vm-x86: no access to /dev/kvm: emulated (TCG), many times slower"
    accel=(-accel tcg -cpu max)
  fi

  local sd=() a
  for a in "${SDCARD[@]}"; do sd+=("${a//@CARD@/$card}"); done

  if [ "$display" = none ]; then
    echo "vm-x86: no display (--window shows OOS's screen)"
  fi
  echo "vm-x86: web remote http://127.0.0.1:$web/  SCPI 127.0.0.1:$scpi  HiSLIP 127.0.0.1:$hislip  SSH 127.0.0.1:$ssh"
  echo "vm-x86: Ctrl-A x ends the machine; a reboot in OOS starts it again from the card"

  WORK=$(mktemp -d "${TMPDIR:-/tmp}/oos-vm-x86.XXXXXX")
  trap cleanup EXIT
  # a signal ends the script through its EXIT trap too
  trap 'exit 129' HUP
  trap 'exit 143' TERM
  local boot log="$state/console.log" slot rc
  while true; do
    slot=oos-image
    boot=$(mktemp -d "$WORK/boot.XXXXXX")
    if ! unpack_slot "$card" oos-image "$boot"; then
      echo "vm-x86: oos-image holds no image with a valid id; starting oos-rollback"
      slot=oos-rollback
      boot=$(mktemp -d "$WORK/boot.XXXXXX")
      unpack_slot "$card" oos-rollback "$boot" || die "neither oos-image nor oos-rollback holds an image with a valid id"
    fi
    echo "vm-x86: starting $slot: $(sed -n "s/.*name '\(.*\)'.*/\1/p" "$boot/info.txt"), id $(sed -n 's/^ *id \([0-9a-f]*\).*/\1/p' "$boot/info.txt" | cut -c1-16)"
    rc=0
    qemu-system-x86_64 "${MACHINE[@]}" "${accel[@]}" \
      -kernel "$boot/kernel" -initrd "$boot/ramdisk" -append "$(cat "$boot/cmdline.txt")" \
      "${sd[@]}" \
      -netdev "user,id=net,hostfwd=tcp:127.0.0.1:$web-:8080,hostfwd=tcp:127.0.0.1:$scpi-:5555,hostfwd=tcp:127.0.0.1:$hislip-:4880,hostfwd=tcp:127.0.0.1:$ssh-:22" \
      -device virtio-net-pci,netdev=net \
      -vga none -device virtio-gpu-pci,xres=1024,yres=600 -device virtio-keyboard-pci -device virtio-mouse-pci \
      -chardev "stdio,id=con,mux=on,signal=off,logfile=$log" -monitor chardev:con \
      -serial null -serial null -serial chardev:con \
      -display "$display" -no-reboot "$@" || rc=$?
    rm -rf "$WORK"/boot.*
    # the guest's last word: a reboot starts the machine again from the card, anything else ends here
    if [ "$rc" = 0 ] && grep -a -E 'reboot: (Restarting system|Power down)' "$log" | tail -n 1 | grep -q 'Restarting system'; then
      echo "vm-x86: the guest restarts"
      continue
    fi
    return "$rc"
  done
}
