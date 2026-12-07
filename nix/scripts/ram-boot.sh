# shellcheck shell=bash
# UBOOT, UBOOT_PROMPT, UBOOT_UMS, LISTENER and TFTPD come from the wrapper (nix/flake/apps.nix)
# shellcheck disable=SC2154
# ram-boot: start the full card's boot chain on the scope from RAM, over USB, without writing any card; with --boot
# IMAGE the whole OOS system, the image fetched over the network; with --ums the card in the scope as a USB disk of
# this computer (which may then write it; this tool does not). Defines functions only; the wrapper
# (nix/flake/apps.nix) sets UBOOT (the RAM-only U-Boot build, oos.uboot.ramOnly = "print-and-reset", which holds
# u-boot-rockchip-usb471.bin and u-boot-rockchip-usb472.bin), UBOOT_PROMPT (the same in its prompt mode, for --boot),
# UBOOT_UMS (the prompt mode with the mass storage gadget, for --ums), LISTENER (nix/scripts/ram-boot-listen.py, the
# UDP receiver of U-Boot's console over Ethernet, and with --boot or --ums the driver that types at it) and TFTPD
# (nix/scripts/ram-boot-tftp.py, the one-file TFTP server of --boot) and calls `main "$@"`; nix/tests/ram-boot-mock.nix
# runs it against a mock adb, a mock xrock, a fake netconsole U-Boot and a fake sysfs (SYSFS_USB).
#
# The procedure (docs/bringup.md, "How to RAM boot"): under stock Android the mask ROM request 0xEF08A53C is
# written into PMUGRF OS_REG0 and the unit is reset through sysrq (a plain reboot runs the reboot notifier, which
# overwrites the register); the RK3399's ROM then waits for code on the rear USB device port (2207:330c). xrock
# uploads the DRAM init (0x471, run in SRAM) and SPL with U-Boot proper (0x472, run in DRAM). Afterwards PMUGRF
# OS_REG0..3 are read back under stock Android: OS_REG1 holds the last marker if the uploaded U-Boot carries the
# trace (oos.uboot.ramBootTrace), else whatever stock left.
#
# The scope is identified by its USB port: the one Rigol device (1ab1:...) on this computer before the reset, and the
# mask ROM device (2207:330c) must appear at that same port; any other Rockchip device on the computer stops the run,
# because xrock opens the first 2207:* it can.
help() {
  cat << EOF
usage: ram-boot [--uboot DIR | --usb471 FILE --usb472 FILE] [--already-in-maskrom] [--watch SECONDS]
                [--no-netconsole] [--yes] HOST[:PORT]
       ram-boot --boot IMAGE [--tftp-port PORT] [--boot-timeout SECONDS] [--uboot DIR | --usb471 FILE --usb472 FILE]
                [--already-in-maskrom] [--watch SECONDS] [--yes] HOST[:PORT]
       ram-boot --ums [--ums-seconds SECONDS] [--boot-timeout SECONDS] [--uboot DIR | --usb471 FILE --usb472 FILE]
                [--already-in-maskrom] [--watch SECONDS] [--yes] HOST[:PORT]
       ram-boot --markers

Starts the boot chain of the full card (DRAM init, SPL, TF-A, U-Boot) on the scope from RAM, over the rear USB device
port, without writing anything to any card; with --boot IMAGE, the whole OOS system from that boot image, fetched by
U-Boot over the network from this computer; with --ums, U-Boot exports the card in the scope over that same USB port
as a disk of this computer, which may then write it (below). HOST is the scope under stock Android with network ADB on
(port 55555 unless given). Steps, each reported with a time stamp:
  1. the scope is checked: exactly one Rigol device (1ab1:...) on this computer's USB, its port noted; ADB at HOST
     answers, reports the model $MODEL and has root (su);
  2. mask ROM entry: the request 0xEF08A53C is written into PMUGRF OS_REG0 (io -4 -w 0xff320300 0xef08a53c), read
     back, and the unit is reset through three sysrq writes, never 'reboot' (its reboot notifier would overwrite the
     request):  echo s > /proc/sysrq-trigger   echo u > /proc/sysrq-trigger   echo b > /proc/sysrq-trigger
     The ADB connection dies with the reset; the mask ROM device (2207:330c) appearing at the noted port is the
     success criterion;
  3. xrock transfers the stages, after checking that this one mask ROM device is the only Rockchip device on this
     computer: --sram the 0x471 file (the DRAM init: Rockchip's DDR init with dramInit rockchip-blob, U-Boot's TPL
     with open), then --dram the 0x472 file (SPL with u-boot.itb); a failed 0x471 transfer stops before 0x472.
     xrock reports a transfer, not that the stage ran;
  4. the port (mask ROM, gone, the Rigol device back) and ADB are watched for --watch seconds (default 120), and
     U-Boot's console output over Ethernet is printed as it arrives (below);
  5. when stock Android is back, PMUGRF OS_REG0..3 are read and printed (--markers explains OS_REG1).
Options:
  --uboot DIR            a U-Boot build with u-boot-rockchip-usb471.bin and u-boot-rockchip-usb472.bin (default: the
                         RAM-only U-Boot of the card configuration, oos.uboot.ramOnly, below; with --boot its prompt
                         mode). Another build, for instance one with oos.uboot.ramBootTrace, runs whatever it was
                         built to run: the guarantees below hold for the default only
  --usb471 FILE, --usb472 FILE   the two stages as files instead (same caveat)
  --already-in-maskrom   the unit is in mask ROM already (one 2207:330c on this computer, its bus and port shown
                         before the confirmation): step 2 is skipped; HOST is still needed for step 5
  --watch SECONDS        how long to watch after the transfer (default 120)
  --no-netconsole        no listener for U-Boot's console over Ethernet (not with --boot)
  --yes                  no confirmation prompt
  --boot IMAGE           start the OOS system of IMAGE (below) instead of the printing reset
  --tftp-port PORT       the UDP port of this computer's TFTP server for --boot (default $TFTPPORT_DEFAULT)
  --boot-timeout SECONDS how long U-Boot has to come up, lease an address and report ready over the network after the
                         transfer, with --boot and --ums (default 180)
  --ums                  export the card in the scope as a USB disk of this computer (below) instead of the printing
                         reset
  --ums-seconds SECONDS  with --ums: ask for the end of the disk after SECONDS instead of waiting for Enter (--seconds
                         is the same)
The default stages are the card's U-Boot built to run from RAM only: SPL's boot order names no device, so a missing or
bad FIT hangs SPL rather than reading the card, and the boot command prints on the panel, UART2 and the network that
U-Boot ran, waits 10 s and resets; nothing is written. The card's own U-Boot is never uploaded: its boot flow writes
the start counter of an OOS card.
Console over Ethernet: the default U-Boot sends its console output (banner, DRAM line, the boot command's lines, any
error) as UDP datagrams to port $NCPORT, broadcast to the whole link (CONFIG_NETCONSOLE, oos.uboot.netconsole), and
runs 'dhcp' first: before the lease, the datagrams come from 0.0.0.0. Unless --no-netconsole is given, or the build
in --uboot DIR has a .config without CONFIG_NETCONSOLE=y, a listener on UDP port $NCPORT (every interface of this
computer) runs from the confirmation to the end and prints what arrives with time stamps, the source once. The
scope's Ethernet port must be on this computer's network with a DHCP server, the cable in before the run (every
console write while the link is down waits for the PHY, 4 s), and this computer's firewall must let UDP port $NCPORT
in (NixOS: networking.firewall.allowedUDPPorts); the port must be free. U-Boot's Ethernet address there is a fixed,
locally administered one, not the unit's. The network console is also U-Boot's input: with the broadcast target,
anyone on the link who sends to UDP port $NCPORT types at U-Boot (nothing authenticates it; CONFIG_BOOTDELAY=-2
only skips the boot delay: a ctrl-c during the boot command's 10 s wait ends it and U-Boot shows its prompt), so use
a trusted network; --no-netconsole leaves out this computer's listener only, U-Boot sends and listens all the same.
--boot IMAGE: the RAM-only U-Boot in its prompt mode (oos.uboot.ramOnly = "prompt": no autoboot, a ready line after
'dhcp', then U-Boot's prompt) is uploaded instead, and this tool types at it over the network console, as that input
above, one line at a time, waiting for the prompt in between (the typed lines appear in the log):
  setenv serverip THIS-COMPUTER; setenv tftpdstp PORT     this computer's address on the way to the scope
  tftpboot \${oos_buf} $WIRE_NAME                             the image, from this tool's TFTP server
  run oos_ramboot                                          checks as the card's boot script makes, then booti
Only the fixed name '$WIRE_NAME' reaches U-Boot's command line, never the local file name. The TFTP server
(nix/scripts/ram-boot-tftp.py) runs from the confirmation to the end on UDP port PORT (--tftp-port, default
$TFTPPORT_DEFAULT: no privilege needed) on every interface and serves that one file under that name, read only, nothing
else; the firewall must let that port in too. IMAGE is the boot image of a configuration (Android boot image v0:
nix build .#boot-image-card or .#boot-image-side-install, result/mho98-card.img or mho98-side-install.img; not .#card,
the compressed disk image), checked before the confirmation: readable, the magic, page size 2048, header version 0,
whole in the file, and the file no larger than U-Boot's buffer (64 MiB at oos_buf: tftpboot bounds nothing to it).
U-Boot then checks its header, kernel and id as the card's boot script does, copies kernel, ramdisk and device tree to
their load addresses and runs booti. Which image for which card in the slot: the full card's (a raw device tree, no
blkdevparts) for a card with this build's GPT layout; the side-install's (its device tree in an RSCE container for the
stock loader, which U-Boot unpacks here; blkdevparts names the stock layout) for the stock card. The tool says which
kind IMAGE is. The boot loader writes nothing in either case. OOS, once up, does to the card in the slot what it does
when started from that card: /rigol is mounted read-only (noload); oosdata is mounted (the full card's image refuses a
partition without a file system and formats nothing; the side-install's command line declares 16M@252M(oosdata) and
formats that area only when all of it is zero); the full card's image resets U-Boot's start count in the first sector
of oos-boot (oos-oneshot; with no such partition it writes nothing); the side-install's checks the stock PARM table
and, if the stock boot sector reads OOSK, writes KRNL back (stock boots next time: the one-shot), leaves KRNL alone
and refuses any other magic. Milestones after 'run oos_ramboot': 'OOS: starting the image of tftp' (the script asks
for booti), 'Starting kernel ...' (U-Boot's last line before the jump), 'OOS: the image of tftp did not start' (booti
returned, a failure whenever it comes). The hand-over is declared after 10 s without a datagram from U-Boot since its
last one and no 'did not start', and names the last milestone seen; whether Linux then runs is not known from here:
the panel (the kernel's console in the same font, then OOS) or OOS's web page is the evidence. Then the USB port is
watched for --watch seconds (what appears there is reported as found: OOS's USB identity need not be the Rigol
device's), HOST and U-Boot's address are pinged once a second, and an address that answers is asked for OOS's web page
(http://ADDRESS:8080/, its title 'OOS remote'): only that page identifies OOS. A ping alone tells reachability, not
what answers: U-Boot uses the unit's Ethernet address, so stock back after a reset can answer at the same address.
OOS may lease an address of its own (eth.mac): the panel tells then. A failure is said plainly: no ready line in
--boot-timeout seconds after the transfer, no lease, no prompt, a TFTP error, the image refused (the OOS: line says
why), booti returned. The log of the whole conversation is the netconsole lines.
--ums: the RAM-only U-Boot in its ums mode (oos.uboot.ramOnly = "ums": the prompt mode with U-Boot's USB mass storage
gadget on the rear port, nix build .#uboot-ram-boot-ums) is uploaded instead, and this tool types at it over the
network console as above:
  $UMS_COMMAND                                              U-Boot's own command: the card in the slot (mmc 1), whole
                                                           (sector 0, every sector), on USB controller 0, the rear port
U-Boot answers 'UMS: LUN 0, dev mmc 1, hwpart 0, sector 0x0, count N' (N: the card's sectors, so its size is known
here) and from then on the card is a USB disk of this computer on the same port the mask ROM device was on, with the
USB identity $UMS_ID (Rockchip's vendor id and U-Boot's product id for its ums gadget on Rockchip boards; not the mask
ROM's 2207:330c), until a ctrl-c. The tool waits for a block device to appear under that port (up to $DISK_TIMEOUT s)
and takes it for the card only if BOTH the USB identity at the port is $UMS_ID AND the sector count this computer
reports for the disk equals N; anything else at the port (another identity, another size, several disks) is refused,
no write command is printed, and the export is ended. Then it prints the disk's name (/dev/sdX) and size and the
flash-card command that would write it. In this mode this computer CAN WRITE THE CARD IN THE SCOPE: the whole card,
loaders, GPT, anything (a card with a broken loader too: nothing on the card is needed for this). The tool itself
does not initiate any write: U-Boot's gadget writes the sectors this computer sends (ums_write_sector -> blk_dwrite,
no cache of its own); what writes is what you run on /dev/sdX. flash-card brings its guards (the stock card and copies
of it refused unless told --replace-stock-copy with the stock card's identity record, boot-region magics, a mounted or
held card refused); dd or any other program bypasses every one of them. BEFORE going on, disable this computer's
desktop automounter (udisks; GNOME: gsettings set org.gnome.desktop.media-handling automount false, or stop the
udisks2 service): a read-write automount could change the card before you see the disk. The disk stays up until you
press Enter here (or --ums-seconds pass; the end of the input counts as Enter), and that is a request only: the tool
runs sync and then refuses to end the export while the disk or a partition of it is mounted, held by another device
(device mapper, md) or open by any process, or while any process could not be checked (its open files unreadable: run
this tool as root, which the device needs anyway); it prints what still holds the disk and checks again every 2 s
until the disk is idle. There is no override: a tool that cannot see the disk idle leaves the export up (ctrl-c this
tool, then power-cycle the scope; what was flushed is on the card). Then it types ctrl-c (U-Boot: 'CTRL+C - Operation
aborted', the disk disappears) and 'reset', and the scope starts whatever the card holds now (the mask ROM request is
consumed: stock from the stock card or a copy of it, OOS from a full card), watched at the port for --watch seconds;
when stock Android comes back the registers are read as in step 5. Failures: no ready line in --boot-timeout seconds,
no lease, no prompt, '$UMS_COMMAND' refused (U-Boot's lines quoted: a --uboot build without the gadget says 'Unknown
command'), no disk of U-Boot's identity and size at the port within $DISK_TIMEOUT s of the UMS line (the cable, the
host's USB, something else there), the export ending on the scope's side, no prompt after the ctrl-c (the card may
still be exported: power-cycle). Nothing of this mode has run on a unit.
Needs: USB access to the mask ROM device, for instance the udev rule
  SUBSYSTEM=="usb", ATTR{idVendor}=="2207", ATTR{idProduct}=="330c", TAG+="uaccess"
in /etc/udev/rules.d/ (or MODE/GROUP for a group), else root; stock's /system/xbin/io on the scope.
If a stage stalls: the mask ROM request in OS_REG0 survives a software reset, so only a power cycle recovers (then
stock starts from its card as always). A U-Boot with the trace comes back by itself when a stage fails (hang()
resets); the default does not. Defaults: $UBOOT (print-and-reset), $UBOOT_PROMPT (prompt, for --boot),
$UBOOT_UMS (ums, for --ums)
EOF
  exit 0
}

usage() {
  echo "usage: ram-boot [--uboot DIR | --usb471 FILE --usb472 FILE] [--already-in-maskrom] [--watch SECONDS] [--no-netconsole] [--yes] HOST[:PORT]" >&2
  echo "       ram-boot --boot IMAGE [--tftp-port PORT] [--boot-timeout SECONDS] [same options] HOST[:PORT]" >&2
  echo "       ram-boot --ums [--ums-seconds SECONDS] [--boot-timeout SECONDS] [same options] HOST[:PORT]" >&2
  echo "       ram-boot --markers | --help" >&2
  exit 2
}

markers() {
  cat << EOF
PMUGRF OS_REG1 (0xff320304) after a RAM boot with a U-Boot built with oos.uboot.ramBootTrace = true
(boards/mho900/u-boot/ramboot-trace.patch): the last marker SPL wrote is the step it reached. The other registers:
OS_REG0 (0xff320300) is the boot-mode register, which holds the mask ROM request until the first U-Boot stage that
runs consumes it (U-Boot 0015) or the traced hang() clears it; OS_REG2 (0xff320308) and OS_REG3 (0xff32030c) are the
DRAM init's geometry (0x32c1f2c1 seen in OS_REG2: two channels, 4 GiB), read by SPL and TF-A: not markers. Without the
trace OS_REG1 holds what stock left (0xa read after a normal stock boot of unit 2).
  OS_REG1  step reached (arch/arm/mach-rockchip/spl.c, common/spl/spl.c)
  0x10     board_init_f entered
  0x11     spl_early_init() returned             last marker: it failed (hang)
  0x12     rockchip_stimer_init() done
  0x13     dram_init() returned                  last marker: it failed (hang)
  0x14     caches enabled
  0x15     preloader_console_init() done
  0x20     board_boot_order() about to run
  0x21     boot order set, loading from the first device
  0x30     ramboot_load_image() entered (the ROM reported a USB boot)
  0x31     a FIT found at binman's payload position, about to be moved to its load address
  0x32     spl_load_simple_fit() about to run
  0x33     spl_load_simple_fit() returned        last marker: it failed, no boot device left (hang)
  0x40     image loaded, fixups
  0x41     about to dispatch on the image's OS type
  0x42     spl_board_prepare_for_boot() done, about to jump to the image (TF-A's BL31)
0x42 says SPL handed over; what BL31 and U-Boot proper did is not in the register (the panel and UART2 show it, and
stock coming back says U-Boot's boot command reset the unit). With the trace a failed stage resets by itself
(hang() clears OS_REG0 and resets) and stock comes back with the marker; a unit that does not come back stalled
outside the traced code (TF-A, U-Boot proper) or runs a U-Boot without the trace: power-cycle it.
EOF
  exit 0
}

die() {
  echo "ram-boot: $*" >&2
  exit 1
}

# a failure after the mask ROM request was written: how to get the unit back
RECOVER="Recovery: power-cycle the unit (the request in OS_REG0 survives a software reset); stock then starts from its card."
die_recover() {
  echo "ram-boot: $*" >&2
  echo "$RECOVER" >&2
  exit 1
}

ts() {
  date -u +%T.%3N
}

say() {
  echo "$(ts) $*"
}

MASKROM=2207:330c
RIGOL=1ab1
MODEL=rk3399_rigol
OS_REG0=0xff320300
REQUEST=0xef08a53c
# U-Boot's netconsole port (ncoutport, 6666 unless the environment says otherwise; the RAM-only U-Boot's does not)
NCPORT=6666
# the TFTP server's port for --boot (U-Boot is told it as tftpdstp), the fixed name the image is served under (the only
# file name that reaches U-Boot's command line: never the local one), and U-Boot's buffer for it (oos_bufsize in
# boards/mho900/u-boot/mho900-memory.env: 64 MiB at oos_buf; tftpboot bounds nothing to it, so the file is bounded here)
TFTPPORT_DEFAULT=6969
WIRE_NAME=oos.img
OOS_BUFSIZE=$((0x4000000))
# --ums: the command typed at U-Boot (the card is mmc 1, controller 0 the rear port; the driver in ram-boot-listen.py
# has the same text), the USB identity U-Boot's gadget reports (boards/mho900/u-boot/usb-gadget.nix: Rockchip's vendor
# id, and the product id U-Boot's g_dnl_bind_fixup() for Rockchip gives the ums gadget), and how long the block device
# has to appear on this computer after U-Boot's UMS line
UMS_COMMAND="ums 0 mmc 1"
UMS_ID=2207:0010
DISK_TIMEOUT=60
# the fake sysfs, mount table, process table and block sysfs of nix/tests/ram-boot-mock.nix, else the real ones
SYSFS=${SYSFS_USB:-/sys/bus/usb/devices}
MOUNTS=${PROC_MOUNTS:-/proc/self/mounts}
PROC=${PROC_ROOT:-/proc}
SYS_BLOCK=${SYS_BLOCK_ROOT:-/sys/block}

# prints "<port> <vid:pid>" for every USB device (not interface) on this computer whose id matches the pattern $1
usb_find() {
  local d id
  for d in "$SYSFS"/*; do
    [ -f "$d/idVendor" ] || continue
    id="$(cat "$d/idVendor"):$(cat "$d/idProduct")" || die "cannot read $d"
    # shellcheck disable=SC2254
    case "$id" in $1) echo "${d##*/} $id" ;; esac
  done
}

# the id of the device at USB port $1, or nothing
usb_at() {
  [ -f "$SYSFS/$1/idVendor" ] || return 0
  echo "$(cat "$SYSFS/$1/idVendor"):$(cat "$SYSFS/$1/idProduct")"
}

# "bus B port P (sysfs NAME)" of USB port $1
usb_where() {
  echo "bus $(cat "$SYSFS/$1/busnum" 2> /dev/null || echo ?) port $(cat "$SYSFS/$1/devpath" 2> /dev/null || echo ?) (sysfs $1)"
}

# the Rigol device: exactly one on this computer; sets port
find_rigol() {
  local found n
  found=$(usb_find "$RIGOL:*")
  n=$(grep -c . <<< "$found") || true
  [ "$n" != 0 ] || die "no Rigol device ($RIGOL:...) on this computer's USB: connect the scope's rear USB device port" \
    "(or give --already-in-maskrom if it is in mask ROM)"
  [ "$n" = 1 ] || die "$n Rigol devices on this computer's USB ($(paste -sd, - <<< "$found")): connect one scope only"
  port=${found%% *}
  rigol_id=${found#* }
  where=$(usb_where "$port")
}

# the mask ROM device: exactly one Rockchip device on this computer, 2207:330c, at the noted port (or, with
# --already-in-maskrom, at the port it is found at, which becomes the noted port)
expect_maskrom() {
  local found n id
  found=$(usb_find "2207:*")
  n=$(grep -c . <<< "$found") || true
  [ "$n" != 0 ] || return 1
  [ "$n" = 1 ] || die_recover "$n Rockchip devices on this computer's USB ($(paste -sd, - <<< "$found")): xrock would take the" \
    "first it can open; unplug the others"
  id=${found#* }
  [ "$id" = "$MASKROM" ] || die_recover "the Rockchip device is $id, not the mask ROM ($MASKROM): not the state this tool expects"
  if [ -n "$port" ]; then
    [ "${found%% *}" = "$port" ] || die_recover "the mask ROM device is at $(usb_where "${found%% *}"), the scope was at" \
      "$where: not the same port, refused"
  else
    port=${found%% *}
    where=$(usb_where "$port")
  fi
}

# adb connect, bounded; the device's serial for adb is HOST:PORT
adb_connect() {
  local out
  out=$(timeout 15 adb connect "$host" 2>&1) || true
  case "$out" in
    *connected*) return 0 ;;
    *) return 1 ;;
  esac
}

# a command on the scope through ADB, bounded by $2 seconds (default 15); carriage returns dropped
adbsh() {
  timeout "${2:-15}" adb -s "$host" shell "$1" | tr -d '\r'
}

# REPLY: the 32-bit value stock's io reads at $1 (its last word)
io_read() {
  local out
  out=$(adbsh "su -c 'io -4 $1'") || die "cannot read $1 over ADB"
  REPLY=${out##* }
  [[ "$REPLY" =~ ^[0-9a-f]{8}$ ]] || die "io -4 $1 answered '$out', not a value"
}

parse_args() {
  host="" dir="" usb471="" usb472="" watch=120 yes="" inmaskrom="" port="" where="" rigol_id="" hostport="" hostname=""
  netconsole=1 image="" tftpport=$TFTPPORT_DEFAULT boottimeout=180 ums="" umsseconds=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --uboot)
        dir="${2:?--uboot needs a directory}"
        shift 2
        ;;
      --usb471)
        usb471="${2:?--usb471 needs a file}"
        shift 2
        ;;
      --usb472)
        usb472="${2:?--usb472 needs a file}"
        shift 2
        ;;
      --already-in-maskrom)
        inmaskrom=1
        shift
        ;;
      --watch)
        watch="${2:?--watch needs a number of seconds}"
        shift 2
        ;;
      --no-netconsole)
        netconsole=""
        shift
        ;;
      --yes)
        yes=1
        shift
        ;;
      --boot)
        image="${2:?--boot needs an image file}"
        shift 2
        ;;
      --tftp-port)
        tftpport="${2:?--tftp-port needs a port}"
        shift 2
        ;;
      --boot-timeout)
        boottimeout="${2:?--boot-timeout needs a number of seconds}"
        shift 2
        ;;
      --ums)
        ums=1
        shift
        ;;
      --ums-seconds | --seconds)
        umsseconds="${2:?$1 needs a number of seconds}"
        shift 2
        ;;
      --markers) markers ;;
      -h | --help) help ;;
      -*)
        echo "unknown option $1" >&2
        usage
        ;;
      *)
        [ -z "$host" ] || usage
        host="$1"
        shift
        ;;
    esac
  done
  [ -n "$host" ] || usage
  case "$host" in
    *:*)
      hostport=${host##*:}
      host=${host%:*}
      ;;
    *) hostport=55555 ;;
  esac
  [ -n "$host" ] && [[ "$host" =~ ^[A-Za-z0-9._-]+$ ]] || die "HOST must be a host name or address"
  [[ "$hostport" =~ ^[0-9]+$ ]] && [ "$((10#$hostport))" -ge 1 ] && [ "$((10#$hostport))" -le 65535 ] ||
    die "PORT must be 1..65535"
  hostname=$host
  host="$host:$((10#$hostport))"
  [[ "$watch" =~ ^[0-9]+$ ]] || die "--watch takes a number of seconds"
  watch=$((10#$watch))
  [[ "$boottimeout" =~ ^[0-9]+$ ]] && [ "$((10#$boottimeout))" -ge 1 ] || die "--boot-timeout takes a number of seconds"
  boottimeout=$((10#$boottimeout))
  [[ "$tftpport" =~ ^[0-9]+$ ]] && [ "$((10#$tftpport))" -ge 1 ] && [ "$((10#$tftpport))" -le 65535 ] ||
    die "--tftp-port must be 1..65535"
  tftpport=$((10#$tftpport))
  if [ -n "$image" ]; then
    [ -z "$ums" ] || die "--boot or --ums, not both"
    [ -n "$netconsole" ] || die "--boot drives U-Boot over the network console: not with --no-netconsole"
    check_image
  fi
  if [ -n "$umsseconds" ]; then
    [ -n "$ums" ] || die "--ums-seconds goes with --ums"
    [[ "$umsseconds" =~ ^[0-9]+$ ]] && [ "$((10#$umsseconds))" -ge 1 ] || die "--ums-seconds takes a number of seconds"
    umsseconds=$((10#$umsseconds))
  fi
  [ -z "$ums" ] || [ -n "$netconsole" ] || die "--ums drives U-Boot over the network console: not with --no-netconsole"
  # the default stages: the prompt mode for --boot, the ums mode for --ums, the printing reset otherwise
  default_dir=$UBOOT
  [ -z "$image" ] || default_dir=$UBOOT_PROMPT
  [ -z "$ums" ] || default_dir=$UBOOT_UMS
  if [ -n "$usb471" ] || [ -n "$usb472" ]; then
    [ -n "$usb471" ] && [ -n "$usb472" ] || die "--usb471 and --usb472 go together"
    [ -z "$dir" ] || die "--uboot or the two files, not both"
  else
    [ -n "$dir" ] || dir=$default_dir
    usb471="$dir/u-boot-rockchip-usb471.bin"
    usb472="$dir/u-boot-rockchip-usb472.bin"
  fi
  for f in "$usb471" "$usb472"; do
    [ -f "$f" ] && [ -r "$f" ] && [ -s "$f" ] ||
      die "no readable stage $f (a U-Boot built with CONFIG_ROCKCHIP_MASKROM_IMAGE has both files)"
  done
  # a build whose configuration is at hand (.config beside the stages) and has no network console gets no listener;
  # two files, or a directory without .config, are taken to have one unless --no-netconsole says otherwise
  no_netconsole_reason="--no-netconsole"
  if [ -n "$netconsole" ] && [ -n "$dir" ] && [ -f "$dir/.config" ] && ! grep -qx "CONFIG_NETCONSOLE=y" "$dir/.config"; then
    netconsole=""
    no_netconsole_reason="$dir/.config has no CONFIG_NETCONSOLE=y: this U-Boot has no console over Ethernet"
  fi
  if [ -n "$image" ] || [ -n "$ums" ]; then
    # --boot and --ums type at U-Boot's prompt: a build whose configuration is at hand must have the network console
    # and stop at the prompt (CONFIG_BOOTDELAY=-1, oos.uboot.ramOnly = "prompt" or "ums"); --ums also the gadget
    local opt=--boot mode=prompt
    [ -z "$ums" ] || opt=--ums mode=ums
    [ -n "$netconsole" ] || die "$opt needs a U-Boot with the console over Ethernet: $no_netconsole_reason"
    if [ -n "$dir" ] && [ -f "$dir/.config" ] && ! grep -qx "CONFIG_BOOTDELAY=-1" "$dir/.config"; then
      die "$opt needs a U-Boot that stops at its prompt (CONFIG_BOOTDELAY=-1, oos.uboot.ramOnly = \"$mode\"): $dir/.config has not"
    fi
    if [ -n "$ums" ] && [ -n "$dir" ] && [ -f "$dir/.config" ] && ! grep -qx "CONFIG_CMD_USB_MASS_STORAGE=y" "$dir/.config"; then
      die "--ums needs a U-Boot with the mass storage gadget (CONFIG_CMD_USB_MASS_STORAGE=y, oos.uboot.ramOnly = \"ums\"): $dir/.config has not"
    fi
  fi
}

# the image of --boot: a readable OOS boot image (Android boot image v0, page size 2048, whole in the file, the file no
# larger than U-Boot's buffer), and which kind: the full card's (a raw device tree in `second`) or the side-install's
# (an RSCE container, the stock loader's way); sets image_kind, image_card, image_len and image_size
check_image() {
  local magic ks rs ss page hv size len off sec
  [ -f "$image" ] && [ -r "$image" ] || die "--boot: no readable image $image"
  size=$(stat -L -c %s "$image")
  [ "$size" -le "$OOS_BUFSIZE" ] ||
    die "--boot: $image is $size bytes, larger than U-Boot's buffer for it ($OOS_BUFSIZE bytes, 64 MiB): refused before anything is transferred"
  magic=$(head -c 8 "$image")
  [ "$magic" = "ANDROID!" ] ||
    die "--boot: $image is not an Android boot image (no ANDROID! magic): the full card's system.build.bootImage/mho98-card.img or the side-install's image"
  # kernel_size, kernel_addr, ramdisk_size, ramdisk_addr, second_size, second_addr, tags_addr, page_size, header_version
  # shellcheck disable=SC2046
  set -- $(od -An -tu4 -j8 -N36 "$image")
  ks=$1 rs=$3 ss=$5 page=$8 hv=$9
  [ "$page" = 2048 ] && [ "$hv" = 0 ] || die "--boot: $image has page size $page, header version $hv (expected 2048, 0)"
  [ "$ks" -gt 0 ] && [ "$rs" -gt 0 ] && [ "$ss" -gt 0 ] || die "--boot: $image has an empty section (kernel $ks, ramdisk $rs, second $ss bytes)"
  roundup() { echo $((($1 + page - 1) / page * page)); }
  off=$((page + $(roundup "$ks") + $(roundup "$rs")))
  len=$((off + $(roundup "$ss")))
  [ "$len" -le "$size" ] || die "--boot: $image is $size bytes, its header describes $len: truncated"
  sec=$(dd if="$image" bs=1 skip=$off count=4 2> /dev/null | od -An -tx1 | tr -d ' \n')
  case "$sec" in
    d00dfeed)
      image_kind="a raw device tree in second: the full card's image"
      image_card="a card with this build's GPT layout (oos-image, oos-rollback, oosdata by partition name)"
      ;;
    52534345)
      image_kind="the device tree in an RSCE container: the side-install's image, for the stock loader"
      image_card="the stock card (its blkdevparts name the stock layout; OOS's one-shot handling puts the stock boot selector back)"
      ;;
    *) die "--boot: $image: second holds neither a device tree nor an RSCE container (starts with $sec)" ;;
  esac
  image_len=$len
  image_size=$size
}

# the listener for U-Boot's console over Ethernet (nix/scripts/ram-boot-listen.py) in the background until the end
# of the run; it prints what arrives with time stamps; with --boot it is also the driver that types at U-Boot and
# writes the outcome into $listener_dir/status. It says it is ready by creating a file in a directory of this run's
# own; a listener that is not ready within 5 s (the port taken, python missing, anything) is killed and the run ends
# before the scope is touched. cleanup runs at every exit (trap)
listener_pid="" listener_dir="" tftpd_pid=""
start_listener() {
  local _
  [ -n "$netconsole" ] || return 0
  [ -n "$listener_dir" ] || listener_dir=$(mktemp -d)
  if [ -n "$image" ]; then
    python3 "$LISTENER" "$NCPORT" --ready "$listener_dir/ready" --boot "$WIRE_NAME" --tftp-port "$tftpport" \
      --status "$listener_dir/status" --armed "$listener_dir/armed" --ready-timeout "$boottimeout" &
  elif [ -n "$ums" ]; then
    python3 "$LISTENER" "$NCPORT" --ready "$listener_dir/ready" --ums --end "$listener_dir/end" \
      --status "$listener_dir/status" --armed "$listener_dir/armed" --ready-timeout "$boottimeout" &
  else
    python3 "$LISTENER" "$NCPORT" --ready "$listener_dir/ready" &
  fi
  listener_pid=$!
  for _ in $(seq 1 50); do
    [ -e "$listener_dir/ready" ] && return 0
    kill -0 "$listener_pid" 2> /dev/null || break
    sleep 0.1
  done
  cleanup
  die "no listener on UDP port $NCPORT within 5 s (in use? --no-netconsole runs without one)"
}

# the TFTP server of --boot (nix/scripts/ram-boot-tftp.py): the one image, read only, on UDP port $tftpport, in the
# background until the end of the run; ready file and time limit as the listener's
start_tftpd() {
  local _
  [ -n "$image" ] || return 0
  [ -n "$listener_dir" ] || listener_dir=$(mktemp -d)
  python3 "$TFTPD" "$image" --port "$tftpport" --name "$WIRE_NAME" --ready "$listener_dir/tftp-ready" &
  tftpd_pid=$!
  for _ in $(seq 1 50); do
    [ -e "$listener_dir/tftp-ready" ] && return 0
    kill -0 "$tftpd_pid" 2> /dev/null || break
    sleep 0.1
  done
  cleanup
  die "no TFTP server on UDP port $tftpport within 5 s (in use? --tftp-port takes another)"
}

cleanup() {
  local pid
  for pid in "$listener_pid" "$tftpd_pid"; do
    if [ -n "$pid" ]; then
      kill "$pid" 2> /dev/null || true
      wait "$pid" 2> /dev/null || true
    fi
  done
  listener_pid="" tftpd_pid=""
  if [ -n "$listener_dir" ]; then
    rm -rf "$listener_dir"
    listener_dir=""
  fi
}

# under stock: ADB answers, the model is the scope's, root works, and the request register reads
check_android() {
  local model
  adb_connect || die "no ADB at $host (network ADB on, port $hostport?)"
  model=$(adbsh "getprop ro.product.model") || die "ADB at $host answers no 'getprop ro.product.model'"
  [ "$model" = "$MODEL" ] || die "$host is '$model', not the scope ($MODEL): refused before touching any register"
  io_read $OS_REG0
  say "stock Android ($MODEL) at $host, OS_REG0 $REPLY"
}

# writes the request and resets through three sysrq writes; the connection dies with the unit, so each write is
# bounded and a failure of the last ones is expected: the mask ROM device at the scope's port is the criterion
enter_maskrom() {
  local _
  adbsh "su -c 'sync; io -4 -w $OS_REG0 $REQUEST'" > /dev/null || die "cannot write the mask ROM request"
  io_read $OS_REG0
  [ "$REPLY" = "${REQUEST#0x}" ] || die_recover "OS_REG0 reads $REPLY after the write, not ${REQUEST#0x}"
  say "mask ROM request written; resetting through sysrq s, u, b"
  adbsh "su -c 'echo s > /proc/sysrq-trigger'" 10 > /dev/null 2>&1 || true
  adbsh "su -c 'echo u > /proc/sysrq-trigger'" 10 > /dev/null 2>&1 || true
  adbsh "su -c 'echo b > /proc/sysrq-trigger'" 10 > /dev/null 2>&1 || true
  for _ in $(seq 1 40); do
    if expect_maskrom; then return 0; fi
    sleep 1
  done
  die_recover "no mask ROM device ($MASKROM) at $where within 40 s; there now: '$(usb_at "$port")'"
}

# one xrock transfer: $1 --sram or --dram, $2 the file, $3 the time limit. xrock (patched, nix/pkgs/xrock) exits
# non-zero and says ERROR when a transfer fails or is short
upload() {
  local out rc=0
  expect_maskrom || die_recover "the mask ROM device left $where before the $1 transfer"
  out=$(timeout "$3" xrock extra maskrom --rc4 on "$1" "$2" --delay 10 2>&1) || rc=$?
  if [ "$rc" != 0 ] || grep -q ERROR <<< "$out"; then
    die_recover "xrock $1 $2 failed (exit $rc):"$'\n'"$out"
  fi
  [ -z "$out" ] || echo "$out"
}

# what is at the scope's USB port, in words
port_now() {
  local now
  now=$(usb_at "$port")
  case "$now" in
    "$MASKROM") now="mask ROM" ;;
    "") now="(nothing at the port)" ;;
    "$RIGOL":*) now="Rigol device $now" ;;
    *) now="USB device $now" ;;
  esac
  echo "$now"
}

