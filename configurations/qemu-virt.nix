# The same OOS userland on QEMU's `virt` machine, for tests without hardware (checks.qemu-*).
{
  imports = [ ../nix/modules/board/qemu-virt.nix ];

  oos.name = "qemu-virt";
  oos.boot.backend = "uboot";
}
