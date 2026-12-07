# QEMU's x86_64 `q35` machine with KVM: the whole OOS system of the MHO900 (family mho) at the speed of the build
# host, natively compiled for x86_64 (configurations/qemu-x86.nix, mkOosSystem platform "x86_64"). The card is a
# GPT card image as on the full card, an SD card on QEMU's PCI SD host (mmcblk0); no U-Boot: the run script
# (nix/scripts/vm-x86.sh) loads kernel, initramfs and command line from the card's oos-image into QEMU.
{ lib, ... }:
{
  oos.board = {
    name = "qemu-x86";
    family = "mho";
    model = "QEMU x86_64";
    imageName = "oos-qemu-x86";
    gelStem = "QEMU_OOS";
    # the SD card hangs off QEMU's PCI SD host controller
    cardController = "pci0000:00";
    # the scope's console port: oos-ui talks to the front panel on ttyS0 (an empty port here, as is ttyS1)
    console = "ttyS2";
    earlycon = "uart8250,io,0x3e8";
  };

  oos.devicetree = {
    name = "qemu-x86";
    source = ../../../boards/qemu-x86/linux/qemu-x86.dts;
  };

  oos.kernel.config = import ../../../boards/qemu-x86/linux/kconfig.nix;

  # no FPGA; the GPU helper is Mesa's Panfrost, which needs the scope's Mali: OOS draws on the CPU
  oos.features.gpu.enable = lib.mkDefault false;
  oos.features.autoAcquisition = lib.mkDefault false;

  oos.uboot.enable = false;

  # an image on the card must carry an x86_64 kernel (OOS patch 0012)
  oos.rootfs.boardSettings.OOS_KERNEL_ARCH = "x86_64";
}
