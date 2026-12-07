# The whole OOS system natively on x86_64, in QEMU with KVM: the MHO900's userland (family mho) on virtio devices,
# the card a GPT card image as on the full card (`nix run .#vm-x86`, checks.vm-x86). Built with platform "x86_64"
# (nix/flake/configurations.nix).
{
  imports = [ ../nix/modules/board/qemu-x86.nix ];

  oos.name = "qemu-x86";
  oos.boot.backend = "uboot";
}
