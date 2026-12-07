# The first install from the stock system: the side-install bundle's <stem>_Install.GEL run as the stock updater runs
# it, on a fake stock card file. The stock system is modelled by a directory tree under proot: an aarch64 static
# busybox as /system/bin (sh, tar), the USB stick at /mnt/media_rw/<id>, /rigol/data, and a stand-in for the stock
# /rigol/shell/do_update.sh with the same steps (as root: unpack the GEL with busybox tar in /mnt/tmp, then run its
# shell/do_extract.sh); proot -q runs every aarch64 program, the GEL's oos-update among them, under qemu-user. The
# differences from the scope: OOS_GEL_CARD, do_extract.sh's hook that points oos-update at the card file, and the
# GEL's oos-update, which on the scope's CPU opens nothing but the board's SD card (OOS's identity check of the card,
# hal/src/update/card/identity.rs). The GELs run here are therefore packed by the same tool (oos-build-gel) from the
# same update packages with oos-update built with OOS's `sim` feature, which lets it open a card image and changes
# nothing else in it (package oos-update-tool-sim); the side-install's own GEL is run once, in 0.
#
#  0. the side-install's own GEL (the tool packs the same file again from its package and the image's oos-update): its
#     oos-update refuses the card image file, the card unchanged;
#  1. no vendor.bin and no oos-any-model.txt: refused, the card unchanged and no rescue set saved (the GEL has
#     copied /rigol/data to the stick already);
#  2. the full card's update package in a GEL of the same build (oos-any-model.txt from here on): refused (F5);
#  3. a card whose `backup` holds something else, and a card without the stock partition table: refused;
#  4. oos-dry-run.txt: the rescue set on the stick (card head, boot, recovery, /rigol/data; SHA256SUMS holds), the
#     card unchanged;
#  5. the install: `boot` selects OOS (OOSK), the stock boot copy (KRNL) at the start of `backup`, the bundle's image
#     in `recovery` with a valid loader id, the unpacked files gone from /mnt/tmp; nothing else on the card changed;
#  6. after a one-shot start of OOS (`boot` back to KRNL): the same GEL selects OOS again and keeps the image;
#  7. the GEL of a later build (B) over this one (A): B goes to `recovery`;
#  8. A's GEL again: B, the newer build, is kept and only selected;
#  9. A's GEL with oos-reinstall.txt: A is written over B.
# Every refusal and the dry run leave the card byte-identical; after 5 to 9 it equals the expected card byte for byte.
{
  hostPkgs,
  side, # the side-install configuration's config
  later, # the same a year later by its build id: build B
  card, # the full card configuration's config
  busybox, # static, for the scope's CPU
}:
let
  gelName = "${side.oos.board.gelStem}_Install.GEL";
  simTool = "${side.system.build.oos.update-tool-sim}/bin/oos-update";
  image = "${side.system.build.bootImage}/${side.oos.name}.img";
  imageB = "${later.system.build.bootImage}/${later.oos.name}.img";
  # a stand-in for the stock updater's script with its steps (the stock firmware's do_update.sh is not copied here)
  doUpdate = hostPkgs.writeText "do_update.sh" ''
    #!/system/bin/sh
    [ "$(id -u)" = 0 ] || { echo "not root" >&2; exit 1; }
    mkdir -p /mnt/tmp /mnt/bak
    gel=$(realpath "$1")
    [ -f "$gel" ] || { echo "no update file" >&2; exit 1; }
    cd /mnt/tmp
    /system/bin/busybox tar -xvf "$gel" >/dev/null 2>&1 || { echo "cannot unpack the update file" >&2; exit 1; }
    /mnt/tmp/shell/do_extract.sh $2
  '';
