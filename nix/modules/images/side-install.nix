# Side-install bundle (boot backend stock-recovery): the boot image for the stock card's `recovery` partition, the
# signed update package, and the install file the stock updater runs from a USB stick (<stem>_Install.GEL), built by
# OOS's boot/build-gel.py.
{
  lib,
  config,
  hostPkgs,
  ...
}:
let
  board = config.oos.board;
  build = config.system.build;
  n = config.oos.name;

  gel =
    hostPkgs.runCommand "${board.gelStem}_Install.GEL" { nativeBuildInputs = [ build.oos.tools ]; }
      ''
        mkdir -p $out
        oos-build-gel --package ${build.updatePackage}/${n}.oosupd --tool ${build.oos.fpgad}/bin/oos-update --out $out
      '';
in
{
  config = lib.mkIf (config.oos.boot.backend == "stock-recovery") {
    system.build.gel = gel;

    system.build.sideInstall = hostPkgs.runCommand "${n}-side-install" { } ''
      mkdir -p $out
      cp ${build.bootImage}/${n}.img ${build.bootImage}/info.txt $out/
      cp ${build.updatePackage}/${n}.oosupd $out/
      cp ${gel}/*.GEL $out/
      cd $out && sha256sum *.img *.oosupd *.GEL > SHA256SUMS
    '';
  };
}
