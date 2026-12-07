# shellcheck shell=bash
# IMAGE, LAYOUT and SYSTEM_CONF_CHECK come from the wrapper (nix/flake/apps.nix)
# shellcheck disable=SC2154
# flash-card: write the full card image and the unit's own data (/rigol, the vendor storage). Defines functions only; the wrapper
# (nix/flake/apps.nix) sets IMAGE (a .img.zst), LAYOUT (layout.json) and SYSTEM_CONF_CHECK (oos-system-conf-check)
# and calls `main "$@"`, and
# nix/tests/flash-card.nix runs both the app and single functions on image files.
#
# The backup and the target are opened once, before any check; every check and every write goes through those
# descriptors (/proc/self/fd/N), never through the names again. `main` always opens the target itself and hands the
# descriptor to `worker`: a block device opened exclusively (the kernel refuses that while it is mounted or held,
# and keeps it so), a new image file as an unnamed file (O_TMPFILE) in the target's directory, which gets its name
# only at the end, by a link that fails if the name exists by then. A run that stops leaves no file and removes none.
# The stock card is never written; a copy of it (the clone in the scope's slot, exported by nix run .#ram-boot -- --ums)
# only on a card, with --replace-stock-copy, not as large as the backup's stock card, and after a typed phrase.
usage() {
  cat << EOF
usage: flash-card (--from-backup STOCK.img | --no-unit-data) [--system-conf FILE] [--overwrite-unit-data]
                  [--replace-stock-copy [--stock-identity FILE]] [--yes] TARGET

Writes the full card image to TARGET (a whole block device such as /dev/sdX, or a new image file), then:
  --from-backup STOCK.img  copies the unit's own 'rigol' partition (FPGA images, clock tables, calibration,
                           vendor.bin) from a whole-card backup of the stock card (nix run .#backup-card), and
                           its Rockchip vendor storage (256 KiB at 3.5 MiB: the unit's Ethernet address, which
                           the card's U-Boot reads and gives the system); a backup without one is copied without
  --no-unit-data           leaves the 'rigol' partition as built: empty (OOS then runs on its demo signal),
                           or the unit data built in with oos.card.unitData.rigolImage; no vendor storage (the
                           card's U-Boot then derives an Ethernet address from the CPU ID)
  --system-conf FILE       puts FILE on the card's data partition as /oos/system.conf: OOS's system settings
                           (network, name, remote services, ...), checked first as OOS reads them
  --overwrite-unit-data    allows a target card that already holds a full card with the unit's rigol
                           filesystem (it is lost; the copy in the backup stays)
  --replace-stock-copy     allows a target CARD that carries the marks of the stock card (a PARM table, the stock
                           boot magic, the stock 'rigol' filesystem): a copy of it made with backup-card or dd,
                           for instance the clone in the scope's slot (nix run .#ram-boot -- --ums). Nothing in
                           the content tells a copy from the stock card, so the stock card's identity record is
                           required (--stock-identity FILE, or STOCK.img.identity beside --from-backup's backup:
                           nix run .#backup-card writes it, or alone with --identity-only): a target with the
                           recorded capacity, or the recorded CID when the host shows one, is refused as possibly
                           the stock card itself; then the marks are shown and a phrase naming the target and its
                           capacity must be typed (--yes does not stand in for it). THE STOCK CARD ITSELF IS
                           DESTROYED THE SAME WAY if it is confused with a copy of the same capacity: check the
                           card's label. Never for a file. The copy's stock 'rigol' filesystem (LBA 5047360) lies
                           beyond the image and stays on the card: a later run sees that mark again.
  --stock-identity FILE    the stock card's identity record for --replace-stock-copy
  --yes                    no confirmation prompt
Refused: the stock card or a copy of it (unless --replace-stock-copy), the backup itself, a partition, a loop or
other virtual device, a card in use (mounted, held, swap, opened exclusively), a card with other than 512-byte
sectors or too small, a card whose partition table cannot be read, an existing file. The stock card is never
written: keep it as the way back.
EOF
  exit 2
}

die() {
  echo "flash-card: $*" >&2
  exit 1
}

# the stock card (docs/layout.md): PARM table, boot magic of the stock loader, ext4 "rigol" partition
STOCK_PARM_LBA=8192
STOCK_BOOT_LBA=122880
STOCK_RIGOL_LBA=5047360
STOCK_RIGOL_SECTORS=1024000
# Rockchip's vendor storage at 3.5 MiB: four copies of 64 KiB, each starting with the tag 0x524b5644 ("DVKR" on the
# card), the unit's Ethernet address among the records; the full card has it at the same place (layout.json
# vendorStorage), where its U-Boot reads it (mainline-gaps.md G-NET-2)
STOCK_VENDOR_LBA=7168
STOCK_VENDOR_SECTORS=512

# the descriptors of the backup (B) and the target (T) as paths, and the names the user gave
B="" T="" backup="" target=""
nm() {
  if [ -n "$T" ] && [ "$1" = "$T" ]; then
    echo "$target"
  elif [ -n "$B" ] && [ "$1" = "$B" ]; then
    echo "$backup"
  else
    echo "$1"
  fi
}

# REPLY: COUNT bytes at byte OFFSET of FILE as hex, shorter at the end of FILE; a read error ends the script
read_hex() {
  REPLY=$(dd if="$1" iflag=skip_bytes,count_bytes skip="$2" count="$3" bs=4096 status=none | od -An -v -tx1 |
    tr -d ' \n') || die "cannot read $(nm "$1") at byte $2"
}

size_of() {
  if [ -b "$1" ]; then
    blockdev --getsize64 "$1" || die "cannot read the size of $(nm "$1")"
  else
    stat -L -c %s "$1" || die "cannot read the size of $(nm "$1")"
  fi
}

# an ext4 filesystem labelled "rigol" starting at LBA $2 of $1
is_rigol() {
  read_hex "$1" $(($2 * 512 + 1024 + 56)) 2
  [ "$REPLY" = 53ef ] || return 1
  read_hex "$1" $(($2 * 512 + 1024 + 120)) 16
  [ "$REPLY" = 7269676f6c0000000000000000000000 ]
}

# the lines of $1 as one, comma-separated
listed() {
  paste -sd, - <<< "$1" | sed 's/,/, /g'
}

# prints what marks $1 as the stock card (or a copy of it)
stock_marks() {
  read_hex "$1" $((STOCK_PARM_LBA * 512)) 4
  [ "$REPLY" != 5041524d ] || echo "PARM table at LBA $STOCK_PARM_LBA"
  read_hex "$1" $((STOCK_BOOT_LBA * 512)) 4
  case "$REPLY" in 4b524e4c | 4f4f534b) echo "stock boot magic at LBA $STOCK_BOOT_LBA" ;; esac
  if is_rigol "$1" $STOCK_RIGOL_LBA; then echo "ext4 'rigol' at LBA $STOCK_RIGOL_LBA"; fi
}

# prints the start LBAs of the partitions in $1's table. No table only when no MBR signature and no GPT header
# (primary or backup) is there; a table that is there must be read, or the script ends.
table_starts() {
  local size mbr gpt=no err json="" label="" pt="" rc=0 starts
  size=$(size_of "$1") || exit 1
  # less than a sector holds no table (and sfdisk does not open it)
  [ "$size" -ge 512 ] || return 0
  read_hex "$1" 510 2
  mbr=$REPLY
  read_hex "$1" 512 8
  [ "$REPLY" != 4546492050415254 ] || gpt=yes
  if [ "$size" -ge 1024 ]; then
    read_hex "$1" $((size / 512 * 512 - 512)) 8
    [ "$REPLY" != 4546492050415254 ] || gpt=yes
  fi
  err=$(mktemp) || die "cannot create a temporary file"
  # sfdisk (dos, gpt, sun, sgi, bsd) tells "no table" from an error by its message
  json=$(LC_ALL=C sfdisk -J "$1" 2> "$err") || rc=$?
  if [ "$rc" != 0 ]; then
    json=""
    grep -q "does not contain a recognized partition table" "$err" || {
      rm -f "$err"
      die "$(nm "$1"): sfdisk cannot read it"
    }
  fi
  # blkid knows more table types (atari, mac, aix...); it exits 2 for nothing found, and says why when it fails
  rc=0
  pt=$(LC_ALL=C blkid -p -o value -s PTTYPE "$1" 2> "$err") || rc=$?
  if { [ "$rc" != 0 ] && [ "$rc" != 2 ]; } || [ -s "$err" ]; then
    rm -f "$err"
    die "$(nm "$1"): blkid cannot probe it"
  fi
  rm -f "$err"
  if [ -n "$json" ]; then
    label=$(jq -er .partitiontable.label <<< "$json") || die "$(nm "$1"): unreadable partition table listing"
  fi
  if [ -z "$label" ]; then
    [ -z "$pt" ] || die "$(nm "$1") has a partition table flash-card cannot read (table type $pt): erase it first"
    [ "$mbr" != 55aa ] && [ "$gpt" = no ] ||
      die "$(nm "$1") has a partition table flash-card cannot read (an MBR signature or GPT header sfdisk does not" \
        "read): erase it first"
    return 0
  fi
  [ "$gpt" = no ] || [ "$label" = gpt ] ||
    die "$(nm "$1") has a partition table flash-card cannot read (a GPT header sfdisk reads as $label): erase it first"
  [ -z "$pt" ] || [ "$pt" = "$label" ] ||
    die "$(nm "$1") has a partition table flash-card cannot read (sfdisk: $label, blkid: $pt): erase it first"
  starts=$(jq -r '.partitiontable.partitions[]?.start' <<< "$json") ||
    die "$(nm "$1"): unreadable partition table listing"
  echo "$starts"
}

# prints the LBAs on $1 that hold an ext4 "rigol": the full card's rigol partition and any partition in its table
unit_data_at() {
  local starts lba
  starts=$(table_starts "$1") || exit 1
  for lba in "$rigol_start" $starts; do
    if is_rigol "$1" "$lba"; then echo "$lba"; fi
  done
}

# major:minor of the block device $1 (or of the device holding the filesystem of file $1 with --fs)
devnum() {
  if [ "$1" = --fs ]; then
    stat -L -c '%Hd:%Ld' "$2" || die "cannot stat $(nm "$2")"
  else
    stat -L -c '%Hr:%Lr' "$1" || die "cannot stat $(nm "$1")"
  fi
}

# the sysfs directory of the block device $1
sysdir() {
  local n
  n=$(devnum "$1") || exit 1
  readlink -e "/sys/dev/block/$n" || die "$(nm "$1"): no sysfs entry for $n"
}

# names in the sysfs directory $1 (holders, slaves); a directory that cannot be read ends the script
entries() {
  [ -d "$1" ] || die "no $1"
  ls -A "$1" || die "cannot list $1"
}

# major:minor of the disks under the sysfs block device $1: through partitions, device mapper, RAID
base_disks() {
  local s l
  if [ -d "$1/slaves" ]; then
    l=$(entries "$1/slaves") || exit 1
    if [ -n "$l" ]; then
      for s in "$1"/slaves/*; do base_disks "$(readlink -e "$s")" || exit 1; done
      return 0
    fi
  fi
  if [ -e "$1/partition" ]; then
    cat "$(dirname "$1")/dev" || die "cannot read $(dirname "$1")/dev"
  else
    cat "$1/dev" || die "cannot read $1/dev"
  fi
}

# checks that the backup and the target are not the same file, device or disk
check_alias() {
  local t bi ti b disks n
  bi=$(stat -L -c %d:%i "$B") || die "cannot stat $backup"
  ti=$(stat -L -c %d:%i "$T") || die "cannot stat $target"
  [ "$bi" != "$ti" ] || die "$target is the backup $backup itself (the same file)"
  [ -b "$T" ] || return 0
  t=$(devnum "$T") || exit 1
  if [ -b "$B" ]; then
    b=$(devnum "$B") || exit 1
    [ "$b" != "$t" ] || die "$target is the backup device $backup"
  else
    b=$(devnum --fs "$B") || exit 1
  fi
  # a filesystem without a block device (tmpfs, btrfs, network) cannot lie on the target unless it is mounted
  [ -e "/sys/dev/block/$b" ] || return 0
  disks=$(base_disks "$(readlink -e "/sys/dev/block/$b")") || exit 1
  for n in $disks; do
    [ "$n" != "$t" ] || die "$target is the disk the backup $backup lies on"
  done
}

# checks the content of the target ($1: its kind): never the stock card; a copy of it (nothing in the content tells
# the two apart) only on a card, with --replace-stock-copy, when the target is not as large as the backup's stock
# card, and after the phrase (confirm_stock_copy, asked once the target is shown); the unit's data only with consent.
# Sets stock_found to the marks
check_content() {
  local marks lbas
  marks=$(stock_marks "$T") || exit 1
  stock_found=$marks
  if [ -n "$marks" ]; then
    [ -n "$replace" ] || die "$target looks like the stock card or a copy of it ($(listed "$marks")):" \
      "flash-card never writes the stock card; use a spare card, or for a copy of it (never the original: see --help)" \
      "--replace-stock-copy"
    [ "$1" = block ] || die "$target looks like the stock card or a copy of it ($(listed "$marks")):" \
      "--replace-stock-copy is for a card (a block device), not a file; flash-card never overwrites a file"
    check_stock_identity
  fi
  lbas=$(unit_data_at "$T") || exit 1
  if [ -n "$lbas" ] && [ -z "$overwrite" ]; then
    die "$target holds the unit's rigol filesystem (LBA $(echo "$lbas" | sort -un | paste -sd, -)):" \
      "give --overwrite-unit-data to replace it"
  fi
}

# --replace-stock-copy: the stock card's identity record (nix run .#backup-card writes it beside the backup as
# STOCK.img.identity, or alone with --identity-only; --stock-identity FILE names another): the card's capacity and, if
# it was read in an SD/MMC host, its CID. Nothing in the content tells a copy from the stock card; the record is the
# independent evidence. Sets stock_capacity, stock_cid; the record must be there and whole
load_stock_identity() {
  local file=$identity line key value
  if [ -z "$file" ]; then
    [ -n "$backup" ] || die "--replace-stock-copy needs the stock card's identity record: --stock-identity FILE" \
      "(nix run .#backup-card writes STOCK.img.identity beside a backup, or the record alone with --identity-only)"
    file="$backup.identity"
  fi
  [ -f "$file" ] || die "--replace-stock-copy needs the stock card's identity record, and $file is not there" \
    "(nix run .#backup-card -- --identity-only /dev/sdX FILE records the stock card in a reader; a backup made by an" \
    "older backup-card has none)"
  stock_capacity="" stock_cid="" stock_sha=""
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "#"* | "") continue ;;
    esac
    key=${line%%=*}
    value=${line#*=}
    case "$key" in
      capacity_bytes) stock_capacity=$value ;;
      cid) stock_cid=$value ;;
      backup_sha256) stock_sha=$value ;;
      sectors | sector_size) ;;
      *) die "$file: not an identity record of backup-card (unknown line '$line')" ;;
    esac
  done < "$file"
  [[ "$stock_capacity" =~ ^[0-9]+$ ]] && [ "$stock_capacity" -gt 0 ] ||
    die "$file: no capacity_bytes line: not an identity record of backup-card"
  [ -z "$stock_cid" ] || [[ "$stock_cid" =~ ^[0-9a-fA-F]{32}$ ]] || die "$file: the cid line is not a CID (32 hex digits)"
  # a record written with a backup names the backup's digest: with the backup's own .sha256 at hand, they must agree
  if [ -n "$stock_sha" ] && [ -n "$backup" ] && [ -f "$backup.sha256" ]; then
    [ "$(cut -d ' ' -f 1 < "$backup.sha256" | head -n 1)" = "$stock_sha" ] ||
      die "$file was not written with the backup $backup (its backup_sha256 differs from $backup.sha256): not its record"
  fi
  stock_identity_file=$file
}

# the CID of the target card when its host shows one (an SD/MMC host; a USB reader or the scope's gadget hides it):
# the block device's sysfs directory ($target_sys, set by the worker) has device/cid then
target_cid() {
  [ -n "$target_sys" ] && [ -r "$target_sys/device/cid" ] || return 0
  tr -d '\n' < "$target_sys/device/cid" || die "cannot read $target_sys/device/cid"
}

# --replace-stock-copy: the target against the record: not the stock card's capacity, not its CID. Sets target_bytes
check_stock_identity() {
  local cid
  load_stock_identity
  target_bytes=$(size_of "$T") || exit 1
  [ "$target_bytes" != "$stock_capacity" ] ||
    die "$target has the stock card's capacity ($target_bytes bytes, as recorded in $stock_identity_file): it may be the" \
      "stock card itself; refused, --replace-stock-copy or not. A copy on a card of another capacity can be replaced;" \
      "one on a card of the same capacity must be erased by hand, and only if it is not your only copy"
  cid=$(target_cid) || exit 1
  if [ -n "$cid" ] && [ -n "$stock_cid" ]; then
    [ "${cid,,}" != "${stock_cid,,}" ] ||
      die "$target has the stock card's CID ($cid, as recorded in $stock_identity_file): it is the stock card; refused"
  fi
}

# --replace-stock-copy: the marks ($1) shown, the target's capacity against the recorded one, and the phrase naming the
# target and its capacity typed; --yes does not stand in for it
confirm_stock_copy() {
  local answer phrase="replace the stock copy of $target_bytes bytes on $target"
  echo "WARNING: $target carries the marks of the stock card: $(listed "$1")."
  echo "--replace-stock-copy: it is overwritten as a whole if you confirm. The stock card itself must never be written,"
  echo "and nothing in the content tells a copy from it: only the card does. This target is $target_bytes bytes" \
    "($(((target_bytes + 500000000) / 1000000000)) GB)$(if [ -n "$(target_cid)" ]; then echo ", CID $(target_cid)"; fi);" \
    "the stock card is $stock_capacity bytes ($(((stock_capacity + 500000000) / 1000000000)) GB)$(if [ -n "$stock_cid" ]; then echo ", CID $stock_cid"; fi)" \
    "($stock_identity_file). Check the card's label too."
  printf "Type '%s' to go on: " "$phrase"
  read -r answer || answer=""
  [ "$answer" = "$phrase" ] || {
    echo "nothing written"
    exit 1
  }
}

# checks a block device target: a physical whole disk nothing uses, 512-byte sectors, large enough
check_block() {
  local sys name p h nums=() info f i src m swaps n
  sys=$(sysdir "$T") || exit 1
  name=$(basename "$sys")
  n=$(devnum "$T") || exit 1
  # a loop device may show any file, the backup too, at any offset
  if [ -e "$sys/loop" ] || [ "${n%%:*}" = 7 ]; then
    die "$target is a loop device ($name): flash-card writes a card, not a file behind a device"
  fi
  case "$sys" in
    /sys/devices/virtual/*) die "$target ($name) is a virtual block device (device mapper, RAID, nbd, zram...), not a card" ;;
  esac
  [ -e "$sys/device" ] || die "$target ($name) is not a physical disk"
  [ ! -e "$sys/partition" ] || die "$target is a partition ($name): give the whole card"
  h=$(entries "$sys/slaves") || exit 1
  [ -z "$h" ] || die "$target ($name) is built on other devices: give the card itself"
  for p in "$sys" "$sys"/"$name"*; do
    [ "$p" = "$sys" ] || [ -e "$p/partition" ] || continue
    h=$(entries "$p/holders") || exit 1
    [ -z "$h" ] || die "$(basename "$p") is in use by $(echo "$h" | paste -sd, -)"
    n=$(cat "$p/dev") || die "cannot read $p/dev"
    nums+=("$n")
  done
  # mounts by device number (field 3) and by mount source (after the "-" separator), whatever its name
  info=$(cat /proc/self/mountinfo) || die "cannot read /proc/self/mountinfo"
  while read -r -a f; do
    for ((i = 6; i < ${#f[@]}; i++)); do [ "${f[i]}" != - ] || break; done
    src=${f[i + 2]:-}
    if [ -b "$src" ]; then src=$(devnum "$src") || exit 1; else src=""; fi
    for p in "${nums[@]}"; do
      [ "${f[2]}" != "$p" ] && [ "$src" != "$p" ] || die "$target or one of its partitions is mounted (${f[4]})"
    done
  done <<< "$info"
  m=$(lsblk -nro MOUNTPOINTS "$T") || die "lsblk cannot list $target"
  [ -z "$(tr -d '\n' <<< "$m")" ] || die "$target or a device on it is mounted"
  swaps=$(tail -n +2 /proc/swaps) || die "cannot read /proc/swaps"
  while read -r src _; do
    [ -b "$src" ] || continue
    n=$(devnum "$src") || exit 1
    for p in "${nums[@]}"; do [ "$n" != "$p" ] || die "$src on $target is used as swap"; done
  done <<< "$swaps"
  n=$(blockdev --getro "$T") || die "blockdev cannot read $target"
  [ "$n" = 0 ] || die "$target is read-only"
  n=$(blockdev --getss "$T") || die "blockdev cannot read $target"
  [ "$n" = 512 ] || die "$target has $n-byte sectors, not 512"
  n=$(blockdev --getsize64 "$T") || die "blockdev cannot read $target"
  [ "$n" -ge $((total * 512)) ] || die "$target is too small: $n bytes, the card needs $((total * 512))"
}

# runs dd with the remaining arguments, which must move exactly $1 bytes (a short source is an error)
dd_exact() {
  local want=$1 log got
  shift
  log=$(mktemp) || die "cannot create a temporary file"
  # dd's own output stays visible; every call names of=, so dd has nothing else to say on standard output
  if ! LC_ALL=C dd "$@" status=progress 2>&1 | tee "$log" >&2; then
    rm -f "$log"
    die "dd failed"
  fi
  got=$(tr '\r' '\n' < "$log" | sed -n 's/^\([0-9][0-9]*\) bytes .*copied.*/\1/p' | tail -n 1)
  rm -f "$log"
  [ "$got" = "$want" ] || die "dd moved ${got:-no} bytes instead of $want: incomplete"
}

# prints why the vendor storage of $1 is not to be copied, nothing when it is: no copy with the tag, or one of the
# magics that never go into a card's boot region (checks.images scans the image's for the same)
vendor_problem() {
  local i hex tagged=""
  for i in 0 1 2 3; do
    read_hex "$1" $(((STOCK_VENDOR_LBA + i * STOCK_VENDOR_SECTORS / 4) * 512)) 4
    [ "$REPLY" != 44564b52 ] || tagged=1
  done
  [ -n "$tagged" ] || {
    echo "no vendor storage tag in any of its four copies at LBA $STOCK_VENDOR_LBA"
    return 0
  }
  hex=$(dd if="$1" iflag=skip_bytes,count_bytes skip=$((STOCK_VENDOR_LBA * 512)) count=$((STOCK_VENDOR_SECTORS * 512)) \
    bs=64K status=none | od -An -v -tx1 | tr -s ' \n' '  ') || die "cannot read $(nm "$1") at LBA $STOCK_VENDOR_LBA"
  case " $hex " in
    *" 52 53 41 4b "* | *" 3c 75 6d b8 "* | *" b8 6d 75 3c "*) echo "the magic RSAK or 0xb86d753c in it" ;;
  esac
}

# copies the stock vendor storage from $1 to LBA $3 of $2
copy_vendor() {
  dd_exact $((STOCK_VENDOR_SECTORS * 512)) if="$1" of="$2" bs=64K iflag=skip_bytes,count_bytes,fullblock \
    oflag=seek_bytes skip=$((STOCK_VENDOR_LBA * 512)) seek=$(($3 * 512)) count=$((STOCK_VENDOR_SECTORS * 512)) \
    conv=fsync,notrunc
}

# copies the stock rigol partition from $1 to LBA $3 of $2. A regular file gets a hole there first, so that the
# copy can skip zero blocks and still leave nothing of what was there; a device is written in full.
copy_rigol() {
  local sparse=""
  if [ -f "$2" ] && fallocate -p -o $(($3 * 512)) -l $((STOCK_RIGOL_SECTORS * 512)) "$2" 2> /dev/null; then
    sparse=,sparse
  fi
  dd_exact $((STOCK_RIGOL_SECTORS * 512)) if="$1" of="$2" bs=4M iflag=skip_bytes,count_bytes,fullblock \
    oflag=seek_bytes skip=$((STOCK_RIGOL_LBA * 512)) seek=$(($3 * 512)) count=$((STOCK_RIGOL_SECTORS * 512)) \
    conv=fsync,notrunc$sparse
}

# writes the checked settings file $2 as /system.conf (OOS's /oos/system.conf) into the ext2 filesystem of the
# oosdata partition (LBA $3) of $1, owned by root, and reads it back: a regular file of the right size and bytes
# (debugfs reports a failed command on standard error and still exits 0)
write_system_conf() {
  local fs="$1?offset=$(($3 * 512))" cmds st size
  # debugfs's command line takes a name with spaces in double quotes, and no double quote in it
  case "$2" in *'"'*) die "the temporary file's path $2 holds a double quote: set TMPDIR elsewhere" ;; esac
  cmds=$(mktemp) || die "cannot create a temporary file"
  printf 'write "%s" system.conf\nsif system.conf uid 0\nsif system.conf gid 0\nsif system.conf mode 0100644\n' "$2" > "$cmds"
  debugfs -w -f "$cmds" "$fs" > /dev/null 2>&1 || {
    rm -f "$cmds"
    die "debugfs cannot write the data partition"
  }
  rm -f "$cmds"
  size=$(stat -c %s "$2") || die "cannot stat $2"
  st=$(debugfs -R "stat /system.conf" "$fs" 2> /dev/null) || die "debugfs cannot read the data partition"
  grep -q "Type: regular" <<< "$st" && [ "$(sed -n 's/.*Size: \([0-9][0-9]*\).*/\1/p' <<< "$st" | head -n 1)" = "$size" ] ||
    die "system.conf on the data partition is missing or has the wrong size"
  debugfs -R "cat /system.conf" "$fs" 2> /dev/null | cmp -s - "$2" ||
    die "system.conf on the data partition does not read back as written"
}

