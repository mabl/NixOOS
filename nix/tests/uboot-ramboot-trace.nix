# The U-Boots built for RAM boots (oos.uboot.ramOnly in its modes, print-and-reset, which nix run .#ram-boot uploads
# by default, prompt, which it uploads with --boot, and ums, with --ums, whose gadget uboot-ums.nix reads;
# oos.uboot.ramBootTrace, the test-only trace) stay buildable
# and stay out of the images: no card image can be evaluated from a configuration with either option (and a boolean is
# no mode), the default's series has no trace patch and the variants' is the default's with it last; the RAM-only
# U-Boot has the card's configuration without the USB keyboard (oos.uboot.usbKeyboard, which it never has:
# uboot-usb-keyboard.nix) and with the console over Ethernet (oos.uboot.netconsole, on for it by default:
# uboot-netconsole.nix) but for the environment file and the boot delay, its control tree names no boot device for
# SPL, its default environment has the image checks and the RAM boot's command but no card flow, no card device and no
# card access, and resets instead of booting from a card, and the mask ROM stages are among its files; the traced one
# differs from it in code only.
{
  lib,
  hostPkgs,
  system,
}:
let
  variant = m: (system.extendModules { modules = [ m ]; }).config;
  default = system.config;
  # the card's U-Boot with the RAM-only one's options
  likeRam = variant {
    oos.uboot.usbKeyboard = false;
    oos.uboot.netconsole.enable = true;
  };
  ramOnly = variant { oos.uboot.ramOnly = "print-and-reset"; };
  ramPrompt = variant { oos.uboot.ramOnly = "prompt"; };
  ramUms = variant { oos.uboot.ramOnly = "ums"; };
  traced = variant {
    oos.uboot.ramOnly = "print-and-reset";
    oos.uboot.ramBootTrace = true;
  };
  cardTraced = variant { oos.uboot.ramBootTrace = true; };
  isTrace = p: lib.hasSuffix "ramboot-trace.patch" (toString p);
  noImage = c: !(builtins.tryEval c.system.build.sdImage.drvPath).success;
in
assert default.oos.uboot.ramOnly == null && !default.oos.uboot.ramBootTrace;
assert
  default.oos.uboot.usbKeyboard
  && !ramOnly.oos.uboot.usbKeyboard
  && !ramPrompt.oos.uboot.usbKeyboard
  && !ramUms.oos.uboot.usbKeyboard;
assert
  !default.oos.uboot.netconsole.enable
  && ramOnly.oos.uboot.netconsole.enable
  && ramPrompt.oos.uboot.netconsole.enable
  && ramUms.oos.uboot.netconsole.enable;
# the option is a mode, not a switch
assert
  !(builtins.tryEval (variant { oos.uboot.ramOnly = true; }).system.build.uboot.drvPath).success;
assert !lib.any isTrace default.oos.uboot.patches;
assert
  ramOnly.oos.uboot.patches == default.oos.uboot.patches
  && ramPrompt.oos.uboot.patches == default.oos.uboot.patches
  && ramUms.oos.uboot.patches == default.oos.uboot.patches;
assert isTrace (lib.last traced.oos.uboot.patches);
assert lib.init traced.oos.uboot.patches == default.oos.uboot.patches;
assert (builtins.tryEval default.system.build.sdImage.drvPath).success;
assert
  noImage ramOnly && noImage ramPrompt && noImage ramUms && noImage traced && noImage cardTraced;
