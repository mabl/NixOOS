# U-Boot configuration of the PMIC's rails (G-PMIC-1), over config.nix: the RK808 on I2C0 and the regulator driver
# that sets its LDOs and switches from the control tree (rk3399-rigol-mho900.dts, which says which rails and why) as
# the stock loader's U-Boot sets them, in U-Boot proper only; the card's U-Boot and the RAM-only ones alike.
[
  # Rockchip's I2C controller (the driver model I2C is the defconfig's) and the RK8xx PMIC and regulator drivers. The
  # regulator uclass runs regulator_autoset() for every rail with regulator-always-on or regulator-boot-on when it
  # binds them; no board code
  "CONFIG_SYS_I2C_ROCKCHIP=y"
  "CONFIG_PMIC_RK8XX=y"
  "CONFIG_REGULATOR_RK8XX=y"
  # nothing of it in SPL (or the open TPL): no I2C, no PMIC code there; SPL runs at the rails as they are, as the stock
  # chain's first stages do
  "# CONFIG_SPL_I2C is not set"
  "# CONFIG_SPL_POWER is not set"
  "# CONFIG_SPL_PMIC_RK8XX is not set"
  "# CONFIG_SPL_REGULATOR_RK8XX is not set"
  # the RK808 only: no driver for the SYR827/SYR828 (vdd_cpu_b, vdd_gpu), which the stock loader leaves alone, no
  # IO-domain driver (the stock loader writes no IO voltage select), no power-off on a charger plug-in (an RK808 cannot
  # tell; for battery boards)
  "# CONFIG_DM_REGULATOR_FAN53555 is not set"
  "# CONFIG_ROCKCHIP_IODOMAIN is not set"
  "# CONFIG_ROCKCHIP_RK8XX_DISABLE_BOOT_ON_POWERON is not set"
  # no `pmic` or `regulator` command in any variant: `pmic write` writes any register of the PMIC, the bucks' too, and
  # `regulator value -f` sets a voltage outside the device tree's limits, both reachable over the RAM-only U-Boot's
  # network console; v2026.10 has no read-only form. What U-Boot set is read under the kernel instead (G-PMIC-1)
  "# CONFIG_CMD_PMIC is not set"
  "# CONFIG_CMD_REGULATOR is not set"
]
