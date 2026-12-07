# nix/scripts/ram-boot.sh against a mock adb, a mock xrock and a fake sysfs (SYSFS_USB), with the shell options of
# the app (set -euo pipefail): the reset step, whose adb dies at once, does not end the run; the scope is followed by
# its USB port and the mask ROM device must be the only Rockchip device, at that port; the model is checked before any
# register is touched; a failed 0x471 transfer stops before 0x472; --already-in-maskrom skips the entry; the listener
# for U-Boot's console over Ethernet (nix/scripts/ram-boot-listen.py, UDP 6666 in the sandbox's own network) prints
# what the mock xrock sends it as U-Boot's lines, with time stamps, and is left out with --no-netconsole, for a build
# whose .config has no netconsole, and when the port is taken the run stops before the scope.
# --boot IMAGE against a fake of the RAM-only U-Boot's prompt mode on the network console
# (nix/tests/ram-boot-fake-uboot.py, started by the mock xrock): the tool's TFTP server (nix/scripts/ram-boot-tftp.py,
# port 6969 in the sandbox) is exercised end to end by tftpy's client in the fake, the typed lines are the three of
# the design, the fetched file is the image byte for byte, the image's kind (raw device tree, RSCE container) is told
# before the confirmation, only the fixed wire name reaches U-Boot (a local name with spaces and punctuation works),
# a stray talker on the link and a prompt split over datagrams do not confuse the driver, the hand-over names the
# milestone seen ('Starting kernel ...' or the script's request only), a ping answered after it is reported as
# reachability only and OOS is named only when OOS's web page (title 'OOS remote' on port 8080) answers, and the failures are named: a wrong image path,
# no boot image, a file larger than U-Boot's 64 MiB buffer (refused before the scope is touched), the TFTP port taken,
# U-Boot refusing the image, booti returning (at once, or after printing past the silence window), no ready line in
# time, no DHCP lease, --no-netconsole, a build without the prompt.
# --ums against the same fake, which answers `ums 0 mmc 1` with U-Boot's UMS line and puts a fake gadget (2207:0010
# with a block device sdz of U-Boot's size under the scope's port, as sysfs lays it out) onto the fake bus until a
# ctrl-c byte: the ums variant uploaded, the warnings (this computer can write, the automounter, root) said before the
# confirmation, the card's size from the UMS line, the disk taken only with the gadget's identity and U-Boot's size at
# the scope's port (a stick on another port ignored; another identity or size at the port refused with no write
# command, the export ended), named with the flash-card commands alone (dd said to bypass the guards), the session
# timed (--ums-seconds) or ended by Enter, and that end deferred while a fake mount table (PROC_MOUNTS), block sysfs
# (SYS_BLOCK_ROOT: holders) or process table (PROC_ROOT: open files, an unreadable one) holds the disk, each freed in
# turn, no ctrl-c typed before; the typed bytes exactly the command, a ctrl-c and reset, the gadget gone and stock
# back; the failures: the command refused, the UMS line without a disk on this computer, the export ending on the
# scope's side, the arguments. No scope.
{ hostPkgs }:
let
  # the fake sysfs: PORT VID PID
  mkdev = ''
    mkdev() {
      mkdir -p "$SYSFS_USB/$1"
      echo "$2" > "$SYSFS_USB/$1/idVendor"
      echo "$3" > "$SYSFS_USB/$1/idProduct"
      echo 1 > "$SYSFS_USB/$1/busnum"
      echo "''${1#*-}" > "$SYSFS_USB/$1/devpath"
    }
  '';
  # the scope under stock Android, then the reset: the connection dies, the port shows the mask ROM (MODE says how),
  # ADB is down for two connects after the Rigol device is back
  adb = hostPkgs.writeShellScript "adb" ''
    ${mkdev}
    echo "$*" >> "$MOCK/adb.log"
    case "$*" in
      "connect "*)
        if [ -e "$MOCK/down" ]; then
          n=$(cat "$MOCK/down")
          if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$MOCK/down"; echo "cannot connect to $2"; exit 1; fi
          rm "$MOCK/down"
        fi
        echo "connected to $2" ;;
      *"getprop ro.product.model"*) cat "$MOCK/model" ;;
      *"io -4 -w 0xff320300 0xef08a53c"*) touch "$MOCK/written" ;;
      *"io -4 0xff320300"*) if [ -e "$MOCK/written" ]; then echo "ff320300: ef08a53c"; else echo "ff320300: c3524200"; fi ;;
      *"io -4 0xff320304"*) echo "ff320304: 00000042" ;;
      *"io -4 0xff320308"*) echo "ff320308: 32c1f2c1" ;;
      *"io -4 0xff32030c"*) echo "ff32030c: 00000000" ;;
      *"echo s > /proc/sysrq-trigger"*) ;;
      *"echo u > /proc/sysrq-trigger"*) ;;
      *"echo b > /proc/sysrq-trigger"*)
        rm -rf "$SYSFS_USB/1-3"
        case "$(cat "$MOCK/mode")" in
          normal) mkdev 1-3 2207 330c ;;
          stray) mkdev 1-3 2207 330c; mkdev 1-4 2207 110c ;;
          other-port) mkdev 1-5 2207 330c ;;
        esac
        echo 2 > "$MOCK/down"
        exit 1 ;;
      *) echo "mock adb: unexpected: $*" >&2; exit 3 ;;
    esac
  '';
  # what U-Boot's netconsole would send: its banner in two datagrams, a line without a newline
  netconsoleSend = hostPkgs.writeText "netconsole-send.py" ''
    import socket
    import time

    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    for piece in [b"U-Boot 2026.10 (mock)\r\nDRAM:  4 GiB", b" (effective 3.9 GiB)\r\n", b"=> "]:
        s.sendto(piece, ("127.0.0.1", 6666))
        time.sleep(0.1)
  '';
  # the fake of the prompt mode (--boot), with tftpy's client for the real fetch from the tool's TFTP server
  pythonTftpy = hostPkgs.python3.withPackages (p: [ p.tftpy ]);
  # the transfers: logged; --dram makes the port empty, sends the netconsole pieces to the listener over the sandbox's
  # loopback (the only network there) and, 3 s later, the Rigol device is back; in boot mode ($MOCK/boot) the fake
  # U-Boot of the prompt mode joins the conversation instead, and once it is gone (booti, or given up) a USB device
  # that is not the Rigol one appears at the port, as OOS's gadget might
  xrock = hostPkgs.writeShellScript "xrock" ''
    ${mkdev}
    echo "$*" >> "$MOCK/xrock.log"
    if [ -e "$MOCK/xrock-fail" ]; then
      echo "ERROR: Maskrom upload 0x471 failed after 0 of 4096 bytes: Pipe error"
      exit 255
    fi
    case "$*" in
      *--dram*)
        rm -rf "$SYSFS_USB/1-3"
        # the background job's process group is noted, so that the next scenario can end a job that outlives this one
        # (a fake U-Boot left at its prompt waits a minute for input)
        if [ -e "$MOCK/boot" ] || [ -e "$MOCK/ums" ]; then
          export -f mkdev
          ${hostPkgs.util-linux}/bin/setsid bash -c '
            sleep 1
            '"${pythonTftpy}"'/bin/python3 '"${./ram-boot-fake-uboot.py}"' > "$MOCK/uboot.log" 2>&1 || true
            sleep 1
            # after the fake U-Boot: OOS'"'"'s gadget after a boot; after a ums session'"'"'s reset, stock from the card
            if [ -e "$MOCK/ums" ]; then mkdev 1-3 1ab1 0452; else mkdev 1-3 1d6b 0104; fi
          ' > /dev/null 2>&1 &
        else
          export -f mkdev
          ${hostPkgs.util-linux}/bin/setsid bash -c '
            sleep 1
            '"${hostPkgs.python3Minimal}"'/bin/python3 '"${netconsoleSend}"'
            sleep 2
            mkdev 1-3 1ab1 0452
          ' > /dev/null 2>&1 &
        fi
        echo $! > "$MOCK/background.pgid"
        disown ;;
    esac
  '';
  # a ping that answers for one name only (the tool's pings after the hand-over; the sandbox has no network)
  ping = hostPkgs.writeShellScript "ping" ''
    echo "$*" >> "$MOCK/ping.log"
    case "$*" in
      *" 127.0.0.1") echo "1 packets transmitted, 1 received" ;;
      *" scope.local") [ -e "$MOCK/ping-host-answers" ] && echo "1 packets transmitted, 1 received" || { echo "1 packets transmitted, 0 received"; exit 1; } ;;
      *) echo "1 packets transmitted, 0 received"; exit 1 ;;
    esac
  '';
  # a web client for the tool's question after the hand-over: OOS's web page at scope.local when $MOCK/web-oos is
  # there, a page of another system when $MOCK/web-other is, nothing listening otherwise (curl's exit 7)
  curl = hostPkgs.writeShellScript "curl" ''
    echo "$*" >> "$MOCK/curl.log"
    case "$*" in
      *"http://scope.local:8080/"*)
        if [ -e "$MOCK/web-oos" ]; then
          echo '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>OOS remote</title></head></html>'
          exit 0
        elif [ -e "$MOCK/web-other" ]; then
          echo '<html><head><title>Web Control</title></head></html>'
          exit 0
        fi ;;
    esac
    exit 7
  '';
  # OOS boot images for --boot, made here (the header fields the tool and U-Boot's oos_header read; the sections are
  # random bytes): raw device tree (the full card's kind), RSCE container (the side-install's kind), garbage in second
  mkImage = hostPkgs.writeText "mk-image.py" ''
    import os
    import struct
    import sys

    kind, out = sys.argv[1], sys.argv[2]
    page = 2048
    kernel = os.urandom(0x2c0000)
    ramdisk = os.urandom(0x10000)
    dtb = b"\xd0\x0d\xfe\xed" + os.urandom(0x3fc)
    if kind == "rsce":
        hdr = bytearray(512)
        hdr[0:4] = b"RSCE"
        hdr[8:12] = bytes((1, 1, 1, 0))
        struct.pack_into("<I", hdr, 12, 1)
        row = bytearray(512)
        row[0:4] = b"ENTR"
        row[4:17] = b"rk-kernel.dtb"
        struct.pack_into("<II", row, 260, 2, len(dtb))
        second = bytes(hdr) + bytes(row) + dtb
    elif kind == "garbage":
        second = b"XXXX" + os.urandom(0x3fc)
    else:
        second = dtb

    def pad(b):
        return b + bytes(-len(b) % page)

    head = bytearray(page)
    head[0:8] = b"ANDROID!"
    struct.pack_into("<IIIIIIIII", head, 8, len(kernel), 0x02000000, len(ramdisk), 0x12180000, len(second), 0x12000000, 0, page, 0)
    open(out, "wb").write(bytes(head) + pad(kernel) + pad(ramdisk) + pad(second))
  '';
  # a listener that is not ready in time: it notes its pid and reports readiness only after 8 s
  slowListener = hostPkgs.writeShellScript "slow-listener" ''
    echo $$ > "$MOCK/slow.pid"
    shift
    [ "$1" = --ready ] || exit 3
    sleep 8
    touch "$2"
    sleep 60
  '';
  # the app's shell options, the mocks first in PATH, fake U-Boot builds, the real listener (or MOCK_LISTENER) and
  # TFTP server
  run = hostPkgs.writeShellScript "ram-boot-under-test" ''
    set -euo pipefail
    export PATH="$MOCKBIN:${hostPkgs.python3Minimal}/bin:$PATH"
    UBOOT=$FAKE_UBOOT
    UBOOT_PROMPT=$FAKE_UBOOT_PROMPT
    UBOOT_UMS=$FAKE_UBOOT_UMS
    LISTENER=''${MOCK_LISTENER:-${../scripts/ram-boot-listen.py}}
    TFTPD=${../scripts/ram-boot-tftp.py}
    ${builtins.readFile ../scripts/ram-boot.sh}
    main "$@"
  '';
