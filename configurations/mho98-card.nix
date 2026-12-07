# MHO98 (any MHO900) full SD card: Rockchip's DDR init, then mainline U-Boot + TF-A; GPT, OOS image with a rollback copy.
# Write with `nix run .#flash-card`, which copies the unit's own /rigol data from a backup of the stock card.
{
  imports = [ ../nix/modules/board/mho900.nix ];

  oos.name = "mho98-card";
  oos.boot.backend = "uboot";
}