# opens the target ($1: block, exclusively; new, an unnamed file in the target's directory) and runs this program
# again as the worker on that descriptor
# shellcheck disable=SC2016
OPEN_TARGET='import os, stat, sys
mode, name, prog, args = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
def die(msg):
    sys.exit(f"flash-card: {msg}")
if mode == "block":
    try:
        fd = os.open(name, os.O_RDWR | os.O_EXCL)
    except OSError as e:
        die(f"no exclusive access to {name} ({e.strerror}): mounted, held, swap, opened exclusively elsewhere, or not root")
    try:
        now = os.stat(name)
    except OSError as e:
        die(f"{name} changed while it was opened ({e.strerror})")
    st = os.fstat(fd)
    if not (stat.S_ISBLK(st.st_mode) and stat.S_ISBLK(now.st_mode) and st.st_rdev == now.st_rdev):
        die(f"{name} changed while it was opened")
else:
    d = os.path.dirname(name) or "."
    try:
        fd = os.open(d, os.O_TMPFILE | os.O_RDWR, 0o644)
    except OSError as e:
        die(f"cannot create an unnamed file in {d} ({e.strerror}): flash-card writes image files only on a filesystem with O_TMPFILE (ext4, xfs, btrfs, tmpfs)")
os.set_inheritable(fd, True)
os.execv(prog, [prog, "--internal-worker", mode, str(fd), *args])'

