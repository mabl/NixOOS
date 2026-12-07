# The full card's U-Boot carries what lights the built-in panel (patches/u-boot, boards/mho900/u-boot), read from the
# u-boot.itb that goes on the card: its control device tree describes VOP-lit, DSI0 with the panel and the PWM backlight,
# with no dtc warning on those nodes, and U-Boot proper has the drivers that bind them; and U-Boot's console goes to the
# panel as well as UART2 (console multiplexing, stdout/stderr serial,vidconsole in the default environment, the 16x32
# font; stdin is uboot-usb-keyboard.nix's). No hardware: this shows what is built, not that the panel lights.
{
  hostPkgs,
  uboot,
}:
hostPkgs.runCommand "check-uboot-display"
  {
    nativeBuildInputs = [
      hostPkgs.dtc
      hostPkgs.ubootTools
      hostPkgs.binutils
    ];
  }
  ''
    set -euo pipefail
    itb=${uboot}/u-boot.itb
    dumpimage -l $itb > fit.txt
    n=$(sed -nE 's/^ Image ([0-9]+) \(fdt-1\)$/\1/p' fit.txt)
    [ -n "$n" ] || { cat fit.txt; echo "no fdt-1 in u-boot.itb"; exit 1; }
    dumpimage -T flat_dt -p 0 -o u-boot-nodtb.bin $itb > /dev/null
    dumpimage -T flat_dt -p "$n" -o u-boot.dtb $itb > /dev/null

    get() { fdtget -t s u-boot.dtb "$@"; }
    expect() {
      local want=$1 got
      shift
      got=$(get "$@") || { echo "missing: $*"; exit 1; }
      [ "$got" = "$want" ] || { echo "$*: '$got', expected '$want'"; exit 1; }
      echo "$*: $got"
    }
    dsi=/dsi@ff960000
    vop=/vop@ff8f0000
    expect okay $vop status
    expect disabled /vop@ff900000 status
    get $vop bootph-some-ram > /dev/null || { echo "VOP-lit is not bound before relocation"; exit 1; }
    expect okay $dsi status
    # the unused links are gone, both ends (VOP-big to DSI0, VOP-lit to HDMI): endpoint status is not honoured
    absent() {
      fdtget -p u-boot.dtb "''${1%/*}" > /dev/null || { echo "missing: ''${1%/*}"; exit 1; }
      if fdtget -p u-boot.dtb "$1" > /dev/null 2>&1; then
        echo "$1 is present"
        exit 1
      fi
      echo "$1: absent"
    }
    absent $dsi/ports/port@0/endpoint@0
    absent /vop@ff900000/port/endpoint@1
    absent /hdmi@ff940000/ports/port@0/endpoint@1
    absent $vop/port/endpoint@2
    # the link U-Boot follows: VOP-lit's MIPI endpoint and DSI0's input endpoint 1, pointing at each other, enabled
    # each property read on its own, so that a missing node or property fails instead of comparing empty strings
    prop() {
      local v
      v=$(fdtget u-boot.dtb "$1" "$2") || { echo "missing: $1 $2" >&2; exit 1; }
      [ -n "$v" ] || { echo "empty: $1 $2" >&2; exit 1; }
      echo "$v"
    }
    link() {
      local r p
      r=$(prop "$1" remote-endpoint) || exit 1
      p=$(prop "$2" phandle) || exit 1
      [ "$r" = "$p" ] || { echo "$1 does not point at $2"; exit 1; }
      if st=$(get "$1" status 2> /dev/null) && [ "$st" != okay ]; then
        echo "$1 is $st"
        exit 1
      fi
    }
    link $vop/port/endpoint@0 $dsi/ports/port@0/endpoint@1
    link $dsi/ports/port@0/endpoint@1 $vop/port/endpoint@0
    echo "VOP-lit's endpoint@0 and DSI0's input endpoint@1: linked, enabled"
    expect "rigol,dho900-panel jadard,jd9365da-h3" $dsi/panel@0 compatible
    # GPIO1_C4 (controller gpio@ff730000, pin 20), active low
    gpio=$(prop /pinctrl/gpio@ff730000 phandle)
    rst=$(prop $dsi/panel@0 reset-gpios)
    [ "$rst" = "$gpio 20 1" ] || { echo "panel reset is not GPIO1_C4 active low"; exit 1; }
    bl=$(prop /backlight phandle)
    pbl=$(prop $dsi/panel@0 backlight)
    [ "$pbl" = "$bl" ] || { echo "the panel's backlight is not /backlight"; exit 1; }
    expect pwm-backlight /backlight compatible
    # PWM0, channel 0, 25 us (40 kHz), normal polarity
    [ "$(fdtget u-boot.dtb /backlight pwms)" = "$(fdtget u-boot.dtb /pwm@ff420000 phandle) 0 25000 0" ] \
      || { echo "the backlight is not PWM0 at 40 kHz"; exit 1; }
    expect okay /pwm@ff420000 status

    # dtc on the tree without binman's templates; nothing on the display nodes
    cp u-boot.dtb plain.dtb
    chmod u+w plain.dtb
    fdtput -r plain.dtb /binman
    dtc -I dtb -O dts -o /dev/null plain.dtb 2> dtc.txt || { cat dtc.txt; exit 1; }
    if grep -E "/(dsi@ff960000|vop@ff8f0000|backlight|pwm@ff420000)" dtc.txt; then
      echo "dtc warns about the display nodes"
      exit 1
    fi

    # the drivers, by their names in U-Boot proper's driver list
    strings u-boot-nodtb.bin > strings.txt
    for d in rk3399_vop dw-mipi-dsi-rockchip dw_mipi_dsi rigol_dho900_panel pwm_backlight rk_pwm; do
      grep -qx "$d" strings.txt || { echo "U-Boot proper has no driver $d"; exit 1; }
      echo "driver $d: linked"
    done

    # the console on the panel: multiplexed, chosen by the environment, in the large font
    for o in CONFIG_CONSOLE_MUX=y CONFIG_SYS_CONSOLE_IS_IN_ENV=y CONFIG_VIDEO_FONT_16X32=y '# CONFIG_VIDEO_FONT_8X16 is not set'; do
      grep -qx -- "$o" ${uboot}/.config || { echo "U-Boot's configuration lacks '$o'"; exit 1; }
    done
    for v in 'stdout=serial,vidconsole' 'stderr=serial,vidconsole'; do
      grep -qx "$v" strings.txt || { echo "the default environment lacks '$v'"; exit 1; }
      echo "environment: $v"
    done

    mkdir $out
    cp fit.txt dtc.txt $out/
  ''