# the scope's port and ADB until stock answers or the time is up
watch_port() {
  local last="" now end=$((SECONDS + watch))
  while [ $SECONDS -lt $end ]; do
    now=$(port_now)
    case "$now" in
      "Rigol device"*) if adb_connect; then now="$now, ADB up"; fi ;;
    esac
    if [ "$now" != "$last" ]; then
      say "$where: $now"
      last=$now
    fi
    case "$now" in *", ADB up") return 0 ;; esac
    sleep 1
  done
  return 1
}

# --boot: the driver's outcome (the status file: "started ADDRESS MILESTONE" or "failed: WHY"), the port meanwhile;
# the driver has its own time limits (the ready line within --boot-timeout of the armed file, then the prompt, the
# transfer and the start), so the bound here is a backstop. Sets boot_status
watch_boot() {
  local last="" now end=$((SECONDS + boottimeout + 400))
  boot_status=""
  touch "$listener_dir/armed"
  while [ $SECONDS -lt $end ]; do
    if [ -s "$listener_dir/status" ]; then
      boot_status=$(cat "$listener_dir/status")
      return 0
    fi
    kill -0 "$listener_pid" 2> /dev/null || die_recover "the listener ended before U-Boot reported an outcome"
    now=$(port_now)
    if [ "$now" != "$last" ]; then
      say "$where: $now"
      last=$now
    fi
    sleep 0.5
  done
  die_recover "no outcome from the driver within $((boottimeout + 400)) s"
}

