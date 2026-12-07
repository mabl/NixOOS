# OOS never formats a card of our own, and finds its partitions only where the card's layout puts them (OOS patch
# 0005: oos-mount-data, oos-part). Two starts of the qemu-virt configuration's card in QEMU, each up to the shell:
#
#  1. `oosdata` holds no file system: zero in its first 16 MiB (all the stock card's first-use check reads) and data
#     further in. /oos stays unmounted, nothing is formatted, and the partition is byte for byte as it was;
#  2. `rigol` renamed to `oosdata`: two partitions of the name and none named `rigol`. oos-part refuses both, neither
#     /oos nor /rigol is mounted, and both partitions are as they were; `oos-boot` is still found (count reset).
{
  hostPkgs,
  system,
}:
let
  build = system.config.system.build;
  n = system.config.oos.name;
  machine = import ../lib/qemu-machine.nix;

  sh = cmd: [
    { send = "${cmd}\n"; }
  ];

  # up to the shell, the logs of oos-mount-data and oos-mount-rigol, the mounts; then off
  scenario =
    name: expects:
    hostPkgs.writeText "${name}.json" (
      builtins.toJSON {
        command = [
          "${hostPkgs.qemu_test}/bin/qemu-system-aarch64"
        ]
        ++ machine.args
        ++ [
          "-bios"
          "${build.uboot}/u-boot.bin"
        ]
        ++ machine.card "${name}.img"
        ++ [
          "-nographic"
          "-no-reboot"
        ];
        timeout = 900;
        steps = [
          { expect = "OOS: start 1 since one reached user space"; }
          { expect = "oos-oneshot: start count reset"; }
          { sleep = 30; }
        ]
        ++ sh "echo; cat /tmp/oos-data.log; grep -q ' /oos ' /proc/mounts || echo OOS-NOT-MOUNTED; grep -q ' /rigol ' /proc/mounts || echo RIGOL-NOT-MOUNTED"
        ++ expects
        ++ [ { reject = "formatting the"; } ]
        ++ sh "sync; poweroff -f";
      }
    );

  unformatted = scenario "unformatted" [
    { expect = "oos-mount-data: /dev/mmcblk0p6 holds no ext2 file system"; }
    { expect = "^OOS-NOT-MOUNTED"; }
  ];
  names = scenario "names" [
    { expect = "oos-part: oosdata: more than one partition of mmcblk0 has this name"; }
    { expect = "oos-mount-data: no usable GPT partition oosdata"; }
    { expect = "oos-part: rigol: no partition of mmcblk0 has this name"; }
    { expect = "oos-mount-rigol: no usable GPT partition rigol"; }
    { expect = "^OOS-NOT-MOUNTED"; }
    { expect = "^RIGOL-NOT-MOUNTED"; }
  ];
in
hostPkgs.runCommand "test-oosdata"
  {
    nativeBuildInputs = [
      hostPkgs.python3
      hostPkgs.zstd
      hostPkgs.gptfdisk
    ];
  }
  ''
    set -euo pipefail
    zstd -dq ${build.sdImage}/${n}.img.zst -o base.img
    chmod u+w base.img
    # number, start and size of a partition of the layout
    part() { python3 -c "import json; print(*next((i, p['start'], p['size']) for i, p in enumerate(json.load(open('${build.sdImage}/layout.json'))['partitions'], 1) if p['name'] == '$1'))"; }
    read -r _ data data_size <<< "$(part oosdata)"
    read -r rigol_n rigol rigol_size <<< "$(part rigol)"
    region() { dd if="$1" bs=512 skip="$2" count="$3" status=none | sha256sum | cut -d' ' -f1; }
    # QEMU's SD card wants a power-of-two size
    ready() { truncate -s 1G "$1"; }
    mkdir -p $out

    echo "== 1. oosdata without a file system, data past its first 16 MiB"
    cp base.img unformatted.img
    dd if=/dev/zero of=unformatted.img bs=512 seek=$data count=32768 conv=notrunc status=none
    printf 'OOS-TEST-MARKER past the first 16 MiB' | dd of=unformatted.img bs=512 seek=$((data + 32768 + 2048)) conv=notrunc status=none
    before=$(region unformatted.img $data $data_size)
    ready unformatted.img
    python3 ${./qemu-driver.py} ${unformatted} $out/1-unformatted.log
    [ "$(region unformatted.img $data $data_size)" = "$before" ] || { echo "oosdata was changed"; exit 1; }

    echo "== 2. two partitions named oosdata, none named rigol"
    cp base.img names.img
    sgdisk -c "$rigol_n:oosdata" names.img > /dev/null
    before=$(region names.img $data $data_size)$(region names.img $rigol $rigol_size)
    ready names.img
    python3 ${./qemu-driver.py} ${names} $out/2-names.log
    [ "$(region names.img $data $data_size)$(region names.img $rigol $rigol_size)" = "$before" ] || { echo "a partition was changed"; exit 1; }

    echo "both oosdata scenarios passed" | tee $out/result
  ''
