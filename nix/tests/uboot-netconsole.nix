# U-Boot's console over Ethernet (oos.uboot.netconsole; boards/mho900/u-boot/netconsole.nix, U-Boot 0016), read from
# the u-boot.itb of the RAM-only U-Boot (oos.uboot.ramOnly, where it is on by default: what nix run .#ram-boot
# uploads, in both its modes; the prompt mode, which the tool drives over the network console with --boot, differs in
# the boot delay and `preboot` only, its environment has the ready line and `oos_ramboot`, and it is refused without
# the network console): its control device tree enables the GMAC in RMII with the clock from the PHY (SCLK_RMII_SRC from the 50 MHz
# clkin_gmac), the PHY's reset on GPIO3_B7 with the kernel's delays, its supply, the pins and the PHY at MDIO address 0,
# with no bootph property; U-Boot proper has the MAC, PHY, clock and regulator drivers and the netconsole code, its
# configuration the network console, DHCP and ping over the legacy stack, no random Ethernet address, nothing of the
# network in SPL; its environment names `nc` in stdin, stdout and stderr, carries `autoload=no` and no Ethernet
# address (none in the card's either: U-Boot 0019-0021 take the unit's from the card's vendor storage, mmc 1, else
# the CPU-ID hash, configured in all three and set by an EVT_SETTINGS_R spy linked in all three, before the
# console starts `nc`; the kernel's tree has the `ethernet0` alias for the GMAC), no `ncip`
# (broadcast), and `preboot` is `dhcp`. The card's U-Boot has none of it: the
# GMAC disabled, no network code (CONFIG_NO_NET), the console on UART2 and the panel. A card variant with the option
# differs from the card's without the keyboard in the network's symbols only, with SPL unchanged and no dtc warning
# added; the options `ncip` and `ethaddr` reach the environment file, and an address that is not one is refused. No
# hardware: this shows what is built, not that a datagram arrives.
{
  lib,
  hostPkgs,
  system,
}:
let
  variant = m: (system.extendModules { modules = [ m ]; }).config;
  default = system.config;
  ramOnly = variant { oos.uboot.ramOnly = "print-and-reset"; };
  ramPrompt = variant { oos.uboot.ramOnly = "prompt"; };
  without = variant { oos.uboot.usbKeyboard = false; };
  # the prompt mode is driven over the network console: without it the configuration is refused
  promptWithoutNet =
    !(builtins.tryEval
      (variant {
        oos.uboot.ramOnly = "prompt";
        oos.uboot.netconsole.enable = false;
      }).system.build.uboot.drvPath
    ).success;
  # the card's U-Boot with the network console (and without the keyboard, so that `preboot` is `dhcp` alone)
  withNet = variant {
    oos.uboot.usbKeyboard = false;
    oos.uboot.netconsole.enable = true;
  };
  # the options in the generated environment include, evaluated without a build
  envFile = c: c.oos.uboot.boardFiles."include/mho900-netconsole.env";
  targeted = variant {
    oos.uboot.netconsole = {
      enable = true;
      ncip = "192.168.1.10";
      ethaddr = "02:4f:4f:53:00:7f";
    };
  };
  badAddress =
    !(builtins.tryEval
      (variant { oos.uboot.netconsole.ethaddr = "00:11:22:33:44"; }).system.build.uboot.drvPath
    ).success;
in
assert !default.oos.uboot.netconsole.enable;
assert ramOnly.oos.uboot.netconsole.enable;
assert default.oos.uboot.netconsole.ncip == null && ramOnly.oos.uboot.netconsole.ncip == null;
assert ramOnly.oos.uboot.netconsole.ethaddr == null;
assert badAddress;
assert lib.elem "CONFIG_NETCONSOLE=y" ramOnly.oos.uboot.config;
assert lib.elem "CONFIG_NO_NET=y" default.oos.uboot.config;
assert lib.elem ''CONFIG_PREBOOT="dhcp"'' ramOnly.oos.uboot.config;
assert lib.elem ''CONFIG_PREBOOT="dhcp; run oos_ready"'' ramPrompt.oos.uboot.config;
assert ramPrompt.oos.uboot.netconsole.enable && promptWithoutNet;
assert
  lib.elem "CONFIG_CMD_TFTPBOOT=y" ramOnly.oos.uboot.config
  && lib.elem "CONFIG_TFTP_TSIZE=y" ramOnly.oos.uboot.config;
assert lib.elem ''CONFIG_PREBOOT="dhcp; usb start"''
  (variant { oos.uboot.netconsole.enable = true; }).oos.uboot.config;