parse_args() {
  backup="" target="" nounit="" overwrite="" yes="" sysconf="" replace="" identity=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --from-backup)
        backup="${2:?}"
        shift 2
        ;;
      --no-unit-data)
        nounit=1
        shift
        ;;
      --system-conf)
        sysconf="${2:?}"
        shift 2
        ;;
      --overwrite-unit-data)
        overwrite=1
        shift
        ;;
      --replace-stock-copy)
        replace=1
        shift
        ;;
      --stock-identity)
        identity="${2:?}"
        shift 2
        ;;
      --yes)
        yes=1
        shift
        ;;
      -h | --help) usage ;;
      -*)
        echo "unknown option $1" >&2
        usage
        ;;
      *)
        [ -z "$target" ] || usage
        target="$1"
        shift
        ;;
    esac
  done
  [ -n "$target" ] || usage
  [ -n "$backup" ] || [ -n "$nounit" ] || {
    echo "say where the unit data comes from: --from-backup or --no-unit-data" >&2
    exit 2
  }
  [ -z "$backup" ] || [ -z "$nounit" ] || usage
  [ -z "$identity" ] || [ -n "$replace" ] || {
    echo "--stock-identity goes with --replace-stock-copy" >&2
    exit 2
  }
}

# the public entry: always opens the target itself; nothing the caller hands in counts as an open target
main() {
  local tfd
  # --internal-worker is an internal interface: it trusts that its caller (the public entry below, through
  # OPEN_TARGET, which holds the O_EXCL descriptor for the whole run) owns the claim; whoever calls it by hand with
  # a descriptor of their own bypasses that. The worker's descriptor checks narrow it, they do not replace it.
  if [ "${1:-}" = --internal-worker ]; then
    shift
    case "${1:-}" in block | new) ;; *) die "bad internal call" ;; esac
    worker "$@"
    return
  fi
  parse_args "$@"
  if [ -L "$target" ] && [ ! -e "$target" ]; then
    die "$target is a dangling symbolic link"
  elif [ -b "$target" ]; then
    exec python3 -c "$OPEN_TARGET" block "$target" "$0" "$@"
  elif [ -f "$target" ]; then
    exec {tfd}< "$target" || die "cannot open $target"
    worker existing "$tfd" "$@"
  elif [ -e "$target" ] || [ -L "$target" ]; then
    die "$target exists: not overwritten (flash-card writes a whole card or a new image file)"
  else
    exec python3 -c "$OPEN_TARGET" new "$target" "$0" "$@"
  fi
}

