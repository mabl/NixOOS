# The whole OOS system natively on x86_64 in QEMU with KVM, started exactly as `nix run .#vm-x86` starts it (the app,
# headless, on a fresh copy of the card in the build folder): the run script loads build A from oos-image; rcS runs,
# oos-oneshot ends the start count, /oos is mounted from the file system the card image brings, nothing formatted;
# oos-ui answers on its web page and to `*IDN?`. The time from the start of the script (QEMU included) to oos-ui's
# listeners is printed. The third-party programs start (wpa_supplicant, wpa_cli, nft, dbus-daemon); nft checks and
# loads oos-firewall's ruleset, bluetoothd gets on the system bus as oos-bt starts it, e2fsck checks /oos read-only.
# Then OOS's own updater installs the signed package of build B (`update`: the same configuration with a later build
# id) the default way for the MHO900's family: directly (OOS starts an install by kexec only on a board whose
# `oos-board` has `kexec-quiesce`, which the MHO900's has not), B to oos-image and A kept in oos-rollback (by SHA-256)
# while A runs on. The guest's reboot ends QEMU; the script starts it again from the card, now B, whose first start is
# its trial, which it confirms. A power-off ends the script.
{
  hostPkgs,
  lib,
  system,
  update,
  vm,
}:
let
  build = system.config.system.build;
  n = system.config.oos.name;
  idA = system.config.oos.buildId;
  idB = update.config.oos.buildId;
  shortB = update.config.oos.buildDate;
  line = id: "^${lib.escapeRegex id}$";

  sh = cmd: [
    { send = "${cmd}\n"; }
  ];

  command = [
    vm
    "--headless"
    "--state-dir"
    "state"
    "--"
    # the update package as a raw disk (vda)
    "-drive"
    "if=none,file=update.raw,format=raw,id=upd,readonly=on"
    "-device"
    "virtio-blk-pci,drive=upd"
  ];

  script = hostPkgs.writeText "vm-x86.json" (
    builtins.toJSON {
      inherit command;
      timeout = 600;
      # the guest's power-off ends the run script
      exits = true;
      steps = [
        { expect = "vm-x86: starting oos-image: oos-qemu-x86"; }
        { expect = "Hypervisor detected: KVM"; }
        { expect = "oos: development initramfs"; }
        { expect = "oos-oneshot: start count reset"; }
      ]
      # each marker the guest prints is typed with '' in it: the echo of the typed line never matches it.
      # oos-ui's listeners, by its own log line; the guest's uptime then (since its kernel started)
      ++ sh "echo; i=0; until grep -q 'web remote on port 8080' /tmp/oos-ui.log 2>/dev/null; do i=$((i+1)); [ $i -lt 600 ] || break; sleep 0.1; done; grep -q 'web remote on port' /tmp/oos-ui.log && echo UI-''LISTENING uptime $(cut -d' ' -f1 /proc/uptime) s || tail -20 /tmp/oos-ui.log"
      ++ [ { expect = "^UI-LISTENING uptime"; } ]
      ++ sh "grep ' /oos ' /proc/mounts && echo OOSDATA-''MOUNTED"
      ++ [ { expect = "^OOSDATA-MOUNTED"; } ]
      # the file system on /oos is the image's (its UUID, at +1024+104), and nothing was formatted
      ++ sh "cat /tmp/oos-data.log; grep -q 'formatting the' /tmp/oos-data.log || echo OOSDATA-''NOT-FORMATTED; echo UU''ID=$(dd if=/dev/mmcblk0p6 bs=1 skip=1128 count=16 2>/dev/null | od -An -tx1 | tr -d ' \\n')"
      ++ [
        # oos-mount-data's `e2fsck -p` before the mount
        { expect = ": clean, [0-9]+/[0-9]+ files"; }
        { expect = "oos-mount-data: /dev/mmcblk0p6 on /oos"; }
        { expect = "^OOSDATA-NOT-FORMATTED"; }
        { expect = "^UUID=6f6f732d6d686f3930306f6f73646174"; }
      ]
      ++ sh "wget -q -O - http://127.0.0.1:8080/ | head -c 200 | tr -d '\\n'; echo; echo WEB-''DONE"
      ++ [
        { expect = "(?i)<(!doctype|html)"; }
        { expect = "WEB-DONE"; }
      ]
      ++ sh "echo '*IDN?' | nc -w 3 127.0.0.1 5555; echo SCPI-''DONE"
      ++ [
        { expect = "^OOS,MHO[0-9]+,"; }
        { expect = "SCPI-DONE"; }
      ]
      # the slim third-party programs (nix/pkgs/userland, as OOS builds them) start; nft checks and loads the ruleset
      # oos-firewall makes (IPv4, IPv6 and the interval set onlink6: mini-gmp), the kernel takes it; then the image's
      # own ruleset again (its watcher keeps the sets of that table)
      ++ sh "wpa_supplicant -v | head -1; wpa_cli -v | head -1; nft -v && dbus-daemon --version | head -1 && echo TOOLS-''RUN"
      ++ [
        { expect = "^wpa_supplicant v"; }
        { expect = "^wpa_cli v"; }
        { expect = "^nftables v"; }
        { expect = "^D-Bus Message Bus Daemon"; }
        { expect = "^TOOLS-RUN"; }
      ]
      ++ sh "echo 'net.allow = 192.0.2.0/24 2001:db8::/32 onlink6' > /tmp/fw.conf; echo '2001:db8:5:7::/64 dev eth0 metric 256' > /tmp/fw.routes; OOS_CONF_FILES=/tmp/fw.conf OOS_ROUTES6=/tmp/fw.routes oos-firewall --print > /tmp/fw.nft; grep -q 'elements = { 2001:db8:5:7::/64 }' /tmp/fw.nft && nft -c -f /tmp/fw.nft && nft -f /tmp/fw.nft && nft get element inet oos_fw onlink6 '{ 2001:db8:5:7::1 }' >/dev/null && oos-firewall 2>/dev/null && echo FIREWALL-''RULESET-OK"
      ++ [ { expect = "^FIREWALL-RULESET-OK"; } ]
      # the system bus as oos-bt starts it, and bluetoothd (libdbus-1 of the same build) gets on it: it enters its main
      # loop only after connect_dbus() took the name org.bluez on that bus and the kernel's management interface answered
      # (it exits otherwise), and still runs then
      ++ sh "modprobe bluetooth; mkdir -p /run/dbus; [ -s /etc/machine-id ] || tr -d '-' < /proc/sys/kernel/random/uuid > /etc/machine-id; dbus-daemon --config-file=/etc/oos-bt/dbus.conf --fork && [ -S /run/dbus/system_bus_socket ] && echo DBUS-''RUNS; (bluetoothd -n -d > /tmp/bt.log 2>&1 &); i=0; until grep -q 'Entering main loop' /tmp/bt.log || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done; sleep 0.5; grep -q 'Entering main loop' /tmp/bt.log && pidof bluetoothd > /dev/null && echo BLUETOOTHD-''ON-BUS || cat /tmp/bt.log; killall bluetoothd 2>/dev/null; kill $(cat /run/dbus/pid); rm -f /run/dbus/system_bus_socket /run/dbus/pid"
      ++ [
        { expect = "^DBUS-RUNS"; }
        { expect = "^BLUETOOTHD-ON-BUS"; }
      ]
      # e2fsck as oos-mount-data runs it, and a full read-only check of /oos's file system (mounted read-only for it)
      ++ sh "e2fsck -V; sync; mount -o remount,ro /oos && { e2fsck -fn /dev/mmcblk0p6; echo E2FSCK-''RC=$?; mount -o remount,rw /oos; sleep 1; }"
      ++ [
        { expect = "^e2fsck 1\\.[0-9]+"; }
        { expect = "^E2FSCK-RC=0"; }
      ]
      ++ sh "cat /etc/oos-build"
      ++ [ { expect = line idA; } ]
      ++ sh "head -c @PKG_SIZE@ /dev/vda > /tmp/u.oosupd; oos-update verify /tmp/u.oosupd && echo VERIFY-''OK"
      ++ [ { expect = "^VERIFY-OK"; } ]
      # B: installed directly, A runs on until the power-on
      ++ sh "oos-update install /tmp/u.oosupd --execute; echo INSTALL-''RC=$?"
      ++ [
        { expect = "the running image has no safe kexec teardown: installing directly"; }
        { expect = "^INSTALL-RC=0"; }
      ]
      ++ sh "echo; cat /etc/oos-build"
      ++ [ { expect = line idA; } ]
      # oos-image holds B, oos-rollback A, each the whole image (lengths and SHA-256 from the host)
      ++ sh "img() { dd if=/dev/mmcblk0 bs=1M skip=$1 count=64 2>/dev/null | head -c $2 | sha256sum | cut -c1-64; }; [ $(img 92 @LEN_B@) = @SHA_B@ ] && echo IMAGE-''IS-B; [ $(img 188 @LEN_A@) = @SHA_A@ ] && echo ROLLBACK-''IS-A"
      ++ [
        { expect = "^IMAGE-IS-B"; }
        { expect = "^ROLLBACK-IS-A"; }
      ]
      ++ sh "oos-update status --quick; sync; reboot"
      # the power-on: the run script starts B from oos-image, its trial start, and B confirms itself
      ++ [
        { expect = "vm-x86: the guest restarts"; }
        { expect = "vm-x86: starting oos-image: oos-qemu-x86"; }
        { expect = "oos-oneshot: start count reset"; }
        { expect = "oos-update: build ${shortB} on trial \\(start 1\\)"; }
        { expect = "oos-update: build ${shortB} confirmed \\(trial passed\\)"; }
      ]
      ++ sh "echo; cat /etc/oos-build"
      ++ [
        { expect = line idB; }
        { reject = "Kernel panic"; }
      ]
      ++ sh "sync; poweroff";
    }
  );
