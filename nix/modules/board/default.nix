# What a board is to the rest of the system. A board module (mho900.nix, qemu-virt.nix) sets these.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.oos.hardware.pcie.allowGen2 = mkOption {
    type = types.bool;
    default = false;
    description = ''
      Train the FPGA's PCIe link at 5.0 GT/s as the stock firmware does. Mainline limits the RK3399 to 2.5 GT/s
      because Rockchip warns of an undisclosed defect at 5.0 GT/s ("data loss or worse"). Enabling this applies
      the local patch patches/linux/optional/pcie-gen2-mho900.patch and sets max-link-speed = <2>.
      See docs/background/pcie-link-speed.md.
    '';
  };

  options.oos.board = {
    name = mkOption {
      type = types.str;
      description = "Board name, part of file names (mho900, qemu-virt).";
    };

    family = mkOption {
      type = types.enum [
        "dho"
        "mho"
      ];
      description = "OOS board family (OOS_BOARD): selects the hardware code compiled into the OOS programs.";
    };

    model = mkOption {
      type = types.str;
      description = "Model string of the device tree.";
    };

    imageName = mkOption {
      type = types.str;
      description = "Name in the boot image header (OOS_IMAGE_NAME).";
    };

    gelStem = mkOption {
      type = types.str;
      description = "Text the stock updater needs in the install file name (OOS_GEL_STEM).";
    };

    cardController = mkOption {
      type = types.str;
      description = "Part of the sysfs path of the boot card's controller (OOS_CARD_CONTROLLER).";
    };

    console = mkOption {
      type = types.str;
      description = "Serial console of the kernel (console= argument).";
    };

    earlycon = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "earlycon= argument of the kernel.";
    };
  };
}
