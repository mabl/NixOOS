# USB sticks in the whole OOS system in QEMU with KVM (in place of OOS's tools/usb-sim.sh): the `vm-x86` app,
# headless, on a fresh card; sticks plugged into and pulled from QEMU's xHCI controller in its monitor (the serial
# console's Ctrl-A c), as a user plugs them into the front port. Three sticks as usb-sim has them: FAT32 with a
# partition table, exFAT without one, an empty one.
#
#   FAT32 plugged: oos-usb mounts it at /mnt/usb; oos-ui sees it and saves the waveform (CSV) and a screenshot (PNG)
#     from its Storage menu (control FIFO) to /mnt/usb/OOS
#   exFAT and the empty one plugged beside it: FAT32 stays mounted; FAT32 pulled while mounted: oos-usb takes exFAT,
#     a file is written to it; exFAT pulled: unmounted, nothing to mount on the empty one, reported once
#   after the run, on the computer: the files oos-ui saved are on the FAT32 image (mtools)
{
  hostPkgs,
  vm,
}:
let
  sh = cmd: [
    { send = "${cmd}\n"; }
  ];
  ctrlA = builtins.fromJSON ''"\u0001"'';
  # commands in QEMU's monitor, then its list of USB devices; `back` to the serial console
  monitor =
    cmds:
    [
      { send = "${ctrlA}c"; }
      { expect = "\\(qemu\\)"; }
    ]
    ++ map (c: { send = "${c}\n"; }) cmds
    ++ [ { send = "info usb\n"; } ];
  back = [
    { send = "${ctrlA}c"; }
    { send = "\n"; }
  ];
  plug = id: file: [
    "drive_add 0 if=none,id=${id},file=${file},format=raw"
    "device_add usb-storage,bus=usb.0,drive=${id},id=${id}"
  ];
  waitMount = "i=0; until grep -q ' /mnt/usb ' /proc/mounts || [ $i -ge 30 ]; do sleep 1; i=$((i+1)); done";
  waitUnmount = "i=0; while grep -q ' /mnt/usb ' /proc/mounts && [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done";
  ctl = cmd: "echo '${cmd}' > /tmp/oos-ui.ctl";

  script = hostPkgs.writeText "vm-x86-usb.json" (
    builtins.toJSON {
      command = [
        vm
        "--headless"
        "--state-dir"
        "state"
      ];
      timeout = 600;
      exits = true;
      steps = [
        { expect = "vm-x86: starting oos-image: oos-qemu-x86"; }
        { expect = "oos-oneshot: start count reset"; }
      ]
      ++ sh "echo; i=0; until grep -q 'web remote on port 8080' /tmp/oos-ui.log 2>/dev/null; do i=$((i+1)); [ $i -lt 600 ] || break; sleep 0.1; done; grep -q 'web remote on port' /tmp/oos-ui.log && echo UI-''LISTENING || tail -20 /tmp/oos-ui.log"
      ++ [ { expect = "^UI-LISTENING"; } ]
      ++ sh "ps | grep -q '[o]os-usb' && echo OOS-''USB-RUNS"
      ++ [ { expect = "^OOS-USB-RUNS"; } ]

      # FAT32 with a partition table
      ++ monitor (plug "fat" "fat.img")
      ++ [ { expect = "Product QEMU USB MSD, ID: fat"; } ]
      ++ back
      ++ sh "${waitMount}; grep ' /mnt/usb ' /proc/mounts | sed 's/^/MOUNT=/'"
      ++ [ { expect = "^MOUNT=/dev/sd[a-z]1 /mnt/usb vfat "; } ]
      # oos-ui saves to the stick: its Storage menu by the control FIFO (the screenshot last: it closes the menu)
      ++ sh "${ctl "menu Storage"}; ${ctl "do Save waveform (CSV)"}; ${ctl "do Save screenshot (PNG)"}; i=0; until [ -s /mnt/usb/OOS/shot-001.png ] && [ -s /mnt/usb/OOS/wave-001.csv ] || [ $i -ge 30 ]; do sleep 1; i=$((i+1)); done; ls /mnt/usb/OOS | tr '\\n' ' ' | sed 's/^/SAVED=/'; echo"
      ++ [ { expect = "^SAVED=.*shot-001\\.png wave-001\\.csv"; } ]
      ++ sh "${ctl "close"}; head -c 8 /mnt/usb/OOS/shot-001.png | od -An -c | tr -d ' ' | sed 's/^/PNG=/'"
      ++ [ { expect = "^PNG=211PNG"; } ]

      # exFAT without a partition table and the empty stick plugged beside it; FAT32 pulled while mounted: oos-usb
      # takes the next stick, exFAT
      ++ monitor (plug "exfat" "exfat.img" ++ plug "empty" "empty.img")
      ++ [
        { expect = "ID: exfat"; }
        { expect = "ID: empty"; }
      ]
      ++ back
      ++ sh "sleep 3; grep -q ' /mnt/usb vfat ' /proc/mounts && echo FAT-''STILL-MOUNTED"
      ++ [ { expect = "^FAT-STILL-MOUNTED"; } ]
      ++ monitor [ "device_del fat" ]
      ++ back
      ++ sh "i=0; until grep -q ' /mnt/usb exfat ' /proc/mounts || [ $i -ge 30 ]; do sleep 1; i=$((i+1)); done; grep -q 'pulled' /tmp/oos-usb.log && grep ' /mnt/usb ' /proc/mounts | sed 's/^/MOUNT=/'"
      ++ [ { expect = "^MOUNT=/dev/sd[a-z] /mnt/usb exfat "; } ]
      ++ sh "echo world > /mnt/usb/second.txt && sync && [ $(cat /mnt/usb/second.txt) = world ] && echo EXFAT-''WRITTEN"
      ++ [ { expect = "^EXFAT-WRITTEN"; } ]
      # exFAT pulled: the empty stick is left, nothing to mount on it, reported once
      ++ monitor [ "device_del exfat" ]
      ++ back
      ++ sh "${waitUnmount}; sleep 5; ! grep -q ' /mnt/usb ' /proc/mounts && echo EXFAT-''PULLED; echo NOTHING-''COUNT=$(grep -c 'nothing to mount' /tmp/oos-usb.log); cat /tmp/oos-usb.log"
      ++ [
        { expect = "^EXFAT-PULLED"; }
        { expect = "^NOTHING-COUNT=1$"; }
        { reject = "Kernel panic"; }
      ]
      ++ sh "sync; poweroff";
    }
  );