# --ums: a "failed: WHY" line in the driver's status file (sets ums_status), else 1
status_failed() {
  local line
  [ -s "$listener_dir/status" ] || return 1
  line=$(grep -m1 '^failed: ' "$listener_dir/status") || return 1
  ums_status=$line
}

# --ums: the driver's first outcome, "ums-up N" (U-Boot exports the card, N sectors) or "failed: WHY", the port
# meanwhile; the driver has its own time limits (the ready line within --boot-timeout of the armed file, the prompt,
# the UMS line), so the bound here is a backstop. Sets ums_status and ums_sectors
watch_ums() {
  local last="" now end=$((SECONDS + boottimeout + 90)) line
  ums_status="" ums_sectors=""
  touch "$listener_dir/armed"
  while [ $SECONDS -lt $end ]; do
    if status_failed; then return 1; fi
    if [ -s "$listener_dir/status" ] && line=$(grep -m1 '^ums-up ' "$listener_dir/status"); then
      ums_status=$line
      ums_sectors=${line#ums-up }
      return 0
    fi
    kill -0 "$listener_pid" 2> /dev/null || die_recover "the listener ended before U-Boot reported the export"
    now=$(port_now)
    if [ "$now" != "$last" ]; then
      say "$where: $now"
      last=$now
    fi
    sleep 0.5
  done
  die_recover "no outcome from the driver within $((boottimeout + 90)) s"
}

# the names of the block devices that hang off the USB device at port $1 (through its interfaces' SCSI hosts, as sysfs
# lays them out: PORT/PORT:1.0/hostN/targetN:0:0/N:0:0:0/block/sdX)
usb_blocks_at() {
  local d
  for d in "$SYSFS/$1/$1":*/host*/target*/*/block/*; do
    if [ -d "$d" ]; then echo "${d##*/}"; fi
  done
  return 0
}

