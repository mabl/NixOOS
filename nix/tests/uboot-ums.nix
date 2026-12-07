# The ums mode of the RAM-only U-Boot (oos.uboot.ramOnly = "ums": what nix run .#ram-boot -- --ums uploads;
# boards/mho900/u-boot/usb-gadget.nix), read from its u-boot.itb: it is the prompt mode (uboot-netconsole.nix) with
# U-Boot's mass storage gadget on the rear port and nothing else: its control device tree enables DWC3 #0
# (usb@fe800000) as a peripheral at high speed on u2phy0's OTG port alone (tcphy0 disabled), with no bootph property,
# leaves the front ports' host (DWC3 #1) and the EHCI/OHCI pairs disabled, and adds no dtc warning; U-Boot proper has
# the peripheral glue, the USB 2.0 PHY driver, the composite download gadget with the mass storage function and the
# `ums` command, the identity 2207:0010 "OOS RAM boot" (U-Boot's Rockchip fixup gives the ums gadget product 0x0010; not
# the mask ROM's 2207:330c), no rockusb, fastboot or USB host
# (no XHCI, no `usb start`, no keyboard), nothing of USB in SPL; its configuration differs from the prompt mode's in
# the gadget's symbols only, its default environment is the prompt mode's (the same text: no card access of its own,
# the ready line, the RAM boot's command), SPL and the DRAM init stage are the prompt mode's byte for byte, and the
# mode is refused without the network console or with the keyboard and evaluates no card image. The card's U-Boot and
# the other RAM-only modes have no gadget. No hardware: this shows what is built, not that a disk appears.
{
  lib,
  hostPkgs,
  system,
}:
let
  variant = m: (system.extendModules { modules = [ m ]; }).config;
  default = system.config;
  ramPrompt = variant { oos.uboot.ramOnly = "prompt"; };
  ramUms = variant { oos.uboot.ramOnly = "ums"; };
  # the ums mode with other U-Boot options: refused
  refused =
    m:
    !(builtins.tryEval
      (variant {
        oos.uboot = {
          ramOnly = "ums";
        }
        // m;
      }).system.build.uboot.drvPath
    ).success;
