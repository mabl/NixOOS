# OOS's GPU helper (gpu/oos-gpu.c): GLES 3 through EGL on the Panfrost render node. Dynamically linked against
# glibc and the slim Mesa; the initramfs carries its library closure.
{
  lib,
  stdenv,
  src,
  # what provides libEGL and libGLESv2 with their headers: the slim Mesa on the scope; libglvnd for the build host's
  # helper of checks.oos-gpu-host, with nixpkgs' Mesa (llvmpipe) behind it
  mesa,
}:
stdenv.mkDerivation {
  pname = "oos-gpu";
  version = "0";
  inherit src;

  buildInputs = [ mesa ];
  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    $CC -std=gnu11 -O2 -Wall -Wextra -o oos-gpu gpu/oos-gpu.c -lEGL -lGLESv2
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 oos-gpu $out/bin/oos-gpu
    runHook postInstall
  '';

  meta = {
    description = "OOS GPU helper";
    license = lib.licenses.gpl2Plus;
  };
}