# the size in sectors this computer gives the block device $2 under port $1, or nothing
usb_block_sectors() {
  cat "$SYSFS/$1/$1":*/host*/target*/*/block/"$2"/size 2> /dev/null || true
}

# the mounts of the block device $1 or its partitions, "SOURCE on TARGET" each
mounts_of() {
  awk -v re="^/dev/$1(p?[0-9]+)?\$" '$1 ~ re { print $1 " on " $2 }' "$MOUNTS" 2> /dev/null || true
}

# what holds the block device $1 or a partition of it, a line each: mounts, holders in sysfs (device mapper, md), open
# files of processes (pid and name), and "unchecked: ..." for whatever could not be looked at (a process whose open
# files cannot be read: not root), which counts as busy. Nothing printed: idle
disk_holders() {
  local d=$1 p n errs link rest line
  mounts_of "$d"
  if [ -d "$SYS_BLOCK/$d" ]; then
    for p in "$SYS_BLOCK/$d" "$SYS_BLOCK/$d/$d"*; do
      [ -d "$p/holders" ] || continue
      if n=$(ls -A "$p/holders" 2> /dev/null); then
        [ -z "$n" ] || echo "/dev/${p##*/} held by $(paste -sd, - <<< "$n")"
      else
        echo "unchecked: cannot list $p/holders"
      fi
    done
  else
    echo "unchecked: no $SYS_BLOCK/$d in sysfs"
  fi
  errs=$(mktemp) || die "cannot create a temporary file"
  # every process's open files, one find: links into /dev named after the disk; what find cannot read is reported
  find "$PROC"/[0-9]*/fd -maxdepth 1 -type l -lname "/dev/$d*" -printf '%l %h\n' 2> "$errs" |
    while read -r link rest; do
      [[ "$link" =~ ^/dev/${d}(p?[0-9]+)?$ ]] || continue
      p=${rest%/fd}
      echo "$link open by process ${p##*/} ($(cat "$p/comm" 2> /dev/null || echo ?))"
    done
  while read -r line; do
    case "$line" in
      *"Permission denied"*)
        p=$(sed -E "s|^find: [‘']?([^’':]*/[0-9]+)/fd.*|\1|" <<< "$line")
        echo "unchecked: process ${p##*/} ($(cat "$p/comm" 2> /dev/null || echo ?)): its open files cannot be read (not root)"
        ;;
      *"No such file or directory"*) ;;
      "") ;;
      *) echo "unchecked: $line" ;;
    esac
  done < "$errs"
  rm -f "$errs"
}

