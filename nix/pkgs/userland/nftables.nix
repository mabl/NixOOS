# nft as OOS's image has it (rootfs/build-nft.sh): libmnl and libnftnl only, mini-gmp instead of GMP, no
# interactive mode (readline/editline), no JSON (jansson), no iptables compatibility (xtables).
{
  lib,
  stdenv,
  nftables,
  pkg-config,
  bison,
  flex,
  libmnl,
  libnftnl,
}:
stdenv.mkDerivation {
  pname = "nftables-oos";
  # nixpkgs' patches: a header fix for musl
  inherit (nftables) version src patches;

  nativeBuildInputs = [
    pkg-config
    bison
    flex
  ];
  buildInputs = [
    libmnl
    libnftnl
  ];

  configureFlags = [
    "--with-mini-gmp"
    "--without-cli"
    "--without-json"
    "--without-xtables"
    "--disable-man-doc"
    "--disable-debug"
  ];

  env = {
    NIX_CFLAGS_COMPILE = "-Os -ffunction-sections -fdata-sections";
    NIX_LDFLAGS = "--gc-sections";
  };

  enableParallelBuilding = true;
  # the symbol tables too, as OOS strips its programs (nixpkgs strips debug sections only)
  stripAllList = [ "bin" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 src/nft $out/bin/nft
    install -Dm644 COPYING $out/share/licenses/nftables/COPYING
    runHook postInstall
  '';

  meta = {
    inherit (nftables.meta) homepage;
    description = "nft, configured as OOS's image";
    # nftables' own code; its mini-gmp (src/mini-gmp.c)
    license =
      with lib.licenses;
      AND [
        gpl2Only
        (OR [
          lgpl3Plus
          gpl2Plus
        ])
      ];
  };
}