in
hostPkgs.runCommand "test-vm-x86"
  {
    nativeBuildInputs = [ hostPkgs.python3 ];
    requiredSystemFeatures = [ "kvm" ];
  }
  ''
    set -euo pipefail
    cp ${update.config.system.build.updatePackage}/${n}.oosupd update.raw
    chmod u+w update.raw
    size=$(stat -c %s update.raw)
    truncate -s $(( (size + 511) / 512 * 512 )) update.raw
    img_a=${build.bootImage}/${n}.img
    img_b=${update.config.system.build.bootImage}/${n}.img
    cmp -s $img_a $img_b && { echo "builds A and B have the same image"; exit 1; }
    sed -e "s|@PKG_SIZE@|$size|" \
      -e "s|@LEN_A@|$(stat -c %s $img_a)|" -e "s|@SHA_A@|$(sha256sum < $img_a | cut -c1-64)|" \
      -e "s|@LEN_B@|$(stat -c %s $img_b)|" -e "s|@SHA_B@|$(sha256sum < $img_b | cut -c1-64)|" ${script} > script.json
    mkdir -p $out
    # a state folder with a `boot` folder of its own (as an OOS checkout has): the run script leaves it alone
    mkdir -p state/boot
    echo keep > state/boot/keep
    python3 ${./qemu-driver.py} script.json $out/console.log | tee $out/driver.log
    [ "$(cat state/boot/keep)" = keep ] || { echo "the run script touched state/boot"; exit 1; }
    [ -z "$(find "$TMPDIR" -maxdepth 1 -name 'oos-vm-x86.*')" ] || { echo "the run script left its temporary folder"; exit 1; }
    grep -q 'all steps passed (QEMU ended, status 0)' $out/driver.log
    {
      echo "vm-x86 test passed"
      grep -m1 'ok (.*): \^UI-LISTENING' $out/driver.log | sed 's/^qemu-driver: ok (\(.*\)):.*/oos-ui listening \1 after the start of the run script/'
      grep -a -m1 '^UI-LISTENING' $out/console.log
    } | tee $out/result
  ''
