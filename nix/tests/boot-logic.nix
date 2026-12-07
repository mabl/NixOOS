# The full card's boot flow, tested in QEMU: U-Boot with the same boot script as the scope (oos-boot.env) on a disk
# with the card's GPT. oos-image and oos-rollback hold two probe images (A, B) that print which one started and the
# start count they found, end the count as OOS's oos-oneshot does, and power off. Distinct sentinel sectors follow
# the images in both slots. After every scenario the disk is compared with its state before, sector by sector: only
# what the scenario may write has changed.
#
#  1. normal start: image A starts and the count is reset;
#  2. oos-image damaged: U-Boot copies oos-rollback over it (only the image's length: the sentinel after it in
#     oos-image stays), reads it back, resets the count and starts image B;
#  3. three starts that never reached user space (count 3): the fourth copies oos-rollback, resets the count only
#     after the read-back, and starts image B;
#  4.-10. count 3 and a damaged oos-rollback (magic; too long for the slots; broken device tree with a correct id;
#     wrong id; header version 1; kernel not placeable anywhere, correct id; non-zero id padding): oos-image stays
#     byte-identical and image A starts, the count is not reset;
#  11. both images damaged: nothing written to either slot, oos-rollback checked once, U-Boot's prompt;
#  12.-13. a garbage count sector and an absurd count: counted from 0, a fresh sector "OOSB" + 1 + zeros written;
#  14.-19. a GPT off the layout: oos-image moved; oos-image smaller than oos-rollback; a second, disjoint oos-image; a
#     header claiming 129 entries (CRCs right); an entry array whose CRC is wrong; an entry ending before it starts
#     (CRCs right). Nothing written at all, nothing started;
#  20. a disk that refuses writes: the failed copy and count are reported, nothing reset, nothing started;
#  21. only writes to oos-image fail (QEMU blkdebug), the count is written: nothing started, nothing reset;
#  22. only reads of oos-image fail (blkdebug): the copy is written but its read-back fails: nothing started;
#  23.-26. more of the partition table off what the image build writes (oos-image damaged as well): an ordinary MBR
#     over the untouched GPT sectors; a hybrid MBR; a backup header beyond 32-bit sector numbers (CRC right); a
#     second entry whose name reads `oos-boot` with 7-bit masking (Linux) but not with 8 bits. Nothing written at
#     all, nothing started;
#  27.-29. the RAM boot's command (oos-ramboot.env, what nix run .#ram-boot -- --boot types as `run oos_ramboot` after
#     `tftpboot`): with both slots damaged U-Boot stops at its prompt, the test reads 64 MiB of the disk into oos_buf
#     in place of tftpboot (the image at its start, the rest ignored as tftpboot's filesize would cover it) and sets
#     filesize: a raw image (the full card's kind) starts; an image with the device tree in an RSCE container (the
#     side-install's kind) starts, said as such; a filesize short of the image is refused and nothing starts; an RSCE
#     container whose table lies beyond the section (the id right) is refused and nothing starts. The card is written
#     nothing but the start count.
{
  hostPkgs,
  system, # the evaluated qemu-virt configuration
}:
let
  inherit (hostPkgs) lib;
  build = system.config.system.build;
  machine = import ../lib/qemu-machine.nix;
  inherit (system._module.specialArgs.pkgsStatic) busybox;

  probe = marker: mkProbe marker true;
  # the probe with its device tree in an RSCE container, as the side-install's image carries it for the stock loader
  probeRsce = marker: mkProbe marker false;
  mkProbe =
    marker: rawDtb:
    let
      init = hostPkgs.writeScript "init" ''
        #!/bin/busybox sh
        /bin/busybox --install -s /bin
        mkdir -p /proc /sys /dev
        mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev
        echo "OOS-TEST: booted image ${marker}"
        for u in /sys/class/block/*/uevent; do
          grep -qx PARTNAME=oos-boot "$u" && dev=/dev/$(sed -n 's/^DEVNAME=//p' "$u")
        done
        echo "OOS-TEST: count before reset $(dd if="$dev" bs=512 count=1 2>/dev/null | od -An -tx1 -N8 | tr -d ' \n')"
        printf 'OOSB\000\000\000\000' | dd of="$dev" bs=512 count=1 conv=sync,notrunc 2>/dev/null
        sync
        echo "OOS-TEST: count reset on $dev"
        poweroff -f
      '';
      initrd = hostPkgs.makeInitrdNG {
        name = "probe-${marker}";
        compressor = "gzip";
        contents = [
          {
            source = "${busybox}/bin/busybox";
            target = "/bin/busybox";
          }
          {
            source = init;
            target = "/init";
          }
        ];
      };
    in
    hostPkgs.runCommand "probe-${marker}${lib.optionalString (!rawDtb) "-rsce"}.img"
      { nativeBuildInputs = [ build.oos.tools ]; }
      ''
        oos-bootimg build ${lib.optionalString rawDtb "--raw-dtb"} \
          --kernel ${build.kernel}/Image --dtb ${build.dtb} --ramdisk ${initrd}/initrd \
          --name probe-${marker} --out $out
      '';

  partStart = name: (lib.findFirst (p: p.name == name) null system.config.oos.card.layout).start;
  imgStart = partStart "oos-image";
  # the images for the RAM boot's command lie in the oosdata partition (U-Boot never reads it): the raw probe at its
  # start, the RSCE one 64 MiB further; each is read with the 64 MiB of oos_buf
  dataStart = partStart "oosdata";
  rsceOffset = 131072;
  hex = lib.toHexString;
  # QEMU's blkdebug: every write (or read) that covers the first sector of oos-image fails with EIO
  failing =
    io:
    hostPkgs.writeText "blkdebug-${io}.cfg" ''
      [inject-error]
      event = "${io}_aio"
      iotype = "${io}"
      sector = "${toString imgStart}"
      errno = "5"
    '';

  qemu =
    disk: drive:
    [
      "${hostPkgs.qemu_test}/bin/qemu-system-aarch64"
    ]
    ++ machine.args
    ++ [
      "-bios"
      "${build.uboot}/u-boot.bin"
      "-drive"
      (if drive == null then "if=none,file=${disk},format=raw,id=d" else drive disk)
      "-device"
      "virtio-blk-device,drive=d"
      "-nographic"
      "-no-reboot"
    ];

  # a scenario: its disk dN.img, the console steps; `uboot` ends it once U-Boot is done (at "Starting kernel" or its
  # prompt) instead of waiting for the probe to power off
  scenario =
    n:
    {
      steps,
      uboot ? false,
      # null: the plain disk; else a function of the disk file giving QEMU's -drive argument
      drive ? null,
    }:
    hostPkgs.writeText "scenario-${toString n}.json" (
      builtins.toJSON (
        {
          command = qemu "d${toString n}.img" drive;
          timeout = 300;
          inherit steps;
        }
        // lib.optionalAttrs uboot { linger = 0; }
      )
    );

  expect = map (e: {
    expect = e;
  });
  reject = map (r: {
    reject = r;
  });
  # count 3 and a damaged oos-rollback: it is refused for WHY, oos-image is left and starts
  badRollback =
    n: why:
    scenario n {
      uboot = true;
      steps =
        expect [
          "OOS: start 4 since one reached user space"
          "OOS: oos-image holds a valid image"
          "OOS: more than 3 starts did not reach user space: trying oos-rollback"
          "OOS: oos-rollback: ${why}"
          "OOS: oos-rollback holds no valid image"
          "OOS: oos-image left as it is"
          "OOS: starting the image of oos-image"
          "Starting kernel"
        ]
        ++ reject [ "OOS: copying" ];
    };
  # the card refuses before anything is written
  badCard =
    n: why:
    scenario n {
      uboot = true;
      steps =
        expect [
          why
          "OOS: the card does not have this build layout"
          "OOS: nothing written, nothing started"
          "=> "
        ]
        ++ reject [
          "OOS: start [0-9]"
          "OOS: checking"
        ];
    };
  # oos-image to be replaced by oos-rollback, but the copy fails (FIRST: what comes before): nothing starts, no reset
  badCopy =
    n: first: drive:
    scenario n {
      uboot = true;
      inherit drive;
      steps =
        expect (
          first
          ++ [
            "OOS: oos-image holds no valid image"
            "OOS: oos-rollback holds a valid image"
            "OOS: copying oos-rollback over oos-image"
            "OOS: writing oos-image failed \\(the write or its read-back\\): oos-image may be damaged, nothing is started"
            "OOS: oos-image could not be repaired: not starting OOS from this card"
            "OOS: stopping at the U-Boot prompt"
            "=> "
          ]
        )
        ++ reject [
          "copied to oos-image and read back"
          "OOS: start count reset"
          "OOS: starting"
        ];
    };
  # the RAM boot's command on an image read from sector LBA of the disk into oos_buf (64 MiB), with FILESIZE (hex):
  # both slots damaged, so U-Boot is at its prompt; then what the test types in place of the tool's tftpboot, and
  # `run oos_ramboot`
  ramBoot =
    n: lba: filesize: uboot: steps:
    scenario n {
      inherit uboot;
      steps =
        expect [
          "OOS: oos-image: no Android boot image"
          "OOS: oos-rollback: no Android boot image"
          "OOS: stopping at the U-Boot prompt"
          "=> "
        ]
        ++ [
          { send = "virtio read \${oos_buf} ${hex lba} 20000\n"; }
          { expect = "=> "; }
          { send = "setenv filesize ${filesize}\n"; }
          { expect = "=> "; }
          { send = "run oos_ramboot\n"; }
          { expect = "OOS: checking tftp \\(filesize ${filesize} at 0x50000000\\)"; }
        ]
        ++ steps
        ++ reject [
          "OOS: copying"
          "OOS: start count reset"
        ];
    };
in
hostPkgs.runCommand "test-boot-logic"
  {
    nativeBuildInputs = [
      hostPkgs.python3
      hostPkgs.zstd
      hostPkgs.gptfdisk
    ];
  }
  ''
    set -euo pipefail
    zstd -dq --sparse ${build.sdImage}/${system.config.oos.name}.img.zst -o base.img
    chmod u+w base.img
    part() { python3 -c "import json,sys; print(next(p['$2'] for p in json.load(open('${build.sdImage}/layout.json'))['partitions'] if p['name']=='$1'))"; }
    put() { dd if="$1" of="$2" bs=512 seek="$3" conv=notrunc status=none; }
    img=$(part oos-image start); rb=$(part oos-rollback start); cnt=$(part oos-boot start)
    isz=$(part oos-image size)
    put ${probe "A"} base.img $img
    put ${probe "B"} base.img $rb
    lenA=$(python3 ${./boot-logic.py} length base.img $img)
    lenB=$(python3 ${./boot-logic.py} length base.img $rb)
    [ "$lenA" = "$lenB" ] || { echo "probe images of different lengths ($lenA, $lenB sectors)"; exit 1; }
    # distinct sentinels right after the images: a copy longer than the image would carry the source's over the
    # destination's
    printf 'OOS-TEST-SENTINEL-DESTINATION' | dd of=base.img bs=512 seek=$((img + lenB)) count=1 conv=sync,notrunc status=none
    printf 'OOS-TEST-SENTINEL-SOURCE' | dd of=base.img bs=512 seek=$((rb + lenB)) count=1 conv=sync,notrunc status=none
    sentinel() { python3 ${./boot-logic.py} sector "$1" $((img + lenB)) | head -c 58; }
    dst=$(printf 'OOS-TEST-SENTINEL-DESTINATION' | od -An -tx1 | tr -d ' \n')
    count() { python3 ${./boot-logic.py} sector "$1" $cnt | head -c 16; }
    setcount() { printf "OOSB$2\000\000\000" | dd of="$1" bs=512 seek=$cnt count=1 conv=sync,notrunc status=none; }
    damage() { python3 ${./boot-logic.py} damage "$1" "$2" "$3"; }
    gpt() { python3 ${./boot-logic.py} gpt "$@"; }
    mkdir -p $out
    # run N [check arguments]: the scenario on dN.img (prepared from base.img), then the disk against its state before
    run() {
      n=$1; shift
      cp --sparse=always d$n.img before.img
      python3 ${./qemu-driver.py} "$script" $out/$n.log
      python3 ${./boot-logic.py} check before.img d$n.img "$@"
    }
    done_with() { rm -f d$1.img before.img; }

    echo "== 1. normal start"
    cp --sparse=always base.img d1.img
    script=${
      scenario 1 {
        steps = expect [
          "OOS: start 1 since one reached user space"
          "OOS: oos-image holds a valid image"
          "OOS: starting the image of oos-image"
          "OOS-TEST: booted image A"
          "OOS-TEST: count before reset 4f4f534201000000"
          "OOS-TEST: count reset"
        ];
      }
    } run 1 --may-change $cnt:1
    [ "$(count d1.img)" = 4f4f534200000000 ] || { echo "count not reset: $(count d1.img)"; exit 1; }
    done_with 1

    echo "== 2. damaged oos-image"
    cp --sparse=always base.img d2.img
    dd if=/dev/zero of=d2.img bs=512 seek=$img count=4 conv=notrunc status=none
    script=${
      scenario 2 {
        steps = expect [
          "OOS: start 1 since one reached user space"
          "OOS: oos-image: no Android boot image"
          "OOS: oos-image holds no valid image"
          "OOS: oos-rollback holds a valid image"
          "OOS: copying oos-rollback over oos-image"
          "OOS: oos-rollback copied to oos-image and read back"
          "OOS: start count reset"
          "OOS: starting the image of oos-rollback"
          "OOS-TEST: booted image B"
          "OOS-TEST: count before reset 4f4f534200000000"
        ];
      }
    } run 2 --may-change $cnt:1 --may-change $img:$lenB --same $img:$rb:$lenB
    [ "$(sentinel d2.img)" = "$dst" ] || { echo "the sentinel after the copy in oos-image changed"; exit 1; }
    done_with 2

    echo "== 3. three starts that never reached user space"
    cp --sparse=always base.img d3.img
    setcount d3.img '\003'
    script=${
      scenario 3 {
        steps = expect [
          "OOS: start 4 since one reached user space"
          "OOS: oos-image holds a valid image"
          "OOS: more than 3 starts did not reach user space: trying oos-rollback"
          "OOS: oos-rollback holds a valid image"
          "OOS: copying oos-rollback over oos-image \\([0-9a-f]+ sectors\\)"
          "OOS: oos-rollback copied to oos-image and read back"
          "OOS: start count reset"
          "OOS: starting the image of oos-rollback"
          "OOS-TEST: booted image B"
          "OOS-TEST: count before reset 4f4f534200000000"
        ];
      }
    } run 3 --may-change $cnt:1 --may-change $img:$lenB --same $img:$rb:$lenB
    [ "$(sentinel d3.img)" = "$dst" ] || { echo "the sentinel after the copy in oos-image changed"; exit 1; }
    done_with 3

    echo "== 4. count 3, oos-rollback damaged (magic): oos-image stays and starts, the count stays"
    cp --sparse=always base.img d4.img
    setcount d4.img '\003'
    damage d4.img $rb magic
    script=${
      scenario 4 {
        steps =
          expect [
            "OOS: start 4 since one reached user space"
            "OOS: more than 3 starts did not reach user space: trying oos-rollback"
            "OOS: oos-rollback: no Android boot image"
            "OOS: oos-image left as it is"
            "OOS: starting the image of oos-image"
            "OOS-TEST: booted image A"
            "OOS-TEST: count before reset 4f4f534204000000"
          ]
          ++ reject [
            "OOS: copying"
            "OOS: start count reset"
          ];
      }
    } run 4 --may-change $cnt:1
    done_with 4

    i=5
    for how in oversize fdt id version placement idpad; do
      echo "== $i. count 3, oos-rollback damaged ($how)"
      cp --sparse=always base.img d$i.img
      setcount d$i.img '\003'
      damage d$i.img $rb $how
      case $how in
        oversize) script=${badRollback 5 "image of [0-9a-f]+ bytes larger than the slots \\(4000000 bytes\\)"} ;;
        fdt) script=${badRollback 6 "second: no valid device tree"} ;;
        id) script=${badRollback 7 "image id \\(SHA-1 over the sections and the header, then 12 zero bytes\\) wrong"} ;;
        version) script=${badRollback 8 "header: page size 800, header version 1 \\(expected 800, 0\\)"} ;;
        placement) script=${badRollback 9 "kernel: no arm64 Image booti starts in place .*flags 2;"} ;;
        idpad) script=${badRollback 10 "image id \\(SHA-1 over the sections and the header, then 12 zero bytes\\) wrong"} ;;
      esac
      run $i --may-change $cnt:1
      [ "$(count d$i.img)" = 4f4f534204000000 ] || { echo "count changed: $(count d$i.img)"; exit 1; }
      done_with $i
      i=$((i + 1))
    done

    echo "== 11. both images damaged"
    cp --sparse=always base.img d11.img
    dd if=/dev/zero of=d11.img bs=512 seek=$img count=4 conv=notrunc status=none
    damage d11.img $rb fdt
    script=${
      scenario 11 {
        uboot = true;
        steps =
          expect [
            "OOS: oos-image: no Android boot image"
            "OOS: checking oos-rollback"
            "OOS: oos-rollback: second: no valid device tree"
            "OOS: oos-image left as it is"
            "OOS: no image on the card starts: oos-image and oos-rollback are left as they are"
            "OOS: stopping at the U-Boot prompt"
            "=> "
          ]
          ++ reject [
            "OOS: copying"
            "OOS: starting"
            "(?s)OOS: checking oos-rollback.*OOS: checking oos-rollback"
          ];
      }
    } run 11 --may-change $cnt:1
    done_with 11

    fresh="4f4f5342""01000000$(printf '0%.0s' $(seq 1008))"
    echo "== 12. a garbage count sector"
    cp --sparse=always base.img d12.img
    head -c 512 /dev/urandom > sector
    dd if=sector of=d12.img bs=512 seek=$cnt count=1 conv=notrunc status=none
    script=${
      scenario 12 {
        uboot = true;
        steps = expect [
          "OOS: the start count sector holds no count: counting from 0"
          "OOS: start 1 since one reached user space"
          "OOS: starting the image of oos-image"
          "Starting kernel"
        ];
      }
    } run 12 --may-change $cnt:1
    [ "$(python3 ${./boot-logic.py} sector d12.img $cnt)" = "$fresh" ] || { echo "count sector not fresh"; exit 1; }
    done_with 12

    echo "== 13. an absurd count"
    cp --sparse=always base.img d13.img
    { printf 'OOSB\377\377\377\177'; head -c 504 /dev/urandom; } > sector
    dd if=sector of=d13.img bs=512 seek=$cnt count=1 conv=notrunc status=none
    script=${
      scenario 13 {
        uboot = true;
        steps =
          expect [
            "OOS: the start count is out of range: counting from 0"
            "OOS: start 1 since one reached user space"
            "OOS: starting the image of oos-image"
            "Starting kernel"
          ]
          ++ reject [ "trying oos-rollback" ];
      }
    } run 13 --may-change $cnt:1
    [ "$(python3 ${./boot-logic.py} sector d13.img $cnt)" = "$fresh" ] || { echo "count sector not fresh"; exit 1; }
    done_with 13

    # 14.-19.: oos-image damaged as well, so that a rollback copy would be due; nothing may be written anywhere
    for n in 14 15 16 17 18 19 23 24 25 26; do
      cp --sparse=always base.img d$n.img
      dd if=/dev/zero of=d$n.img bs=512 seek=$img count=4 conv=notrunc status=none
    done
    echo "== 14. the GPT's oos-image moved"
    sgdisk -d 4 -n 4:$((img + 2048)):$((img + 2048 + isz - 1)) -c 4:oos-image -t 4:8301 d14.img > /dev/null
    script=${badCard 14 "OOS: GPT entry 4 is named oos-image but lies at sector 2e800 \\+ 20000, not 0x2E000 \\+ 0x20000"} run 14
    done_with 14
    echo "== 15. the GPT's oos-image smaller than oos-rollback"
    sgdisk -d 4 -n 4:$img:$((img + isz / 2 - 1)) -c 4:oos-image -t 4:8301 d15.img > /dev/null
    script=${badCard 15 "OOS: GPT entry 4 is named oos-image but lies at sector 2e000 \\+ 10000"} run 15
    done_with 15
    echo "== 16. a second oos-image in the GPT, apart from the first"
    sgdisk -n 8:$((img + isz + 2048)):$((img + isz + 4095)) -c 8:oos-image -t 8:8301 d16.img > /dev/null
    script=${badCard 16 "OOS: GPT entry 8 is named oos-image but lies at sector 4e800 \\+ 800"} run 16
    done_with 16
    echo "== 17. a GPT header claiming 129 entries"
    gpt d17.img entries 129
    script=${badCard 17 "OOS: GPT header: size 5c, sector 1, entries at 2: 81 of 80 bytes"} run 17
    done_with 17
    echo "== 18. GPT entries whose CRC is wrong"
    gpt d18.img corrupt
    script=${badCard 18 "OOS: GPT entries: unreadable or their CRC32 wrong"} run 18
    done_with 18
    echo "== 19. a GPT entry that ends before it starts"
    gpt d19.img add 8 400000 300000 junk
    script=${badCard 19 "OOS: GPT entry 8: sectors 61a80 to 493e0, not within the usable"} run 19
    done_with 19

    # 20.-22.: oos-image damaged, a copy of oos-rollback due; it cannot be made or verified
    echo "== 20. a disk that refuses writes"
    cp --sparse=always base.img d20.img
    dd if=/dev/zero of=d20.img bs=512 seek=$img count=4 conv=notrunc status=none
    script=${
      badCopy 20 [
        "OOS: the start count could not be written"
        "OOS: start 1 since one reached user space"
      ] (disk: "if=none,file=${disk},format=raw,id=d,readonly=on")
    } run 20
    done_with 20
    echo "== 21. only writes to oos-image fail"
    cp --sparse=always base.img d21.img
    dd if=/dev/zero of=d21.img bs=512 seek=$img count=4 conv=notrunc status=none
    script=${
      badCopy 21 [ "OOS: start 1 since one reached user space" ] (
        disk:
        "if=none,id=d,format=raw,file.driver=blkdebug,file.config=${failing "write"},file.image.filename=${disk}"
      )
    } run 21 --may-change $cnt:1
    [ "$(count d21.img)" = 4f4f534201000000 ] || { echo "count: $(count d21.img)"; exit 1; }
    done_with 21
    echo "== 22. only reads of oos-image fail: the copy cannot be read back"
    cp --sparse=always base.img d22.img
    script=${
      badCopy 22
        [
          "OOS: start 1 since one reached user space"
          "OOS: oos-image: read error"
        ]
        (
          disk:
          "if=none,id=d,format=raw,file.driver=blkdebug,file.config=${failing "read"},file.image.filename=${disk}"
        )
    } run 22 --may-change $cnt:1 --may-change $img:$lenB
    [ "$(count d22.img)" = 4f4f534201000000 ] || { echo "count: $(count d22.img)"; exit 1; }
    done_with 22

    echo "== 23. an ordinary MBR in sector 0, the GPT sectors as they were"
    python3 ${./boot-logic.py} mbr d23.img plain
    script=${badCard 23 "OOS: no protective MBR in sector 0"} run 23
    done_with 23
    echo "== 24. a hybrid MBR (a second entry next to the protective one)"
    python3 ${./boot-logic.py} mbr d24.img hybrid
    script=${badCard 24 "OOS: no protective MBR in sector 0"} run 24
    done_with 24
    echo "== 25. a GPT backup header beyond 32-bit sector numbers"
    gpt d25.img alt-high
    script=${badCard 25 "OOS: GPT header: backup header at 1001f8821, beyond 32-bit sector numbers"} run 25
    done_with 25
    echo "== 26. a GPT entry named oos-boot under 7-bit masking only"
    gpt d26.img add 8 $((img + isz + 2048)) $((img + isz + 4095)) '\xefos-boot'
    script=${badCard 26 "OOS: GPT entry 8: its name is not plain ASCII"} run 26
    done_with 26

    # 27.-29.: both slots damaged (the magic), U-Boot at its prompt; the probes in the oosdata partition
    for n in 27 28 29 30; do
      cp --sparse=always base.img d$n.img
      damage d$n.img $img magic
      damage d$n.img $rb magic
      put ${probe "A"} d$n.img ${toString dataStart}
      put ${probeRsce "B"} d$n.img ${toString (dataStart + rsceOffset)}
    done
    echo "== 27. the RAM boot's command: a raw image (the full card's kind) read into memory starts"
    script=${
      ramBoot 27 dataStart "4000000" false (
        expect [
          "OOS: tftp holds a valid image \\([0-9a-f]+ bytes; kernel [0-9a-f]+, ramdisk [0-9a-f]+, device tree [0-9a-f]+\\)"
          "OOS: starting the image of tftp"
          "OOS-TEST: booted image A"
        ]
        ++ reject [ "RSCE" ]
      )
    } run 27 --may-change $cnt:1
    done_with 27

    echo "== 28. the RAM boot's command: an image with the device tree in an RSCE container (the side-install's kind) starts"
    script=${
      ramBoot 28 (dataStart + rsceOffset) "4000000" false (expect [
        "OOS: the device tree of tftp is in an RSCE container \\(rk-kernel.dtb, [0-9a-f]+ bytes\\): an image for the stock loader"
        "OOS: tftp holds a valid image"
        "OOS: starting the image of tftp"
        "OOS-TEST: booted image B"
      ])
    } run 28 --may-change $cnt:1
    done_with 28

    echo "== 29. the RAM boot's command: a load shorter than the image (one page) is refused, nothing starts"
    script=${
      ramBoot 29 dataStart "800" true (
        expect [
          "OOS: tftp: the image is [0-9a-f]+ bytes, but only 800 were loaded"
          "OOS: the image of tftp did not start"
          "=> "
        ]
        ++ reject [
          "OOS: starting"
          "OOS-TEST"
        ]
      )
    } run 29 --may-change $cnt:1
    done_with 29

    echo "== 30. the RAM boot's command: an RSCE container whose table lies beyond the section is refused"
    damage d30.img ${toString (dataStart + rsceOffset)} rsce-table
    script=${
      ramBoot 30 (dataStart + rsceOffset) "4000000" true (
        expect [
          "OOS: tftp: second: an RSCE container without an entry, or one whose table or first entry lies outside the section"
          "OOS: the image of tftp did not start"
          "=> "
        ]
        ++ reject [
          "OOS: starting"
          "OOS-TEST"
          "is in an RSCE container"
        ]
      )
    } run 30 --may-change $cnt:1
    done_with 30

    echo "all boot-logic scenarios passed" | tee $out/result
  ''