# checks and writes the target open at descriptor $2 ($1: block, new or existing); the remaining arguments are the
# command line
worker() {
  local kind=$1 tfd=$2 bfd rfd sfd answer rigol_start rigol_size oosdata_start total size name probe=0 fdnum namenum
  local vendor_start vendor_size vendor_skip="" summary
  local stock_found target_sys="" target_bytes stock_capacity stock_cid stock_sha stock_identity_file
  shift 2
  [[ "$tfd" =~ ^[0-9]+$ ]] || die "bad internal call"
  parse_args "$@"
  part() { jq -er ".partitions[] | select(.name == \"$1\") | .$2" "$LAYOUT"; }
  rigol_start=$(part rigol start)
  rigol_size=$(part rigol size)
  oosdata_start=$(part oosdata start)
  total=$(jq -er .totalSectors "$LAYOUT")
  vendor_start=$(jq -er .vendorStorage.start "$LAYOUT")
  vendor_size=$(jq -er .vendorStorage.size "$LAYOUT")
  T=/proc/self/fd/$tfd

  # what the descriptor must be, whoever opened it
  case "$kind" in
    block)
      [ -b "$T" ] || die "$target: the descriptor is not a block device"
      [ -b "$target" ] || die "$target is not a block device (any more)"
      fdnum=$(devnum "$T") || exit 1
      namenum=$(devnum "$target") || exit 1
      [ "$fdnum" = "$namenum" ] || die "$target: the descriptor is another device ($fdnum, $target is $namenum)"
      # a second exclusive open must fail: the descriptor holds the claim (or someone else does, found below)
      python3 -c 'import os, sys