# --ums: the disk on this computer: a block device under the scope's port within DISK_TIMEOUT s of U-Boot's UMS line,
# taken for the card only if the USB identity at the port is the gadget's and the sector count this computer reports
# equals U-Boot's (0; sets disk, disk_id and disk_bytes); the export failing meanwhile (1, ums_status); no device in
# time (2); something else there: another identity, another size or several disks (3, refused: no write command)
wait_disk() {
  local end=$((SECONDS + DISK_TIMEOUT)) last="" now blocks sectors
  disk="" disk_id="" disk_bytes=$((ums_sectors * 512))
  while [ $SECONDS -lt $end ]; do
    if status_failed; then return 1; fi
    blocks=$(usb_blocks_at "$port")
    if [ -n "$blocks" ]; then
      disk_id=$(usb_at "$port")
      if [ "$(grep -c . <<< "$blocks")" != 1 ]; then
        say "several block devices at $where ($(paste -sd, - <<< "$blocks")): not the one disk U-Boot exports; refused"
        return 3
      fi
      disk=$blocks
      if [ "$disk_id" != "$UMS_ID" ]; then
        say "the USB device at $where is $disk_id, not U-Boot's gadget ($UMS_ID): /dev/$disk is not taken for the card; refused"
        return 3
      fi
      sectors=$(usb_block_sectors "$port" "$disk")
      if [ -z "$sectors" ]; then
        say "this computer reports no size for /dev/$disk at $where: not taken for the card; refused"
        return 3
      fi
      if [ "$sectors" != "$ums_sectors" ]; then
        say "this computer sees $sectors sectors on /dev/$disk at $where, U-Boot exported $ums_sectors: not taken for the card; refused"
        return 3
      fi
      return 0
    fi
    now=$(port_now)
    case "$now" in
      "Rigol device"*) die "stock Android is back at $where: U-Boot reset instead of keeping the card exported. Nothing was written." ;;
    esac
    if [ "$now" != "$last" ]; then
      say "$where: $now"
      last=$now
    fi
    sleep 0.5
  done
  return 2
}