in
hostPkgs.runCommand "test-vm-x86-usb"
  {
    nativeBuildInputs = [
      hostPkgs.python3
      hostPkgs.util-linux
      hostPkgs.dosfstools
      hostPkgs.exfatprogs
      hostPkgs.mtools
    ];
    requiredSystemFeatures = [ "kvm" ];
  }
  ''
    set -euo pipefail
    # the sticks as usb-sim makes them (the run script's folder: QEMU's drive_add opens them from there)
    truncate -s 64M fat.img
    echo "2048,,c" | sfdisk -q fat.img
    mkfs.vfat -F 32 --offset=2048 fat.img > /dev/null
    truncate -s 64M exfat.img
    mkfs.exfat -q exfat.img > /dev/null
    truncate -s 16M empty.img
    mkdir -p $out
    python3 ${./qemu-driver.py} ${script} $out/console.log | tee $out/driver.log
    grep -q 'all steps passed (QEMU ended, status 0)' $out/driver.log
    # what oos-ui saved is on the stick
    export MTOOLS_SKIP_CHECK=1
    mdir -b -i fat.img@@1M ::OOS | tee $out/fat-oos.txt
    grep -q 'shot-001.png$' $out/fat-oos.txt && grep -q 'wave-001.csv$' $out/fat-oos.txt
    mcopy -i fat.img@@1M ::OOS/wave-001.csv ::OOS/shot-001.png $out/
    head -n 3 $out/wave-001.csv
    grep -q '^Time (s),CH1 (V)' $out/wave-001.csv
    [ "$(head -c 4 $out/shot-001.png | tail -c 3)" = PNG ]
  ''
