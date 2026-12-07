# Kernel configuration of QEMU's `virt` machine (aarch64): what the tests use. On top of `alldefconfig` and OOS's
# own needs (nix/modules/kernel/oos-config.nix).
{
  ARCH_VEXPRESS = "n";
  SERIAL_AMBA_PL011 = "y";
  SERIAL_AMBA_PL011_CONSOLE = "y";
  SERIAL_EARLYCON = "y";
  RTC_DRV_PL031 = "y";
  PCI = "y";
  PCI_HOST_GENERIC = "y";
  VIRTIO_MENU = "y";
  VIRTIO_PCI = "y";
  VIRTIO_MMIO = "y";
  VIRTIO_BLK = "y";
  VIRTIO_NET = "y";
  VIRTIO_INPUT = "y";
  HW_RANDOM = "y";
  HW_RANDOM_VIRTIO = "y";
  DRM_VIRTIO_GPU = "y";
  # the card: an SD card on QEMU's PCI SD host controller is mmcblk0, as on the scope
  MMC_SDHCI = "y";
  MMC_SDHCI_PCI = "y";
  NET_9P = "n";
}
