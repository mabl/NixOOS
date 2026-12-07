# QEMU's aarch64 `virt` machine, for tests without hardware: the MHO900's OOS userland (family mho) on virtio
# devices, the card as an SD card on QEMU's PCI SD host (mmcblk0), U-Boot as QEMU's firmware.
{
  lib,
  config,
  hostPkgs,
  ...
}:
let
  machine = import ../../lib/qemu-machine.nix;
  # dumped with U-Boot as the firmware, exactly as the tests start the machine: QEMU leaves devices out of the tree
  # it gives firmware (the PL061 GPIO and its keys)
  dtb = hostPkgs.runCommand "qemu-virt.dtb" { nativeBuildInputs = [ hostPkgs.qemu_test ]; } ''
    qemu-system-aarch64 ${lib.escapeShellArgs machine.args} -bios ${config.system.build.uboot}/u-boot.bin \
      -machine dumpdtb=$out -nographic
  '';
in
{
  oos.board = {
    name = "qemu-virt";
    family = "mho";
    model = "QEMU virt";
    imageName = "oos-qemu-virt";
    gelStem = "QEMU_OOS";
    # the SD card hangs off QEMU's PCI SD host controller
    cardController = "pci0000:00";
    console = "ttyAMA0";
    earlycon = "pl011,0x9000000";
  };

  oos.devicetree = {
    name = "qemu-virt";
    prebuilt = dtb;
  };

  oos.kernel.config = import ../../../boards/qemu-virt/linux/kconfig.nix;

  # no FPGA, no GPU of Panfrost's kind
  oos.features.gpu.enable = lib.mkDefault false;
  oos.features.autoAcquisition = lib.mkDefault false;

  oos.uboot = {
    defconfig = "qemu_arm64_defconfig";
    config = import ../../../boards/qemu-virt/u-boot/config.nix;
    boardFiles = {
      "board/emulation/qemu-arm/qemu-oos.env" = ../../../boards/qemu-virt/u-boot/qemu-oos.env;
      "include/oos-boot.env" = ../../../boards/common/u-boot/oos-boot.env;
      "include/oos-image.env" = ../../../boards/common/u-boot/oos-image.env;
      # the RAM boot's command, for the boot-flow test (nix/tests/boot-logic.nix)
      "include/oos-ramboot.env" = ../../../boards/common/u-boot/oos-ramboot.env;
    };
    filesToInstall = [ "u-boot.bin" ];
    bl31 = false;
  };
}
