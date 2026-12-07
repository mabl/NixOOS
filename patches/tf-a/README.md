# patches/tf-a

Applied in the order of `series`, to TF-A v2.16.0 (the flake input `tf-a`) after nixpkgs' removal of the HDCP blob,
for the full card's BL31. What each patch does and why: [docs/patches.md](../../docs/patches.md).

0001 is ours, written for upstream (`fix(rk3399):`): at cold boot BL31 sets both PL330 DMA controllers non-secure
through the SGRF and resets them, as Rockchip's code did until TF-A's `e35251143943` dropped it (G-TFA-1). Without it,
after Rockchip's DDR init, Linux finds no valid ID on either PL330, so SPI5 has no DMA and OOS no `/dev/spidev5.0`.
With it both PL330s bind and the FPGA loads (verified on unit 2). The `Signed-off-by` is the placeholder
`NixOOS contributors <nixoos@example.invalid>` until it is sent to review.trustedfirmware.org. To drop when TF-A takes an
equivalent.
