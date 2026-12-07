# U-Boot configuration of the MHO900 full card, on top of generic-rk3399_defconfig.
[
  ''CONFIG_DEFAULT_DEVICE_TREE="rk3399-rigol-mho900"''
  ''CONFIG_DEFAULT_FDT_FILE="rockchip/rk3399-rigol-mho900.dtb"''
  ''CONFIG_OF_LIST="rk3399-rigol-mho900"''
  ''CONFIG_SPL_OF_LIST="rk3399-rigol-mho900"''

  # the DRAM init (TPL) is in dram-init.nix
  # PSCI reset cannot link into the open TPL; U-Boot resets through the CRU instead (as rockpro64), with either TPL
  "# CONFIG_SYSRESET_PSCI is not set"

  # boot from the SD card only: no SPI flash image or loading
  "# CONFIG_ROCKCHIP_SPI_IMAGE is not set"
  "# CONFIG_SPL_SPI_LOAD is not set"
  "# CONFIG_SPL_SPI_FLASH_SUPPORT is not set"
  "# CONFIG_MMC_SDHCI is not set"

  # the stages the mask ROM takes over USB, packed by binman beside the card's images: u-boot-rockchip-usb471.bin (the
  # DRAM init, 0x471) and u-boot-rockchip-usb472.bin (SPL with u-boot.itb, 0x472); nix run .#ram-boot uploads those
  # of its RAM-only variant (oos.uboot.ramOnly). It selects SPL_RAM_DEVICE: SPL links the RAM load method, which
  # board_boot_order() puts first only when the ROM reports a USB boot; U-Boot proper's code is unchanged, its control
  # device tree carries binman's description of the two images. The RAM-only variant's have run on unit 2; the card
  # build's own have not (docs/bringup.md)
  "CONFIG_ROCKCHIP_MASKROM_IMAGE=y"

  # no environment storage; the default environment holds the boot flow (the environment file and the boot delay are
  # the board module's: they differ for the RAM-only U-Boot of nix run .#ram-boot, and the delay with the keyboard)
  "CONFIG_ENV_IS_NOWHERE=y"

  # what the boot script uses
  "CONFIG_CMD_SETEXPR=y"
  "CONFIG_CMD_ITEST=y"
  "CONFIG_CMD_PART=y"
  "CONFIG_CMD_FDT=y"
  "CONFIG_CMD_BOOTI=y"
  "CONFIG_CMD_MEMORY=y"
  "CONFIG_HUSH_PARSER=y"
  # the image id check (SHA-1, as the stock loader checks it)
  "CONFIG_CMD_HASH=y"
  "CONFIG_HASH_VERIFY=y"
  "CONFIG_SHA1=y"
  # the GPT check (CRC32 of the header and the entries)
  "CONFIG_CRC32=y"
  "CONFIG_MMC_WRITE=y"
  "CONFIG_EFI_PARTITION=y"

  # diagnostics at the prompt (UART2, the keyboard, or the RAM-only U-Boot's network console): `clk dump` prints every
  # PLL (rate, mode, lock, power down, parameters) and the core, bus and VOP clocks as the CRU's registers set them
  # (U-Boot 0027)
  "CONFIG_CMD_CLK=y"

  # the unit's Ethernet address (G-NET-2): U-Boot 0019-0021 read record 3 of Rockchip's vendor storage (four copies at
  # 3.5 MiB on the card, the stock card's unit data; flash-card --from-backup copies it to a full card) on the MMC
  # device U-Boot proper came from, else on mmc 1 (the SD card: a RAM boot over USB reads the card in the slot), when
  # the environment has no `ethaddr`; without a valid address there, the CPU-ID hash of mainline (HASH, SHA256)
  # gives a locally administered one. Read only. The kernel gets it as the GMAC's local-mac-address
  # (fdt_fixup_ethernet() at booti, through the `ethernet0` alias of the kernel's device tree)
  "CONFIG_ROCKCHIP_VENDOR_STORAGE=y"
  "CONFIG_ROCKCHIP_VENDOR_STORAGE_MMC_DEV=1"

  # the built-in panel: VOP-lit, DSI0 as a video bridge (patches/u-boot), the panel and its PWM backlight. It shows
  # U-Boot's logo on black and U-Boot's console (the banner, the boot script's OOS: lines, the prompt) in Terminus 16x32
  # (VIDEO_FONT_16X32 is video_font_ter16x32.h; the kernel's fbcon uses the same font, boards/mho900/linux/kconfig.nix)
  # next to UART2: stdout and stderr are serial,vidconsole in the environment; stdin is serial, plus the USB keyboard
  # of usb-keyboard.nix (oos.uboot.usbKeyboard)
  "CONFIG_VIDEO=y"
  "CONFIG_CONSOLE_MUX=y"
  "CONFIG_SYS_CONSOLE_IS_IN_ENV=y"
  "CONFIG_VIDEO_FONT_16X32=y"
  "# CONFIG_VIDEO_FONT_8X16 is not set"
  "CONFIG_VIDEO_LOGO=y"
  "CONFIG_VIDEO_ROCKCHIP=y"
  "CONFIG_DISPLAY_ROCKCHIP_DW_MIPI=y"
  "CONFIG_VIDEO_BRIDGE=y"
  "CONFIG_PANEL=y"
  "CONFIG_VIDEO_LCD_RIGOL_DHO900=y"
  "CONFIG_BACKLIGHT_PWM=y"
  "CONFIG_PWM_ROCKCHIP=y"
  # the OS gets no frame buffer: VOP-lit stops its scanout (and the panel goes dark) when booti starts the kernel
  "CONFIG_VIDEO_REMOVE=y"

  # USB: the host for the keyboard is usb-keyboard.nix (oos.uboot.usbKeyboard); the device side, the mass storage
  # gadget on the rear port, is usb-gadget.nix, on only in the RAM-only U-Boot of nix run .#ram-boot -- --ums
  # (oos.uboot.ramOnly = "ums"); the card's U-Boot is never a USB device (the rear port is the kernel's)
]