try:
    os.open(sys.argv[1], os.O_RDONLY | os.O_EXCL)
except OSError:
    sys.exit(0)
sys.exit(1)' "$T" || probe=$?
      [ "$probe" = 0 ] || die "$target: the descriptor does not hold the card exclusively"
      ;;
    new)
      [ -f "$T" ] || die "$target: the descriptor is not a regular file"
      [ "$(stat -L -c %s:%h "$T")" = 0:0 ] || die "$target: the descriptor is not a new, empty, unnamed file"
      ;;
    existing)
      [ -f "$T" ] || die "$target exists: not overwritten"
      ;;
  esac

  # the settings file: read once into a private copy, checked before anything is written
  conf=""
  if [ -n "$sysconf" ]; then
    exec {sfd}< "$sysconf" || die "cannot open $sysconf"
    [ -f "/proc/self/fd/$sfd" ] || die "$sysconf is not a regular file"
    conf=$(mktemp) || die "cannot create a temporary file"
    trap 'rm -f "$conf"' EXIT
    cat "/proc/self/fd/$sfd" > "$conf" || die "cannot read $sysconf"
    exec {sfd}<&-
    "$SYSTEM_CONF_CHECK" --name "$sysconf" "$conf" || die "$sysconf refused: nothing written"
  fi

  if [ -n "$backup" ]; then
    exec {bfd}< "$backup" || die "cannot open $backup"
    B=/proc/self/fd/$bfd
    [ -f "$B" ] || [ -b "$B" ] || die "$backup is neither a file nor a block device"
    size=$(size_of "$B") || exit 1
    [ "$size" -ge $(((STOCK_RIGOL_LBA + STOCK_RIGOL_SECTORS) * 512)) ] ||
      die "$backup is too small to be a whole-card backup of the stock card"
    is_rigol "$B" $STOCK_RIGOL_LBA || die "$backup: no ext4 'rigol' at LBA $STOCK_RIGOL_LBA: not a stock card backup"
    [ "$STOCK_RIGOL_SECTORS" -le "$rigol_size" ] || die "the card's rigol partition is too small"
    [ "$vendor_size" = "$STOCK_VENDOR_SECTORS" ] || die "the card's vendor storage is not the stock card's size"
    vendor_skip=$(vendor_problem "$B") || exit 1
    check_alias
  fi

  stock_found=""
  case "$kind" in
    block)
      check_block
      target_sys=$(sysdir "$T") || exit 1
      check_content block
      name=$(basename "$(sysdir "$T")")
      echo "Target: $target = /dev/$name ($(lsblk -dno SIZE,MODEL "$T" 2> /dev/null)), opened exclusively"
      # a copy of the stock card, allowed by --replace-stock-copy: the phrase, before the usual confirmation
      [ -z "$stock_found" ] || confirm_stock_copy "$stock_found"
      ;;
    existing)
      # the content first, for the clearer message; an existing file is refused either way
      check_content existing
      die "$target exists: not overwritten (flash-card writes a whole card or a new image file)"
      ;;
    new)
      echo "Target: new image file $target"
      ;;
  esac

  if [ -n "$backup" ] && [ -n "$vendor_skip" ]; then
    echo "The backup's vendor storage is not copied ($vendor_skip): the card's U-Boot derives an Ethernet address" \
      "from the CPU ID instead of using the unit's."
  fi

  if [ -z "$yes" ]; then
    printf 'Everything on %s is overwritten. Type yes to go on: ' "$target"
    read -r answer || answer=""
    [ "$answer" = yes ] || {
      echo "nothing written"
      exit 1
    }
  fi

  echo "writing the card image"
  if [ "$kind" = block ]; then
    zstd -dc "$IMAGE" | dd_exact $((total * 512)) of="$T" bs=4M iflag=fullblock conv=fsync,notrunc
    # the backup GPT to the real end of the card (sgdisk cannot make the kernel re-read the table while the card
    # is claimed; that follows below)
    sgdisk -e "$T" > /dev/null
  else
    zstd -dc "$IMAGE" | dd_exact $((total * 512)) of="$T" bs=4M iflag=fullblock conv=sparse,fsync,notrunc
  fi

  if [ -n "$backup" ]; then
    echo "copying the unit's rigol partition"
    copy_rigol "$B" "$T" "$rigol_start"
    if [ -z "$vendor_skip" ]; then
      echo "copying the unit's vendor storage (its Ethernet address)"
      copy_vendor "$B" "$T" "$vendor_start"
    fi
  fi
  if [ -n "$conf" ]; then
    echo "writing $sysconf as /oos/system.conf"
    write_system_conf "$T" "$conf" "$oosdata_start"
  fi
  sync
  if [ "$kind" = block ]; then
    # drop the exclusive claim, keep the device open, and let the kernel read the new table
    exec {rfd}< "$T"
    exec {tfd}<&-
    blockdev --rereadpt "/proc/self/fd/$rfd" 2> /dev/null || echo "re-plug the card to see its new partitions"
  else
    # the name, only now and only if it is still free: linkat(2) never replaces anything
    ln -LT -- "$T" "$target" ||
      die "$target appeared while flash-card was writing: left as it is; the new image is discarded"
    sync
  fi
  summary=""
  [ -z "$backup" ] || summary=", with the unit's /rigol data"
  [ -z "$backup" ] || [ -n "$vendor_skip" ] || summary="$summary and vendor storage"
  [ -z "$conf" ] || summary="$summary, with $sysconf as /oos/system.conf"
  echo "done: $target holds the full card$summary"
}
