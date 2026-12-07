# The full card's U-Boot reads a USB keyboard on the front ports at its prompt (oos.uboot.usbKeyboard, on by default;
# boards/mho900/u-boot/usb-keyboard.nix), read from the u-boot.itb that goes on the card: its control device tree
# enables DWC3 #1 (usb@fe900000) as a host on u2phy1's OTG port and tcphy1, with the port supply, and leaves DWC3 #0
# (usb@fe800000, the rear port, the kernel's; a peripheral only in the RAM-only ums mode, uboot-ums.nix) and the
# EHCI/OHCI pairs disabled, adding no dtc warning to the tree;
# U-Boot proper has the drivers that bind them; `preboot` starts USB before a 2 s boot delay and stdin lists the
# keyboard. With the option off, and in the RAM-only U-Boot (oos.uboot.ramOnly), none of it: no host controller in the
# tree, no USB drivers or command, no `usb start`; stdin names UART2 alone (the card's without the keyboard: no
# `preboot` at all) or UART2 and the network console (the RAM-only one in both its modes, whose `preboot` is `dhcp`, in
# the prompt mode followed by the ready line: uboot-netconsole.nix);
# the card's U-Boot without the keyboard is the one with it minus these. No hardware: this shows what is built, not
# that a keyboard types.
{
  lib,
  hostPkgs,
  system,
}:
let
  variant = m: (system.extendModules { modules = [ m ]; }).config;
  default = system.config;
  without = variant { oos.uboot.usbKeyboard = false; };
  ramOnly = variant { oos.uboot.ramOnly = "print-and-reset"; };
  ramPrompt = variant { oos.uboot.ramOnly = "prompt"; };
  # a RAM-only U-Boot cannot have the keyboard, in either mode
  refused =
    mode:
    !(builtins.tryEval
      (variant {
        oos.uboot.ramOnly = mode;
        oos.uboot.usbKeyboard = true;
      }).system.build.uboot.drvPath
    ).success;