hostPkgs.runCommand "check-uboot-ramboot-trace"
  {
    nativeBuildInputs = [
      hostPkgs.dtc
      hostPkgs.ubootTools
      hostPkgs.binutils
    ];
  }
  ''
    set -euo pipefail
    d=${default.system.build.uboot}
    k=${likeRam.system.build.uboot}
    r=${ramOnly.system.build.uboot}
    p=${ramPrompt.system.build.uboot}
    t=${traced.system.build.uboot}
    for f in idbloader.img u-boot.itb u-boot-spl.bin u-boot-rockchip-usb471.bin u-boot-rockchip-usb472.bin; do
      [ -s $d/$f ] && [ -s $r/$f ] && [ -s $p/$f ] && [ -s $t/$f ] || { echo "$f missing from a build"; exit 1; }
    done
    grep -qx 'CONFIG_ROCKCHIP_MASKROM_IMAGE=y' $d/.config || { echo "no mask ROM images in the card's U-Boot"; exit 1; }
    # the RAM-only configuration: the card's without the keyboard and with the network console but for the environment
    # file and the boot delay
    diff <(grep CONFIG_ $k/.config) <(grep CONFIG_ $r/.config) > cfg.diff || true
    [ "$(grep -E '^[<>]' cfg.diff | grep -vE 'CONFIG_(ENV_SOURCE_FILE|BOOTDELAY)=' | wc -l)" = 0 ] \
      || { cat cfg.diff; echo "the RAM-only U-Boot differs from the card's without the keyboard and with the network console beyond the environment file and the boot delay"; exit 1; }
    grep -qx 'CONFIG_BOOTDELAY=-2' $r/.config && grep -qx 'CONFIG_ENV_SOURCE_FILE="ram-boot"' $r/.config \
      || { echo "the RAM-only U-Boot has a prompt or the card's environment"; exit 1; }
    grep -qx 'CONFIG_BOOTDELAY=-1' $p/.config && grep -qx 'CONFIG_ENV_SOURCE_FILE="ram-boot"' $p/.config \
      || { echo "the prompt mode autoboots or has the card's environment"; exit 1; }
    grep -qx 'CONFIG_BOOTDELAY=2' $d/.config && grep -qx 'CONFIG_ENV_SOURCE_FILE="mho900"' $d/.config \
      || { echo "the card's U-Boot lost its prompt or environment"; exit 1; }
    ! grep -qx 'CONFIG_USB_KEYBOARD=y' $r/.config || { echo "the RAM-only U-Boot reads a USB keyboard"; exit 1; }
    # the trace changes code only
    diff <(grep CONFIG_ $r/.config) <(grep CONFIG_ $t/.config) || { echo "the trace changes the configuration"; exit 1; }
    # the first stage is the DRAM init, the same everywhere (Rockchip's DDR init by default)
    cmp $d/u-boot-rockchip-usb471.bin $r/u-boot-rockchip-usb471.bin
    cmp $d/u-boot-rockchip-usb471.bin $t/u-boot-rockchip-usb471.bin
    for f in u-boot-spl.bin u-boot-rockchip-usb472.bin; do
      ! cmp -s $r/$f $t/$f || { echo "$f is the same with and without the trace"; exit 1; }
    done
    # the RAM-only control tree: SPL's boot order names no device; the card's names the SD card
    extract() {
      local n
      dumpimage -l $1/u-boot.itb > fit.txt
      n=$(sed -nE 's/^ Image ([0-9]+) \(fdt-1\)$/\1/p' fit.txt)
      dumpimage -T flat_dt -p "$n" -o $2 $1/u-boot.itb > /dev/null
    }
    extract $d card.dtb
    extract $r ram.dtb
    extract $p prompt.dtb
    order=$(fdtget -t s card.dtb /chosen u-boot,spl-boot-order)
    [ "$order" = /mmc@fe320000 ] || { echo "the card's boot order is '$order', not the SD card"; exit 1; }
    for v in ram prompt; do
      fdtget $v.dtb /chosen u-boot,spl-boot-order > order.txt || { echo "the RAM-only tree ($v) has no u-boot,spl-boot-order"; exit 1; }
      [ -z "$(tr -d '[:space:]' < order.txt)" ] || { echo "the RAM-only boot order ($v) names '$(cat order.txt)'"; exit 1; }
    done
    # the RAM-only default environment (both modes): no boot flow from a card, no card device, the image checks of
    # oos-image.env and the RAM boot's command without any card access, a bootcmd that resets; the card's: the boot flow
    strings $r/u-boot.itb > ram.txt
    strings $p/u-boot.itb > prompt.txt
    strings $d/u-boot.itb > card.txt
    for v in ram prompt; do
      grep -q '^bootcmd=echo; echo "OOS RAM boot: .*reset$' $v.txt || { echo "$v: the RAM-only bootcmd is not the printing reset"; exit 1; }
      for x in '^oos_boot=' '^oos_load=' '^oos_copy=' '^oos_rollback=' '^oos_count=' '^oos_cnt_write=' '^oos_card=' '^oos_devtype=' '^oos_devnum=' '^oos_board_init=' '^oos_cnt_lba=' '^oos_img_lba='; do
        ! grep -q "$x" $v.txt || { echo "$v: the RAM-only environment carries the card flow ($x)"; exit 1; }
      done
      for x in '^oos_header=' '^oos_kernel=' '^oos_id=' '^oos_fdt=' '^oos_go=' '^oos_rsce=' '^oos_ramboot=' '^oos_buf=0x20000000$' '^kernel_addr_r=0x02000000$'; do
        grep -q "$x" $v.txt || { echo "$v: the RAM-only environment lacks $x"; exit 1; }
      done
      # no card command in any of its variables (mmc read/write, part)
      ! grep -E '^oos_[a-z_]*=.*(mmc (read|write|dev)|\$\{oos_devtype\} (read|write|dev)|part size)' $v.txt || { echo "$v: a card access in the RAM-only environment"; exit 1; }
      grep -q '^stdout=serial,vidconsole,nc$' $v.txt || { echo "$v: the RAM-only stdout is not serial,vidconsole,nc"; exit 1; }
    done
    grep -q '^bootcmd=run oos_board_init; run oos_boot$' card.txt || { echo "the card's bootcmd is not the boot flow"; exit 1; }
    grep -q '^stdout=serial,vidconsole$' card.txt || { echo "the card's stdout is not serial,vidconsole"; exit 1; }
    # the card's environment: the shared image checks and the card flow, no RAM boot command
    for x in '^oos_header=' '^oos_go=' '^oos_start=' '^oos_boot=' '^oos_load=' '^oos_devtype=mmc$'; do
      grep -q "$x" card.txt || { echo "the card's environment lacks $x"; exit 1; }
    done
    ! grep -q '^oos_ramboot=\|^oos_rsce=' card.txt || { echo "the card's environment carries the RAM boot's command"; exit 1; }
    mkdir $out
    sha256sum $d/u-boot-rockchip-usb47?.bin $r/u-boot-rockchip-usb47?.bin $p/u-boot-rockchip-usb47?.bin $t/u-boot-rockchip-usb47?.bin > $out/stages.sha256
    cp cfg.diff $out/
  ''
