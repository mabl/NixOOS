# shellcheck shell=bash
# backup-card: a whole-card backup of the stock card, its SHA-256 and the card's identity record. Defines functions
# only; the wrapper (nix/flake/apps.nix) calls `main "$@"`; nix/tests/flash-card.nix runs it on image files.
#
# The identity record (OUT.img.identity, key=value lines) is what flash-card --replace-stock-copy later needs to tell a
# copy of the stock card from the stock card itself, whose content is the same: the card's capacity in bytes and
# 512-byte sectors (blockdev, the kernel's size of the whole device) and, when the card sits in an SD/MMC host of this
# computer (not a USB reader, which hides it), its CID. The record is written only after the copy completed and was
# read whole (the file as large as the card) and the SHA-256 is computed, with that digest in it: a short or failed
# copy leaves no record. --identity-only writes the record alone and copies nothing: for a stock card whose backup
# predates the records (put it in a reader once). The record stays beside the backup, on this computer.
usage() {
  cat << EOF
usage: backup-card /dev/sdX OUT.img
       backup-card --identity-only /dev/sdX OUT.identity

Copies the whole card /dev/sdX to OUT.img (never over an existing file), writes its SHA-256 to OUT.img.sha256 and the
card's identity record to OUT.img.identity: the card's capacity (bytes, 512-byte sectors) and, if the card is in an
SD/MMC host of this computer (not a USB reader), its CID; written only once the copy is complete and read whole, with
the backup's digest in it. flash-card --replace-stock-copy needs that record to tell a copy of the stock card from the
stock card itself. --identity-only writes the record alone and copies nothing. Reading /dev/sdX needs root.
EOF
  exit 2
}

die() {
  echo "backup-card: $*" >&2
  exit 1
}

# the source's capacity in bytes and its logical sector size; a regular file (the tests) stands in for a card
capacity_of() {
  if [ -b "$1" ]; then
    blockdev --getsize64 "$1" || die "cannot read the size of $1"
  else
    stat -L -c %s "$1" || die "cannot read the size of $1"
  fi
}

sector_size_of() {
  if [ -b "$1" ]; then
    blockdev --getss "$1" || die "cannot read the sector size of $1"
  else
    echo 512
  fi
}

# the CID of a card in an SD/MMC host (sysfs: the block device's device/cid), else nothing
cid_of() {
  local n sys
  [ -b "$1" ] || return 0
  n=$(stat -L -c '%Hr:%Lr' "$1") || die "cannot stat $1"
  sys=$(readlink -e "/sys/dev/block/$n") || die "$1: no sysfs entry for $n"
  [ ! -e "$sys/partition" ] || die "$1 is a partition: give the whole card"
  if [ -r "$sys/device/cid" ]; then
    tr -d '\n' < "$sys/device/cid" || die "cannot read $sys/device/cid"
  fi
}

# writes the identity record of $1 to $2 (a new file), with the backup's digest $3 when there is one
write_identity() {
  local cap ss cid tmp
  cap=$(capacity_of "$1") || exit 1
  ss=$(sector_size_of "$1") || exit 1
  [ "$ss" = 512 ] || die "$1 has $ss-byte sectors, not 512: not a card this build knows"
  [ "$cap" -gt 0 ] && [ $((cap % 512)) = 0 ] || die "$1: capacity $cap bytes is not a whole number of sectors"
  cid=$(cid_of "$1") || exit 1
  tmp=$(mktemp "$(dirname "$2")/.identity.XXXXXX") || die "cannot create a temporary file beside $2"
  {
    echo "# the stock card's identity, recorded by nix run .#backup-card on $(date -u +%Y-%m-%dT%H:%M:%SZ):"
    echo "# flash-card --replace-stock-copy refuses a target of this capacity or with this CID"
    echo "capacity_bytes=$cap"
    echo "sectors=$((cap / 512))"
    echo "sector_size=512"
    if [ -n "$cid" ]; then
      echo "cid=$cid"
    else
      echo "# no CID: the card was read through a USB reader, which hides it (an SD/MMC host shows it)"
    fi
    [ -z "$3" ] || echo "backup_sha256=$3"
  } > "$tmp" || die "cannot write $tmp"
  # the name only now, and only if it is still free
  ln -T -- "$tmp" "$2" || {
    rm -f "$tmp"
    die "$2 exists: not overwritten"
  }
  rm -f "$tmp"
  echo "identity record: $2 ($cap bytes, $((cap / 512)) sectors$(if [ -n "$cid" ]; then echo ", CID $cid"; else echo ", no CID through this reader"; fi))"
}

main() {
  local src out cap size sum
  case "${1:-}" in
    -h | --help | "") usage ;;
    --identity-only)
      src="${2:-}"
      out="${3:-}"
      [ -n "$src" ] && [ -n "$out" ] && [ $# = 3 ] || usage
      [ -b "$src" ] || [ -f "$src" ] || die "$src is neither a block device nor a file"
      [ ! -e "$out" ] || die "$out exists: not overwritten"
      write_identity "$src" "$out" ""
      echo "Nothing was copied. Keep $out beside the backup of this card."
      return 0
      ;;
  esac
  src="$1"
  out="${2:-}"
  [ -n "$out" ] && [ $# = 2 ] || usage
  [ -b "$src" ] || [ -f "$src" ] || die "$src is neither a block device nor a file"
  for f in "$out" "$out.sha256" "$out.identity"; do
    [ ! -e "$f" ] || die "$f exists: not overwritten"
  done
  cap=$(capacity_of "$src") || exit 1
  dd if="$src" of="$out" bs=4M conv=fsync status=progress || die "the copy failed: $out is incomplete, no identity record written"
  size=$(stat -c %s "$out") || die "cannot stat $out"
  [ "$size" = "$cap" ] || die "$out is $size bytes, the card $cap: a short read, no identity record written; keep or remove the file yourself"
  sum=$(sha256sum "$out" | tee "$out.sha256") || die "cannot compute the SHA-256"
  echo "$sum"
  write_identity "$src" "$out.identity" "${sum%% *}"
  echo "Keep $out, $out.sha256 and $out.identity together and safe (two places): the image holds the unit's calibration"
  echo "and licences; the record is what lets flash-card tell a copy of this card from the card itself."
}