in
assert default.oos.uboot.usbKeyboard;
assert !without.oos.uboot.usbKeyboard;
assert !ramOnly.oos.uboot.usbKeyboard && !ramPrompt.oos.uboot.usbKeyboard;
assert refused "print-and-reset" && refused "prompt";
assert lib.elem "# CONFIG_USB_KEYBOARD is not set" ramPrompt.oos.uboot.config;
assert lib.elem "CONFIG_USB_KEYBOARD=y" default.oos.uboot.config;
assert lib.elem "# CONFIG_USB_KEYBOARD is not set" without.oos.uboot.config;
assert lib.elem "# CONFIG_USB_KEYBOARD is not set" ramOnly.oos.uboot.config;
hostPkgs.runCommand "check-uboot-usb-keyboard"
  {
    nativeBuildInputs = [
      hostPkgs.dtc
      hostPkgs.ubootTools
      hostPkgs.binutils
    ];
  }
  ''
    set -euo pipefail
    extract() {
      local n
      dumpimage -l $1/u-boot.itb > $2.fit
      n=$(sed -nE 's/^ Image ([0-9]+) \(fdt-1\)$/\1/p' $2.fit)
      [ -n "$n" ] || { cat $2.fit; echo "no fdt-1 in $1/u-boot.itb"; exit 1; }
      dumpimage -T flat_dt -p 0 -o $2.bin $1/u-boot.itb > /dev/null
      dumpimage -T flat_dt -p "$n" -o $2.dtb $1/u-boot.itb > /dev/null
      strings $2.bin > $2.strings
    }
    extract ${default.system.build.uboot} with
    extract ${without.system.build.uboot} without
    extract ${ramOnly.system.build.uboot} ram
    extract ${ramPrompt.system.build.uboot} prompt

    status() {
      local dtb=$1 node=$2 want=$3 got
      got=$(fdtget -t s $dtb $node status 2> /dev/null) || got=absent
      [ "$got" = "$want" ] || { echo "$dtb: $node is $got, expected $want"; exit 1; }
    }
    host=/usb@fe900000
    otg=/usb@fe800000
    u2phy1=/syscon@ff770000/usb2phy@e460
    tcphy1=/phy@ff800000
    legacy="/usb@fe380000 /usb@fe3a0000 /usb@fe3c0000 /usb@fe3e0000"

    # the card's U-Boot with the keyboard
    status with.dtb $host okay
    status with.dtb $host/usb@fe900000 okay
    [ "$(fdtget -t s with.dtb $host/usb@fe900000 dr_mode)" = host ] || { echo "DWC3 #1 is not a host"; exit 1; }
    status with.dtb $u2phy1 okay
    status with.dtb $u2phy1/otg-port okay
    status with.dtb $tcphy1 okay
    # the controller's PHYs: u2phy1's OTG port and tcphy1's USB 3 port
    [ "$(fdtget with.dtb $host/usb@fe900000 phys)" = "$(fdtget with.dtb $u2phy1/otg-port phandle) $(fdtget with.dtb $tcphy1/usb3-port phandle)" ] \
      || { echo "DWC3 #1's PHYs are not u2phy1's OTG port and tcphy1"; exit 1; }
    [ "$(fdtget with.dtb $u2phy1/otg-port phy-supply)" = "$(fdtget with.dtb /regulator-vcc5v0-host phandle)" ] \
      || { echo "the port supply is not vcc5v0_host"; exit 1; }
    [ "$(fdtget -t s with.dtb /regulator-vcc5v0-host regulator-name)" = vcc5v0_host ]
    fdtget with.dtb /regulator-vcc5v0-host regulator-always-on > /dev/null || { echo "vcc5v0_host is not always on"; exit 1; }
    echo "with the keyboard: DWC3 #1 a host on u2phy1's OTG port and tcphy1, supplied by vcc5v0_host"
    # the rear port and the EHCI/OHCI pairs: disabled, for every variant
    for d in with without ram prompt; do
      status $d.dtb $otg disabled
      status $d.dtb $otg/usb@fe800000 disabled
      status $d.dtb /syscon@ff770000/usb2phy@e450 disabled
      status $d.dtb /phy@ff7c0000 disabled
      for n in $legacy; do status $d.dtb $n disabled; done
      status $d.dtb $u2phy1/host-port disabled
      # nothing of USB in SPL: no bootph property on the controller or its PHYs
      for n in $host $host/usb@fe900000 $u2phy1 $u2phy1/otg-port $tcphy1; do
        for p in bootph-all bootph-pre-ram bootph-some-ram bootph-pre-sram; do
          ! fdtget $d.dtb $n $p > /dev/null 2>&1 || { echo "$d: $n has $p"; exit 1; }
        done
      done
    done
    echo "every variant: DWC3 #0 (the rear port), tcphy0, u2phy0 and the EHCI/OHCI controllers disabled; no USB node in SPL"

    # dtc on the trees without binman's templates: the keyboard's nodes add no warning to the tree without them (both
    # carry upstream rk3399-base.dtsi's usb@fe800000 and usb@fe900000 with an empty `ranges`, which dtc's
    # unit_address_vs_reg check counts as none, as it does for the kernel's tree)
    warnings() {
      cp $1.dtb $1.plain.dtb
      chmod u+w $1.plain.dtb
      fdtput -r $1.plain.dtb /binman
      dtc -I dtb -O dts -o /dev/null $1.plain.dtb 2> $1.dtc || { cat $1.dtc; exit 1; }
      sort $1.dtc
    }
    diff <(warnings without) <(warnings with) > dtc.diff \
      || { cat dtc.diff; echo "the keyboard's nodes change dtc's warnings"; exit 1; }
    ! grep -E "/(usb2phy@e460|phy@ff800000|regulator-vcc5v0-host)" with.dtc || { echo "dtc warns about the keyboard's nodes"; exit 1; }
    echo "dtc: no warning added by the keyboard's nodes"

    # the drivers, by their names in U-Boot proper's driver list
    for d in dwc3-generic-wrapper dwc3-generic-host usb_hub usb_kbd rockchip_usb2phy rockchip_usb2phy_port rockchip_typec_phy rockchip_tcphy_usb3_port regulator_fixed; do
      grep -qx "$d" with.strings || { echo "U-Boot proper has no driver $d"; exit 1; }
      echo "driver $d: linked"
    done
    # the configuration and the default environment: USB started before the boot delay, the keyboard in stdin
    for o in CONFIG_USB_XHCI_HCD=y CONFIG_USB_DWC3_GENERIC=y CONFIG_USB_KEYBOARD=y CONFIG_CMD_USB=y CONFIG_USE_PREBOOT=y 'CONFIG_PREBOOT="usb start"' CONFIG_BOOTDELAY=2 '# CONFIG_USB_GADGET is not set' '# CONFIG_DM_USB_GADGET is not set' '# CONFIG_USB_STORAGE is not set' '# CONFIG_SPL_DM_USB is not set' '# CONFIG_SPL_USB_HOST is not set' '# CONFIG_USB_EHCI_HCD is not set' '# CONFIG_USB_OHCI_HCD is not set'; do
      grep -qx -- "$o" ${default.system.build.uboot}/.config || { echo "the card's U-Boot lacks '$o'"; exit 1; }
    done
    for v in 'stdin=serial,usbkbd' 'preboot=usb start' 'bootdelay=2'; do
      grep -qx "$v" with.strings || { echo "the default environment lacks '$v'"; exit 1; }
      echo "environment: $v"
    done
    # the keyboard driver's console device, the one stdin's usbkbd names
    grep -qx usbkbd with.strings || { echo "U-Boot proper has no usbkbd console device"; exit 1; }

    # without the keyboard, and the RAM-only U-Boot (both modes): no host controller, no USB code, no `usb start`; stdin
    # names UART2 alone, or UART2 and the network console in the RAM-only one (the board header rigol-mho900.h leaves
    # the console variables to the environment file)
    for d in without ram prompt; do
      status $d.dtb $host disabled
      status $d.dtb $host/usb@fe900000 disabled
      status $d.dtb $u2phy1 disabled
      status $d.dtb $tcphy1 disabled
      ! fdtget $d.dtb /regulator-vcc5v0-host compatible > /dev/null 2>&1 || { echo "$d: vcc5v0_host described"; exit 1; }
      for s in usb_kbd usbkbd dwc3-generic-host dwc3-generic-wrapper rockchip_typec_phy 'preboot=usb start' 'usb start'; do
        ! grep -qx "$s" $d.strings || { echo "$d: U-Boot proper has '$s'"; exit 1; }
      done
      ! grep -q 'usbkbd' $d.strings || { echo "$d: stdin names usbkbd"; exit 1; }
    done
    grep -qx 'stdin=serial' without.strings || { echo "without: stdin does not name UART2 alone"; exit 1; }
    grep -qx 'stdin=serial,nc' ram.strings || { echo "ram: stdin does not name UART2 and the network console"; exit 1; }
    grep -qx 'stdin=serial,nc' prompt.strings || { echo "prompt: stdin does not name UART2 and the network console"; exit 1; }
    for c in ${without.system.build.uboot}/.config ${ramOnly.system.build.uboot}/.config ${ramPrompt.system.build.uboot}/.config; do
      ! grep -qE '^CONFIG_(USB_XHCI_HCD|USB_KEYBOARD|CMD_USB|USB_HOST|DM_USB)=y' $c \
        || { echo "$c has USB host code"; exit 1; }
    done
    grep -qx '# CONFIG_USE_PREBOOT is not set' ${without.system.build.uboot}/.config || { echo "the card's U-Boot without the keyboard has a preboot"; exit 1; }
    grep -qx 'CONFIG_PREBOOT="dhcp"' ${ramOnly.system.build.uboot}/.config || { echo "the RAM-only preboot is not dhcp alone"; exit 1; }
    grep -qx 'CONFIG_PREBOOT="dhcp; run oos_ready"' ${ramPrompt.system.build.uboot}/.config || { echo "the prompt mode's preboot is not dhcp and the ready line"; exit 1; }
    echo "without the keyboard and RAM-only: no host controller, no USB code, no usb start, no usbkbd device"
    # the card's U-Boot without the keyboard differs from the one with it in the keyboard's symbols (USB, keyboards,
    # the console device removal they select, preboot, the Type-C PHY) and the boot delay only
    diff <(grep CONFIG_ ${default.system.build.uboot}/.config) <(grep CONFIG_ ${without.system.build.uboot}/.config) > cfg.diff || true
    usb='CONFIG_((SPL_)?(DM_)?USB[A-Z0-9_]*|CMD_USB|SYS_USB_EVENT_POLL[A-Z0-9_]*|[A-Z0-9_]*KEYB[A-Z0-9_]*|(SPL_)?SYS_STDIO_DEREGISTER|(USE_)?PREBOOT(_DEFINED)?|PHY_ROCKCHIP_TYPEC|BOOTDELAY)[= ]'
    if grep -E '^[<>]' cfg.diff | grep -vE "^[<>] (# )?$usb"; then
      echo "the keyboard changes the configuration beyond USB and the boot delay"; exit 1
    fi
    grep -q '^< CONFIG_BOOTDELAY=2' cfg.diff && grep -q '^> CONFIG_BOOTDELAY=1' cfg.diff \
      || { cat cfg.diff; echo "the boot delay is not 2 s with the keyboard and 1 s without"; exit 1; }
    # SPL is the same with and without the keyboard: its code byte for byte, and its pruned device tree in every node,
    # property and value but the phandle numbers (dtc numbers the whole tree, and the regulator node shifts them)
    spl() {
      local off
      off=$(grep -obUaP '\xd0\x0d\xfe\xed' $1/u-boot-spl.bin | head -1 | cut -d: -f1)
      [ -n "$off" ] || { echo "$1: no device tree in SPL"; exit 1; }
      echo $off > $2.off
      head -c $off $1/u-boot-spl.bin > $2.code
      tail -c +$((off + 1)) $1/u-boot-spl.bin > $2.spl.dtb
      dtc -I dtb -O dts -q $2.spl.dtb | sed -E 's/<[^>]*>/<>/g' > $2.spl.dts
    }
    spl ${default.system.build.uboot} with
    spl ${without.system.build.uboot} without
    cmp with.off without.off > /dev/null && cmp with.code without.code || { echo "the keyboard changes SPL's code"; exit 1; }
    diff with.spl.dts without.spl.dts || { echo "the keyboard changes SPL's device tree"; exit 1; }
    ! grep -qE 'usb|phy@ff800000|regulator-vcc5v0-host' with.spl.dts || { echo "a USB node in SPL's device tree"; exit 1; }
    echo "SPL: the same code and tree with and without the keyboard, no USB node"

    mkdir $out
    cp with.fit with.dtc cfg.diff $out/
  ''
