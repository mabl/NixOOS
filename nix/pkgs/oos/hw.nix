# OOS's small C helpers: oos-hw (register, GPIO and SPI access for a shell) and oos-usbmode (a WLAN or Bluetooth
# stick out of its driver-CD mode). Static.
{
  lib,
  stdenv,
  src,
}:
stdenv.mkDerivation {
  pname = "oos-hw";
  version = "0";
  inherit src;

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    for p in oos-hw oos-usbmode; do
      $CC -static -O2 -Wall -o $p tools/hw/$p.c
    done
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 -t $out/bin oos-hw oos-usbmode
    runHook postInstall
  '';

  meta = {
    description = "OOS hardware helpers for the shell";
    license = lib.licenses.gpl2Plus;
  };
}
