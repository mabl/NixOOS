# Every module of an OOS system. A configuration (configurations/*.nix) imports this tree and sets options.
{
  imports = [
    ./core.nix
    ./board
    ./oos
    ./userland
    ./kernel
    ./devicetree.nix
    ./rootfs
    ./boot
    ./images
    ./features
    ./unit.nix
    ./dev-access.nix
    ./inventory.nix
    ./reproducible.nix
  ];
}
