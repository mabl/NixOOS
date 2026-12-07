# Rigol MHO900 main board (MHO934/954/984/98): RK3399, internal SD card, Kintex-7-class FPGA on PCIe.
{
  lib,
  config,
  inputs,
  hostPkgs,
  ...
}:
let
  series = import ../../../patches/series.nix { inherit lib; };
  xdma = config.oos.kernel.packages.callPackage ../../pkgs/linux/xdma.nix {
    src = inputs.xdma;
    patches = series "xdma";
    deviceId = "0x7024";
    polling = true;
  };
  # the driver's source as built, for the binding of its temperature sensor (XDMA 0003)
  xdmaSource = hostPkgs.applyPatches {
    name = "xdma-source";
    src = inputs.xdma;
    patches = series "xdma";
  };
  # the RAM-only modes that stop at U-Boot's prompt for nix run .#ram-boot to type at (--boot, --ums)
  atPrompt = config.oos.uboot.ramOnly == "prompt" || config.oos.uboot.ramOnly == "ums";
in
{
  imports = [ ./rk3399.nix ];

  oos.board = {
    name = "mho900";
    family = "mho";
    model = "Rigol MHO900";
    imageName = "oos-mho900";
    gelStem = "MHO900_OOS";
    cardController = "fe320000";
  };

  oos.devicetree = {
    name = "rk3399-rigol-mho900";
    source = ../../../boards/mho900/linux/rk3399-rigol-mho900.dts;
    overlays =
      lib.optional (
        config.oos.boot.backend == "stock-recovery"
      ) ../../../boards/mho900/linux/overlays/stock-loader.dtso
      ++ lib.optional config.oos.hardware.pcie.allowGen2 ../../../boards/mho900/linux/overlays/pcie-gen2.dtso;
    # the FPGA endpoint's temperature register (XDMA 0003)
    bindings."pci/xlnx,xdma-temperature.yaml" =
      "${xdmaSource}/XDMA/linux-kernel/docs/bindings/xlnx,xdma-temperature.yaml";
  };

  oos.kernel.config = import ../../../boards/mho900/linux/kconfig.nix;

  # OOS's own start powers the acquisition board at boot in an image that starts acquisition (OOS 0046): off until its
  # bench pass and soak (docs/bringup.md, "L1 bench"); a local flake sets it for the bench
  oos.features.autoAcquisition = lib.mkDefault false;
  # the kernel's console on the panel in U-Boot's console font (boards/mho900/linux/kconfig.nix): on the full card,
  # where U-Boot's text precedes it; the side-install keeps OOS's release command line (checks.compare-release)
  oos.boot.kernelParams = lib.mkIf (config.oos.boot.backend != "stock-recovery") [
    "fbcon=font:TER16x32"
  ];

  # full card: U-Boot board files, added to the tree (our U-Boot patches: patches/u-boot); the RAM-only U-Boot of
  # nix run .#ram-boot (oos.uboot.ramOnly) takes the same configuration with its own environment and control tree
  # additions, no USB host, its console also on the network, and either no prompt (print-and-reset) or no autoboot
  # (prompt; ums, the prompt with the mass storage gadget on the rear port, boards/mho900/u-boot/usb-gadget.nix)
  oos.uboot = {
    # Rockchip's DDR init by default: the stock card runs this blob's v1.26, at 856 MHz (docs/mainline-gaps.md,
    # G-DDR-1, G-DDR-2); U-Boot's open TPL is the other choice
    dramInit = lib.mkDefault "rockchip-blob";
    rkbinTpl = lib.mkDefault "bin/rk33/rk3399_ddr_800MHz_v1.30.bin";
    # a USB keyboard on the front ports at U-Boot's prompt on the panel (boards/mho900/u-boot/usb-keyboard.nix); the
    # RAM-only U-Boot starts no USB host
    usbKeyboard = lib.mkDefault (config.oos.uboot.ramOnly == null);
    # the console over Ethernet (boards/mho900/u-boot/netconsole.nix, G-NET-3), for the RAM-only U-Boot: the scope has
    # no UART attached, and its panel is of no use to a remote operator; the card's U-Boot does without, so that no
    # start waits for the PHY's autonegotiation
    netconsole.enable = lib.mkDefault (config.oos.uboot.ramOnly != null);
    defconfig = "generic-rk3399_defconfig";
    config =
      import ../../../boards/mho900/u-boot/config.nix
      ++ (import ../../../boards/mho900/u-boot/dram-init.nix).${config.oos.uboot.dramInit}
      # the RK808's rails as the stock loader sets them (G-PMIC-1), in every variant
      ++ import ../../../boards/mho900/u-boot/pmic.nix
      ++ import ../../../boards/mho900/u-boot/usb-keyboard.nix config.oos.uboot.usbKeyboard
      # the mass storage gadget on the rear port: in the ums mode of the RAM-only U-Boot only
      ++ import ../../../boards/mho900/u-boot/usb-gadget.nix (config.oos.uboot.ramOnly == "ums")
      ++ import ../../../boards/mho900/u-boot/netconsole.nix config.oos.uboot.netconsole.enable
      ++ import ../../../boards/mho900/u-boot/preboot.nix {
        netconsole = config.oos.uboot.netconsole.enable;
        inherit (config.oos.uboot) usbKeyboard;
        ready = atPrompt;
      }
      ++ (
        if config.oos.uboot.ramOnly != null then
          [
            ''CONFIG_ENV_SOURCE_FILE="ram-boot"''
            # print-and-reset: autoboot at once, no key checked, no prompt; prompt and ums: no autoboot, the prompt for
            # the tool
            "CONFIG_BOOTDELAY=${if atPrompt then "-1" else "-2"}"
          ]
        else
          [
            ''CONFIG_ENV_SOURCE_FILE="mho900"''
            # the time a key (UART2, or the keyboard when it is built in) has to stop autoboot for the prompt: 2 s for a
            # hand on a keyboard at the scope, 1 s at a terminal
            "CONFIG_BOOTDELAY=${if config.oos.uboot.usbKeyboard then "2" else "1"}"
          ]
      );
    boardFiles = {
      "arch/arm/dts/rk3399-rigol-mho900.dts" = ../../../boards/mho900/u-boot/rk3399-rigol-mho900.dts;
      "include/oos-boot.env" = ../../../boards/common/u-boot/oos-boot.env;
      "include/oos-image.env" = ../../../boards/common/u-boot/oos-image.env;
      "include/mho900-memory.env" = ../../../boards/mho900/u-boot/mho900-memory.env;
      # the target's board header replaced by the board's (rk3399_common.h without the console variables)
      "include/configs/evb_rk3399.h" = ../../../boards/mho900/u-boot/rigol-mho900.h;
      # the network console's variables, from the options (the environment files include it with CONFIG_NETCONSOLE)
      "include/mho900-netconsole.env" = hostPkgs.writeText "mho900-netconsole.env" (
        ''
          /*
           * The console over Ethernet (oos.uboot.netconsole; boards/mho900/u-boot/netconsole.nix). No `ethaddr`
           * here unless oos.uboot.netconsole.ethaddr sets one: U-Boot takes the unit's address from the card's
           * vendor storage, else derives one from the CPU ID (config.nix). `dhcp` (preboot) leases the address,
           * and `autoload=no` keeps it from loading a file by TFTP afterwards. Without `ncip` the output is
           * broadcast to the whole link (255.255.255.255, UDP port 6666) and input taken from anyone there.
           */
          autoload=no
        ''
        + lib.optionalString (config.oos.uboot.netconsole.ethaddr != null) ''
          ethaddr=${config.oos.uboot.netconsole.ethaddr}
        ''
        + lib.optionalString (config.oos.uboot.netconsole.ncip != null) ''
          ncip=${config.oos.uboot.netconsole.ncip}
        ''
      );
    }
    // (
      if config.oos.uboot.ramOnly != null then
        {
          "arch/arm/dts/rk3399-rigol-mho900-u-boot.dtsi" = ../../../boards/mho900/u-boot/ram-boot-u-boot.dtsi;
          "arch/arm/dts/rk3399-rigol-mho900-card-u-boot.dtsi" =
            ../../../boards/mho900/u-boot/rk3399-rigol-mho900-u-boot.dtsi;
          "board/rockchip/evb_rk3399/ram-boot.env" = ../../../boards/mho900/u-boot/ram-boot.env;
          "include/oos-ramboot.env" = ../../../boards/common/u-boot/oos-ramboot.env;
        }
      else
        {
          "arch/arm/dts/rk3399-rigol-mho900-u-boot.dtsi" =
            ../../../boards/mho900/u-boot/rk3399-rigol-mho900-u-boot.dtsi;
          "board/rockchip/evb_rk3399/mho900.env" = ../../../boards/mho900/u-boot/mho900.env;
        }
    );
    dtbs = [ "rk3399-rigol-mho900.dtb" ];
    # the RAM boot's trace (oos.uboot.ramBootTrace) after the series, never in an image
    patches = lib.mkAfter (
      lib.optional config.oos.uboot.ramBootTrace ../../../boards/mho900/u-boot/ramboot-trace.patch
    );
    filesToInstall = [
      "idbloader.img"
      "u-boot.itb"
      "spl/u-boot-spl.bin"
      # the mask ROM's stages (CONFIG_ROCKCHIP_MASKROM_IMAGE); nix run .#ram-boot uploads the RAM-only variant's
      "u-boot-rockchip-usb471.bin"
      "u-boot-rockchip-usb472.bin"
      # U-Boot proper's symbols, for the checks (which hooks are linked); never on a card
      "System.map"
    ]
    ++ lib.optional (config.oos.uboot.dramInit == "open") "tpl/u-boot-tpl.bin";
    # what goes into which partition of the card
    cardFiles = {
      loader1 = "idbloader.img";
      loader2 = "u-boot.itb";
    };
  };

  # loaded by name: oos-board (touch), oos-fpgad (PCIe host, XDMA)
  oos.kernel.requiredModules = [
    "edt-ft5x06"
    "pcie_rockchip_host"
    "xdma_chr"
  ];

  # The FPGA's XDMA endpoint (10ee:7024); the stock driver runs it polled.
  oos.kernel.extraModules = [ xdma ];
  oos.rootfs.licensePackages = [
    (hostPkgs.callPackage ../../pkgs/license-files.nix { } {
      name = "xdma";
      package = xdma;
      # its files are GPL-2.0 (COPYING); the driver as Xilinx publishes it also under the BSD licence (LICENSE)
      files = [
        "XDMA/linux-kernel/COPYING"
        "XDMA/linux-kernel/LICENSE"
      ];
    })
  ];
}
