# OOS's host tools for images and cards, installed as commands with the board family set:
#   oos-bootimg       boot/oos-bootimg.py (build, info, unpack the Android boot image)
#   oos-card-install  boot/card-install.py (put a boot image into the stock card's recovery)
#   oos-build-gel     boot/build-gel.py (the stock updater's install file of an update package)
#   oos-switch        boot/switch.py (what the stock loader boots: OOS or stock, by the magic of `boot`)
# They read the board's values from rootfs/board/<family>/etc/oos-board next to them.
{
  lib,
  stdenvNoCC,
  makeWrapper,
  python3,
  src,
  board,
}:
stdenvNoCC.mkDerivation {
  pname = "oos-tools-${board}";
  version = "0";
  inherit src;

  nativeBuildInputs = [ makeWrapper ];
  dontConfigure = true;
  dontBuild = true;
  # boot/gel/do_extract.sh goes into the GEL as it is: the stock system runs it by its #!/system/bin/sh. The Python
  # tools need no shebangs, their wrappers and card-install.py start them with python3.
  dontPatchShebangs = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/oos
    mkdir -p $share/rootfs/board $out/bin
    cp -r boot $share/boot
    cp -r rootfs/board/${board} $share/rootfs/board/${board}
    for t in oos-bootimg:oos-bootimg.py oos-card-install:card-install.py oos-build-gel:build-gel.py oos-switch:switch.py; do
      makeWrapper ${python3}/bin/python3 $out/bin/''${t%%:*} \
        --add-flags "$share/boot/''${t#*:}" --set OOS_BOARD ${board}
    done
    runHook postInstall
  '';

  meta = {
    description = "OOS boot image and card tools for the ${board} board family";
    license = lib.licenses.gpl2Plus;
    mainProgram = "oos-bootimg";
  };
}