# --ums: the disk is up: what can be done with it, then the wait for Enter (or --ums-seconds; the end of the input
# counts as Enter) while the driver's status and the port are watched (the export ending, the disk gone: 1). That is a
# request only: then sync, and while anything holds the disk (disk_holders: a mount, a holder, an open file, a process
# that cannot be checked) the end waits, what holds it printed, checked again every 2 s
ums_session() {
  local end answer rc holders line
  echo "This computer can now write the card in the scope. ram-boot itself initiates no write: U-Boot's gadget writes"
  echo "the sectors this computer sends; what writes is what you run on /dev/$disk. With its guards (the stock card and"
  echo "copies of it refused unless told --replace-stock-copy with the stock card's identity record, boot-region magics,"
  echo "a mounted or held card refused), and asking before it writes:"
  echo "  nix run .#flash-card -- --from-backup stock-card.img /dev/$disk                        a spare card: the full card image"
  echo "  nix run .#flash-card -- --from-backup stock-card.img --replace-stock-copy /dev/$disk   a copy of the stock card in the slot"
  echo "Anything else (dd, a partitioner) bypasses every one of those guards. When done: sync and unmount on this"
  echo "computer, then end the disk here; the end waits while anything still holds /dev/$disk."
  if [ -n "$umsseconds" ]; then
    end=$((SECONDS + umsseconds))
    say "the disk stays up for $umsseconds s (--ums-seconds), then the end is asked for"
  else
    say "press Enter when this computer is done with /dev/$disk: the end is asked for then"
  fi
  while true; do
    if status_failed; then
      say "the export ended on the scope's side: ${ums_status#failed: }"
      return 1
    fi
    if [ -z "$(usb_blocks_at "$port")" ]; then
      say "/dev/$disk is gone from $where ($(port_now))"
      return 1
    fi
    if [ -n "$umsseconds" ]; then
      [ $SECONDS -lt $end ] || break
      sleep 1
    else
      rc=0
      read -r -t 1 answer || rc=$?
      # over 128: the second passed; 0: Enter; 1: the end of the input, which asks for the end too
      [ $rc -gt 128 ] || break
    fi
  done
  say "the end was asked for: sync, then the disk must be idle"
  while true; do
    sync
    holders=$(disk_holders "$disk")
    [ -n "$holders" ] || return 0
    say "/dev/$disk is still in use; the end waits (checked again in 2 s):"
    while read -r line; do echo "  $line"; done <<< "$holders"
    case "$holders" in
      *unchecked:*) echo "  (a process that cannot be checked counts as using the disk: run this tool as root to check every process)" ;;
    esac
    sleep 2
    if status_failed; then
      say "the export ended on the scope's side: ${ums_status#failed: }"
      return 1
    fi
    if [ -z "$(usb_blocks_at "$port")" ]; then
      say "/dev/$disk is gone from $where ($(port_now))"
      return 1
    fi
  done
}