assert lib.elem ''CONFIG_PREBOOT="usb start"'' default.oos.uboot.config;
hostPkgs.runCommand "check-uboot-netconsole"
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
    extract ${ramOnly.system.build.uboot} ram
    extract ${ramPrompt.system.build.uboot} prompt
    extract ${default.system.build.uboot} card
    extract ${without.system.build.uboot} without
    extract ${withNet.system.build.uboot} withnet

    gmac=/ethernet@fe300000
    cru=/clock-controller@ff760000
    gpio3=/pinctrl/gpio@ff788000
    rmii_pins=/pinctrl/gmac/rmii-pins
    phandle() { fdtget $1 $2 phandle; }

    # the GMAC in the RAM-only U-Boot's tree (and the card variant's): RMII, the clock from the PHY, as the kernel's
    for d in ram prompt withnet; do
      [ "$(fdtget -t s $d.dtb $gmac status)" = okay ] || { echo "$d: the GMAC is not enabled"; exit 1; }
      [ "$(fdtget -t s $d.dtb $gmac phy-mode)" = rmii ] || { echo "$d: phy-mode is not rmii"; exit 1; }
      [ "$(fdtget -t s $d.dtb $gmac clock_in_out)" = input ] || { echo "$d: the clock is not the PHY's"; exit 1; }
      [ "$(fdtget $d.dtb $gmac assigned-clocks)" = "$(phandle $d.dtb $cru) 166" ] || { echo "$d: assigned-clocks is not the CRU's SCLK_RMII_SRC (166)"; exit 1; }
      [ "$(fdtget $d.dtb $gmac assigned-clock-parents)" = "$(phandle $d.dtb /external-gmac-clock)" ] || { echo "$d: the RMII source is not clkin_gmac"; exit 1; }
      [ "$(fdtget $d.dtb /external-gmac-clock clock-frequency)" = 50000000 ] || { echo "$d: clkin_gmac is not 50 MHz"; exit 1; }
      [ "$(fdtget -t s $d.dtb /external-gmac-clock clock-output-names)" = clkin_gmac ] || { echo "$d: the clock is not named clkin_gmac (the clock driver matches the name)"; exit 1; }
      [ "$(fdtget $d.dtb $gmac snps,reset-gpio)" = "$(phandle $d.dtb $gpio3) 15 1" ] || { echo "$d: the PHY reset is not GPIO3_B7 active low"; exit 1; }
      fdtget $d.dtb $gmac snps,reset-active-low > /dev/null || { echo "$d: no snps,reset-active-low"; exit 1; }
      [ "$(fdtget $d.dtb $gmac snps,reset-delays-us)" = "0 10000 50000" ] || { echo "$d: the reset delays are not the kernel's"; exit 1; }
      [ "$(fdtget $d.dtb $gmac phy-supply)" = "$(phandle $d.dtb /regulator-vcc-phy)" ] || { echo "$d: the PHY supply is not vcc_phy"; exit 1; }
      fdtget $d.dtb /regulator-vcc-phy regulator-always-on > /dev/null || { echo "$d: vcc_phy is not always on"; exit 1; }
      [ "$(fdtget $d.dtb $gmac pinctrl-0)" = "$(phandle $d.dtb $rmii_pins)" ] || { echo "$d: the pins are not rmii_pins"; exit 1; }
      [ "$(fdtget $d.dtb $gmac phy-handle)" = "$(phandle $d.dtb $gmac/mdio/ethernet-phy@0)" ] || { echo "$d: phy-handle is not the PHY at address 0"; exit 1; }
      [ "$(fdtget $d.dtb $gmac/mdio/ethernet-phy@0 reg)" = 0 ] || { echo "$d: the PHY is not at MDIO address 0"; exit 1; }
      ! fdtget $d.dtb $gmac tx_delay > /dev/null 2>&1 || { echo "$d: an RGMII delay on an RMII node"; exit 1; }
      for n in $gmac $gmac/mdio $gmac/mdio/ethernet-phy@0 /external-gmac-clock /regulator-vcc-phy; do
        for p in bootph-all bootph-pre-ram bootph-some-ram bootph-pre-sram; do
          ! fdtget $d.dtb $n $p > /dev/null 2>&1 || { echo "$d: $n has $p"; exit 1; }
        done
      done
    done
    echo "RAM-only and the card variant: the GMAC in RMII on clkin_gmac, the PHY's reset, supply, pins and address as the kernel's, nothing in SPL"

    # the drivers and the netconsole code in U-Boot proper, the configuration, the environment
    for s in gmac_rockchip eth_designware eth_phy_generic fixed_clock regulator_fixed rockchip_reset ncip ncoutport; do
      grep -qx "$s" ram.strings || { echo "the RAM-only U-Boot proper lacks '$s'"; exit 1; }
    done
    for o in '# CONFIG_NO_NET is not set' CONFIG_NET=y CONFIG_NET_LEGACY=y CONFIG_NETCONSOLE=y CONFIG_ETH_DESIGNWARE=y CONFIG_GMAC_ROCKCHIP=y CONFIG_DM_ETH_PHY=y CONFIG_PHYLIB=y CONFIG_CMD_NET=y CONFIG_CMD_DHCP=y CONFIG_CMD_PING=y CONFIG_CMD_TFTPBOOT=y CONFIG_TFTP_TSIZE=y CONFIG_TFTP_BLOCKSIZE=1468 CONFIG_BOOTP_SUBNETMASK=y CONFIG_BOOTP_GATEWAY=y '# CONFIG_BOOTP_BOOTPATH is not set' '# CONFIG_BOOTP_DNS is not set' '# CONFIG_BOOTP_HOSTNAME is not set' '# CONFIG_BOOTP_PXE is not set' '# CONFIG_PHY_MOTORCOMM is not set' '# CONFIG_PHY_GIGE is not set' '# CONFIG_NET_RANDOM_ETHADDR is not set' '# CONFIG_SPL_NET is not set' '# CONFIG_DM_MDIO is not set' CONFIG_USE_PREBOOT=y CONFIG_PRE_CONSOLE_BUFFER=y CONFIG_PRE_CON_BUF_ADDR=0x0f200000; do
      grep -qx -- "$o" ${ramOnly.system.build.uboot}/.config || { echo "the RAM-only U-Boot lacks '$o'"; exit 1; }
      grep -qx -- "$o" ${ramPrompt.system.build.uboot}/.config || { echo "the RAM-only U-Boot's prompt mode lacks '$o'"; exit 1; }
    done
    grep -qx 'CONFIG_PREBOOT="dhcp"' ${ramOnly.system.build.uboot}/.config && grep -qx 'CONFIG_BOOTDELAY=-2' ${ramOnly.system.build.uboot}/.config \
      || { echo "print-and-reset: preboot is not dhcp alone, or the boot delay is not -2"; exit 1; }
    grep -qx 'CONFIG_PREBOOT="dhcp; run oos_ready"' ${ramPrompt.system.build.uboot}/.config && grep -qx 'CONFIG_BOOTDELAY=-1' ${ramPrompt.system.build.uboot}/.config \
      || { echo "prompt: preboot is not dhcp and the ready line, or the boot delay is not -1"; exit 1; }
    for v in 'stdin=serial,nc' 'stdout=serial,vidconsole,nc' 'stderr=serial,vidconsole,nc' 'autoload=no'; do
      grep -qx "$v" ram.strings || { echo "the RAM-only environment lacks '$v'"; exit 1; }
      grep -qx "$v" prompt.strings || { echo "the prompt mode's environment lacks '$v'"; exit 1; }
      echo "environment: $v"
    done
    grep -qx 'preboot=dhcp' ram.strings || { echo "the RAM-only environment's preboot is not dhcp"; exit 1; }
    grep -qx 'preboot=dhcp; run oos_ready' prompt.strings || { echo "the prompt mode's preboot is not dhcp; run oos_ready"; exit 1; }
    for d in ram prompt; do
      ! grep -q '^ncip=' $d.strings || { echo "$d: the RAM-only environment names a listener: not a broadcast"; exit 1; }
      ! grep -q '^ipaddr=\|^netmask=\|^serverip=\|^tftpdstp=' $d.strings || { echo "$d: the RAM-only environment has a static address or TFTP server"; exit 1; }
      grep -q '^bootcmd=.*Ethernet \''${ethaddr}, address \''${ipaddr}' $d.strings || { echo "$d: the RAM-only bootcmd does not report the lease"; exit 1; }
    done
    # the ready line names the leased address; the RAM boot's command fetches nothing itself (the tool types tftpboot),
    # checks the loaded image and starts it
    grep -q '^oos_ready=.*OOS RAM boot: ready for commands at \''${ipaddr} (Ethernet \''${ethaddr}' prompt.strings || { echo "no ready line in the prompt mode's environment"; exit 1; }
    grep -q '^oos_ramboot=.*run oos_header.*run oos_kernel.*run oos_id.*run oos_rsce.*run oos_fdt.*run oos_go' prompt.strings || { echo "oos_ramboot does not run the image checks and oos_go"; exit 1; }
    ! grep -q '^oos_ramboot=.*tftp[a-z]* ' prompt.strings || { echo "oos_ramboot fetches by itself"; exit 1; }
    # the prompt mode differs from print-and-reset in the boot delay and preboot only; the environment text is the same
    # file (the mode is the board's Kconfig lines)
    diff <(grep CONFIG_ ${ramOnly.system.build.uboot}/.config) <(grep CONFIG_ ${ramPrompt.system.build.uboot}/.config) > mode.diff || true
    [ "$(grep -E '^[<>]' mode.diff | grep -vE 'CONFIG_(BOOTDELAY|PREBOOT)=' | wc -l)" = 0 ] \
      || { cat mode.diff; echo "the prompt mode changes more than the boot delay and preboot"; exit 1; }
    cmp ${ramOnly.system.build.uboot}/u-boot-rockchip-usb471.bin ${ramPrompt.system.build.uboot}/u-boot-rockchip-usb471.bin
    cmp ${ramOnly.system.build.uboot}/u-boot-spl.bin ${ramPrompt.system.build.uboot}/u-boot-spl.bin || { echo "the prompt mode changes SPL"; exit 1; }
    echo "prompt mode: no autoboot, preboot dhcp and the ready line, oos_ramboot with the image checks, the same SPL"
    # no Ethernet address in any environment: U-Boot takes the unit's from the card's vendor storage (mmc 1 when not
    # loaded from an MMC device, as over USB), else the CPU-ID hash (U-Boot 0019-0021); the kernel's tree has the
    # alias through which fdt_fixup_ethernet() hands it to the GMAC
    for d in ram prompt card withnet; do
      ! grep -q '^eth[0-9]*addr=' $d.strings || { echo "$d: an Ethernet address in the environment pre-empts the unit's"; exit 1; }
    done
    for b in ${ramOnly.system.build.uboot} ${ramPrompt.system.build.uboot} ${default.system.build.uboot}; do
      for o in CONFIG_ROCKCHIP_VENDOR_STORAGE=y CONFIG_ROCKCHIP_VENDOR_STORAGE_MMC_DEV=1 CONFIG_MISC_INIT_R=y CONFIG_HASH=y CONFIG_SHA256=y; do
        grep -qx "$o" $b/.config || { echo "$b lacks '$o'"; exit 1; }
      done
    done
    # the address is set at EVT_SETTINGS_R (after the environment, before console_init_r starts `nc` and with it the
    # GMAC, whose probe needs it; misc_init_r comes after the console): the spy is linked in all three
    for b in ${ramOnly.system.build.uboot} ${ramPrompt.system.build.uboot} ${default.system.build.uboot}; do
      grep -q ' _u_boot_list_2_evspy_info_2_EVT_SETTINGS_R_3_rockchip_settings_r$' $b/System.map \
        || { echo "$b: no EVT_SETTINGS_R spy setting the Ethernet address before the console"; exit 1; }
    done
    [ "$(fdtget -t s ${default.system.build.dtb} /aliases ethernet0)" = /ethernet@fe300000 ] || { echo "the kernel's tree has no ethernet0 alias for the GMAC"; exit 1; }
    echo "RAM-only: the drivers and netconsole linked, DHCP and ping, no random or static address (the unit's from vendor storage, else the CPU-ID hash), the console on UART2, the panel and the network"

    # the card's U-Boot: nothing of the network
    [ "$(fdtget -t s card.dtb $gmac status)" = disabled ] || { echo "the card's GMAC is enabled"; exit 1; }
    ! fdtget card.dtb /external-gmac-clock compatible > /dev/null 2>&1 || { echo "the card's tree has clkin_gmac"; exit 1; }
    ! fdtget card.dtb /regulator-vcc-phy compatible > /dev/null 2>&1 || { echo "the card's tree has vcc_phy"; exit 1; }
    for s in gmac_rockchip eth_designware eth_phy_generic ncip ncoutport 'autoload=no' 'preboot=dhcp'; do
      ! grep -qx "$s" card.strings || { echo "the card's U-Boot proper has '$s'"; exit 1; }
    done
    grep -qx CONFIG_NO_NET=y ${default.system.build.uboot}/.config || { echo "the card's U-Boot is not built with CONFIG_NO_NET"; exit 1; }
    ! grep -qE '^CONFIG_(NET|NETCONSOLE|GMAC_ROCKCHIP|ETH_DESIGNWARE|CMD_NET|CMD_DHCP|PHYLIB)=y' ${default.system.build.uboot}/.config || { echo "the card's U-Boot has network code"; exit 1; }
    grep -qx 'stdout=serial,vidconsole' card.strings && grep -qx 'stdin=serial,usbkbd' card.strings && grep -qx 'preboot=usb start' card.strings \
      || { echo "the card's console is not UART2, the panel and the keyboard"; exit 1; }
    echo "the card's U-Boot: GMAC disabled, no network code, no netconsole, the console on UART2, the panel and the keyboard"

    # the card variant with the option: the network's symbols only over the card's without the keyboard, SPL unchanged,
    # no dtc warning added
    # (the symbols set, not the "is not set" lines of every network driver that networking makes visible)
    diff <(grep '^CONFIG_.*=' ${without.system.build.uboot}/.config) <(grep '^CONFIG_.*=' ${withNet.system.build.uboot}/.config) > cfg.diff || true
    net='CONFIG_(NO_NET|NET|NET_[A-Z_]*|NETCONSOLE|NETDEVICES|ARP_TIMEOUT|BOOTP_[A-Z_]*|CMD_(NET|BOOTP|DHCP|PING|TFTPBOOT|PXE)|BOOTMETH_EXTLINUX_PXE|DM_ETH|DM_ETH_PHY|ETH_DESIGNWARE|GMAC_ROCKCHIP|PHYLIB|PHY_ANEG_TIMEOUT|PHY_RESET_DELAY|TFTP_[A-Z_]*|SERVERIP_FROM_PROXYDHCP_DELAY_MS|SYS_RX_ETH_BUFFER|(USE_)?PREBOOT(_DEFINED)?)='
    if grep -E '^[<>]' cfg.diff | grep -vE "^[<>] $net"; then
      echo "the network console changes the configuration beyond the network's symbols"; exit 1
    fi
    grep -q '^> CONFIG_PREBOOT="dhcp"' cfg.diff || { cat cfg.diff; echo "the card variant's preboot is not dhcp"; exit 1; }
    spl() {
      local off
      off=$(grep -obUaP '\xd0\x0d\xfe\xed' $1/u-boot-spl.bin | head -1 | cut -d: -f1)
      [ -n "$off" ] || { echo "$1: no device tree in SPL"; exit 1; }
      echo $off > $2.off
      head -c $off $1/u-boot-spl.bin > $2.code
      tail -c +$((off + 1)) $1/u-boot-spl.bin > $2.spl.dtb
      dtc -I dtb -O dts -q $2.spl.dtb | sed -E 's/<[^>]*>/<>/g' > $2.spl.dts
    }
    spl ${without.system.build.uboot} without
    spl ${withNet.system.build.uboot} withnet
    cmp without.off withnet.off > /dev/null && cmp without.code withnet.code || { echo "the network console changes SPL's code"; exit 1; }
    diff without.spl.dts withnet.spl.dts || { echo "the network console changes SPL's device tree"; exit 1; }
    ! grep -qE 'ethernet@fe300000|external-gmac-clock|regulator-vcc-phy' withnet.spl.dts || { echo "a network node in SPL's device tree"; exit 1; }
    warnings() {
      cp $1.dtb $1.plain.dtb
      chmod u+w $1.plain.dtb
      fdtput -r $1.plain.dtb /binman
      dtc -I dtb -O dts -o /dev/null $1.plain.dtb 2> $1.dtc || { cat $1.dtc; exit 1; }
      sort $1.dtc
    }
    diff <(warnings without) <(warnings withnet) > dtc.diff \
      || { cat dtc.diff; echo "the network console's nodes change dtc's warnings"; exit 1; }
    ! grep -E "ethernet@fe300000|external-gmac-clock|regulator-vcc-phy" withnet.dtc || { echo "dtc warns about the network console's nodes"; exit 1; }
    echo "the card variant: the network's symbols only, SPL's code and tree unchanged, no dtc warning added"

    # the options in the environment include: the listener's address and another Ethernet address
    grep -qx 'ncip=192.168.1.10' ${envFile targeted} || { echo "ncip does not reach the environment"; exit 1; }
    grep -qx 'ethaddr=02:4f:4f:53:00:7f' ${envFile targeted} || { echo "ethaddr does not reach the environment"; exit 1; }
    ! grep -q '^ncip=' ${envFile ramOnly} || { echo "the RAM-only environment include names a listener"; exit 1; }
    ! grep -q '^ethaddr=' ${envFile ramOnly} || { echo "the RAM-only environment include has an Ethernet address"; exit 1; }
    echo "options: ncip and ethaddr reach the environment include; an address that is not one is refused"

    mkdir $out
    cp ram.fit cfg.diff mode.diff withnet.dtc $out/
  ''
