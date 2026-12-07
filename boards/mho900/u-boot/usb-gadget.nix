# U-Boot configuration of the USB mass storage gadget on the rear port (oos.uboot.ramOnly = "ums"), over config.nix.
# The symbol CONFIG_USB_GADGET also switches the control tree's nodes of the rear port (rk3399-rigol-mho900.dts,
# preprocessed with U-Boot's configuration).
enabled:
if enabled then
  # The rear USB device port is DWC3 #0 (usb@fe800000), as a peripheral at USB 2.0 high speed through u2phy0's OTG
  # port alone (no Type-C PHY: the port is USB 2.0, as the kernel's tree says with maximum-speed = "high-speed"; the
  # same wiring as U-Boot's own rk3399-generic.dts). `ums 0 mmc 1`, typed by nix run .#ram-boot -- --ums over the
  # network console, exports the SD card in the slot to the computer on that port as a USB disk (the mass storage
  # function of the composite download gadget, g_dnl) until a ctrl-c, which the gadget's loop reads from the console
  # (so also from the network). No other function: no rockusb, no fastboot. The USB identity the gadget reports is
  # 2207:0010: Rockchip's vendor id (as every Rockchip board's U-Boot reports it) and the product id U-Boot gives its
  # ums gadget on Rockchip boards whatever USB_GADGET_PRODUCT_NUM says (arch/arm/mach-rockchip/board.c,
  # g_dnl_bind_fixup(): 0x0010 for "usb_dnl_ums"; the Kconfig value is set to the same so that the configuration reads
  # as what is on the wire), with the manufacturer string "OOS RAM boot" (the product string is g_dnl's "USB download
  # gadget"). Not Rockchip's Kconfig default for the RK3399, 2207:330c: that is the mask ROM's own identity, which the
  # tool watches for and the one xrock opens. The host side of USB stays off (no XHCI, no `usb start`: the keyboard is
  # usb-keyboard.nix, never in a RAM-only U-Boot), nothing of USB is in SPL.
  [
    "CONFIG_USB_GADGET=y"
    "CONFIG_DM_USB_GADGET=y"
    "CONFIG_USB_GADGET_DOWNLOAD=y"
    "CONFIG_USB_FUNCTION_MASS_STORAGE=y"
    "CONFIG_CMD_USB_MASS_STORAGE=y"
    # a ctrl-c ends `ums`, not any key: a stray character on the network console must not drop the disk
    "# CONFIG_CMD_UMS_ABORT_KEYED is not set"
    "# CONFIG_CMD_ROCKUSB is not set"
    "# CONFIG_USB_FUNCTION_ROCKUSB is not set"
    "# CONFIG_USB_FUNCTION_FASTBOOT is not set"
    "CONFIG_USB_DWC3=y"
    "CONFIG_USB_DWC3_GENERIC=y"
    "CONFIG_USB_DWC3_GADGET=y"
    "CONFIG_PHY_ROCKCHIP_INNO_USB2=y"
    "# CONFIG_PHY_ROCKCHIP_TYPEC is not set"
    "CONFIG_USB_GADGET_VENDOR_NUM=0x2207"
    "CONFIG_USB_GADGET_PRODUCT_NUM=0x0010"
    ''CONFIG_USB_GADGET_MANUFACTURER="OOS RAM boot"''
    "# CONFIG_SPL_USB_GADGET is not set"
    "# CONFIG_SPL_DM_USB is not set"
  ]
else
  # no USB download or mass storage modes: U-Boot is never a USB device (the rear port is the kernel's); the USB host
  # for the keyboard is usb-keyboard.nix. DM_USB_GADGET, which the defconfig's gadget selected, has to go too: it only
  # depends on DM_USB, which the host brings, and dwc3-generic then builds its peripheral driver against no gadget core
  [
    "# CONFIG_CMD_ROCKUSB is not set"
    "# CONFIG_CMD_USB_MASS_STORAGE is not set"
    "# CONFIG_USB_GADGET is not set"
    "# CONFIG_DM_USB_GADGET is not set"
  ]