# --ums: asks the driver for the end (a ctrl-c, U-Boot's prompt, reset) and waits for its "ended" (0) or "failed:"
# (1, ums_status)
end_ums() {
  local end=$((SECONDS + 40))
  touch "$listener_dir/end"
  say "ending the export: ctrl-c, then reset"
  while [ $SECONDS -lt $end ]; do
    if grep -q '^ended' "$listener_dir/status" 2> /dev/null; then return 0; fi
    if status_failed; then return 1; fi
    kill -0 "$listener_pid" 2> /dev/null || die_recover "the listener ended before U-Boot answered the ctrl-c"
    sleep 0.5
  done
  ums_status="failed: no 'ended' from the driver within 40 s of the end request"
  return 1
}

# one ping, quietly; prints "answers", "no answer" or why it cannot be tried
ping_once() {
  local out
  if out=$(ping -n -c 1 -W 1 "$1" 2>&1); then
    echo "answers"
  else
    case "$out" in
      *"not permitted"*) echo "ping not permitted on this computer" ;;
      *"unknown host"* | *"Name or service not known"* | *"Temporary failure"*) echo "name not resolved" ;;
      *) echo "no answer" ;;
    esac
  fi
}

# OOS's web page at $1 (port 8080, the title of OOS's web remote): "OOS" when it is there, nothing otherwise. Stock
# Android serves no such page; a ping cannot tell the two apart
oos_page() {
  local page
  page=$(curl -s -m 3 --max-filesize 1000000 "http://$1:8080/" 2> /dev/null) || return 0
  case "$page" in *"<title>OOS remote</title>"*) echo OOS ;; esac
}

# after the hand-over: the port and pings of HOST (stock's address) and of U-Boot's leased address ($1), for --watch
# seconds, changes reported, and OOS's web page asked of an address that answers. A ping is reachability only: U-Boot
# takes the unit's Ethernet address from the card's vendor storage, so a DHCP server that keys its leases on it gives
# U-Boot stock's address too, and a stock system back after a reset answers at the same address as OOS with that
# address would. Sets host_answered when HOST answered once, oos_at to the first address that served OOS's web page
watch_after_boot() {
  local last="" now p1 p2 w1="" w2="" end=$((SECONDS + watch))
  host_answered="" oos_at=""
  while [ $SECONDS -lt $end ]; do
    p1=$(ping_once "$hostname")
    p2=$(ping_once "$1")
    [ "$p1" != answers ] || host_answered=1
    if [ -z "$oos_at" ]; then
      [ "$p1" != answers ] || w1=$(oos_page "$hostname")
      [ "$p2" != answers ] || w2=$(oos_page "$1")
      if [ -n "$w1" ]; then oos_at=$hostname; elif [ -n "$w2" ]; then oos_at=$1; fi
    fi
    now="$(port_now); ping $hostname: $p1; ping $1 (U-Boot's lease): $p2"
    [ -z "$oos_at" ] || now="$now; OOS's web page at $oos_at"
    if [ "$now" != "$last" ]; then
      say "$where: $now"
      last=$now
    fi
    sleep 1
  done
}

read_back() {
  local r addr
  for r in 0 1 2 3; do
    addr=$(printf '0x%08x' $((0xff320300 + 4 * r)))
    io_read "$addr"
    case $r in
      0) echo "  OS_REG0 ($addr) = 0x$REPLY  (boot-mode register: the mask ROM request, consumed)" ;;
      1) echo "  OS_REG1 ($addr) = 0x$REPLY  (the trace's marker, if the uploaded U-Boot carries it: --markers)" ;;
      *) echo "  OS_REG$r ($addr) = 0x$REPLY  (the DRAM init's geometry, not a marker)" ;;
    esac
  done
}

