# oos-system-conf-check (./system-conf-check): checks a system.conf with OOS's own parsers, for the board family
# `board`. A crate of this repository built inside the patched OOS tree, on OOS's crates oos-system and oos-hal as
# path dependencies, with the toolchain OOS pins (passed in from the package set's host build).
{
  lib,
  makeRustPlatform,
  src,
  board,
  toolchain,
}:
let
  rustPlatform = makeRustPlatform {
    rustc = toolchain;
    cargo = toolchain;
  };
in
rustPlatform.buildRustPackage {
  pname = "oos-system-conf-check";
  version = "0";
  inherit src;

  # into the tree before cargo's set-up hook looks for the crate
  postUnpack = ''
    cp -r ${./system-conf-check} "$sourceRoot/ui/system-conf-check"
    chmod -R u+w "$sourceRoot/ui/system-conf-check"
  '';
  cargoRoot = "ui/system-conf-check";
  buildAndTestSubdir = "ui/system-conf-check";
  cargoLock.lockFile = ./system-conf-check/Cargo.lock;

  env.OOS_BOARD = board;
  auditable = false;

  meta = {
    description = "Checks an OOS system.conf with OOS's own parsers (board family ${board})";
    license = lib.licenses.gpl2Plus;
    mainProgram = "oos-system-conf-check";
  };
}
