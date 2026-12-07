# U-Boot configuration of the USB keyboard at U-Boot's prompt (oos.uboot.usbKeyboard), over config.nix. The symbol
# CONFIG_USB_KEYBOARD also switches the control tree's USB nodes (rk3399-rigol-mho900.dts, preprocessed with U-Boot's
# configuration) and the environment's stdin (mho900.env: usbkbd in it with the symbol, not without).
enabled:
if enabled then
  # A keyboard on the front USB-A ports, which hang off DWC3 #1 (usb@fe900000) as a host, through its USB 2.0 PHY
  # (u2phy1's OTG port, Innosilicon) and its USB 3.0 PHY (the Type-C PHY tcphy1: dwc3-generic takes every PHY the node
  # names and fails without one). The drivers are those every RK3399 board with USB host in U-Boot has
  # (rock-pi-4-rk3399_defconfig; the xhci-dwc3 driver for a flat snps,dwc3 node is not one of them). The keyboard is
  # the only USB device: no storage, no network over USB, no gadget (config.nix). `preboot` (preboot.nix) runs
  # `usb start` before the boot delay, so that a key during the delay stops autoboot; the keyboard driver adds its
  # usbkbd device to the console when it finds a keyboard. Nothing of USB in SPL (SPL_DM_USB would compile the USB
  # uclass helpers into it).
  [
    "CONFIG_USB_XHCI_HCD=y"
    "# CONFIG_SPL_DM_USB is not set"
    "CONFIG_USB_DWC3=y"
    "CONFIG_USB_DWC3_GENERIC=y"
    "CONFIG_PHY_ROCKCHIP_INNO_USB2=y"
    "CONFIG_PHY_ROCKCHIP_TYPEC=y"
    "CONFIG_USB_KEYBOARD=y"
    "CONFIG_CMD_USB=y"
    "# CONFIG_USB_STORAGE is not set"
  ]
else
  # no USB host at all: the controllers stay disabled in the control tree, no usbkbd device can exist (input is UART2
  # alone, and the network console when it is built)
  [
    "# CONFIG_USB_XHCI_HCD is not set"
    "# CONFIG_USB_KEYBOARD is not set"
    "# CONFIG_CMD_USB is not set"
  ]
