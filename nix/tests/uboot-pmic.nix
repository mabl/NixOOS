# The PMIC's rails in U-Boot (G-PMIC-1; boards/mho900/u-boot/pmic.nix and the RK808 node of the control tree), read
# from the u-boot.itb of the card's U-Boot and of the three RAM-only modes (oos.uboot.ramOnly, what nix run .#ram-boot
# uploads): the control device tree has I2C0 at 400 kHz with the RK808 at 0x1b and exactly the rails the stock
# loader's U-Boot sets, LDO1-8 and SWITCH1-2, each with exactly the intended properties (the kernel's node for that rail
# plus LDO4's regulator-init-microvolt of the stock tree), no suspend state anywhere in the tree (so U-Boot 0023's
# autoset writes none: the sleep registers stay as they were) nor on the kernel's RK808 rails (G-PMIC-2: the kernel
# writes none at registration either), no buck, no SYR827/SYR828, no pinctrl or power-off control on the PMIC, the bus
# on GPIO1_B7/C0, the IO domains disabled, nothing with a bootph property; the voltages give the LDO selectors the
# stock system reads back (00 0c 0a 0c 0c 07 0a 0c); the four trees carry the same node, with no dtc warning on it;
# U-Boot proper has the I2C, PMIC and regulator drivers, no `pmic`, `regulator` or `i2c` command (they can write the
# PMIC), and its series 0023; SPL none of it (configuration, code, device tree). No hardware: this shows what is built,
# not the voltages on a unit.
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
  ramUms = variant { oos.uboot.ramOnly = "ums"; };