in
hostPkgs.runCommand "check-gel-install"
  {
    nativeBuildInputs = [ side.system.build.oos.tools ];
  }
  ''
    set -euo pipefail
    # the stock card's regions (docs/layout.md), in sectors
    PARM=8192 BOOT=122880 BOOTN=65536 RECOVERY=188416 BACKUP=319488 OOSDATA=516096 END=548864 HEAD=73728
    put() { printf '%s' "$2" | dd of="$1" bs=512 seek="$3" conv=notrunc status=none; }
    region() { dd if="$1" bs=512 skip="$2" count="$3" status=none; }
    magic() { region "$1" $BOOT 1 | head -c 4; }

    # the fake stock card: loader, PARM table, uboot and trust, the stock boot image and recovery (each with its
    # last sector marked), `backup` and the rollback slot empty, something in the space oosdata takes later
    truncate -s $((END * 512)) orig.img
    put orig.img LOADER 64
    printf 'PARM\0\0\0\0FIRMWARE_VER:9.0\nCMDLINE:mtdparts=rk29xxnand:0x00002000@0x00002000(uboot),0x00002000@0x00004000(trust),0x00002000@0x00006000(misc),0x00008000@0x00008000(resource),0x0000c000@0x00010000(kernel),0x00010000@0x0001c000(boot),0x00020000@0x0002c000(recovery),0x00038000@0x0004c000(backup)\n' |
      dd of=orig.img bs=512 seek=$PARM conv=notrunc status=none
    put orig.img UBOOT $((PARM + 0x2000))
    put orig.img TRUST $((PARM + 0x4000))
    { printf 'KRNL\0\0\x10\0stock boot'; seq 150000; } | dd of=orig.img bs=512 seek=$BOOT conv=notrunc status=none
    put orig.img "end of stock boot" $((RECOVERY - 1))
    put orig.img "KRNL stock recovery" $RECOVERY
    put orig.img "end of stock recovery" $((BACKUP - 1))
    put orig.img "stock data" $OOSDATA

    # the card after the install: OOSK, the stock boot copy at the start of backup, the image in recovery
    cp --sparse=always orig.img expected.img
    put expected.img OOSK $BOOT
    region orig.img $BOOT $BOOTN | dd of=expected.img bs=512 seek=$BACKUP conv=notrunc status=none
    dd if=${image} of=expected.img bs=512 seek=$RECOVERY conv=notrunc status=none

    # the stock system
    stick=/mnt/media_rw/ABCD-1234
    mkdir -p root/system/bin root/rigol/shell root/rigol/data root$stick root/w proot-tmp
    cp ${busybox}/bin/busybox root/system/bin/busybox
    install -m 755 ${doUpdate} root/rigol/shell/do_update.sh
    echo calibration > root/rigol/data/cal_example.hex
    install -m 644 ${side.system.build.sideInstall}/${gelName} shipped.GEL
    # the side-install's GEL is what the tool packs from its package and the image's oos-update
    oos-build-gel --package ${side.system.build.updatePackage}/${side.oos.name}.oosupd \
      --tool ${side.system.build.oos.fpgad}/bin/oos-update --out repacked.GEL
    cmp shipped.GEL repacked.GEL
    # the GELs of the side-install's package (A), of the later build's (B) and of the full card's package, packed by
    # the tool that packs the side-install's GEL, with the oos-update that opens a card image
    oos-build-gel --package ${side.system.build.updatePackage}/${side.oos.name}.oosupd --tool ${simTool} \
      --out root$stick/${gelName}
    oos-build-gel --package ${later.system.build.updatePackage}/${later.oos.name}.oosupd --tool ${simTool} --out B.GEL
    oos-build-gel --package ${card.system.build.updatePackage}/${card.oos.name}.oosupd --tool ${simTool} --out card.GEL
    guest() {
      env -i PATH=/system/bin PROOT_TMP_DIR=$PWD/proot-tmp OOS_GEL_CARD="''${CARD:-/w/card}" \
        ${hostPkgs.proot}/bin/proot -0 -r root -b /dev -b /proc -q ${hostPkgs.pkgsStatic.qemu-user}/bin/qemu-aarch64 -w / "$@"
    }
    guest /system/bin/busybox --install -s /system/bin
    cp --sparse=always orig.img root/w/card
    cp --sparse=always orig.img root/w/backup-card
    put root/w/backup-card "something else" $BACKUP
    cp --sparse=always orig.img root/w/foreign-card
    dd if=/dev/zero of=root/w/foreign-card bs=512 seek=$PARM count=4 conv=notrunc status=none

    # one run of the update from the stick, its part of the stick's install log in run.log
    update() {
      local log=root$stick/oos-install.log n=0
      [ -f $log ] && n=$(wc -l < $log)
      local rc=0
      guest /rigol/shell/do_update.sh $stick/${gelName} || rc=$?
      [ -f $log ] || { echo "no install log on the stick (exit $rc)"; exit 1; }
      tail -n +$((n + 1)) $log > run.log
      echo "-- run: exit $rc"; cat run.log
      return $rc
    }
    refused() {
      local card=root''${CARD:-/w/card}
      cp --sparse=always $card before.img
      if update; then echo "not refused"; exit 1; fi
      cmp -s $card before.img || { echo "a refusal changed the card"; exit 1; }
      [ ! -e root$stick/OOS-rescue/SHA256SUMS ] || { echo "a refusal saved a rescue set"; exit 1; }
      [ ! -e root/mnt/tmp/oos ] && [ ! -e root/mnt/tmp/shell ] || { echo "unpacked files left in /mnt/tmp"; exit 1; }
      rm before.img
    }

    echo "== 0. the side-install's own GEL on a card image file"
    mv root$stick/${gelName} A.GEL
    cp shipped.GEL root$stick/${gelName}
    refused
    grep -q "card must be the board's whole SD block device" run.log
    mv A.GEL root$stick/${gelName}

    echo "== 1. no model and no oos-any-model.txt"
    refused
    grep -q "cannot read the model" run.log
    touch root$stick/oos-any-model.txt

    echo "== 2. the full card's package in a GEL (F5)"
    mv root$stick/${gelName} side.GEL
    cp card.GEL root$stick/${gelName}
    refused
    grep -q "not from the stock system" run.log
    mv side.GEL root$stick/${gelName}

    echo "== 3. backup holds something else; no stock partition table"
    CARD=/w/backup-card refused
    grep -q "backup. holds something else" run.log
    CARD=/w/foreign-card refused
    grep -q "unexpected partition table" run.log

    echo "== 4. dry run"
    touch root$stick/oos-dry-run.txt
    update
    rm root$stick/oos-dry-run.txt
    grep -q "dry run: the card was not written" run.log
    cmp root/w/card orig.img
    rescue=root$stick/OOS-rescue
    (cd $rescue && sha256sum -c SHA256SUMS)
    region orig.img 0 $HEAD | cmp - $rescue/card-head.bin
    region orig.img $BOOT $BOOTN | cmp - $rescue/boot.bin
    region orig.img $RECOVERY $((BACKUP - RECOVERY)) | cmp - $rescue/recovery.bin
    cmp root/rigol/data/cal_example.hex $rescue/rigol-data/cal_example.hex

    echo "== 5. install"
    update
    grep -q "rescue set in .* kept" run.log
    grep -q "OOS selected for the next power-on" run.log
    [ "$(magic root/w/card)" = OOSK ]
    [ "$(region root/w/card $BACKUP 1 | head -c 4)" = KRNL ]
    region root/w/card $RECOVERY $(($(stat -c %s ${image}) / 512)) > recovery.img
    oos-bootimg info recovery.img | tee bootimg.txt
    grep -Eq "^  id [0-9a-f]{40}  OK" bootimg.txt
    cmp root/w/card expected.img
    [ ! -e root/mnt/tmp/oos ] && [ ! -e root/mnt/tmp/shell ] || { echo "unpacked files left in /mnt/tmp"; exit 1; }

    echo "== 6. after a one-shot start of OOS"
    put root/w/card KRNL $BOOT
    update
    grep -q "recovery already holds this image" run.log
    cmp root/w/card expected.img

    # the image goes over the one before: what lies behind a shorter image stays
    dd if=${imageB} of=expected.img bs=512 seek=$RECOVERY conv=notrunc status=none
    cmp -s ${image} ${imageB} && { echo "builds A and B have the same image"; exit 1; }
    cp root$stick/${gelName} A.GEL
    echo "== 7. the GEL of a later build"
    put root/w/card KRNL $BOOT
    cp B.GEL root$stick/${gelName}
    update
    grep -q "the stick has the newer" run.log
    cmp root/w/card expected.img

    echo "== 8. the earlier build's GEL again"
    put root/w/card KRNL $BOOT
    cp A.GEL root$stick/${gelName}
    update
    grep -q "not older than the stick's: kept, only selected" run.log
    cmp root/w/card expected.img

    echo "== 9. the same with oos-reinstall.txt"
    dd if=${image} of=expected.img bs=512 seek=$RECOVERY conv=notrunc status=none
    put root/w/card KRNL $BOOT
    touch root$stick/oos-reinstall.txt
    update
    grep -q "the stick's build goes here (oos-reinstall.txt)" run.log
    cmp root/w/card expected.img

    mkdir $out
    cp root$stick/oos-install.log bootimg.txt $out/
    echo "GEL install passed" | tee $out/result
  ''
