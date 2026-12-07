# patches/u-boot

Applied in the order of `series`, to the U-Boot of every board (the MHO900's full card and the QEMU machine; only the
MHO900's configuration builds the code they touch). What each patch does and why:
[docs/patches.md](../../docs/patches.md). All are ours, written for upstream; each is to be dropped when upstream
takes an equivalent. Their `Signed-off-by` is the placeholder `NixOOS contributors <nixoos@example.invalid>` until
they are sent. Hardware status as [bringup.md](../../docs/bringup.md) records it; all runs are RAM boots of unit 2.

0001–0013 light the built-in panel from U-Boot (G-DISP-6): VOP-lit drives DSI0 through the `dw_mipi_dsi_rockchip`
bridge, a panel driver sends the stock loader's seven commands, and VOP-lit stops its scanout before the kernel starts.
The control trees delete the board's unused VOP links. Verified on unit 2: the panel lit by U-Boot (logo, console
text) and the kernel's picture following at `booti`; a card boot and the error paths not run.

0014 and 0015 fix the mask ROM request at a USB boot (G-BOOT-2): a TPL or SPL that links the BootROM helper and was
loaded over USB consumes the request instead of returning to the ROM for download. Verified on unit 2 with an
open-mode build (TPL, the helper in SPL): without them that SPL returns to the ROM, with them the chain runs from
Rockchip's `rk3399_ddr_800MHz_v1.30.bin` or U-Boot's TPL through SPL and TF-A to U-Boot. The default card build (no
TPL, no helper in SPL) never runs this code.

0016 teaches the RK3399's GMAC glue RMII (G-NET-3), as Linux's `dwmac-rk.c` has it, for the console over Ethernet of
the RAM-only U-Boot (`oos.uboot.netconsole`; the board's PHY is a 100 Mbit/s YT8512 on RMII); 0017 makes `eth_init()`
report a MAC that failed to start instead of success, with a sandbox DM test. The card's default U-Boot builds no
network code, so both are inert there. 0016 verified on unit 2 (link, DHCP and U-Boot's log by broadcast).

0018 sets up the clocks in SPL when the TPL is external (G-BOOT-3): `spl_board_init()` on the RK3399 probes the clock
controller under `CONFIG_ROCKCHIP_EXTERNAL_TPL`, which runs `rkclk_init()`. With Rockchip's DDR init as the TPL, SPL
otherwise does it only when a driver asks for a clock (the MMC driver on a card boot, nothing on a RAM boot), and
U-Boot proper's `rk3399_vop_set_clk()` takes `aclk_vop` from a CPLL nobody set to the 384 MHz it assumes. Verified on
unit 2: without it the panel's picture is torn by black bands, with it clean.

0019–0021 give U-Boot the unit's Ethernet address (G-NET-2): 0019 adds a read-only reader for Rockchip's vendor
storage (four 64 KiB copies at LBA 7168 of the SD card or eMMC; the valid copy with the highest version), its read path
for MMC ported from Rockchip's U-Boot (`arch/arm/mach-rockchip/vendor.c`, branch `next-dev`, copyright line kept)
without the other backends and without any write, with sandbox DM tests over a blkmap device; 0020 moves the lookup of
the MMC device U-Boot came from into a helper; 0021 has `rockchip_setup_macaddr()` take record 3 of that device's
vendor storage (or of `CONFIG_ROCKCHIP_VENDOR_STORAGE_MMC_DEV`) as `ethaddr` before the CPU-id address, never writing
one back as Rockchip's U-Boot does, from an `EVT_SETTINGS_R` spy before `console_init_r()`, so that the RAM-only
U-Boot's network console has its address for its first output. The MHO900's U-Boots enable it with `mmc 1`;
`fdt_fixup_ethernet()` passes the address to the kernel through the `ethernet0` alias of the kernel DTS. Verified on
unit 2: U-Boot and the kernel use the unit's address from the card's vendor storage.

0022 sets the RK3399 VOPs' AXI outstanding cap (`SYS_CTRL1` 30 and its enable, `0x3d000`) at probe, as the stock
loader and Rockchip's U-Boot and kernel do (G-DISP-9); its effect is not measured; Linux 0011 is the kernel's side.
Verified on unit 2: VOP-lit's `SYS_CTRL1` reads `0x0003d000` at U-Boot's prompt in both DRAM-init chains.

0023 keeps U-Boot's regulator autoset from writing a suspend state the device tree does not describe (G-PMIC-1):
without `regulator-state-mem` it wrote "on in suspend at the maximum voltage", which on the RK808 rewrites the sleep
registers the board's SLEEP input may select. With a sandbox DM test (fails without the fix). The MHO900's control tree
gives its RK808 rails no `regulator-state-mem`, so U-Boot leaves the sleep registers as they are. Verified on unit 2:
the sleep registers read under the kernel equal the incoming state.

0024–0030 are the RK3399 clock driver's PLL handling and what stops on its errors: 0024 reads a PLL's rate back from
its registers (the mode, the fraction, the power-down bit) and serves the PLL clock IDs from it; 0025 changes a PLL's
parameters with the PLL powered down, as Rockchip's kernel does (Linux 0010, G-CLK-2), powers up a PLL an earlier stage
left down and bounds the lock wait (10 ms), returning the error to the callers instead of hanging; 0026 divides
`aclk_vop` from CPLL's actual rate rather than the constant 384 MHz, refusing a CPLL below 198 MHz (G-DISP-8; the same
384 MHz where `rkclk_init()` set CPLL, so with 0018 nothing changes for this build); 0027 implements `clk dump` for the
CRU and the PMU CRU (every PLL with its state and parameters, the core, bus and VOP clocks), which the MHO900's U-Boots
enable (`CMD_CLK`). 0028–0030 make the boot stages stop on those errors: a failed CRU probe in TPL and SPL (0028), a
failed DRAM clock change or init passed up to the RAM device (0029), and a RAM device that fails in TPL or SPL (0030)
end in a message and `hang()` instead of an error pointer dereferenced or a boot without DRAM. Built and the arithmetic
tested on the host. Verified on unit 2 for the working path: both DRAM-init chains reach the prompt with every PLL
locked and `clk dump` as expected; the failure paths and 0026's refusal of a low CPLL are not exercised.

Not in the series: `boards/mho900/u-boot/ramboot-trace.patch`, the RAM boot's test-only trace
(`oos.uboot.ramBootTrace`), never in an image.

The series is generated from a U-Boot git tree at the exact source nixpkgs builds (`v2026.10`) with
`git format-patch --no-signature --zero-commit -N`.
