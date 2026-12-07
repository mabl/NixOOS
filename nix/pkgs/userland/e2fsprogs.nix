# e2fsck alone, as OOS's image has it (rootfs/build-fsck.sh): e2fsck.static with e2fsprogs' own libraries (ext2fs,
# blkid, uuid, ...), no NLS, no other library. oos-mount-data runs `e2fsck -p` on /oos before every mount; the
# configuration file is /etc/e2fsck.conf (OOS's: broken_system_clock).
{
  stdenv,
  buildPackages,
  e2fsprogs,
}:
stdenv.mkDerivation {
  pname = "e2fsprogs-oos";
  inherit (e2fsprogs) version src;

  depsBuildBuild = [ buildPackages.stdenv.cc ];

  configureFlags = [
    "--sysconfdir=/etc"
    "--disable-nls"
    "--disable-uuidd"
    "--disable-fuse2fs"
    "--disable-defrag"
    "--disable-imager"
    "--disable-resizer"
    "--disable-elf-shlibs"
  ];

  env.NIX_CFLAGS_COMPILE = "-Os";

  buildPhase = ''
    runHook preBuild
    make -j$NIX_BUILD_CORES libs
    make -C e2fsck -j$NIX_BUILD_CORES e2fsck.static
    runHook postBuild
  '';

  # the symbol tables too, as OOS strips its programs (nixpkgs strips debug sections only)
  stripAllList = [ "bin" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 e2fsck/e2fsck.static $out/bin/e2fsck
    install -Dm644 NOTICE $out/share/licenses/e2fsprogs/NOTICE
    # NOTICE refers to it for libuuid, which e2fsck links
    install -Dm644 lib/uuid/COPYING $out/share/licenses/e2fsprogs/uuid-COPYING
    runHook postInstall
  '';

  # the link map of an executable the build links under another name (nix/pkgs/userland/link-map.nix)
  passthru.linkMaps."bin/e2fsck" = "e2fsck.static.map";

  meta = {
    # licence as NOTICE lists it: GPL-2.0, lib/ext2fs and lib/e2p LGPL-2.0, lib/uuid BSD, lib/et and lib/ss MIT
    inherit (e2fsprogs.meta) homepage license;
    description = "e2fsck, configured as OOS's image";
  };
}
