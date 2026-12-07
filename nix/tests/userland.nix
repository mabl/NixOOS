# The whole full-card chain in QEMU, with the real OOS image of the qemu-virt configuration (build A):
# U-Boot (the scope's boot flow) loads it from the card; Linux sees the same card as an SD card (mmcblk0) on QEMU's
# PCI SD host, as on the scope; rcS runs; oos-oneshot ends the start count; /oos is mounted from the file system the
# card image brings, with nothing formatted at the start (OOS never formats a card of our own); oos-ui runs
# and answers on its web page; the third-party programs for the scope's CPU start (kexec, wpa_supplicant, nft,
# dbus-daemon) and nft checks oos-firewall's ruleset; OOS's own updater refuses a package for the stock loader (`stockPackage`, the
# side-install's) with oos-image and oos-rollback left byte-identical. Then it installs the signed package of build B
# (`update`: the same configuration with a later build id, so another initramfs and image) the way OOS installs by
# default on the MHO900: directly (OOS starts an install by kexec only on a board whose `oos-board` has
# `kexec-quiesce`, which the MHO900's has not), B written to oos-image (GPT check, read back) and A kept in
# oos-rollback while A runs on; the card then starts B through U-Boot, and B's first power-on is its trial start, which
# it confirms.
{
  hostPkgs,
  lib,
  system,
  update,
  stockPackage,
}:
let
  build = system.config.system.build;
  n = system.config.oos.name;
  idA = system.config.oos.buildId;
  idB = update.config.oos.buildId;
  shortB = update.config.oos.buildDate;
  line = id: "^${lib.escapeRegex id}$";
  machine = import ../lib/qemu-machine.nix;

  command = [
    "${hostPkgs.qemu_test}/bin/qemu-system-aarch64"
  ]
  ++ machine.args
  ++ [
    "-bios"
    "${build.uboot}/u-boot.bin"
    # the update packages, as a raw disk: the configuration's, then from sector @STOCK_SKIP@ the stock loader's. QEMU
    # gives virtio-mmio slots from the top down and U-Boot and Linux count from the bottom up: added first, it is the
    # second disk (vdb, virtio 1)
    "-drive"
    "if=none,file=update.raw,format=raw,id=upd,readonly=on"
    "-device"
    "virtio-blk-device,drive=upd"
  ]
  ++ machine.card "card.img"
  ++ [
    "-device"
    "virtio-gpu-pci"
    "-netdev"
    "user,id=net"
    "-device"
    "virtio-net-pci,netdev=net"
    "-nographic"
  ];

  sh = cmd: [
    { send = "${cmd}\n"; }
  ];

  script = hostPkgs.writeText "userland.json" (
    builtins.toJSON {
      inherit command;
      timeout = 1500;
      steps = [
        { expect = "OOS: start 1 since one reached user space"; }
        { expect = "Starting kernel"; }
        { expect = "oos: development initramfs"; }
        { expect = "oos-oneshot: start count reset"; }
        { sleep = 30; }
      ]
      ++ sh "echo; grep ' /oos ' /proc/mounts && echo OOSDATA-MOUNTED"
      ++ [ { expect = "^OOSDATA-MOUNTED"; } ]
      # the file system on /oos is the image's (its UUID, at +1024+104), and nothing was formatted
      ++ sh "cat /tmp/oos-data.log; grep -q 'formatting the' /tmp/oos-data.log || echo OOSDATA-NOT-FORMATTED; echo UUID=$(dd if=/dev/mmcblk0p6 bs=1 skip=1128 count=16 2>/dev/null | od -An -tx1 | tr -d ' \\n')"
      ++ [
        { expect = "oos-mount-data: /dev/mmcblk0p6 on /oos"; }
        { expect = "^OOSDATA-NOT-FORMATTED"; }
        { expect = "^UUID=6f6f732d6d686f3930306f6f73646174"; }
      ]
      # oos-ui's start takes tens of seconds under emulation (no KVM for aarch64 on the build host): wait for its
      # listeners by its own log line, not by a fixed time
      ++ sh "i=0; until grep -q 'web remote on port 8080' /tmp/oos-ui.log; do i=$((i+1)); [ $i -lt 300 ] || break; sleep 1; done; pidof oos-ui >/dev/null && grep -q 'web remote on port' /tmp/oos-ui.log && echo UI-LISTENING || tail -20 /tmp/oos-ui.log"
      ++ [ { expect = "^UI-LISTENING"; } ]
      ++ sh "wget -q -O - http://127.0.0.1:8080/ | head -c 200 | tr -d '\\n'; echo; echo WEB-DONE"
      ++ [ { expect = "(?i)<(!doctype|html)"; } ]
      ++ sh "echo '*IDN?' | nc -w 3 127.0.0.1 5555; echo SCPI-DONE"
      ++ [
        { expect = "^OOS,MHO[0-9]+,"; }
        { expect = "SCPI-DONE"; }
      ]
      # the slim third-party programs for the scope's CPU (nix/pkgs/userland, as OOS builds them) start, and nft
      # checks oos-firewall's ruleset against the kernel
      ++ sh "kexec --version; wpa_supplicant -v | head -1; nft -v && dbus-daemon --version | head -1 && echo TOOLS-''RUN"
      ++ [
        { expect = "^kexec-tools "; }
        { expect = "^wpa_supplicant v"; }
        { expect = "^nftables v"; }
        { expect = "^D-Bus Message Bus Daemon"; }
        { expect = "^TOOLS-RUN"; }
      ]
      ++ sh "echo 'net.allow = 192.0.2.0/24 2001:db8::/32 onlink6' > /tmp/fw.conf; OOS_CONF_FILES=/tmp/fw.conf OOS_ROUTES6=/dev/null oos-firewall --print > /tmp/fw.nft; grep -q '@onlink6' /tmp/fw.nft && nft -c -f /tmp/fw.nft && echo FIREWALL-''RULESET-OK"
      ++ [ { expect = "^FIREWALL-RULESET-OK"; } ]
      ++ sh "cat /etc/oos-build"
      ++ [ { expect = line idA; } ]
      ++ sh "head -c @PKG_SIZE@ /dev/vdb > /tmp/u.oosupd; oos-update verify /tmp/u.oosupd && echo VERIFY-OK"
      ++ [ { expect = "^VERIFY-OK"; } ]
      # a package for the stock loader is refused on the full card, by the default install and by the direct write
      # with --force, before anything is written: oos-image and oos-rollback stay byte-identical
      ++ sh "dd if=/dev/vdb bs=512 skip=@STOCK_SKIP@ 2>/dev/null | head -c @STOCK_SIZE@ > /tmp/s.oosupd; oos-update verify /tmp/s.oosupd"
      ++ [ { expect = "target mho900-recovery: for an image started by the stock loader"; } ]
      ++ sh "slots() { dd if=/dev/mmcblk0 bs=1M skip=92 count=64 2>/dev/null | sha256sum; dd if=/dev/mmcblk0 bs=1M skip=188 count=64 2>/dev/null | sha256sum; }; slots > /tmp/slots.before; n=0; for s in 188416 385024; do dd if=/dev/mmcblk0 bs=512 skip=$s count=1 2>/dev/null | head -c 8 | grep -q ANDROID && n=$((n+1)); done; [ $n = 2 ] && [ $(grep -cv e3b0c44298fc1c14 /tmp/slots.before) = 2 ] && echo SLOTS-READ"
      ++ [ { expect = "^SLOTS-READ"; } ]
      ++ sh "oos-update install /tmp/s.oosupd --execute; echo STOCK-KEXEC-RC=$?"
      ++ [
        { expect = "takes 'mho900-uboot'"; }
        { expect = "^STOCK-KEXEC-RC=1"; }
      ]
      ++ sh "oos-update install /tmp/s.oosupd --no-kexec --force --execute; echo STOCK-DIRECT-RC=$?"
      ++ [
        { expect = "takes 'mho900-uboot'"; }
        { expect = "^STOCK-DIRECT-RC=1"; }
      ]
      ++ sh "slots | cmp -s - /tmp/slots.before && echo SLOTS-UNCHANGED; rm -f /tmp/s.oosupd"
      ++ [ { expect = "^SLOTS-UNCHANGED"; } ]
      # B: installed directly, A runs on until the power-on
      ++ sh "oos-update install /tmp/u.oosupd --execute; echo INSTALL-RC=$?"
      ++ [
        { expect = "the running image has no safe kexec teardown: installing directly"; }
        { expect = "^INSTALL-RC=0"; }
      ]
      ++ sh "echo; cat /etc/oos-build"
      ++ [ { expect = line idA; } ]
      # oos-image holds B, oos-rollback A, each the whole image (lengths and SHA-256 from the host)
      ++ sh "img() { dd if=/dev/mmcblk0 bs=1M skip=$1 count=64 2>/dev/null | head -c $2 | sha256sum | cut -c1-64; }; [ $(img 92 @LEN_B@) = @SHA_B@ ] && echo IMAGE-IS-B; [ $(img 188 @LEN_A@) = @SHA_A@ ] && echo ROLLBACK-IS-A"
      ++ [
        { expect = "^IMAGE-IS-B"; }
        { expect = "^ROLLBACK-IS-A"; }
      ]
      ++ sh "oos-update status --quick; sync; reboot"
      # the power-on: U-Boot starts B from oos-image, its trial start, and B confirms itself
      ++ [
        { expect = "OOS: start 1 since one reached user space"; }
        { expect = "Starting kernel"; }
        { expect = "oos-oneshot: start count reset"; }
        { expect = "oos-update: build ${shortB} on trial \\(start 1\\)"; }
        { sleep = 20; }
      ]
      ++ sh "echo; cat /etc/oos-build"
      ++ [
        { expect = line idB; }
        { expect = "oos-update: build ${shortB} confirmed \\(trial passed\\)"; }
        { reject = "Kernel panic"; }
      ];
    }
  );
