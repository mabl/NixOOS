# patches/linux

Applied in the order of `series`; `optional/` holds the 5.0 GT/s patch (`oos.hardware.pcie.allowGen2`, off by default,
not for upstream). What each patch does and why: [docs/patches.md](../../docs/patches.md).

0007 is not ours: patch 1/5 of Alexey Charkov's RK3576 reboot-mode series as posted (v3, `Acked-by: Rob Herring`, its
`Link:` in the patch), carried unchanged for the board DTS's `mode-maskrom` (G-BOOT-4). To drop when Linux takes it.

0008 and 0009 are ours, written for upstream (`clk: rockchip: pll:`): 0008, the minimal fix with the four `Fixes:`
tags, restores a PLL that does not lock once instead of recursing until the stack overflows (G-CLK-1; verified on
unit 2); 0009 prints the PLL's registers at each failure, for the open cause (G-CLK-2). To drop when Linux takes an
equivalent.

0010 is Rockchip's: Elaine Zhang's `89fdf6df2855` from rockchip-linux/kernel (posted to linux-rockchip, not merged),
ported onto 0008's `apply_params` helper with a 1 µs hold of the power down; her authorship and `Signed-off-by` kept,
ours added. It powers an RK3399-type PLL down while its parameters change (G-CLK-2): with it the panel's VPLL, handed
over running by U-Boot, locks at the kernel's retune and the panel shows OOS correctly (verified on unit 2). To drop
when Linux takes an equivalent.

0011 is ours, written for upstream, the kernel's side of U-Boot 0022 (G-DISP-9): it sets the RK3399 VOPs' AXI
outstanding cap (`VOP_SYS_CTRL1` 30 and its enable) at `vop_initial()`, as Rockchip's kernel does; its effect is not
measured. On unit 2 `SYS_CTRL1` reads `0x0003d000` under the kernel on the VOP that drives the panel. To drop when
Linux takes an equivalent.
