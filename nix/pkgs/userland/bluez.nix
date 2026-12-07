# bluetoothd and btmon only, configured as OOS's image (no audio profiles, no client, no udev or systemd).
{
  lib,
  stdenv,
  bluez,
  pkg-config,
  autoreconfHook,
  python3,
  dbus,
  glib,
}:
stdenv.mkDerivation {
  pname = "bluez-oos";
  inherit (bluez) version src;

  nativeBuildInputs = [
    pkg-config
    autoreconfHook
    python3
  ];
  buildInputs = [
    dbus
    glib
  ];

  configureFlags = [
    "--sysconfdir=/etc"
    "--localstatedir=/var"
    "--disable-systemd"
    "--disable-udev"
    "--disable-cups"
    "--disable-obex"
    "--disable-mesh"
    "--disable-midi"
    "--disable-manpages"
    "--disable-a2dp"
    "--disable-avrcp"
    "--disable-network"
    "--disable-bap"
    "--disable-bass"
    "--disable-mcp"
    "--disable-vcp"
    "--disable-micp"
    "--disable-ccp"
    "--disable-csip"
    "--disable-asha"
    "--disable-client"
    "--disable-tools"
    "--disable-tests"
    "--enable-monitor"
    "--enable-static"
    "--disable-shared"
  ];

  enableParallelBuilding = true;
  # the symbol tables too, as OOS strips its programs (nixpkgs strips debug sections only)
  stripAllList = [ "bin" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 src/bluetoothd $out/bin/bluetoothd
    install -Dm755 monitor/btmon $out/bin/btmon
    install -Dm644 COPYING $out/share/licenses/bluez/COPYING
    runHook postInstall
  '';

  meta = {
    description = "BlueZ bluetoothd and btmon for the OOS image";
    license = lib.licenses.gpl2Plus;
  };
}
