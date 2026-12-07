# The side-install and its way back with the apps docs/flashing.md names, on a fake stock card file (sparse, up to the
# end of `backup`): install-recovery --fallback-stock --execute saves the stock recovery once, with its SHA-256;
# switch-card oos and stock; restore-recovery refuses while OOS is selected, a copy that does not match its SHA-256
# (also with another copy's checksum file) and a truncated copy, then puts the saved recovery back. Afterwards the
# card equals the original byte for byte except the stock boot copy left at the start of `backup` (the loader's last
# fallback, unused while `boot` is valid); OOS never started here, so neither oosdata nor the rollback slot was
# written. Every refusal leaves the card byte-identical.
{
  hostPkgs,
  installRecovery,
  restoreRecovery,
  switchCard,
}:
hostPkgs.runCommand "check-side-install-roundtrip" { } ''
  set -euo pipefail
  # the stock card's regions (docs/layout.md), in sectors
  BOOT=122880 RECOVERY=188416 BACKUP=319488 END=516096
  put() { printf '%s' "$2" | dd of="$1" bs=512 seek="$3" conv=notrunc status=none; }
  region() { dd if="$1" bs=512 skip="$2" count="$3" status=none; }
  magic() { region "$1" $BOOT 1 | head -c 4; }

  # a fake stock card: the PARM table, the stock boot image and recovery ramdisk (KRNL, then something at the start
  # and at the end of each region), `backup` empty
  truncate -s $((END * 512)) orig.img
  printf 'PARM\0\0\0\0FIRMWARE_VER:8.1\nCMDLINE:mtdparts=rk29xxnand:0x00002000@0x00002000(uboot),0x00002000@0x00004000(trust),0x00002000@0x00006000(misc),0x00008000@0x00008000(resource),0x0000c000@0x00010000(kernel),0x00010000@0x0001c000(boot),0x00020000@0x0002c000(recovery),0x00038000@0x0004c000(backup)\n' |
    dd of=orig.img bs=512 seek=8192 conv=notrunc status=none
  put orig.img "KRNL stock boot" $BOOT
  put orig.img "end of stock boot" $((RECOVERY - 1))
  put orig.img "KRNL stock recovery" $RECOVERY
  put orig.img "end of stock recovery" $((BACKUP - 1))
  cp --sparse=always orig.img card.img

  refused() {
    cp --sparse=always card.img before.img
    if "$@" > out.txt 2>&1; then cat out.txt; echo "not refused: $*"; exit 1; fi
    cat out.txt
    cmp -s card.img before.img || { echo "a refusal changed the card: $*"; exit 1; }
    rm before.img
  }

  ${installRecovery} card.img --fallback-stock --execute
  saved=$(ls backups/recovery-*.bin)
  [ "$(echo "$saved" | wc -l)" = 1 ] || { echo "not one saved recovery: $saved"; exit 1; }
  (cd backups && sha256sum -c "$(basename "$saved").sha256")
  region orig.img $RECOVERY $((BACKUP - RECOVERY)) | cmp - "$saved"
  ${switchCard} oos card.img --execute
  [ "$(magic card.img)" = OOSK ]

  refused ${restoreRecovery} card.img "$saved" --execute
  grep -q "switch-card stock" out.txt
  ${switchCard} stock card.img --execute
  [ "$(magic card.img)" = KRNL ]
  cp "$saved" backups/bad.bin
  put backups/bad.bin X 100
  sed "s|$(basename "$saved")|bad.bin|" "$saved.sha256" > backups/bad.bin.sha256
  refused ${restoreRecovery} card.img backups/bad.bin --execute
  grep -q "does not match" out.txt
  # another copy's checksum file beside a different copy (it names the first one): refused
  cp "$saved" backups/other.bin
  put backups/other.bin Y 200
  cp "$saved.sha256" backups/other.bin.sha256
  refused ${restoreRecovery} card.img backups/other.bin --execute
  grep -q "does not match" out.txt
  # a truncated copy that starts as a stock recovery, without a checksum file: refused
  head -c 1048576 "$saved" > backups/short.bin
  refused ${restoreRecovery} card.img backups/short.bin --execute
  grep -q "is 1048576 bytes" out.txt

  # dry run, then the restore
  unchanged() { cp --sparse=always card.img before.img; "$@"; cmp -s card.img before.img; rm before.img; }
  unchanged ${restoreRecovery} card.img "$saved"
  ${restoreRecovery} card.img "$saved" --execute

  # the original, but for the stock boot copy at the start of backup
  cmp -n $((BACKUP * 512)) card.img orig.img
  cmp -i $(((BACKUP + 65536) * 512)) card.img orig.img
  region card.img $BACKUP 65536 | cmp - <(region orig.img $BOOT 65536)
  mkdir $out
  echo "side-install round trip passed" | tee $out/result
''
