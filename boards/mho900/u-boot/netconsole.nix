# U-Boot configuration of the console over Ethernet (oos.uboot.netconsole), over config.nix. The symbol
# CONFIG_NETCONSOLE also switches the control tree's GMAC node (rk3399-rigol-mho900.dts, preprocessed with U-Boot's
# configuration) and the console variables of the environment (mho900.env, ram-boot.env: `nc` in stdin, stdout and
# stderr with it); `dhcp` runs as `preboot` (preboot.nix).
enabled:
if enabled then
  # The GMAC (ethernet@fe300000) in RMII to the board's Motorcomm YT8512, a 100 Mbit/s PHY at MDIO address 0, which
  # supplies the 50 MHz reference clock (clock_in_out "input"): the Designware MAC driver with Rockchip's glue, which
  # U-Boot 0016 (patches/u-boot) teaches the RK3399's RMII mode. The PHY gets U-Boot's generic driver, plain Clause 22
  # autonegotiation, as the bring-up choice: the stock kernel's Motorcomm module registers a YT8512 (ID 0x118) and a
  # YT8512B (0x128) on the same code, whose init sets only LED and sleep bits in extended registers and nothing of the
  # RMII clock, which the PHY supplies by its hardware configuration;
  # the unit's PHY ID has not been read, and U-Boot's motorcomm driver has an entry for neither. Link, autonegotiation
  # and DHCP worked so on unit 2 (2026-12-04, one RAM boot); the exact ID, the negotiated speed and the PHY's sleep and
  # clock behaviour without a link remain to verify (G-NET-3). A fix to U-Boot's eth_init(), 0017, makes a MAC that
  # fails to start report so instead of success.
  # The legacy network stack: netconsole (the `nc` console device, UDP, doc/usage/netconsole.rst) exists for it only.
  # `dhcp` for the address (`autoload=no` in the environment: no TFTP afterwards), with the subnet mask and the gateway
  # as the only options asked for; `ping` for a test at the prompt. No random Ethernet address: U-Boot takes the unit's
  # own from the card's vendor storage, else derives one from the CPU ID (config.nix, U-Boot 0021); a DHCP server
  # that keys its leases on that address gives a RAM boot the address the unit has under stock.
  # oos.uboot.netconsole.ethaddr can fix an address instead. `CMD_PXE` and `CMD_TFTPBOOT` come with
  # the defconfig's BOOTSTD_DEFAULTS once networking is on and cannot be deselected; no boot command runs them
  # (`autoload=no`): `tftpboot` is what the tool types at the prompt of the RAM-only U-Boot's prompt mode
  # (oos.uboot.ramOnly = "prompt") to fetch the OOS image from the computer, with `TFTP_TSIZE` so that it asks the
  # server for the file's size and draws a progress bar of 50 marks rather than one per block (24000 for a 35 MB image
  # over the network console). The TFTP server's port comes from the environment (`tftpdstp`, net/tftp.c, no Kconfig).
  # Nothing of the network in SPL. The `nc` device is input too: with the broadcast target anyone on the link can type
  # at U-Boot (nc_input_packet() takes any source), so a trusted network.
  # The pre-console buffer (U-Boot's RK3399 default, restated here because the console over the network relies on it):
  # what U-Boot proper prints before console_init_r() (banner, DRAM, the device counts) is kept at 0x0f200000, a
  # region nothing of the chain uses then (SPL below 0x04000000, U-Boot proper at 0x00800000, its FIT at 0x00200000),
  # and replayed to every console device but UART2 (`nc`, the panel) once they are selected from the environment.
  [
    "# CONFIG_NO_NET is not set"
    "CONFIG_NET=y"
    "CONFIG_NET_LEGACY=y"
    "CONFIG_NETCONSOLE=y"
    "CONFIG_ETH_DESIGNWARE=y"
    "CONFIG_GMAC_ROCKCHIP=y"
    "CONFIG_DM_ETH_PHY=y"
    "# CONFIG_DM_MDIO is not set"
    "# CONFIG_PHY_MOTORCOMM is not set"
    "# CONFIG_PHY_GIGE is not set"
    "# CONFIG_NET_RANDOM_ETHADDR is not set"
    "# CONFIG_SPL_NET is not set"
    "# CONFIG_BOOTDEV_ETH is not set"
    "CONFIG_CMD_NET=y"
    "CONFIG_CMD_DHCP=y"
    "CONFIG_CMD_PING=y"
    "CONFIG_BOOTP_SUBNETMASK=y"
    "CONFIG_BOOTP_GATEWAY=y"
    "# CONFIG_BOOTP_BOOTPATH is not set"
    "# CONFIG_BOOTP_DNS is not set"
    "# CONFIG_BOOTP_HOSTNAME is not set"
    "# CONFIG_BOOTP_PXE is not set"
    "# CONFIG_NET_TFTP_VARS is not set"
    "CONFIG_CMD_TFTPBOOT=y"
    "CONFIG_TFTP_TSIZE=y"
    "CONFIG_TFTP_BLOCKSIZE=1468"
    "# CONFIG_CMD_NFS is not set"
    "# CONFIG_CMD_MII is not set"
    "# CONFIG_CMD_MDIO is not set"
    "CONFIG_PRE_CONSOLE_BUFFER=y"
    "CONFIG_PRE_CON_BUF_ADDR=0x0f200000"
    "CONFIG_PRE_CON_BUF_SZ=4096"
  ]
else
  # no network at all (the defconfig's CONFIG_NO_NET): the GMAC stays disabled in the control tree, no Ethernet or PHY
  # driver, no network command, no `nc` console device
  [
    "CONFIG_NO_NET=y"
    "# CONFIG_NET is not set"
    "# CONFIG_NETCONSOLE is not set"
    "# CONFIG_GMAC_ROCKCHIP is not set"
    "# CONFIG_CMD_NET is not set"
  ]