main() {
  local answer rc=0 ums_start
  parse_args "$@"
  if [ -n "$inmaskrom" ]; then
    expect_maskrom || die "no mask ROM device ($MASKROM) on this computer's USB"
    say "the unit is in mask ROM at $where: the entry step is skipped"
  else
    find_rigol
    say "the Rigol device $rigol_id is at $where"
    check_android
  fi
  if [ -n "$ums" ]; then
    echo "ram-boot: this tool writes nothing to any card; in --ums mode this computer can (below). The scope at $host is"
    echo "reset into the RK3399's mask ROM, then"
  else
    echo "ram-boot: nothing is written to any card. The scope at $host is reset into the RK3399's mask ROM, then"
  fi
  echo "  0x471 (DRAM init, SRAM): $usb471"
  echo "  0x472 (SPL + u-boot.itb): $usb472"
  echo "are transferred over USB at $where and run from RAM. A stage that stalls needs a power cycle (the"
  echo "request in OS_REG0 survives a software reset); stock then starts from its card as before."
  if [ -n "$netconsole" ]; then
    echo "U-Boot's console output is expected on UDP port $NCPORT (broadcast; this computer's firewall must let it in)."
  else
    echo "No listener for U-Boot's console over Ethernet ($no_netconsole_reason)."
  fi
  if [ -n "$image" ]; then
    echo "--boot: U-Boot stops at its prompt and this tool types at it over the network console: it fetches"
    echo "  $image ($image_size bytes, the image $image_len: $image_kind)"
    echo "by TFTP from this computer (UDP port $tftpport, this computer's firewall must let it in too) under the fixed name"
    echo "'$WIRE_NAME', checks it as the card's boot script does and starts it with booti. This image is meant for $image_card."
    echo "The boot loader writes nothing. OOS itself, once up, does to the card in the slot what it does when started from"
    echo "it: /rigol mounted read-only (noload); oosdata mounted (the full card's image refuses one without a file system,"
    echo "the side-install's formats its 16 MiB area only when it is all zero); the full card's image resets the start"
    echo "count in oos-boot, the side-install's puts the stock boot selector back if it reads OOSK (KRNL left alone, any"
    echo "other magic refused): see docs/bringup.md, \"How to RAM boot\"."
  fi
  if [ -n "$ums" ]; then
    echo "--ums: U-Boot stops at its prompt and this tool types '$UMS_COMMAND' at it over the network console: the card in"
    echo "the scope becomes a USB disk of this computer at $where (identity $UMS_ID), whole, until this tool"
    echo "types ctrl-c and reset (asked for by Enter here${umsseconds:+, or after $umsseconds s}, done once nothing holds the disk)."
    echo "While it is up, this computer CAN WRITE THAT CARD: whatever you run on the disk does (flash-card with its guards;"
    echo "dd without any); this tool initiates no write. DISABLE THE DESKTOP AUTOMOUNTER FIRST (udisks; GNOME:"
    echo "gsettings set org.gnome.desktop.media-handling automount false): a read-write automount could change the card"
    echo "before you see the disk. Run this tool as root: ending the export needs every process checked for open files."
    echo "Afterwards the scope starts what the card holds then. Nothing of this mode has run on a unit: see docs/bringup.md,"
    echo "\"How to RAM boot\"."
  fi
  if [ -z "$yes" ]; then
    printf 'Type yes to go on: '
    read -r answer || answer=""
    [ "$answer" = yes ] || {
      echo "nothing done"
      exit 1
    }
  fi
  trap cleanup EXIT
  start_tftpd
  start_listener
  [ -n "$inmaskrom" ] || enter_maskrom
  say "mask ROM at $where"
  upload --sram "$usb471" 30
  say "0x471 transferred ($(stat -c %s "$usb471") bytes); the DRAM init should run now"
  sleep 1
  upload --dram "$usb472" 60
  if [ -n "$image" ]; then
    say "0x472 transferred ($(stat -c %s "$usb472") bytes); SPL should run now; waiting for U-Boot over the network (up to $boottimeout s)"
    watch_boot
    case "$boot_status" in
      "started "*)
        # "started ADDRESS MILESTONE"
        read -r _ boot_addr boot_milestone <<< "$boot_status"
        case "$boot_milestone" in
          kernel-started) say "U-Boot handed over: 'Starting kernel ...' was its last line, then the network console fell silent (U-Boot is gone)." ;;
          *) say "U-Boot handed over as far as can be told: the script asked for booti ('OOS: starting the image of tftp'), then the network console fell silent; no 'Starting kernel ...' line was seen." ;;
        esac
        echo "Whether Linux runs is not known from here: the panel (the kernel's console in U-Boot's font, then OOS) or"
        echo "OOS's web page is the evidence; a ping only says that an address answers, OOS or a stock system back after a"
        echo "reset alike. Watching the USB port, pinging, and asking an address that answers for OOS's web page for $watch s."
        watch_after_boot "$boot_addr"
        if [ -n "$oos_at" ]; then
          say "done: OOS's web page answered at $oos_at after the hand-over: OOS runs and its network is up. Nothing was written by the boot loader. $RECOVER"
        elif [ -n "$host_answered" ]; then
          say "done: $hostname answered a ping after the hand-over, but served no OOS web page: whether OOS or stock (back after a reset) answered is not known from a ping; the panel tells. Nothing was written by the boot loader. $RECOVER"
        else
          say "done: no ping answer at $hostname within $watch s (OOS may have another address: the panel and OOS's web page tell). Nothing was written by the boot loader. $RECOVER"
        fi
        exit 0
        ;;
      *)
        say "the image did not start: ${boot_status#failed: }"
        echo "U-Boot may still be at its prompt (its console over Ethernet shows it), or a stage stalled. $RECOVER" >&2
        exit 1
        ;;
    esac
  fi
  if [ -n "$ums" ]; then
    say "0x472 transferred ($(stat -c %s "$usb472") bytes); SPL should run now; waiting for U-Boot over the network (up to $boottimeout s)"
    if ! watch_ums; then
      say "the card was not exported: ${ums_status#failed: }"
      echo "U-Boot may still be at its prompt (its console over Ethernet shows it), or a stage stalled. Nothing was written. $RECOVER" >&2
      exit 1
    fi
    say "U-Boot exports the card in the scope: $ums_sectors sectors, $((ums_sectors * 512)) bytes ($(((ums_sectors * 512 + 500000000) / 1000000000)) GB); waiting for the disk at $where (up to $DISK_TIMEOUT s)"
    rc=0
    wait_disk || rc=$?
    case "$rc" in
      1)
        say "the export ended on the scope's side: ${ums_status#failed: }"
        echo "U-Boot may be at its prompt (its console over Ethernet shows it). Nothing was written. $RECOVER" >&2
        exit 1
        ;;
      2 | 3)
        [ "$rc" = 3 ] ||
          say "no block device appeared at $where within $DISK_TIMEOUT s (there now: $(port_now)): the cable, this computer's USB?"
        if end_ums; then
          say "ctrl-c and reset typed: the scope starts what the card holds. Nothing was written."
        else
          say "${ums_status#failed: }"
          echo "$RECOVER" >&2
        fi
        exit 1
        ;;
    esac
    ums_start=$SECONDS
    say "the card in the scope is /dev/$disk on this computer ($disk_bytes bytes; USB $disk_id at $where)"
    rc=0
    ums_session || rc=$?
    if [ "$rc" != 0 ]; then
      echo "U-Boot may be at its prompt (its console over Ethernet shows it) or still exporting. What this computer wrote" >&2
      echo "to /dev/$disk before is on the card as far as it was flushed. $RECOVER" >&2
      exit 1
    fi
    if ! end_ums; then
      say "${ums_status#failed: }"
      echo "The card may still be exported as /dev/$disk; what was flushed is on it. $RECOVER" >&2
      exit 1
    fi
    say "ctrl-c and reset typed after $((SECONDS - ums_start)) s: the scope starts what the card holds now (stock from the stock card or a copy of it, OOS from a full card); watching $where for $watch s"
    if watch_port; then
      say "stock Android is back; reading PMUGRF OS_REG0..3"
      read_back
    else
      say "no ADB after $watch s; at the port: '$(usb_at "$port")' (a full card starts OOS, which has no ADB: the panel and OOS's web page tell)"
    fi
    say "done: /dev/$disk was the card in the scope; this tool wrote nothing to it."
    exit 0
  fi
  say "0x472 transferred ($(stat -c %s "$usb472") bytes); SPL should run now; watching for $watch s"
  if watch_port; then
    say "stock Android is back; reading PMUGRF OS_REG0..3"
    read_back
  else
    say "no ADB after $watch s; at the port: '$(usb_at "$port")'"
    echo "Either U-Boot is still running (the panel, UART2 or the console over Ethernet shows it; the default boot" >&2
    echo "command resets after 10 s), or a stage stalled. $RECOVER" >&2
    echo "A traced U-Boot (--uboot) that failed would have reset by itself; 'ram-boot --markers' explains OS_REG1 then." >&2
    exit 1
  fi
}
