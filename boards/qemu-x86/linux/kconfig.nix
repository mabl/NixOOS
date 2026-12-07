# Kernel configuration of the x86_64 virtual machine (QEMU q35 with KVM): what `nix run .#vm-x86` and
# checks.vm-x86 start. On top of `alldefconfig` and OOS's own needs (nix/modules/kernel/oos-config.nix).
{
  # a KVM guest: paravirtual clock and spinlocks
  HYPERVISOR_GUEST = "y";
  PARAVIRT = "y";
  KVM_GUEST = "y";
  # the console on a serial port (ttyS2, as on the scope), CMOS clock
  SERIAL_8250 = "y";
  SERIAL_8250_CONSOLE = "y";
  SERIAL_EARLYCON = "y";
  RTC_DRV_CMOS = "y";
  PCI = "y";
  VIRTIO_MENU = "y";
  VIRTIO_PCI = "y";
  VIRTIO_BLK = "y";
  VIRTIO_NET = "y";
  VIRTIO_INPUT = "y";
  HW_RANDOM = "y";
  HW_RANDOM_VIRTIO = "y";
  # the display: virtio-gpu with the fbdev emulation OOS draws on (DRM_FBDEV_EMULATION is OOS's)
  DRM_VIRTIO_GPU = "y";
  # the card: an SD card on QEMU's PCI SD host controller is mmcblk0, as on the scope
  MMC_SDHCI = "y";
  MMC_SDHCI_PCI = "y";
  # the USB port: QEMU's xHCI controller, a stick on it as on the scope's front port (oos-usb; checks.vm-x86-usb)
  USB_XHCI_HCD = "y";
  USB_XHCI_PCI = "y";
  # simulated WLAN radios (beside cfg80211 and mac80211 of the WLAN feature): the WLAN test's stick and access points
  # (checks.vm-x86-wlan); a module, loaded only by that test
  MAC80211_HWSIM = "m";
  NET_9P = "n";
}