in
hostPkgs.runCommand "test-userland"
  {
    nativeBuildInputs = [
      hostPkgs.python3
      hostPkgs.zstd
    ];
  }
  ''
    set -euo pipefail
    zstd -dq ${build.sdImage}/${n}.img.zst -o card.img
    chmod u+w card.img
    # QEMU's SD card wants a power-of-two size
    truncate -s 1G card.img
    cp ${update.config.system.build.updatePackage}/${n}.oosupd update.raw
    chmod u+w update.raw
    # whole numbers of sectors; the guest reads exactly each package's length back
    size=$(stat -c %s update.raw)
    skip=$(( (size + 511) / 512 ))
    truncate -s $(( skip * 512 )) update.raw
    cat ${stockPackage} >> update.raw
    stock_size=$(stat -c %s ${stockPackage})
    truncate -s $(( (skip * 512 + stock_size + 511) / 512 * 512 )) update.raw
    mkdir -p $out
    img_a=${build.bootImage}/${n}.img
    img_b=${update.config.system.build.bootImage}/${n}.img
    cmp -s $img_a $img_b && { echo "builds A and B have the same image"; exit 1; }
    sed -e "s|@PKG_SIZE@|$size|" -e "s|@STOCK_SKIP@|$skip|g" -e "s|@STOCK_SIZE@|$stock_size|" \
      -e "s|@LEN_A@|$(stat -c %s $img_a)|" -e "s|@SHA_A@|$(sha256sum < $img_a | cut -c1-64)|" \
      -e "s|@LEN_B@|$(stat -c %s $img_b)|" -e "s|@SHA_B@|$(sha256sum < $img_b | cut -c1-64)|" ${script} > script.json
    python3 ${./qemu-driver.py} script.json $out/console.log
    echo "userland test passed" | tee $out/result
  ''
