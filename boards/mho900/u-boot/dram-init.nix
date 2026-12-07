# U-Boot configuration of each DRAM init of the MHO900 full card (oos.uboot.dramInit), over config.nix.
{
  # Rockchip's DDR init (rkbin) is the TPL binman packs into idbloader.img; U-Boot builds no TPL, so no open DRAM init
  # is built: SPL takes the size the blob leaves in PMUGRF os_reg2 (as generic-rk3399_defconfig)
  rockchip-blob = [
    "CONFIG_ROCKCHIP_EXTERNAL_TPL=y"
    "# CONFIG_TPL is not set"
    "# CONFIG_RAM_ROCKCHIP_LPDDR4 is not set"
  ];
  # U-Boot's TPL with the open LPDDR4 init
  open = [
    "# CONFIG_ROCKCHIP_EXTERNAL_TPL is not set"
    "CONFIG_TPL=y"
    "CONFIG_RAM_ROCKCHIP_LPDDR4=y"
  ];
}
