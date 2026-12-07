# The flash-card app (nix/scripts/flash-card.sh) on image files: it writes a new card image with the unit's rigol
# filesystem from a fake stock backup, and its Rockchip vendor storage (synthetic records) at the same place, which no
# partition covers and the image leaves zero; a backup without the tag, or with an eFuse magic there, is copied
# without it, saying why. It refuses the backup itself (under every name), existing files, copies of
# the stock card (each stock mark alone), a full card holding unit data (also behind a Sun label), partition tables
# it cannot read and descriptors handed to its internal entry; every refusal leaves its inputs byte-identical and no
# name appears or goes. A backup that shrinks during the copy fails the run without a file; a target name taken
# while it waits at the prompt is left as it is. --replace-stock-copy is refused for a file and changes nothing
# without stock marks. Single functions of the script: the copy of the rigol partition over old data and from a
# short source; the override's phrase (required, 'yes' and --yes no substitute) and its identity check (a target as
# large as the backup's stock card refused). The fixtures are sparse. Block-device checks need real devices and are
# not run here.
{
  hostPkgs,
  flashCard,
  backupCard,
  sdImage,
  name,
}:
hostPkgs.runCommand "check-flash-card"
  {
    nativeBuildInputs = with hostPkgs; [
      e2fsprogs
      util-linux
      zstd
      jq
    ];
  }
  ''
    set -euo pipefail
    flash=${flashCard}
    backup=${backupCard}
    script=${../scripts/flash-card.sh}
    layout=${sdImage}/layout.json
    rigol_start=$(jq -r '.partitions[] | select(.name == "rigol") | .start' $layout)
    total=$(jq -r .totalSectors $layout)
    # the stock card (docs/layout.md), as in flash-card.sh
    STOCK_RIGOL_LBA=5047360
    STOCK_RIGOL_SECTORS=1024000
    stock_bytes=$(((STOCK_RIGOL_LBA + STOCK_RIGOL_SECTORS) * 512))
    rigol_bytes=$((STOCK_RIGOL_SECTORS * 512))

    put() { printf '%s' "$2" | dd of="$1" bs=512 seek="$3" conv=notrunc status=none; }
    ff() { head -c "$2" /dev/zero | tr '\0' '\377' | dd of="$1" bs=64K oflag=seek_bytes seek="$3" conv=notrunc status=none; }

    # the unit's rigol filesystem with a recognisable file
    mkdir unit
    head -c 65536 < <(yes calibration 2> /dev/null) > unit/calibration.bin
    truncate -s $rigol_bytes rigol.ext4
    mkfs.ext4 -q -F -L rigol -d unit rigol.ext4
    with_rigol() {
      truncate -s "$stock_bytes" "$1"
      dd if=rigol.ext4 of="$1" bs=4M oflag=seek_bytes seek=$((STOCK_RIGOL_LBA * 512)) conv=notrunc,sparse status=none
    }

    # a fake stock card: PARM table, stock boot magic in boot and recovery, ext4 rigol
    with_rigol stock.img
    put stock.img "PARM fake stock partition table" 8192
    put stock.img KRNL 122880
    put stock.img KRNL 188416
    # each stock mark alone
    truncate -s $((8200 * 512)) parm.img && put parm.img PARM 8192
    truncate -s $((122900 * 512)) krnl.img && put krnl.img KRNL 122880
    truncate -s $((122900 * 512)) oosk.img && put oosk.img OOSK 122880
    with_rigol rigol-only.img
    truncate -s "$stock_bytes" blank.img
    # partition tables: an empty MBR (readable), GPT headers sfdisk cannot read (primary, backup)
    truncate -s 1M mbr.img && printf '\125\252' | dd of=mbr.img bs=1 seek=510 conv=notrunc status=none
    truncate -s 1M gpt-bad.img && put gpt-bad.img "EFI PART garbage" 1
    truncate -s 1M gpt-backup-bad.img && put gpt-backup-bad.img "EFI PART garbage" 2047
    # neither MBR nor GPT: a Sun label whose partition holds an ext4 "rigol"; an AIX label sfdisk does not know
    truncate -s 64M sun.img
    printf 'label: sun\nstart=16065, size=40960, type=83\n' | sfdisk -q sun.img
    [ "$(sfdisk -J sun.img | jq '.partitiontable.partitions[0].start')" = 16065 ]
    truncate -s 16M small-rigol.ext4 && mkfs.ext4 -q -F -L rigol small-rigol.ext4
    dd if=small-rigol.ext4 of=sun.img bs=512 seek=16065 conv=notrunc,sparse status=none
    truncate -s 1M aix.img && printf '\311\302\324\301' | dd of=aix.img conv=notrunc status=none
    mkfifo fifo.img
    ln -s stock.img link.img
    ln stock.img hard.img
    mkdir sub new
    echo "someone's file" > existing.img
    : > empty.img
    ln -s missing.img dangling.img
    echo secret > unreadable.img && chmod 000 unreadable.img

    fixtures="stock.img parm.img krnl.img oosk.img rigol-only.img blank.img mbr.img gpt-bad.img gpt-backup-bad.img"
    fixtures="$fixtures sun.img aix.img existing.img empty.img"
    for f in $fixtures; do sha256sum "$f" > "$f.sum"; done
    same() { for f; do [ ! -e "$f.sum" ] || sha256sum --quiet -c "$f.sum" || { echo "FAIL: $f changed"; exit 1; }; done; }

    # refuse PATTERN ARGS...: flash-card fails, says PATTERN, its inputs are unchanged, no name appears or goes
    refuse() {
      local pat=$1 a before
      shift
      echo "== refuse: $*"
      : > out.txt
      before=$(ls -A . new)
      if timeout 300 "$flash" "$@" > out.txt 2>&1 < /dev/null; then
        cat out.txt
        echo "FAIL: not refused"
        exit 1
      fi
      cat out.txt
      grep -q -- "$pat" out.txt || { echo "FAIL: expected '$pat'"; exit 1; }
      for a; do same "$a"; done
      same stock.img
      [ "$(ls -A . new)" = "$before" ] || { echo "FAIL: names changed"; exit 1; }
    }

    # at_prompt LOG ACTION ARGS...: flash-card ARGS; ACTION runs while it waits at the prompt, then the answer is yes
    at_prompt() {
      local log=$1 action=$2 pid rc=0
      shift 2
      rm -f answer
      mkfifo answer
      "$flash" "$@" < answer > "$log" 2>&1 &
      pid=$!
      exec 7> answer
      for _ in $(seq 600); do ! grep -q "Type yes" "$log" || break; sleep 0.1; done
      grep -q "Type yes" "$log" || { cat "$log"; echo "FAIL: no prompt"; exit 1; }
      "$action"
      echo yes >&7
      exec 7>&-
      wait $pid || rc=$?
      cat "$log"
      return $rc
    }

    # (a) a new card image from the fake backup; the expected image gets the rigol region overwritten densely. The
    # fake has no vendor storage: said, and nothing written there
    "$flash" --from-backup stock.img --yes new/card.img | tee a.txt
    grep -q "vendor storage is not copied (no vendor storage tag in any of its four copies at LBA 7168)" a.txt \
      || { echo "FAIL: a backup without vendor storage not reported"; exit 1; }
    ! grep -q "and vendor storage" a.txt || { echo "FAIL: vendor storage reported copied"; exit 1; }
    zstd -dq ${sdImage}/${name}.img.zst -o ref.img
    cp --sparse=always ref.img expected.img
    chmod u+w expected.img
    dd if=stock.img of=expected.img bs=4M iflag=skip_bytes,count_bytes oflag=seek_bytes conv=notrunc \
      skip=$((STOCK_RIGOL_LBA * 512)) seek=$((rigol_start * 512)) count=$rigol_bytes status=none
    [ "$(stat -c %s new/card.img)" = $((total * 512)) ] || { echo "FAIL: card size"; exit 1; }
    cmp expected.img new/card.img
    rm expected.img
    start=$(sfdisk -J new/card.img | jq -r '.partitiontable.partitions[] | select(.name == "rigol") | .start')
    [ "$start" = "$rigol_start" ] || { echo "FAIL: GPT rigol partition at '$start'"; exit 1; }
    [ "$(blkid -p -O $((start * 512)) -s LABEL -o value new/card.img)" = rigol ] || { echo "FAIL: no rigol label"; exit 1; }
    dd if=new/card.img of=part.ext4 bs=4M iflag=skip_bytes,count_bytes skip=$((start * 512)) \
      count=$rigol_bytes conv=sparse status=none
    e2fsck -fn part.ext4
    debugfs -R "cat /calibration.bin" part.ext4 2> /dev/null | cmp - unit/calibration.bin
    rm part.ext4
    same stock.img
    sha256sum new/card.img > new/card.img.sum

    # (a2) the backup's vendor storage (Rockchip's, four copies of 64 KiB at LBA 7168; synthetic records here, a
    # locally administered address, no unit's) goes to the same place on the card, which the image leaves zero; a
    # tag in one copy suffices (copy 2 here, version 3: the layout U-Boot 0019 reads)
    vendor_lba=$(jq -r .vendorStorage.start $layout)
    vendor_bytes=$(($(jq -r .vendorStorage.size $layout) * 512))
    [ "$vendor_lba" = 7168 ] && [ "$vendor_bytes" = 262144 ] || { echo "FAIL: vendor storage not at Rockchip's place"; exit 1; }
    [ "$(head -c $((vendor_lba * 512 + vendor_bytes)) ref.img | tail -c $vendor_bytes | tr -d '\0' | wc -c)" = 0 ] \
      || { echo "FAIL: the image has data in the vendor storage"; exit 1; }
    jq -e --argjson v "$vendor_lba" '.partitions | all(.start + .size <= $v or .start >= $v + 512)' $layout > /dev/null \
      || { echo "FAIL: a partition covers the vendor storage"; exit 1; }
    bin() { printf "$2" | dd of="$1" bs=64K oflag=seek_bytes seek=$(($3)) conv=notrunc status=none; }
    vcopy=$((vendor_lba * 512 + 2 * 0x10000))
    cp --sparse=always stock.img vendor.img
    bin vendor.img 'DVKR\003\000\000\000\000\000\001\000\100\000\270\373' $vcopy
    bin vendor.img '\003\000\000\000\006\000\000\000' $((vcopy + 0x10))
    bin vendor.img '\002\117\117\123\252\001' $((vcopy + 0x400))
    bin vendor.img '\003\000\000\000' $((vcopy + 0xfffc))
    sha256sum vendor.img > vendor.img.sum
    "$flash" --from-backup vendor.img --yes new/vendor.img | tee a2.txt
    grep -q "^copying the unit's vendor storage" a2.txt && grep -q "with the unit's /rigol data and vendor storage" a2.txt \
      || { echo "FAIL: vendor storage not reported copied"; exit 1; }
    ! grep -q "not copied" a2.txt || { echo "FAIL: vendor storage reported skipped"; exit 1; }
    cp --sparse=always new/card.img expected.img
    chmod u+w expected.img
    dd if=vendor.img of=expected.img bs=64K iflag=skip_bytes,count_bytes oflag=seek_bytes conv=notrunc \
      skip=$((vendor_lba * 512)) seek=$((vendor_lba * 512)) count=$vendor_bytes status=none
    cmp expected.img new/vendor.img
    cmp <(head -c $((vcopy + 0x406)) new/vendor.img | tail -c 6) <(printf '\002\117\117\123\252\001') \
      || { echo "FAIL: the address is not in the card's copy 2"; exit 1; }
    sha256sum --quiet -c vendor.img.sum
    rm expected.img new/vendor.img
    # a magic that never goes into a boot region in the backup's vendor storage: not copied, said why
    cp --sparse=always vendor.img vendor-magic.img
    bin vendor-magic.img 'RSAK' $((vcopy + 0x800))
    "$flash" --from-backup vendor-magic.img --yes new/vendor-magic.img | tee a3.txt
    grep -q "vendor storage is not copied (the magic RSAK or 0xb86d753c in it)" a3.txt || { echo "FAIL: magic not reported"; exit 1; }
    cmp new/card.img new/vendor-magic.img
    cp --sparse=always vendor.img vendor-magic.img
    bin vendor-magic.img '\074\165\155\270' $((vendor_lba * 512 + 0x30000))
    "$flash" --from-backup vendor-magic.img --yes new/vendor-magic2.img | tee a3.txt
    grep -q "the magic RSAK or 0xb86d753c in it" a3.txt || { echo "FAIL: key-record magic not reported"; exit 1; }
    cmp new/card.img new/vendor-magic2.img
    rm vendor-magic.img new/vendor-magic.img new/vendor-magic2.img

    # without unit data: exactly the image
    "$flash" --no-unit-data --yes new/plain.img
    cmp ref.img new/plain.img
    sha256sum new/plain.img > new/plain.img.sum
    [ "$(stat -c %h new/plain.img)" = 1 ] || { echo "FAIL: published file has other names"; exit 1; }

    # nothing written without the confirmation, and no name appears
    echo no | "$flash" --no-unit-data new/x.img && { echo "FAIL: written without yes"; exit 1; }
    "$flash" --no-unit-data new/x.img < /dev/null && { echo "FAIL: written without yes"; exit 1; }
    [ ! -e new/x.img ] || { echo "FAIL: file left without yes"; exit 1; }

    # a backup that shrinks after the checks, during the copy: the run fails and leaves no file
    cp --sparse=always stock.img shrink.img
    shrink() { truncate -s $(((STOCK_RIGOL_LBA + 1000) * 512)) shrink.img; }
    if at_prompt short.txt shrink --from-backup shrink.img new/short.img; then echo "FAIL: a short copy succeeded"; exit 1; fi
    grep -q "512000 bytes instead of $rigol_bytes: incomplete" short.txt || { echo "FAIL: short copy not reported"; exit 1; }
    ! grep -q "^done" short.txt || { echo "FAIL: success reported"; exit 1; }
    [ ! -e new/short.img ] || { echo "FAIL: incomplete card left"; exit 1; }
    rm shrink.img

    # the target name taken while flash-card waits: a file, a link to the backup, a directory. The image is not
    # published under it, and what took the name stays as it is.
    take_file() { echo "someone's new file" > new/race.img && sha256sum new/race.img > race.sum; }
    if at_prompt race.txt take_file --no-unit-data new/race.img; then echo "FAIL: published over a file"; exit 1; fi
    grep -q "appeared while flash-card was writing" race.txt || { echo "FAIL: not reported"; exit 1; }
    sha256sum --quiet -c race.sum
    [ "$(stat -c %h new/race.img)" = 1 ] || { echo "FAIL: the file got another name"; exit 1; }
    take_link() { ln -s ../stock.img new/race-link.img; }
    if at_prompt race.txt take_link --from-backup stock.img new/race-link.img; then echo "FAIL: published over a link"; exit 1; fi
    grep -q "appeared while flash-card was writing" race.txt || { echo "FAIL: not reported"; exit 1; }
    [ "$(readlink new/race-link.img)" = ../stock.img ] || { echo "FAIL: link replaced"; exit 1; }
    same stock.img
    take_dir() { mkdir new/race-dir; }
    if at_prompt race.txt take_dir --no-unit-data new/race-dir; then echo "FAIL: published over a directory"; exit 1; fi
    grep -q "appeared while flash-card was writing" race.txt || { echo "FAIL: not reported"; exit 1; }
    [ -z "$(ls -A new/race-dir)" ] || { echo "FAIL: written into the directory"; exit 1; }

    # the internal entry accepts only a descriptor that is what the public entry would have opened
    refuse "bad internal call" --internal-worker existing 0 --no-unit-data --yes new/x.img
    refuse "not a block device" --internal-worker block 0 --no-unit-data --yes new/x.img
    refuse "not a regular file" --internal-worker new 0 --no-unit-data --yes new/x.img
    echo "== refuse: --internal-worker new 5 with a named file at 5"
    if "$flash" --internal-worker new 5 --no-unit-data --yes new/x.img 5<> empty.img > out.txt 2>&1; then
      cat out.txt
      echo "FAIL: not refused"
      exit 1
    fi
    cat out.txt
    grep -q "not a new, empty, unnamed file" out.txt || { echo "FAIL: expected 'unnamed'"; exit 1; }
    same empty.img
    [ ! -e new/x.img ] || { echo "FAIL: new/x.img"; exit 1; }

    # (b) the backup as its own target, under every name
    refuse "the same file" --from-backup stock.img --yes stock.img
    refuse "the same file" --from-backup stock.img --yes "$PWD/stock.img"
    refuse "the same file" --from-backup stock.img --yes sub/../stock.img
    refuse "the same file" --from-backup stock.img --yes link.img
    refuse "the same file" --from-backup stock.img --yes hard.img
    refuse "the same file" --from-backup link.img --yes hard.img

    # (c) existing files are never overwritten
    refuse "exists" --no-unit-data --yes existing.img
    refuse "exists" --from-backup stock.img --yes existing.img
    refuse "exists" --no-unit-data --yes empty.img
    refuse "exists" --no-unit-data --yes sub
    refuse "exists" --no-unit-data --yes fifo.img
    refuse "exists" --no-unit-data --yes /dev/null
    refuse "exists" --no-unit-data --yes new/plain.img
    refuse "dangling" --no-unit-data --yes dangling.img
    [ ! -e missing.img ] || { echo "FAIL: created through a dangling link"; exit 1; }
    if [ ! -r unreadable.img ]; then refuse "cannot open" --no-unit-data --yes unreadable.img; fi

    # (d) copies of the stock card, by each stock mark
    refuse "looks like the stock card" --no-unit-data --yes stock.img
    refuse "PARM table at LBA 8192" --no-unit-data --yes parm.img
    refuse "stock boot magic at LBA 122880" --no-unit-data --yes krnl.img
    refuse "stock boot magic at LBA 122880" --from-backup stock.img --yes oosk.img
    refuse "ext4 'rigol' at LBA 5047360" --from-backup stock.img --overwrite-unit-data --yes rigol-only.img

    # --replace-stock-copy: for a card only, never for a file (a copy of the stock card as a file stays refused with
    # it); without stock marks it changes nothing; --stock-identity alone is misuse
    refuse "--replace-stock-copy is for a card (a block device), not a file" --no-unit-data --replace-stock-copy --yes stock.img
    refuse "--replace-stock-copy is for a card (a block device), not a file" --from-backup stock.img --replace-stock-copy --yes parm.img
    # the backup itself stays the backup, override or not
    refuse "the same file" --from-backup stock.img --replace-stock-copy --yes hard.img
    refuse "goes with --replace-stock-copy" --no-unit-data --stock-identity stock.identity --yes new/x.img
    "$flash" --no-unit-data --replace-stock-copy --yes new/plain-replace.img
    cmp ref.img new/plain-replace.img
    rm new/plain-replace.img

    # the stock card's identity records, as backup-card writes them (on the image files standing in for cards): alone
    # (--identity-only), and with a whole backup, whose record carries the backup's digest; existing files refused
    "$backup" --identity-only stock.img stock.identity
    grep -qx "capacity_bytes=$stock_bytes" stock.identity && grep -qx "sectors=$((stock_bytes / 512))" stock.identity \
      || { cat stock.identity; echo "FAIL: identity record"; exit 1; }
    ! grep -q '^cid=' stock.identity || { echo "FAIL: a CID from a file"; exit 1; }
    mkdir backup
    "$backup" stock.img backup/stock-copy.img
    cmp stock.img backup/stock-copy.img
    sha256sum --quiet -c backup/stock-copy.img.sha256
    grep -qx "backup_sha256=$(cut -d ' ' -f 1 backup/stock-copy.img.sha256)" backup/stock-copy.img.identity || { cat backup/stock-copy.img.identity; echo "FAIL: the record does not name the backup's digest"; exit 1; }
    grep -qx "capacity_bytes=$stock_bytes" backup/stock-copy.img.identity
    "$backup" --identity-only stock.img stock.identity > out.txt 2>&1 && { echo "FAIL: record overwritten"; exit 1; }
    grep -q "exists: not overwritten" out.txt
    "$backup" stock.img backup/stock-copy.img > out.txt 2>&1 && { echo "FAIL: backup overwritten"; exit 1; }
    grep -q "exists: not overwritten" out.txt
    "$backup" --identity-only sub x.identity > out.txt 2>&1 && { echo "FAIL: a directory recorded"; exit 1; }
    [ ! -e x.identity ]
    same stock.img

    # the override's guards, combined, as the script's own path on the fake stock card (a block device cannot be made
    # here): check_content block (the marks, the override, the record, the capacity, the CID), then the phrase. Fixtures:
    # stock.img is a copy with the stock card's capacity; clone.img the same content on a card one sector larger
    cp --sparse=always stock.img clone.img
    truncate -s $((stock_bytes + 512)) clone.img
    cp --sparse=always stock.img trunc.img
    truncate -s $(((STOCK_RIGOL_LBA + 1000) * 512)) trunc.img
    # the guard: T the target fixture, the backup (or none), the identity file (or none), a fake sysfs for the target's CID
    guard() {
      local t=$1 b=$2 id=$3 sys=$4
      (
        source $script
        T=$t target=/dev/sdZ replace=1 yes=1 rigol_start=$rigol_start overwrite=""
        backup=$b B=$b identity=$id target_sys=$sys
        stock_found=""
        check_content block
        confirm_stock_copy "$stock_found"
      )
    }
    said() { grep -q -- "$1" "$2" || { cat "$2"; echo "FAIL: expected '$1'"; exit 1; }; }
    phrase="replace the stock copy of $((stock_bytes + 512)) bytes on /dev/sdZ"
    # no record: refused (no backup; a backup without one beside it; a named file that is not there)
    if echo "$phrase" | guard clone.img "" "" "" > g.txt 2>&1; then echo "FAIL: no record, proceeded"; exit 1; fi
    said "needs the stock card's identity record: --stock-identity FILE" g.txt
    if echo "$phrase" | guard clone.img trunc.img "" "" > g.txt 2>&1; then echo "FAIL: no record beside the backup, proceeded"; exit 1; fi
    said "trunc.img.identity is not there" g.txt
    if echo "$phrase" | guard clone.img "" missing.identity "" > g.txt 2>&1; then echo "FAIL: a missing record, proceeded"; exit 1; fi
    said "missing.identity is not there" g.txt
    # a truncated backup with the stock card's record beside it: a target of the stock card's capacity is refused by the
    # record, whatever the file's length now
    cp stock.identity trunc.img.identity
    if echo "replace the stock copy of $stock_bytes bytes on /dev/sdZ" | guard stock.img trunc.img "" "" > g.txt 2>&1; then echo "FAIL: the stock card's capacity passed next to a truncated backup"; exit 1; fi
    said "has the stock card's capacity ($stock_bytes bytes, as recorded in trunc.img.identity): it may be the stock card itself" g.txt
    # the recorded capacity: refused, with --from-backup's record and with --stock-identity
    if echo "replace the stock copy of $stock_bytes bytes on /dev/sdZ" | guard stock.img backup/stock-copy.img "" "" > g.txt 2>&1; then echo "FAIL: the stock card's capacity passed"; exit 1; fi
    said "has the stock card's capacity ($stock_bytes bytes" g.txt
    if echo "replace the stock copy of $stock_bytes bytes on /dev/sdZ" | guard stock.img "" stock.identity "" > g.txt 2>&1; then echo "FAIL: the stock card's capacity passed (--stock-identity)"; exit 1; fi
    said "has the stock card's capacity ($stock_bytes bytes, as recorded in stock.identity)" g.txt
    # the recorded CID: a record with one, a target whose host shows the same (another capacity): refused; another CID: not
    cid=1b534d303030303010a1b2c3d4005e00
    { cat stock.identity; echo "cid=$cid"; } > stock-cid.identity
    mkdir -p sys-same/device sys-other/device
    echo "$cid" > sys-same/device/cid
    echo 1b534d30303030301000000000000000 > sys-other/device/cid
    if echo "$phrase" | guard clone.img "" stock-cid.identity "$PWD/sys-same" > g.txt 2>&1; then echo "FAIL: the stock card's CID passed"; exit 1; fi
    said "has the stock card's CID ($cid, as recorded in stock-cid.identity): it is the stock card; refused" g.txt
    echo "$phrase" | guard clone.img "" stock-cid.identity "$PWD/sys-other" > g.txt 2>&1 || { cat g.txt; echo "FAIL: another CID refused"; exit 1; }
    said ", CID 1b534d30303030301000000000000000; the stock card is $stock_bytes bytes (3 GB), CID $cid" g.txt
    # a record that is not the backup's (its digest differs from the backup's .sha256), a record that is no record
    sed 's/^backup_sha256=.*/backup_sha256=0000000000000000000000000000000000000000000000000000000000000000/' backup/stock-copy.img.identity > backup/wrong.identity
    if echo "$phrase" | guard clone.img backup/stock-copy.img backup/wrong.identity "" > g.txt 2>&1; then echo "FAIL: a record of another backup passed"; exit 1; fi
    said "was not written with the backup backup/stock-copy.img" g.txt
    echo "capacity=lots" > garbage.identity
    if echo "$phrase" | guard clone.img "" garbage.identity "" > g.txt 2>&1; then echo "FAIL: garbage taken for a record"; exit 1; fi
    said "not an identity record of backup-card" g.txt
    # the phrase: the exact one proceeds; 'yes', --yes (set in the guard), the old wording, another size or target, no
    # answer do not
    echo "$phrase" | guard clone.img "" stock.identity "" > g.txt 2>&1 || { cat g.txt; echo "FAIL: the exact phrase refused"; exit 1; }
    said "WARNING: /dev/sdZ carries the marks of the stock card: PARM table at LBA 8192, stock boot magic at LBA 122880, ext4 'rigol' at LBA 5047360" g.txt
    said "This target is $((stock_bytes + 512)) bytes (3 GB); the stock card is $stock_bytes bytes (3 GB) (stock.identity)" g.txt
    said "Type '$phrase' to go on" g.txt
    echo "$phrase" | guard clone.img backup/stock-copy.img "" "" > g.txt 2>&1 || { cat g.txt; echo "FAIL: the exact phrase refused with the backup's record"; exit 1; }
    for wrong in yes "replace the stock copy /dev/sdZ" "replace the stock copy of $stock_bytes bytes on /dev/sdZ" "replace the stock copy of $((stock_bytes + 512)) bytes on /dev/sdY" ""; do
      if echo "$wrong" | guard clone.img "" stock.identity "" > g.txt 2>&1; then cat g.txt; echo "FAIL: '$wrong' taken for the phrase"; exit 1; fi
      said "nothing written" g.txt
    done
    if guard clone.img "" stock.identity "" < /dev/null > g.txt 2>&1; then echo "FAIL: no answer taken for the phrase"; exit 1; fi
    same stock.img
    rm clone.img trunc.img trunc.img.identity

    # a full card with the unit's data: only with consent, and still never as an existing file
    refuse "holds the unit's rigol filesystem" --from-backup stock.img --yes new/card.img
    refuse "exists" --from-backup stock.img --overwrite-unit-data --yes new/card.img

    # partition tables: one that reads is no reason; one that does not read is never taken for a blank card
    refuse "exists" --no-unit-data --yes mbr.img
    refuse "partition table flash-card cannot read (an MBR signature or GPT header" --no-unit-data --yes gpt-bad.img
    refuse "partition table flash-card cannot read (an MBR signature or GPT header" --no-unit-data --yes gpt-backup-bad.img
    refuse "holds the unit's rigol filesystem (LBA 16065)" --no-unit-data --yes sun.img
    refuse "partition table flash-card cannot read (table type aix)" --no-unit-data --yes aix.img

    # backups that are not whole stock cards
    refuse "too small" --from-backup parm.img --yes new/x.img
    refuse "not a stock card backup" --from-backup blank.img --yes new/x.img
    refuse "neither a file nor a block device" --from-backup sub --yes new/x.img
    refuse "cannot open" --from-backup missing.img --yes new/x.img
    refuse "usage" --from-backup stock.img --no-unit-data --yes new/x.img

    # copy_rigol over old data: nothing of it may stay under the backup's zero blocks, nothing outside changes
    region=$(((8 + STOCK_RIGOL_SECTORS + 8) * 512))
    truncate -s $region dst.img
    ff dst.img 4096 0
    for o in $(seq 0 $((16 << 20)) $((rigol_bytes - (1 << 20)))); do ff dst.img $((1 << 20)) $((4096 + o)); done
    ff dst.img 4096 $((region - 4096))
    (
      source $script
      copy_rigol stock.img dst.img 8
    )
    cmp -i $((STOCK_RIGOL_LBA * 512)):4096 -n $rigol_bytes stock.img dst.img || { echo "FAIL: old data under the copy"; exit 1; }
    head -c 4096 /dev/zero | tr '\0' '\377' > ff.bin
    cmp -n 4096 ff.bin dst.img
    cmp -i 0:$((region - 4096)) -n 4096 ff.bin dst.img
    rm dst.img

    # copy_rigol from a short source fails
    truncate -s $(((STOCK_RIGOL_LBA + 100) * 512)) short-src.img
    truncate -s $region dst.img
    if (
      source $script
      copy_rigol short-src.img dst.img 8
    ) 2> copy.txt; then
      cat copy.txt
      echo "FAIL: short source copied"
      exit 1
    fi
    grep -q "incomplete" copy.txt || { cat copy.txt; echo "FAIL: short source not reported"; exit 1; }

    same $fixtures new/card.img new/plain.img
    mkdir $out
    echo ok > $out/result
  ''
