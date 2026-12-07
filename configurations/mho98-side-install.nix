# MHO98 (any MHO900) side-install: OOS in the `recovery` partition of the stock SD card, started by the stock
# loader. Install with `nix run .#install-recovery` or the .GEL file through the stock updater.
{
  imports = [ ../nix/modules/board/mho900.nix ];

  oos.name = "mho98-side-install";
  oos.boot.backend = "stock-recovery";
}
