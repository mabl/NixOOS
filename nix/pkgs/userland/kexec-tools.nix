# kexec as OOS's image has it (rootfs/build-kexec.sh): without compressed-image support (zlib, lzma, zstd) and Xen.
# oos-update hands it an uncompressed Image and the device tree (`kexec -c --dtb`).
{ kexec-tools }:
kexec-tools.overrideAttrs (old: {
  pname = "kexec-tools-oos";
  # (the static package set propagates build inputs)
  buildInputs = [ ];
  propagatedBuildInputs = [ ];
  configureFlags = old.configureFlags ++ [
    "--without-zlib"
    "--without-lzma"
    "--without-zstd"
    "--without-xen"
  ];
  # the symbol tables too, as OOS strips its programs (nixpkgs strips debug sections only)
  stripAllList = [ "bin" ];
  env = (old.env or { }) // {
    NIX_CFLAGS_COMPILE = "-Os";
  };
  postInstall = (old.postInstall or "") + ''
    install -Dm644 COPYING $out/share/licenses/kexec-tools/COPYING
  '';
  meta = old.meta // {
    description = "kexec, configured as OOS's image";
  };
})
