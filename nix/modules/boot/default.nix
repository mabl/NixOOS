# How the system is started. Two backends:
#  - stock-recovery: Android boot image in the `recovery` partition of the stock card, started by the stock
#    Rockchip loader (side-install).
#  - uboot: our own card with TF-A + U-Boot and a GPT (full card).
{ lib, config, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.oos.boot;
in
{
  imports = [
    ./android-image.nix
    ./uboot.nix
  ];

  options.oos.boot = {
    backend = mkOption {
      type = types.enum [
        "stock-recovery"
        "uboot"
      ];
      description = "Boot backend; see the module header.";
    };

    kernelParams = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Kernel command line, written into the device tree's /chosen/bootargs and the image header.";
    };
  };

  config.oos.boot.kernelParams = lib.mkMerge [
    (lib.mkBefore (
      lib.optional (config.oos.board.earlycon != null) "earlycon=${config.oos.board.earlycon}"
      ++ [
        "console=tty0"
        "console=${config.oos.board.console}"
        "loglevel=7"
        "rdinit=/init"
        # the panic reboot is the kernel's configuration (PANIC_TIMEOUT), so that oos.features.debug can turn it off
      ]
    ))
    (lib.mkIf (cfg.backend == "stock-recovery") [
      # the stock card has no partition table the kernel reads: name OOS's data area by its sectors
      "blkdevparts=mmcblk0:16M@252M(oosdata)"
    ])
  ];
}