in
assert lib.all (c: lib.elem "# CONFIG_CMD_PMIC is not set" c.oos.uboot.config) [
  default
  ramOnly
  ramPrompt
  ramUms
];
assert lib.any (
  p: lib.hasSuffix "-power-regulator-leave-the-suspend-state-alone-when-n.patch" (toString p)
) default.oos.uboot.patches;
assert lib.all (c: lib.elem "CONFIG_PMIC_RK8XX=y" c.oos.uboot.config) [
  default
  ramOnly
  ramPrompt
  ramUms
];
hostPkgs.runCommand "check-uboot-pmic"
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
    extract ${default.system.build.uboot} card
    extract ${ramOnly.system.build.uboot} ram
    extract ${ramPrompt.system.build.uboot} prompt
    extract ${ramUms.system.build.uboot} ums

    i2c=/i2c@ff3c0000
    pmic=$i2c/pmic@1b
    regs=$pmic/regulators
    # a node's properties, one per line, name=value (empty properties by name), subnodes below it, indented
    dump() {
      local p v s
      for p in $(fdtget -p $1 $2); do
        v=$(fdtget $1 $2 $p)
        if [ -z "$v" ]; then echo "$3$p"; else echo "$3$p=$v"; fi
      done
      for s in $(fdtget -l $1 $2); do
        echo "$3$s:"
        dump $1 $2/$s "$3  "
      done
    }

    # the rails, exactly: the kernel's nodes for them without a suspend state, LDO4's start voltage, nothing else
    cat > want.txt << 'EOF'
    LDO_REG1:
      regulator-name=vcc1v8_dvp
      regulator-always-on
      regulator-boot-on
      regulator-min-microvolt=1800000
      regulator-max-microvolt=1800000
    LDO_REG2:
      regulator-name=vcc3v0_tp
      regulator-always-on
      regulator-boot-on
      regulator-min-microvolt=3000000
      regulator-max-microvolt=3000000
    LDO_REG3:
      regulator-name=vcc1v8_pmu
      regulator-always-on
      regulator-boot-on
      regulator-min-microvolt=1800000
      regulator-max-microvolt=1800000
    LDO_REG4:
      regulator-name=vccio_sd
      regulator-always-on
      regulator-boot-on
      regulator-min-microvolt=1800000
      regulator-max-microvolt=3300000
      regulator-init-microvolt=3000000
    LDO_REG5:
      regulator-name=vcca3v0_codec
      regulator-always-on
      regulator-boot-on
      regulator-min-microvolt=3000000
      regulator-max-microvolt=3000000
    LDO_REG6:
      regulator-name=vcc_1v5
      regulator-always-on
      regulator-boot-on
      regulator-min-microvolt=1500000
      regulator-max-microvolt=1500000
    LDO_REG7:
      regulator-name=vcca1v8_codec
      regulator-always-on
      regulator-boot-on
      regulator-min-microvolt=1800000
      regulator-max-microvolt=1800000
    LDO_REG8:
      regulator-name=vcc_3v0
      regulator-always-on
      regulator-boot-on
      regulator-min-microvolt=3000000
      regulator-max-microvolt=3000000
    SWITCH_REG1:
      regulator-name=vcc3v3_s3
      regulator-always-on
      regulator-boot-on
    SWITCH_REG2:
      regulator-name=vcc3v3_s0
      regulator-always-on
      regulator-boot-on
    EOF
    dump card.dtb $regs "" > card.rails
    diff want.txt card.rails || { echo "the card's RK808 rails are not exactly the intended ones"; exit 1; }
    echo "card: the RK808's rails are LDO1-8 and SWITCH1-2 with exactly the intended properties"

    # no suspend state anywhere in the tree: autoset then writes no sleep register (U-Boot 0023)
    for d in card ram prompt ums; do
      cp $d.dtb $d.plain.dtb
      chmod u+w $d.plain.dtb
      fdtput -r $d.plain.dtb /binman
      dtc -I dtb -O dts -o $d.dts $d.plain.dtb 2> $d.dtc || { cat $d.dtc; exit 1; }
      ! grep -qE 'regulator-state-(mem|disk|standby)|regulator-(on|off)-in-suspend|regulator-suspend-microvolt' $d.dts \
        || { echo "$d: a suspend state in U-Boot's tree"; exit 1; }
    done
    echo "no suspend state in any of the four trees: U-Boot leaves the sleep registers alone"

    # the PMIC and its bus
    [ "$(fdtget -t s card.dtb $i2c status)" = okay ] || { echo "I2C0 is not enabled"; exit 1; }
    [ "$(fdtget card.dtb $i2c clock-frequency)" = 400000 ] || { echo "I2C0 is not at 400 kHz"; exit 1; }
    [ "$(fdtget -t s card.dtb $pmic compatible)" = rockchip,rk808 ] || { echo "no rockchip,rk808 at $pmic"; exit 1; }
    [ "$(fdtget card.dtb $pmic reg)" = 27 ] || { echo "the RK808 is not at 0x1b"; exit 1; }
    [ "$(fdtget -l card.dtb $pmic)" = regulators ] || { echo "the RK808 has other subnodes than regulators"; exit 1; }
    for p in pinctrl-0 pinctrl-names system-power-controller rockchip,system-power-controller; do
      ! fdtget card.dtb $pmic $p > /dev/null 2>&1 || { echo "the RK808 has $p"; exit 1; }
    done
    [ "$(fdtget card.dtb $i2c pinctrl-0)" = "$(fdtget card.dtb /pinctrl/i2c0/i2c0-xfer phandle)" ] \
      && [ "$(fdtget card.dtb /pinctrl/i2c0/i2c0-xfer rockchip,pins)" = "1 15 2 $(fdtget card.dtb /pinctrl/pcfg-pull-none phandle) 1 16 2 $(fdtget card.dtb /pinctrl/pcfg-pull-none phandle)" ] \
      || { echo "I2C0's pins are not GPIO1_B7/GPIO1_C0, function 2, no pull"; exit 1; }
    [ "$(fdtget -l card.dtb $i2c)" = pmic@1b ] || { echo "I2C0 has other devices than the RK808 (the SYR827/SYR828 are left alone)"; exit 1; }
    for n in /syscon@ff770000/io-domains /syscon@ff320000/io-domains; do
      [ "$(fdtget -t s card.dtb $n status)" = disabled ] || { echo "$n is not disabled"; exit 1; }
    done
    for n in $i2c $pmic $regs $(fdtget -l card.dtb $regs | sed "s|^|$regs/|"); do
      for p in bootph-all bootph-pre-ram bootph-some-ram bootph-pre-sram u-boot,dm-pre-reloc; do
        ! fdtget card.dtb $n $p > /dev/null 2>&1 || { echo "$n has $p"; exit 1; }
      done
    done
    echo "card: I2C0 at 400 kHz on GPIO1_B7/C0, the RK808 at 0x1b, nothing else described on the bus, no pinctrl or power-off on the PMIC, IO domains disabled, nothing before relocation"

    # each rail is the kernel's node for it, but for LDO4's regulator-init-microvolt (a U-Boot property); the kernel's
    # RK808 rails have no suspend state either (G-PMIC-2), so neither stage writes the sleep registers
    kernel=${default.system.build.dtb}
    for r in $(fdtget -l card.dtb $regs); do
      diff <(dump card.dtb $regs/$r "" | grep -v '^regulator-init-microvolt=') \
        <(dump $kernel $regs/$r "" | grep -v '^phandle=') \
        || { echo "$r differs from the kernel's node"; exit 1; }
    done
    fdtget -l $kernel $regs > kernel.rails
    [ "$(wc -l < kernel.rails)" = 14 ] || { cat kernel.rails; echo "the kernel's RK808 has not 14 rails"; exit 1; }
    dump $kernel $regs "" > kernel.dump
    ! grep -qE 'regulator-state-(mem|disk|standby)|regulator-(on|off)-in-suspend|regulator-suspend-microvolt' kernel.dump \
      || { echo "a suspend state on the kernel's RK808 rails"; exit 1; }
    echo "card: every rail is the kernel's node (LDO4's start voltage aside); no suspend state on the kernel's 14 RK808 rails"

    # the voltages U-Boot sets, as RK808 selectors (LDO1/2/4/5/8 from 1.8 V, LDO3/6/7 from 0.8 V, 100 mV steps): the
    # stock loader's values, which the stock system reads back
    sel=""
    for i in 1 2 3 4 5 6 7 8; do
      uv=$(fdtget card.dtb $regs/LDO_REG$i regulator-init-microvolt 2> /dev/null || fdtget card.dtb $regs/LDO_REG$i regulator-min-microvolt)
      case $i in 3 | 6 | 7) base=800000 ;; *) base=1800000 ;; esac
      sel="$sel $(printf %02x $(((uv - base) / 100000)))"
    done
    [ "$sel" = " 00 0c 0a 0c 0c 07 0a 0c" ] || { echo "LDO selectors$sel, not the stock loader's 00 0c 0a 0c 0c 07 0a 0c"; exit 1; }
    echo "the LDO selectors U-Boot writes:$sel (the stock loader's)"

    # the RAM-only modes: the same bus and PMIC node (phandle numbers differ between the trees: the PMIC's interrupt is
    # checked by its controller, GPIO1_C5 level low)
    phandles='^ *(phandle|clocks|assigned-clocks|pinctrl-0|interrupt-parent)='
    dump card.dtb $i2c "" | grep -vE "$phandles" > card.i2c
    for d in card ram prompt ums; do
      dump $d.dtb $i2c "" | grep -vE "$phandles" | diff card.i2c - || { echo "$d: I2C0 and the RK808 differ from the card's"; exit 1; }
      [ "$(fdtget $d.dtb $pmic interrupt-parent)" = "$(fdtget $d.dtb /pinctrl/gpio@ff730000 phandle)" ] \
        && [ "$(fdtget $d.dtb $pmic interrupts)" = "21 8" ] || { echo "$d: the RK808's interrupt is not GPIO1_C5 level low"; exit 1; }
    done
    echo "RAM-only (print-and-reset, prompt, ums): I2C0 and the RK808 as the card's"

    # no dtc warning on the bus or the PMIC
    for d in card ram prompt ums; do
      ! grep -E "i2c@ff3c0000|pmic@1b" $d.dtc || { echo "$d: dtc warns about I2C0 or the RK808"; exit 1; }
    done

    # U-Boot proper: the drivers, by their names in the driver list; the configuration
    for d in card ram prompt ums; do
      for s in rockchip_rk3066_i2c rockchip_rk805 rk8xx_ldo rk8xx_switch; do
        grep -qx "$s" $d.strings || { echo "$d: U-Boot proper has no driver $s"; exit 1; }
      done
    done
    for b in ${default.system.build.uboot} ${ramOnly.system.build.uboot} ${ramPrompt.system.build.uboot} ${ramUms.system.build.uboot}; do
      for o in CONFIG_DM_I2C=y CONFIG_SYS_I2C_ROCKCHIP=y CONFIG_DM_PMIC=y CONFIG_PMIC_RK8XX=y CONFIG_DM_REGULATOR=y CONFIG_REGULATOR_RK8XX=y; do
        grep -qx -- "$o" $b/.config || { echo "$b lacks '$o'"; exit 1; }
      done
      for s in SPL_I2C SPL_POWER SPL_PMIC_RK8XX SPL_REGULATOR_RK8XX DM_REGULATOR_FAN53555 ROCKCHIP_IODOMAIN ROCKCHIP_RK8XX_DISABLE_BOOT_ON_POWERON CMD_PMIC CMD_REGULATOR CMD_I2C; do
        ! grep -q "^CONFIG_$s=" $b/.config || { echo "$b sets CONFIG_$s"; exit 1; }
      done
      ! grep -qE '^CONFIG_(SPL|TPL)_(I2C|POWER|PMIC_RK8XX|REGULATOR_RK8XX|SYS_I2C_ROCKCHIP)=' $b/.config || { echo "$b: I2C or PMIC code in SPL or TPL"; exit 1; }
    done
    for b in ${default.system.build.uboot} ${ramOnly.system.build.uboot} ${ramPrompt.system.build.uboot} ${ramUms.system.build.uboot}; do
      grep -q ' _u_boot_list_2_cmd_2_md$' $b/System.map || { echo "$b: no command list in System.map (the check below would pass vacuously)"; exit 1; }
      for c in pmic regulator i2c; do
        ! grep -q " _u_boot_list_2_cmd_2_$c\$" $b/System.map || { echo "$b: U-Boot proper has the command $c"; exit 1; }
      done
    done
    echo "U-Boot proper: the I2C, PMIC and regulator drivers in all four; no pmic, regulator or i2c command"

    # SPL: none of it, in its code or its device tree
    for b in ${default.system.build.uboot} ${ramOnly.system.build.uboot}; do
      off=$(grep -obUaP '\xd0\x0d\xfe\xed' $b/u-boot-spl.bin | head -1 | cut -d: -f1)
      [ -n "$off" ] || { echo "$b: no device tree in SPL"; exit 1; }
      tail -c +$((off + 1)) $b/u-boot-spl.bin > spl.dtb
      ! fdtget -l spl.dtb $i2c > /dev/null 2>&1 || { echo "$b: I2C0 in SPL's device tree"; exit 1; }
      strings $b/u-boot-spl.bin > spl.strings
      ! grep -qE '^(rockchip_rk805|rk8xx_(ldo|switch|buck)|rockchip_rk3066_i2c)$' spl.strings || { echo "$b: PMIC or I2C driver in SPL"; exit 1; }
    done
    echo "SPL: no I2C or PMIC code, no I2C0 in its device tree"

    mkdir $out
    cp want.txt card.rails card.i2c $out/
  ''
