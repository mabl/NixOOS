# RK3399 SoC defaults shared by every RK3399 board.
{ lib, config, ... }:
{
  oos.board = {
    # UART2: 115200 baud under the stock loader, which uses it; 1.5 Mbaud on the full card, where SPL, TF-A and
    # U-Boot all use their upstream default (TF-A takes no other rate without a device tree from SPL).
    console = lib.mkDefault (
      if config.oos.boot.backend == "uboot" then "ttyS2,1500000n8" else "ttyS2,115200n8"
    );
    earlycon = lib.mkDefault "uart8250,mmio32,0xff1a0000";
  };
}