in
hostPkgs.runCommand "check-ram-boot-mock" { nativeBuildInputs = [ hostPkgs.python3Minimal ]; } ''
    set -euo pipefail
    export MOCKBIN=$PWD/bin MOCK=$PWD/mock SYSFS_USB=$PWD/usb FAKE_UBOOT=$PWD/uboot FAKE_UBOOT_PROMPT=$PWD/uboot-prompt
    export FAKE_UBOOT_UMS=$PWD/uboot-ums
    mkdir -p $MOCKBIN $FAKE_UBOOT $FAKE_UBOOT_PROMPT $FAKE_UBOOT_UMS $PWD/uboot-nonet
    ln -s ${adb} $MOCKBIN/adb
    ln -s ${xrock} $MOCKBIN/xrock
    ln -s ${ping} $MOCKBIN/ping
    ln -s ${curl} $MOCKBIN/curl
    head -c 4096 /dev/zero > $FAKE_UBOOT/u-boot-rockchip-usb471.bin
    head -c 8192 /dev/zero > $FAKE_UBOOT/u-boot-rockchip-usb472.bin
    printf 'CONFIG_NETCONSOLE=y\nCONFIG_BOOTDELAY=-2\n' > $FAKE_UBOOT/.config
    # the prompt mode, for --boot
    cp $FAKE_UBOOT/*.bin $FAKE_UBOOT_PROMPT/
    head -c 8192 /dev/urandom > $FAKE_UBOOT_PROMPT/u-boot-rockchip-usb472.bin
    printf 'CONFIG_NETCONSOLE=y\nCONFIG_BOOTDELAY=-1\n' > $FAKE_UBOOT_PROMPT/.config
    # the ums mode, for --ums
    cp $FAKE_UBOOT/*.bin $FAKE_UBOOT_UMS/
    head -c 12288 /dev/urandom > $FAKE_UBOOT_UMS/u-boot-rockchip-usb472.bin
    printf 'CONFIG_NETCONSOLE=y\nCONFIG_BOOTDELAY=-1\nCONFIG_CMD_USB_MASS_STORAGE=y\n' > $FAKE_UBOOT_UMS/.config
    # a build without the network console
    cp $FAKE_UBOOT/*.bin $PWD/uboot-nonet/
    echo "# CONFIG_NETCONSOLE is not set" > $PWD/uboot-nonet/.config
    # the images for --boot
    python3 ${mkImage} raw mho98-card.img
    python3 ${mkImage} rsce mho98-side-install.img
    python3 ${mkImage} garbage garbage.img
    ${mkdev}
    # a fresh scope on the fake bus and a fresh mock state; $1: the adb mode
    reset() {
      # the previous scenario's background job (the mock xrock's), if it is still about, before its fake bus goes
      if [ -e "$MOCK/background.pgid" ]; then
        pg=$(cat "$MOCK/background.pgid")
        kill -- -"$pg" 2> /dev/null || true
        for _ in $(seq 50); do kill -0 -- -"$pg" 2> /dev/null || break; sleep 0.1; done
      fi
      rm -rf "$MOCK" "$SYSFS_USB"
      mkdir -p "$MOCK" "$SYSFS_USB"
      echo "''${1:-normal}" > "$MOCK/mode"
      echo rk3399_rigol > "$MOCK/model"
      mkdev 1-3 1ab1 0452
      # an interface directory, as sysfs has them, and an unrelated device
      mkdir -p "$SYSFS_USB/1-3:1.0"
      mkdev 1-1 046d c52b
    }
    # runs the tool, keeps its output and exit code
    tool() {
      rc=0
      ${run} "$@" > out.txt 2>&1 || rc=$?
      cat out.txt
    }
    expect() { grep -q -- "$1" out.txt || { echo "expected '$1' in the output"; exit 1; }; }
    # $1 must not be in file $2 (default: the output); a negated grep on its own would not trip errexit
    absent() { if grep -q -- "$1" "''${2:-out.txt}"; then echo "unexpected '$1' in ''${2:-out.txt}"; exit 1; fi; }

    echo "=== a complete run: entry, both transfers, stock back, registers read"
    reset normal
    tool --yes --watch 30 scope.local
    [ "$rc" = 0 ] || { echo "exit $rc"; exit 1; }
    expect "the Rigol device 1ab1:0452 is at bus 1 port 3 (sysfs 1-3)"
    expect "OS_REG0 c3524200"
    expect "resetting through sysrq s, u, b"
    expect "mask ROM at bus 1 port 3 (sysfs 1-3)"
    expect "0x471 transferred (4096 bytes)"
    expect "0x472 transferred (8192 bytes)"
    expect "(sysfs 1-3): (nothing at the port)"
    expect "Rigol device 1ab1:0452, ADB up"
    expect "OS_REG1 (0xff320304) = 0x00000042"
    # the console over Ethernet: announced before the confirmation, the listener up before the entry, the datagrams
    # joined into lines with time stamps (a carriage return dropped), the prompt without a newline printed too, the
    # source once
    expect "console output is expected on UDP port 6666"
    grep -qE "^[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3} netconsole: listening on UDP port 6666" out.txt
    [ "$(grep -n 'netconsole: listening' out.txt | cut -d: -f1)" -lt "$(grep -n 'resetting through sysrq' out.txt | cut -d: -f1)" ]
    grep -qE "^[0-9:.]{12} netconsole: first datagram from 127\.0\.0\.1:[0-9]+$" out.txt
    grep -qE "^[0-9:.]{12} netconsole: U-Boot 2026\.10 \(mock\)$" out.txt
    grep -qE "^[0-9:.]{12} netconsole: DRAM:  4 GiB \(effective 3\.9 GiB\)$" out.txt
    grep -qE "^[0-9:.]{12} netconsole: => $" out.txt
    [ "$(grep -c "netconsole: first datagram" out.txt)" = 1 ]
    absent "another source"
    # the listener is gone with the run: the port can be bound again
    python3 -c 'import socket; socket.socket(socket.AF_INET, socket.SOCK_DGRAM).bind(("0.0.0.0", 6666))' \
      || { echo "the listener is still running"; exit 1; }
    [ "$(grep -c 'echo b > /proc/sysrq-trigger' $MOCK/adb.log)" = 1 ]
    grep -q "getprop ro.product.model" $MOCK/adb.log
    # the model was checked before the first register access
    [ "$(grep -n 'getprop' $MOCK/adb.log | cut -d: -f1)" -lt "$(grep -n 'io -4' $MOCK/adb.log | head -1 | cut -d: -f1)" ]
    grep -q "io -4 -w 0xff320300 0xef08a53c" $MOCK/adb.log
    [ "$(cat $MOCK/xrock.log)" = "extra maskrom --rc4 on --sram $FAKE_UBOOT/u-boot-rockchip-usb471.bin --delay 10
  extra maskrom --rc4 on --dram $FAKE_UBOOT/u-boot-rockchip-usb472.bin --delay 10" ]
    # adb died at the reset (exit 1) and was refused twice afterwards: the run went on regardless
    [ "$(grep -c '^connect ' $MOCK/adb.log)" -ge 3 ]

    echo "=== --no-netconsole: no listener, nothing of the network in the output"
    reset normal
    tool --yes --no-netconsole --watch 30 scope.local
    [ "$rc" = 0 ]
    expect "No listener for U-Boot's console over Ethernet (--no-netconsole)"
    absent "netconsole:"

    echo "=== a build whose .config has no network console: no listener"
    reset normal
    tool --yes --uboot $PWD/uboot-nonet --watch 30 scope.local
    [ "$rc" = 0 ]
    expect "has no CONFIG_NETCONSOLE=y: this U-Boot has no console over Ethernet"
    absent "netconsole:"

    echo "=== the port taken: the run stops before the scope is touched"
    reset normal
    python3 -c 'import socket, time; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", 6666)); time.sleep(20)' &
    holder=$!
    sleep 0.5
    tool --yes --watch 5 scope.local
    kill $holder
    [ "$rc" = 1 ]
    expect "cannot listen on UDP port 6666"
    expect "no listener on UDP port 6666 within 5 s (in use? --no-netconsole runs without one)"
    absent sysrq $MOCK/adb.log
    [ ! -e $MOCK/xrock.log ]

    echo "=== a listener not ready in time: killed, the run stops before the scope is touched"
    reset normal
    start=$SECONDS
    MOCK_LISTENER=${slowListener} tool --yes --watch 5 scope.local
    [ "$rc" = 1 ]
    [ $((SECONDS - start)) -lt 8 ] || { echo "the tool waited for the slow listener"; exit 1; }
    expect "no listener on UDP port 6666 within 5 s"
    absent sysrq $MOCK/adb.log
    [ ! -e $MOCK/xrock.log ]
    if kill -0 "$(cat $MOCK/slow.pid)" 2> /dev/null; then echo "the slow listener is still running"; exit 1; fi

    echo "=== a failed 0x471 transfer stops before 0x472, with the recovery instruction"
    reset normal
    touch $MOCK/xrock-fail
    tool --yes --watch 5 scope.local
    [ "$rc" = 1 ]
    expect "xrock --sram"
    expect "ERROR: Maskrom upload 0x471 failed"
    expect "Recovery: power-cycle the unit"
    [ "$(grep -c . $MOCK/xrock.log)" = 1 ]
    absent --dram $MOCK/xrock.log

    echo "=== another model is refused before any register access"
    reset normal
    echo rk3399_other > $MOCK/model
    tool --yes scope.local
    [ "$rc" = 1 ]
    expect "is 'rk3399_other', not the scope (rk3399_rigol): refused before touching any register"
    absent "io -4" $MOCK/adb.log
    [ ! -e $MOCK/xrock.log ]
    [ "$(cat $SYSFS_USB/1-3/idProduct)" = 0452 ]

    echo "=== two Rigol devices: refused before ADB"
    reset normal
    mkdev 2-1 1ab1 0452
    tool --yes scope.local
    [ "$rc" = 1 ]
    expect "2 Rigol devices on this computer's USB"
    [ ! -e $MOCK/adb.log ]

    echo "=== a second Rockchip device after the reset: no transfer"
    reset stray
    tool --yes --watch 5 scope.local
    [ "$rc" = 1 ]
    expect "2 Rockchip devices on this computer's USB"
    expect "Recovery:"
    [ ! -e $MOCK/xrock.log ]

    echo "=== the mask ROM at another port: no transfer"
    reset other-port
    tool --yes --watch 5 scope.local
    [ "$rc" = 1 ]
    expect "the mask ROM device is at bus 1 port 5 (sysfs 1-5), the scope was at bus 1 port 3 (sysfs 1-3): not the same port, refused"
    [ ! -e $MOCK/xrock.log ]

    echo "=== --already-in-maskrom: no entry step, the port shown, transfers, registers"
    reset normal
    rm -rf $SYSFS_USB/1-3
    mkdev 1-3 2207 330c
    tool --yes --already-in-maskrom --watch 30 scope.local
    [ "$rc" = 0 ]
    expect "the unit is in mask ROM at bus 1 port 3 (sysfs 1-3): the entry step is skipped"
    absent sysrq $MOCK/adb.log
    absent "io -4 -w" $MOCK/adb.log
    [ "$(grep -c . $MOCK/xrock.log)" = 2 ]
    expect "OS_REG1 (0xff320304) = 0x00000042"

    echo "=== --already-in-maskrom without a mask ROM device"
    reset normal
    tool --yes --already-in-maskrom scope.local
    [ "$rc" = 1 ]
    expect "no mask ROM device (2207:330c) on this computer's USB"

    echo "=== no stock back in time: exit 1 with the recovery instruction"
    reset normal
    tool --yes --watch 2 scope.local
    [ "$rc" = 1 ]
    expect "no ADB after 2 s"
    expect "Recovery: power-cycle the unit"
    # the mock xrock's background job (the Rigol device back 3 s after --dram) outlives this short watch: the next
    # reset ends it before its fake bus is set up

    echo "=== --boot: the prompt variant uploaded, the TFTP server exercised by the fake U-Boot, the typed lines, the hand-over"
    reset normal
    touch $MOCK/boot
    # a local file name that must never reach U-Boot's command line
    cp mho98-card.img "my image (1); echo x.img"
    tool --yes --boot "$PWD/my image (1); echo x.img" --watch 3 scope.local
    [ "$rc" = 0 ] || { echo "exit $rc"; exit 1; }
    # the image's kind and what it suits, before the confirmation; the local path shown, the wire name fixed
    expect "my image (1); echo x.img ($(stat -c %s mho98-card.img) bytes, the image $(stat -c %s mho98-card.img): a raw device tree in second: the full card's image)"
    expect "^'oos.img', checks it as the card's boot script does"
    expect "This image is meant for a card with this build's GPT layout"
    expect "UDP port 6969"
    # the prompt variant's stages, not the printing reset's
    grep -q -- "--dram $FAKE_UBOOT_PROMPT/u-boot-rockchip-usb472.bin" $MOCK/xrock.log || { echo "the prompt variant was not uploaded"; exit 1; }
    # the TFTP server: up before the entry, the one transfer, the file whole
    grep -qE "^[0-9:.]{12} tftp: serving oos.img \($(stat -c %s mho98-card.img) bytes, .*my image.*\) on UDP port 6969, read only, nothing else$" out.txt
    [ "$(grep -n 'tftp: serving' out.txt | cut -d: -f1)" -lt "$(grep -n 'resetting through sysrq' out.txt | cut -d: -f1)" ]
    grep -qE "tftp: 127\.0\.0\.1:[0-9]+: read request for oos.img \(blksize 1468, [0-9]+ blocks, tsize asked\)" out.txt
    grep -qE "tftp: 127\.0\.0\.1:[0-9]+: oos.img sent, $(stat -c %s mho98-card.img) bytes in [0-9]+ blocks" out.txt
    cmp mho98-card.img $MOCK/uboot-fetched || { echo "the fake U-Boot did not fetch the image byte for byte"; exit 1; }
    # the conversation: the ready line, then the three typed lines in order, each echoed by U-Boot; the ready time
    # limit counted from the transfer; the stray talker's prompt and line ignored, the split prompt seen
    expect "netconsole: DHCP client bound to address 127.0.0.1"
    expect "netconsole: U-Boot is ready at 127.0.0.1"
    expect "the stages are transferred: U-Boot's ready line is expected within 180 s"
    [ "$(grep -n 'ready line is expected' out.txt | cut -d: -f1)" -gt "$(grep -n '0x472 transferred' out.txt | cut -d: -f1)" ]
    expect "netconsole: another source from 127.0.0.1"
    [ "$(cat $MOCK/uboot-typed)" = "setenv serverip 127.0.0.1; setenv tftpdstp 6969
  tftpboot \''${oos_buf} oos.img
  run oos_ramboot" ] || { echo "typed:"; cat $MOCK/uboot-typed; exit 1; }
    absent "my image"  $MOCK/uboot-typed
    expect "netconsole: => setenv serverip 127.0.0.1; setenv tftpdstp 6969"
    expect "netconsole: Bytes transferred = $(stat -c %s mho98-card.img)"
    expect "netconsole: U-Boot fetched $(stat -c %s mho98-card.img) bytes"
    expect "netconsole: => run oos_ramboot"
    expect "netconsole: OOS: starting the image of tftp"
    expect "netconsole: U-Boot says 'Starting kernel ...'"
    expect "netconsole: started 127.0.0.1 kernel-started"
    expect "U-Boot handed over: 'Starting kernel ...' was its last line"
    expect "Whether Linux runs is not known from here"
    [ -e $MOCK/uboot-booted ]
    # afterwards: the port watched (a device that is not the Rigol one reported as found), pings of HOST and the lease
    expect "(sysfs 1-3): USB device 1d6b:0104; ping scope.local: no answer; ping 127.0.0.1 (U-Boot's lease): answers"
    grep -q "scope.local" $MOCK/ping.log
    expect "done: no ping answer at scope.local within 3 s"
    expect "Nothing was written by the boot loader"
    # the listener and the TFTP server are gone with the run
    for p in 6666 6969; do
      python3 -c "import socket; socket.socket(socket.AF_INET, socket.SOCK_DGRAM).bind(('0.0.0.0', $p))" \
        || { echo "port $p is still taken"; exit 1; }
    done

    echo "=== --boot with the side-install's image: told as such; the TFTP port chosen"
    reset normal
    touch $MOCK/boot
    tool --yes --boot $PWD/mho98-side-install.img --tftp-port 16969 --watch 1 scope.local
    [ "$rc" = 0 ]
    expect "the device tree in an RSCE container: the side-install's image, for the stock loader"
    expect "This image is meant for the stock card (its blkdevparts name the stock layout; OOS's one-shot handling puts the stock boot selector back)"
    expect "on UDP port 16969, read only"
    expect "typing: setenv serverip 127.0.0.1; setenv tftpdstp 16969"
    cmp mho98-side-install.img $MOCK/uboot-fetched

    echo "=== --boot: the hand-over without a 'Starting kernel' line is said so; HOST answering a ping is reachability only"
    reset normal
    touch $MOCK/boot
    echo no-kernel-line > $MOCK/uboot-mode
    echo 1 > $MOCK/ping-host-answers
    tool --yes --boot $PWD/mho98-card.img --watch 2 scope.local
    [ "$rc" = 0 ]
    expect "netconsole: started 127.0.0.1 requested-only"
    expect "no 'Starting kernel ...' line was seen"
    expect "ping scope.local: answers"
    expect "done: scope.local answered a ping after the hand-over, but served no OOS web page: whether OOS or stock (back after a reset) answered is not known from a ping"
    absent "OOS runs"
    absent "Starting kernel ...' was its last line"
    grep -q "http://scope.local:8080/" $MOCK/curl.log || { echo "OOS's web page not asked of the address that answered"; exit 1; }

    echo "=== --boot: another system's web page at HOST does not count as OOS"
    reset normal
    touch $MOCK/boot $MOCK/web-other
    echo 1 > $MOCK/ping-host-answers
    tool --yes --boot $PWD/mho98-card.img --watch 2 scope.local
    [ "$rc" = 0 ]
    expect "served no OOS web page"
    absent "OOS runs"

    echo "=== --boot: OOS's web page at HOST identifies OOS"
    reset normal
    touch $MOCK/boot $MOCK/web-oos
    echo 1 > $MOCK/ping-host-answers
    tool --yes --boot $PWD/mho98-card.img --watch 2 scope.local
    [ "$rc" = 0 ]
    expect "OOS's web page at scope.local"
    expect "done: OOS's web page answered at scope.local after the hand-over: OOS runs and its network is up"

    echo "=== --boot: no ping answer at HOST: OOS's web page is not asked there"
    reset normal
    touch $MOCK/boot $MOCK/web-oos
    tool --yes --boot $PWD/mho98-card.img --watch 2 scope.local
    [ "$rc" = 0 ]
    expect "done: no ping answer at scope.local"
    ! grep -q "http://scope.local:8080/" $MOCK/curl.log 2> /dev/null || { echo "web page asked of an address that did not answer"; exit 1; }

    echo "=== --boot: U-Boot refuses the image (oos_header): exit 1 with the reason and the recovery line"
    reset normal
    touch $MOCK/boot
    echo header-fail > $MOCK/uboot-mode
    tool --yes --boot $PWD/mho98-card.img --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "the image did not start: U-Boot refused the image: OOS: tftp: header: page size 1000, header version 0 (expected 800, 0)"
    expect "Recovery: power-cycle the unit"
    [ ! -e $MOCK/uboot-booted ]

    echo "=== --boot: booti returns"
    reset normal
    touch $MOCK/boot
    echo booti-returns > $MOCK/uboot-mode
    tool --yes --boot $PWD/mho98-card.img --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "the image did not start: booti returned: U-Boot could not start the kernel"

    echo "=== --boot: U-Boot keeps printing past the silence window, then booti returns: a failure, not a hand-over"
    reset normal
    touch $MOCK/boot
    echo slow-fail > $MOCK/uboot-mode
    tool --yes --boot $PWD/mho98-card.img --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "netconsole: ERROR: booti: unable to start"
    expect "the image did not start: booti returned: U-Boot could not start the kernel"
    absent "netconsole: started"
    absent "handed over"

    echo "=== --boot: no ready line within --boot-timeout"
    reset normal
    touch $MOCK/boot
    echo no-ready > $MOCK/uboot-mode
    tool --yes --boot $PWD/mho98-card.img --boot-timeout 4 --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "netconsole: U-Boot 2026.10 (mock)"
    expect "no 'OOS RAM boot: ready for commands' line from U-Boot within 4 s"
    expect "Recovery: power-cycle the unit"
    [ ! -e $MOCK/uboot-typed ]

    echo "=== --boot: no DHCP lease"
    reset normal
    touch $MOCK/boot
    echo no-lease > $MOCK/uboot-mode
    tool --yes --boot $PWD/mho98-card.img --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "U-Boot has no address: DHCP gave it no lease"
    [ ! -e $MOCK/uboot-typed ]

    echo "=== --boot: the TFTP port taken: the run stops before the scope is touched"
    reset normal
    touch $MOCK/boot
    python3 -c 'import socket, time; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", 6969)); time.sleep(20)' &
    holder=$!
    sleep 0.5
    tool --yes --boot $PWD/mho98-card.img --watch 1 scope.local
    kill $holder
    [ "$rc" = 1 ]
    expect "cannot serve TFTP on UDP port 6969"
    expect "no TFTP server on UDP port 6969 within 5 s (in use? --tftp-port takes another)"
    absent sysrq $MOCK/adb.log
    [ ! -e $MOCK/xrock.log ]

    echo "=== --boot: images refused before any ADB"
    reset normal
    tool --yes --boot /nonexistent.img scope.local; [ "$rc" = 1 ]; expect "no readable image /nonexistent.img"
    tool --yes --boot $FAKE_UBOOT/u-boot-rockchip-usb472.bin scope.local; [ "$rc" = 1 ]; expect "is not an Android boot image (no ANDROID! magic)"
    tool --yes --boot $PWD/garbage.img scope.local; [ "$rc" = 1 ]; expect "second holds neither a device tree nor an RSCE container (starts with 58585858)"
    head -c 100000 mho98-card.img > truncated.img
    tool --yes --boot $PWD/truncated.img scope.local; [ "$rc" = 1 ]; expect "truncated.img is 100000 bytes, its header describes $(stat -c %s mho98-card.img): truncated"
    # a valid image followed by sparse nothing up to 64 MiB + 1: larger than U-Boot's buffer, refused before anything
    cp --sparse=always mho98-card.img oversized.img; truncate -s $((64 * 1024 * 1024 + 1)) oversized.img
    tool --yes --boot $PWD/oversized.img scope.local; [ "$rc" = 1 ]
    expect "oversized.img is $((64 * 1024 * 1024 + 1)) bytes, larger than U-Boot's buffer for it (67108864 bytes, 64 MiB): refused before anything is transferred"
    tool --yes --boot $PWD/mho98-card.img --no-netconsole scope.local; [ "$rc" = 1 ]; expect "--boot drives U-Boot over the network console: not with --no-netconsole"
    tool --yes --boot $PWD/mho98-card.img --uboot $FAKE_UBOOT scope.local; [ "$rc" = 1 ]; expect "--boot needs a U-Boot that stops at its prompt (CONFIG_BOOTDELAY=-1"
    tool --yes --boot $PWD/mho98-card.img --uboot $PWD/uboot-nonet scope.local; [ "$rc" = 1 ]; expect "--boot needs a U-Boot with the console over Ethernet"
    tool --yes --boot $PWD/mho98-card.img --tftp-port 0 scope.local; [ "$rc" = 1 ]; expect "--tftp-port must be 1..65535"
    tool --yes --boot $PWD/mho98-card.img --boot-timeout x scope.local; [ "$rc" = 1 ]; expect "--boot-timeout takes a number of seconds"
    [ ! -e $MOCK/adb.log ]

    # the fake process table, block sysfs and mount table of the busy check (PROC_ROOT, SYS_BLOCK_ROOT, PROC_MOUNTS):
    # idle unless a scenario fills them
    export PROC_ROOT=$PWD/proc SYS_BLOCK_ROOT=$PWD/sysblock PROC_MOUNTS=$PWD/mounts
    idle_host() {
      rm -rf "$PROC_ROOT" "$SYS_BLOCK_ROOT"
      mkdir -p "$PROC_ROOT/1/fd" "$SYS_BLOCK_ROOT/sdz/holders" "$SYS_BLOCK_ROOT/sdz/sdz1/holders"
      echo init > "$PROC_ROOT/1/comm"
      ln -s /dev/null "$PROC_ROOT/1/fd/0"
      printf '/dev/sda2 / ext4 rw 0 0\n' > "$PROC_MOUNTS"
    }

    echo "=== --ums: the ums variant uploaded, the card exported, the disk found at the port (an unrelated disk on another port ignored), the session timed, ctrl-c and reset"
    reset normal
    idle_host
    touch $MOCK/ums
    echo ums > $MOCK/uboot-mode
    # a USB stick with a disk of its own on another port
    mkdev 1-4 0781 5567
    mkdir -p $SYSFS_USB/1-4/1-4:1.0/host5/target5:0:0/5:0:0:0/block/sdy
    echo 60000000 > $SYSFS_USB/1-4/1-4:1.0/host5/target5:0:0/5:0:0:0/block/sdy/size
    tool --yes --ums --ums-seconds 3 --watch 30 scope.local
    [ "$rc" = 0 ] || { echo "exit $rc"; exit 1; }
    # said before the confirmation: this computer can write, the tool does not; the automounter; root
    expect "this tool writes nothing to any card; in --ums mode this computer can"
    expect "--ums: U-Boot stops at its prompt and this tool types 'ums 0 mmc 1' at it"
    expect "this computer CAN WRITE THAT CARD"
    expect "DISABLE THE DESKTOP AUTOMOUNTER FIRST"
    expect "Run this tool as root"
    expect "or after 3 s"
    # the ums variant's stages, not the prompt mode's
    grep -q -- "--dram $FAKE_UBOOT_UMS/u-boot-rockchip-usb472.bin" $MOCK/xrock.log || { echo "the ums variant was not uploaded"; exit 1; }
    absent "$FAKE_UBOOT_PROMPT" $MOCK/xrock.log
    # the conversation: the ready line, the one command, the UMS line, then (3 s later) the ctrl-c byte and reset
    expect "netconsole: U-Boot is ready at 127.0.0.1"
    expect "netconsole: typing: ums 0 mmc 1"
    expect "netconsole: => ums 0 mmc 1"
    expect "netconsole: UMS: LUN 0, dev mmc 1, hwpart 0, sector 0x0, count 0xf12000"
    expect "netconsole: U-Boot exports the card: 15802368 sectors of 512 bytes (8090812416 bytes)"
    expect "U-Boot exports the card in the scope: 15802368 sectors, 8090812416 bytes (8 GB); waiting for the disk at bus 1 port 3 (sysfs 1-3)"
    # the disk: the one under the scope's port with the gadget's identity and U-Boot's size; the stick ignored
    expect "the card in the scope is /dev/sdz on this computer (8090812416 bytes; USB 2207:0010 at bus 1 port 3 (sysfs 1-3))"
    absent "sdy"
    expect "This computer can now write the card in the scope. ram-boot itself initiates no write"
    expect "nix run .#flash-card -- --from-backup stock-card.img /dev/sdz "
    expect "nix run .#flash-card -- --from-backup stock-card.img --replace-stock-copy /dev/sdz"
    expect "Anything else (dd, a partitioner) bypasses every one of those guards"
    absent "dd if="
    expect "the disk stays up for 3 s (--ums-seconds), then the end is asked for"
    expect "the end was asked for: sync, then the disk must be idle"
    absent "still in use"
    expect "ending the export: ctrl-c, then reset"
    expect "netconsole: the end was asked for: typing ctrl-c"
    expect "netconsole: CTRL+C - Operation aborted"
    expect "netconsole: typing: reset"
    expect "netconsole: ended"
    grep -qE "^[0-9:.]{12} ctrl-c and reset typed after [3-9] s: the scope starts what the card holds now" out.txt || { echo "the session was not timed"; exit 1; }
    [ "$(cat $MOCK/uboot-typed)" = "ums 0 mmc 1
  ^C
  reset" ] || { echo "typed:"; cat $MOCK/uboot-typed; exit 1; }
    [ -e $MOCK/uboot-reset ]
    absent "warning"
    # the gadget went down with the ctrl-c, stock came back from the card, the registers were read
    [ ! -e $SYSFS_USB/1-3/1-3:1.0 ] || { echo "the fake gadget is still on the bus"; exit 1; }
    expect "Rigol device 1ab1:0452, ADB up"
    expect "OS_REG1 (0xff320304) = 0x00000042"
    expect "done: /dev/sdz was the card in the scope; this tool wrote nothing to it."
    # the listener is gone with the run
    python3 -c 'import socket; socket.socket(socket.AF_INET, socket.SOCK_DGRAM).bind(("0.0.0.0", 6666))' \
      || { echo "the listener is still running"; exit 1; }

    echo "=== --ums: Enter asks for the end; a mounted partition, a holder, a process with the disk open and a process that cannot be checked defer it until each is gone"
    reset normal
    idle_host
    touch $MOCK/ums
    echo ums > $MOCK/uboot-mode
    # what holds the disk: a mount of sdz1, a device-mapper holder of sdz, a dd with sdz open, a process whose open
    # files cannot be read; each goes 3 s after the previous, in that order; the job that frees them notes whether a
    # ctrl-c had already been typed when it did (it must not have been)
    printf '/dev/sdz1 /run/media/me/card ext4 rw 0 0\n/dev/sda2 / ext4 rw 0 0\n' > "$PROC_MOUNTS"
    mkdir -p "$SYS_BLOCK_ROOT/sdz/holders/dm-3" "$PROC_ROOT/4242/fd" "$PROC_ROOT/4343/fd"
    echo dd > "$PROC_ROOT/4242/comm"
    ln -s /dev/sdz "$PROC_ROOT/4242/fd/1"
    echo flash-card > "$PROC_ROOT/4343/comm"
    ln -s /dev/sdz "$PROC_ROOT/4343/fd/9"
    chmod 000 "$PROC_ROOT/4343/fd"
    rm -f $MOCK/premature
    : > out.txt
    (
      while ! grep -q "the end was asked for" out.txt; do sleep 0.2; done
      for step in mounts holder dd unchecked; do
        sleep 3
        ! grep -q '^\^C' $MOCK/uboot-typed 2> /dev/null || touch $MOCK/premature
        case $step in
          mounts) printf '/dev/sda2 / ext4 rw 0 0\n' > "$PROC_MOUNTS" ;;
          holder) rmdir "$SYS_BLOCK_ROOT/sdz/holders/dm-3" ;;
          dd) rm -rf "$PROC_ROOT/4242" ;;
          unchecked) chmod 755 "$PROC_ROOT/4343/fd"; rm -rf "$PROC_ROOT/4343" ;;
        esac
      done
    ) &
    freer=$!
    tool --yes --ums --watch 5 scope.local \
      < <(while ! grep -q "press Enter" out.txt; do sleep 0.2; done; sleep 1; echo)
    wait $freer
    [ "$rc" = 0 ] || { echo "exit $rc"; exit 1; }
    chmod -R u+rwX "$PROC_ROOT" 2> /dev/null || true
    expect "press Enter when this computer is done with /dev/sdz"
    expect "the end was asked for: sync, then the disk must be idle"
    expect "/dev/sdz is still in use; the end waits (checked again in 2 s):"
    expect "  /dev/sdz1 on /run/media/me/card"
    expect "  /dev/sdz held by dm-3"
    expect "  /dev/sdz open by process 4242 (dd)"
    expect "  unchecked: process 4343 (flash-card): its open files cannot be read (not root)"
    expect "(a process that cannot be checked counts as using the disk: run this tool as root to check every process)"
    absent "/dev/sda2"
    [ ! -e $MOCK/premature ] || { echo "ctrl-c was typed while the disk was still in use"; exit 1; }
    grep -qE "ctrl-c and reset typed after 1[2-9] s" out.txt || { grep "ctrl-c and reset typed" out.txt; echo "the end did not wait for the disk to be idle"; exit 1; }
    expect "netconsole: ended"
    expect "stock Android is back"
    expect "done: /dev/sdz was the card in the scope"

    echo "=== --ums: a disk of another USB identity at the scope's port: refused, no write command, the export ended"
    reset normal
    idle_host
    touch $MOCK/ums
    echo ums-wrong-id > $MOCK/uboot-mode
    tool --yes --ums --ums-seconds 2 --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "the USB device at bus 1 port 3 (sysfs 1-3) is 0781:5567, not U-Boot's gadget (2207:0010): /dev/sdz is not taken for the card; refused"
    absent "the card in the scope is"
    absent "flash-card --"
    expect "ctrl-c and reset typed: the scope starts what the card holds. Nothing was written."
    [ "$(cat $MOCK/uboot-typed)" = "ums 0 mmc 1
  ^C
  reset" ] || { echo "typed:"; cat $MOCK/uboot-typed; exit 1; }

    echo "=== --ums: a disk of another size at the scope's port: refused, no write command, the export ended"
    reset normal
    idle_host
    touch $MOCK/ums
    echo ums-wrong-size > $MOCK/uboot-mode
    tool --yes --ums --ums-seconds 2 --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "this computer sees 15802360 sectors on /dev/sdz at bus 1 port 3 (sysfs 1-3), U-Boot exported 15802368: not taken for the card; refused"
    absent "the card in the scope is"
    absent "flash-card --"
    expect "ctrl-c and reset typed: the scope starts what the card holds. Nothing was written."

    echo "=== --ums: U-Boot refuses the command (a build without the gadget): the reason, the recovery line"
    reset normal
    idle_host
    touch $MOCK/ums
    echo ums-refused > $MOCK/uboot-mode
    tool --yes --ums --ums-seconds 2 --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "the card was not exported: 'ums 0 mmc 1' did not export the card (the prompt is back): Unknown command 'ums' - try 'help'"
    expect "Nothing was written. Recovery: power-cycle the unit"
    [ "$(cat $MOCK/uboot-typed)" = "ums 0 mmc 1" ]
    absent "the card in the scope is"

    echo "=== --ums: the UMS line but no disk on this computer: said so, the export ended all the same"
    reset normal
    idle_host
    touch $MOCK/ums
    echo ums-no-device > $MOCK/uboot-mode
    tool --yes --ums --ums-seconds 2 --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "netconsole: U-Boot exports the card: 15802368 sectors"
    expect "no block device appeared at bus 1 port 3 (sysfs 1-3) within 60 s (there now: (nothing at the port)): the cable, this computer's USB?"
    expect "ctrl-c and reset typed: the scope starts what the card holds. Nothing was written."
    [ "$(cat $MOCK/uboot-typed)" = "ums 0 mmc 1
  ^C
  reset" ] || { echo "typed:"; cat $MOCK/uboot-typed; exit 1; }
    absent "the card in the scope is"

    echo "=== --ums: the export ends on the scope's side while the disk should be up"
    reset normal
    idle_host
    touch $MOCK/ums
    echo ums-ends-early > $MOCK/uboot-mode
    tool --yes --ums --ums-seconds 30 --watch 1 scope.local
    [ "$rc" = 1 ]
    expect "the card in the scope is /dev/sdz"
    expect "netconsole: Check USB cable connection"
    expect "the export ended on the scope's side: U-Boot's prompt is back while the card should be exported: Check USB cable connection"
    expect "Recovery: power-cycle the unit"
    [ "$(cat $MOCK/uboot-typed)" = "ums 0 mmc 1" ] || { echo "typed:"; cat $MOCK/uboot-typed; exit 1; }
    [ ! -e $MOCK/uboot-reset ]

    echo "=== --ums: arguments refused before any ADB"
    reset normal
    tool --yes --ums --boot $PWD/mho98-card.img scope.local; [ "$rc" = 1 ]; expect "--boot or --ums, not both"
    tool --yes --ums-seconds 5 scope.local; [ "$rc" = 1 ]; expect "--ums-seconds goes with --ums"
    tool --yes --seconds 5 scope.local; [ "$rc" = 1 ]; expect "--ums-seconds goes with --ums"
    tool --yes --ums --ums-seconds 0 scope.local; [ "$rc" = 1 ]; expect "--ums-seconds takes a number of seconds"
    tool --yes --ums --no-netconsole scope.local; [ "$rc" = 1 ]; expect "--ums drives U-Boot over the network console: not with --no-netconsole"
    tool --yes --ums --uboot $FAKE_UBOOT scope.local; [ "$rc" = 1 ]; expect "--ums needs a U-Boot that stops at its prompt (CONFIG_BOOTDELAY=-1, oos.uboot.ramOnly = \"ums\")"
    tool --yes --ums --uboot $FAKE_UBOOT_PROMPT scope.local; [ "$rc" = 1 ]; expect "--ums needs a U-Boot with the mass storage gadget (CONFIG_CMD_USB_MASS_STORAGE=y"
    tool --yes --ums --uboot $PWD/uboot-nonet scope.local; [ "$rc" = 1 ]; expect "--ums needs a U-Boot with the console over Ethernet"
    [ ! -e $MOCK/adb.log ]

    echo "=== arguments"
    reset normal
    tool --help; [ "$rc" = 0 ]; expect "usage: ram-boot"; expect "--boot IMAGE"; expect "--ums"
    tool --markers; [ "$rc" = 0 ]; expect "0x42"
    tool; [ "$rc" = 2 ]
    tool --bogus scope.local; [ "$rc" = 2 ]
    tool --yes scope.local:70000; [ "$rc" = 1 ]; expect "PORT must be 1..65535"
    tool --yes --watch 1x scope.local; [ "$rc" = 1 ]; expect "takes a number of seconds"
    tool --yes --usb471 $FAKE_UBOOT/u-boot-rockchip-usb471.bin scope.local; [ "$rc" = 1 ]; expect "go together"
    tool --yes --uboot /nonexistent scope.local; [ "$rc" = 1 ]; expect "no readable stage"
    : > empty.bin
    tool --yes --usb471 empty.bin --usb472 $FAKE_UBOOT/u-boot-rockchip-usb472.bin scope.local; [ "$rc" = 1 ]; expect "no readable stage"
    [ ! -e $MOCK/adb.log ]
    # misuse never reached the scope
    touch $out
''
