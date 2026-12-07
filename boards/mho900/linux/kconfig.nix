# Kernel configuration of the MHO900 board's hardware, on top of `alldefconfig` and of what OOS needs on any board
# (nix/modules/kernel/oos-config.nix). Every symbol listed here must end up with exactly this value; the build fails
# otherwise (nix/pkgs/linux/config.nix). Feature modules (nix/modules/features) add their own symbols.
{
  # --- SoC and platform ---------------------------------------------------------------------------------------
  ARCH_ROCKCHIP = "y";
  NR_CPUS = "8";
  ARM64_VA_BITS_48 = "y";
  ARM_PSCI_CPUIDLE = "y";
  COMMON_CLK_RK808 = "y";
  COMMON_CLK_ROCKCHIP = "y";
  CLK_RK3399 = "y";
  PINCTRL_ROCKCHIP = "y";
  GPIO_ROCKCHIP = "y";
  ROCKCHIP_PM_DOMAINS = "y";
  ROCKCHIP_IODOMAIN = "y";
  ROCKCHIP_IOMMU = "y";
  IOMMU_SUPPORT = "y";
  NVMEM = "y";
  NVMEM_ROCKCHIP_EFUSE = "y";
  ARM_RK3399_DMC_DEVFREQ = "n";
  DMADEVICES = "y";
  PL330_DMA = "y";
  RESET_CONTROLLER = "y";
  MFD_SYSCON = "y";
  POWER_RESET = "y";
  REBOOT_MODE = "y";
  SYSCON_REBOOT_MODE = "y";

  # PMIC, regulators, RTC
  I2C_RK3X = "y";
  MFD_RK8XX_I2C = "y";
  REGULATOR = "y";
  REGULATOR_FIXED_VOLTAGE = "y";
  REGULATOR_PWM = "y";
  REGULATOR_RK808 = "y";
  REGULATOR_FAN53555 = "y";
  RTC_DRV_RK808 = "y";
  RTC_DRV_RX8010 = "y";

  # thermal, fan, sensors
  ROCKCHIP_THERMAL = "y";
  # trip events (the FPGA zone's hot trip) for user space
  THERMAL_NETLINK = "y";
  SENSORS_PWM_FAN = "y";
  SENSORS_TMP421 = "m";
  SENSORS_ADC128D818 = "m";
  IIO = "y";
  ROCKCHIP_SARADC = "y";
  PWM = "y";
  PWM_ROCKCHIP = "y";

  # serial: UART2 console, UART0 front panel, UART4 generator
  SERIAL_8250 = "y";
  SERIAL_8250_CONSOLE = "y";
  SERIAL_8250_DW = "y";
  SERIAL_8250_NR_UARTS = "5";
  SERIAL_8250_RUNTIME_UARTS = "5";
  SERIAL_OF_PLATFORM = "y";
  SERIAL_EARLYCON = "y";

  # SPI: FPGA configuration port through spidev
  SPI_ROCKCHIP = "y";

  # --- storage ------------------------------------------------------------------------------------------------
  MMC_DW = "y";
  MMC_DW_ROCKCHIP = "y";

  # --- display, GPU, video encoder ----------------------------------------------------------------------------
  DRM_ROCKCHIP = "y";
  ROCKCHIP_VOP = "y";
  ROCKCHIP_DW_MIPI_DSI = "y";
  ROCKCHIP_DW_HDMI = "y";
  DRM_DW_HDMI_CEC = "y";
  CEC_CORE = "y";
  DRM_PANEL_JADARD_JD9365DA_H3 = "y";
  BACKLIGHT_CLASS_DEVICE = "y";
  BACKLIGHT_PWM = "y";
  # the kernel's console on the panel (fbcon, console=tty0) in the font U-Boot's console uses, Terminus 16x32
  # (U-Boot's CONFIG_VIDEO_FONT_16X32 is that font, video_font_ter16x32.h; the fbcon=font:TER16x32 parameter selects
  # it here)
  FONTS = "y";
  FONT_8x16 = "y";
  FONT_TER16x32 = "y";
  DRM_PANFROST = "y";
  PM_DEVFREQ = "y";
  DEVFREQ_GOV_SIMPLE_ONDEMAND = "y";
  DEVFREQ_GOV_PERFORMANCE = "y";
  DEVFREQ_THERMAL = "y";
  MEDIA_SUPPORT = "y";
  MEDIA_SUPPORT_FILTER = "y";
  MEDIA_PLATFORM_SUPPORT = "y";
  MEDIA_CONTROLLER = "y";
  VIDEO_DEV = "y";
  V4L_MEM2MEM_DRIVERS = "y";
  VIDEO_HANTRO = "y";
  VIDEO_HANTRO_ROCKCHIP = "y";

  # --- input --------------------------------------------------------------------------------------------------
  INPUT_TOUCHSCREEN = "y";
  TOUCHSCREEN_EDT_FT5X06 = "m";

  # --- USB ----------------------------------------------------------------------------------------------------
  USB_XHCI_HCD = "y";
  USB_EHCI_HCD = "y";
  USB_EHCI_HCD_PLATFORM = "y";
  USB_OHCI_HCD = "y";
  USB_OHCI_HCD_PLATFORM = "y";
  USB_DWC3 = "y";
  USB_DWC3_DUAL_ROLE = "y";
  USB_DWC3_OF_SIMPLE = "y";
  EXTCON = "y";
  PHY_ROCKCHIP_INNO_USB2 = "y";
  PHY_ROCKCHIP_TYPEC = "y";
  USB_GADGET = "y";
  USB_CONFIGFS = "y";
  USB_CONFIGFS_ECM = "y";
  USB_CONFIGFS_RNDIS = "y";
  USB_CONFIGFS_F_FS = "y";
  USB_CONFIGFS_ACM = "y";
  USB_CONFIGFS_MASS_STORAGE = "y";

  # --- PCIe to the FPGA ---------------------------------------------------------------------------------------
  # The host driver is a module: OOS loads it only after the FPGA is configured.
  PCI = "y";
  PCI_MSI = "y";
  PCIE_ROCKCHIP_HOST = "m";
  PHY_ROCKCHIP_PCIE = "y";

  # --- network ------------------------------------------------------------------------------------------------
  NET_VENDOR_STMICRO = "y";
  ETHTOOL_NETLINK = "y";
  STMMAC_ETH = "y";
  STMMAC_PLATFORM = "y";
  DWMAC_ROCKCHIP = "y";
  PHYLIB = "y";
  MOTORCOMM_PHY = "y";
  # firewall (OOS's oos-firewall: nft inet table with ct state and sets)

}
