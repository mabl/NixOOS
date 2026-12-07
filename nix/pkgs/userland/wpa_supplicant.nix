# wpa_supplicant and wpa_cli as OOS's image has them (rootfs/build-wlan-tools.sh): only what WPA/WPA2 personal
# needs, nl80211, the control socket, the internal crypto, PMF, a log file (oos-wlan's `-f`). No EAP, no SAE, no
# P2P, no WPS, no OpenSSL, no readline; libnl is the only library.
{
  stdenv,
  wpa_supplicant,
  pkg-config,
  libnl,
}:
stdenv.mkDerivation {
  pname = "wpa_supplicant-oos";
  inherit (wpa_supplicant) version src;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ libnl ];

  # OOS's .config, whole (not over the defconfig)
  configurePhase = ''
    runHook preConfigure
    cd wpa_supplicant
    cat > .config <<EOF
    CONFIG_DRIVER_NL80211=y
    CONFIG_LIBNL32=y
    CONFIG_CTRL_IFACE=y
    CONFIG_BACKEND=file
    CONFIG_TLS=internal
    CONFIG_INTERNAL_LIBTOMMATH=y
    CONFIG_NO_RANDOM_POOL=y
    CONFIG_GETRANDOM=y
    CONFIG_IEEE80211W=y
    CONFIG_NO_CONFIG_BLOBS=y
    CONFIG_DEBUG_FILE=y
    EOF
    runHook postConfigure
  '';

  env = {
    CFLAGS = "-MMD -Os -Wall -ffunction-sections -fdata-sections";
    LDFLAGS = "-Wl,--gc-sections";
  };

  buildFlags = [
    "wpa_supplicant"
    "wpa_cli"
  ];
  enableParallelBuilding = true;
  # the symbol tables too, as OOS strips its programs (nixpkgs strips debug sections only)
  stripAllList = [ "bin" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 wpa_supplicant $out/bin/wpa_supplicant
    install -Dm755 wpa_cli $out/bin/wpa_cli
    # the licence stands in the README (COPYING points there)
    install -Dm644 ../COPYING $out/share/licenses/wpa_supplicant/COPYING
    install -Dm644 ../README $out/share/licenses/wpa_supplicant/README
    runHook postInstall
  '';

  meta = {
    inherit (wpa_supplicant.meta) homepage license;
    description = "wpa_supplicant and wpa_cli, configured as OOS's image";
  };
}