in
assert ramUms.oos.uboot.netconsole.enable && !ramUms.oos.uboot.usbKeyboard;
assert refused { netconsole.enable = false; };
assert refused { usbKeyboard = true; };
assert !(builtins.tryEval ramUms.system.build.sdImage.drvPath).success;
assert lib.elem "CONFIG_USB_GADGET=y" ramUms.oos.uboot.config;
assert lib.elem "CONFIG_CMD_USB_MASS_STORAGE=y" ramUms.oos.uboot.config;
assert lib.elem ''CONFIG_PREBOOT="dhcp; run oos_ready"'' ramUms.oos.uboot.config;
assert lib.elem "CONFIG_BOOTDELAY=-1" ramUms.oos.uboot.config;
assert lib.elem "# CONFIG_USB_GADGET is not set" ramPrompt.oos.uboot.config;
assert lib.elem "# CONFIG_USB_GADGET is not set" default.oos.uboot.config;
hostPkgs.runCommand "check-uboot-ums"
  {
    nativeBuildInputs = [
      hostPkgs.dtc
      hostPkgs.ubootTools
      hostPkgs.binutils
    ];
  }
  ''
    set -euo pipefail
    u=${ramUms.system.build.uboot}
    p=${ramPrompt.system.build.uboot}
    d=${default.system.build.uboot}
    extract() {
      local n
      dumpimage -l $1/u-boot.itb > $2.fit
      n=$(sed -nE 's/^ Image ([0-9]+) \(fdt-1\)$/\1/p' $2.fit)
      [ -n "$n" ] || { cat $2.fit; echo "no fdt-1 in $1/u-boot.itb"; exit 1; }
      dumpimage -T flat_dt -p 0 -o $2.bin $1/u-boot.itb > /dev/null
      dumpimage -T flat_dt -p "$n" -o $2.dtb $1/u-boot.itb > /dev/null
      strings $2.bin > $2.strings
    }
    extract $u ums
    extract $p prompt
    extract $d card

    status() {
      local dtb=$1 node=$2 want=$3 got
      got=$(fdtget -t s $dtb $node status 2> /dev/null) || got=absent
      [ "$got" = "$want" ] || { echo "$dtb: $node is $got, expected $want"; exit 1; }
    }
    otg=/usb@fe800000
    host=/usb@fe900000
    u2phy0=/syscon@ff770000/usb2phy@e450
    tcphy0=/phy@ff7c0000
    legacy="/usb@fe380000 /usb@fe3a0000 /usb@fe3c0000 /usb@fe3e0000"

    # the rear port as a peripheral at high speed on u2phy0's OTG port alone
    status ums.dtb $otg okay
    status ums.dtb $otg/usb@fe800000 okay
    [ "$(fdtget -t s ums.dtb $otg/usb@fe800000 dr_mode)" = peripheral ] || { echo "DWC3 #0 is not a peripheral"; exit 1; }
    [ "$(fdtget -t s ums.dtb $otg/usb@fe800000 maximum-speed)" = high-speed ] || { echo "DWC3 #0 is not limited to high speed"; exit 1; }
    [ "$(fdtget ums.dtb $otg/usb@fe800000 phys)" = "$(fdtget ums.dtb $u2phy0/otg-port phandle)" ] || { echo "DWC3 #0's PHYs are not u2phy0's OTG port alone"; exit 1; }
    [ "$(fdtget -t s ums.dtb $otg/usb@fe800000 phy-names)" = usb2-phy ] || { echo "phy-names is not usb2-phy alone"; exit 1; }
    status ums.dtb $u2phy0 okay
    status ums.dtb $u2phy0/otg-port okay
    status ums.dtb $u2phy0/host-port disabled
    status ums.dtb $tcphy0 disabled
    ! fdtget ums.dtb $u2phy0/otg-port phy-supply > /dev/null 2>&1 || { echo "a supply on the OTG port: the host supplies VBUS"; exit 1; }
    # the host side stays off
    status ums.dtb $host disabled
    status ums.dtb $host/usb@fe900000 disabled
    status ums.dtb /syscon@ff770000/usb2phy@e460 disabled
    status ums.dtb /phy@ff800000 disabled
    for n in $legacy; do status ums.dtb $n disabled; done
    for n in $otg $otg/usb@fe800000 $u2phy0 $u2phy0/otg-port; do
      for pr in bootph-all bootph-pre-ram bootph-some-ram bootph-pre-sram; do
        ! fdtget ums.dtb $n $pr > /dev/null 2>&1 || { echo "$n has $pr"; exit 1; }
      done
    done
    # the prompt mode and the card's U-Boot: the rear port disabled
    for v in prompt card; do
      status $v.dtb $otg disabled
      status $v.dtb $otg/usb@fe800000 disabled
      status $v.dtb $u2phy0 disabled
    done
    echo "ums: DWC3 #0 a peripheral at high speed on u2phy0's OTG port, tcphy0 and the host off, nothing in SPL"

    warnings() {
      cp $1.dtb $1.plain.dtb
      chmod u+w $1.plain.dtb
      fdtput -r $1.plain.dtb /binman
      dtc -I dtb -O dts -o /dev/null $1.plain.dtb 2> $1.dtc || { cat $1.dtc; exit 1; }
      sort $1.dtc
    }
    diff <(warnings prompt) <(warnings ums) > dtc.diff || { cat dtc.diff; echo "the gadget's nodes change dtc's warnings"; exit 1; }
    echo "dtc: no warning added by the gadget's nodes"

    # the drivers and the gadget in U-Boot proper, its identity, the command; nothing of a host or of rockusb
    for s in dwc3-generic-wrapper dwc3-generic-peripheral rockchip_usb2phy rockchip_usb2phy_port usb_dnl_ums 'OOS RAM boot' 'USB download gadget' 'Use the UMS [USB Mass Storage]'; do
      grep -qxF "$s" ums.strings || { echo "the ums U-Boot proper lacks '$s'"; exit 1; }
      echo "linked: $s"
    done
    for s in dwc3-generic-host usb_kbd usbkbd usb_hub rockchip_typec_phy 'usb start' usb_dnl_rockusb rockusb fastboot; do
      ! grep -qxF "$s" ums.strings || { echo "the ums U-Boot proper has '$s'"; exit 1; }
    done
    for o in CONFIG_USB_GADGET=y CONFIG_DM_USB_GADGET=y CONFIG_USB_GADGET_DOWNLOAD=y CONFIG_USB_FUNCTION_MASS_STORAGE=y CONFIG_CMD_USB_MASS_STORAGE=y CONFIG_USB_DWC3=y CONFIG_USB_DWC3_GENERIC=y CONFIG_USB_DWC3_GADGET=y CONFIG_PHY_ROCKCHIP_INNO_USB2=y CONFIG_USB_GADGET_VENDOR_NUM=0x2207 CONFIG_USB_GADGET_PRODUCT_NUM=0x0010 'CONFIG_USB_GADGET_MANUFACTURER="OOS RAM boot"' CONFIG_BOOTDELAY=-1 'CONFIG_PREBOOT="dhcp; run oos_ready"' CONFIG_NETCONSOLE=y '# CONFIG_CMD_UMS_ABORT_KEYED is not set' '# CONFIG_USB_FUNCTION_ROCKUSB is not set' '# CONFIG_USB_XHCI_HCD is not set' '# CONFIG_SPL_DM_USB is not set' '# CONFIG_SPL_USB_GADGET is not set' '# CONFIG_PHY_ROCKCHIP_TYPEC is not set'; do
      grep -qxF -- "$o" $u/.config || { echo "the ums configuration lacks '$o'"; exit 1; }
    done
    ! grep -qE '^CONFIG_(USB_XHCI_HCD|USB_HOST|CMD_USB|USB_KEYBOARD|CMD_ROCKUSB|USB_FUNCTION_ROCKUSB|USB_FUNCTION_FASTBOOT|SPL_DM_USB|SPL_USB_GADGET)=y' $u/.config || { echo "the ums configuration has a USB host, rockusb, fastboot or SPL USB"; exit 1; }
    # not the mask ROM's identity, which the tool watches for and xrock opens; and the product id on the wire is the one
    # the Rockchip fixup puts there for the ums gadget (0x0010), which the Kconfig value restates
    ! grep -qx 'CONFIG_USB_GADGET_PRODUCT_NUM=0x330c' $u/.config || { echo "the gadget has the mask ROM's product id"; exit 1; }
    grep -qx 'CONFIG_USB_GADGET_PRODUCT_NUM=0x0010' $u/.config || { echo "the Kconfig product id is not the fixup's 0x0010"; exit 1; }
    echo "ums: the gadget linked as 2207:0010 'OOS RAM boot', no host, no rockusb, no fastboot"

    # the prompt mode and the card's U-Boot have no gadget
    for v in prompt card; do
      for s in dwc3-generic-peripheral usb_dnl_ums 'USB download gadget'; do
        ! grep -qxF "$s" $v.strings || { echo "$v: U-Boot proper has '$s'"; exit 1; }
      done
    done
    grep -qx '# CONFIG_USB_GADGET is not set' $p/.config && grep -qx '# CONFIG_USB_GADGET is not set' $d/.config || { echo "the prompt mode or the card's U-Boot has the gadget"; exit 1; }

    # the configuration: the gadget's symbols over the prompt mode's, nothing else
    diff <(grep CONFIG_ $p/.config) <(grep CONFIG_ $u/.config) > cfg.diff || true
    usb='CONFIG_((SPL_)?(DM_)?USB[A-Z0-9_]*|CMD_USB_MASS_STORAGE|CMD_UMS_ABORT_KEYED|CMD_THOR_DOWNLOAD|CMD_USB_SDP|SDP_LOADADDR|CMD_ROCKUSB|CMD_BIND|PHY_ROCKCHIP_INNO_USB2|PHY_ROCKCHIP_TYPEC|PHY_ROCKCHIP_USBDP|ROCKCHIP_USB2_PHY|OMAP_USB2_PHY|TWL4030_USB|SYS_CACHELINE_SIZE|BLK|SPL_BLK|PARTITIONS|SYS_USB_EVENT_POLL[A-Z0-9_]*)[= ]'
    if grep -E '^[<>]' cfg.diff | grep -vE "^[<>] (# )?$usb"; then
      cat cfg.diff; echo "the ums mode changes the configuration beyond the gadget's symbols"; exit 1
    fi
    echo "ums: the gadget's symbols only over the prompt mode"

    # the environment is the prompt mode's: the same variables, no card command of its own; SPL and the DRAM init stage
    # are the prompt mode's byte for byte
    env() { grep -E '^(oos_[a-z_]+|bootcmd|preboot|stdin|stdout|stderr|ethaddr|autoload|kernel_addr_r|fdt_addr_r|ramdisk_addr_r)=' $1.strings | sort; }
    diff <(env prompt) <(env ums) || { echo "the ums environment differs from the prompt mode's"; exit 1; }
    ! grep -qE '^oos_[a-z_]*=.*(mmc (read|write|dev)|ums )' ums.strings || { echo "a card access in the ums environment"; exit 1; }
    # SPL: its code byte for byte, and its pruned device tree in every node, property name, string value and cell
    # count, with the numeric cells compared as numbers of cells only (each number replaced by N): dtc numbers the
    # phandles over the whole tree, and the rear port's node no longer references tcphy0, which shifts every phandle
    # (and so every reference) by one; nothing else in SPL's tree may differ
    spl() {
      local off
      off=$(grep -obUaP '\xd0\x0d\xfe\xed' $1/u-boot-spl.bin | head -1 | cut -d: -f1)
      [ -n "$off" ] || { echo "$1: no device tree in SPL"; exit 1; }
      echo $off > $2.off
      head -c $off $1/u-boot-spl.bin > $2.code
      tail -c +$((off + 1)) $1/u-boot-spl.bin > $2.spl.dtb
      dtc -I dtb -O dts -q $2.spl.dtb > $2.spl.full.dts
      sed -E 's/0x[0-9a-f]+/N/g' $2.spl.full.dts > $2.spl.dts
    }
    spl $p prompt
    spl $u ums
    cmp prompt.off ums.off > /dev/null && cmp prompt.code ums.code || { echo "the gadget changes SPL's code"; exit 1; }
    diff prompt.spl.dts ums.spl.dts || { echo "the gadget changes SPL's device tree beyond phandle numbers"; exit 1; }
    # the numeric cells that do differ are all off by exactly one (a phandle, or a reference to one), none otherwise
    paste -d ' ' <(grep -oE '0x[0-9a-f]+' prompt.spl.full.dts) <(grep -oE '0x[0-9a-f]+' ums.spl.full.dts) |
      awk '$1 != $2 && strtonum($1) - strtonum($2) != 1 { print "cell " $1 " became " $2; bad = 1 } END { exit bad }' \
      || { echo "a numeric cell of SPL's tree changed by other than a phandle shift of one"; exit 1; }
    ! grep -qE 'usb@fe800000|usb2phy@e450' ums.spl.dts || { echo "a USB node in SPL's device tree"; exit 1; }
    cmp $p/u-boot-rockchip-usb471.bin $u/u-boot-rockchip-usb471.bin
    ! cmp -s $p/u-boot-rockchip-usb472.bin $u/u-boot-rockchip-usb472.bin || { echo "the 0x472 stage is the prompt mode's: no gadget in it"; exit 1; }
    echo "ums: the prompt mode's environment, SPL (code; the tree but for phandles shifted by one) and DRAM init; the 0x472 stage differs (U-Boot proper with the gadget)"

    mkdir $out
    cp ums.fit cfg.diff ums.dtc $out/
  ''
