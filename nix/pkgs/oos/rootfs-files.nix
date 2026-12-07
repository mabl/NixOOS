# OOS's files for the initramfs: rootfs/initramfs with the board family's rootfs/board/<family> over it, modes as in
# the tree. Nothing is fixed up: the scripts run on the scope, their #!/bin/sh must stay.
{
  lib,
  stdenvNoCC,
  src,
  board,
}:
stdenvNoCC.mkDerivation {
  pname = "oos-rootfs-files-${board}";
  version = "0";
  inherit src;

  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r --no-preserve=ownership rootfs/initramfs/. $out/
    cp -r --no-preserve=ownership rootfs/board/${board}/. $out/
    chmod -R u+w $out
    runHook postInstall
  '';

  meta = {
    description = "OOS initramfs scripts, configuration and firmware for the ${board} board family";
    license = lib.licenses.gpl2Plus;
  };
}
