# The kernel's usr/gen_init_cpio: writes a newc cpio from a spec file (exact modes, uid 0, device nodes) without
# needing root, with one fixed time stamp.
{
  stdenv,
  kernelSrc,
}:
stdenv.mkDerivation {
  pname = "gen-init-cpio";
  version = "0";
  src = kernelSrc;
  dontConfigure = true;
  unpackPhase = ''
    tar -xf $src --wildcards '*/usr/gen_init_cpio.c' --strip-components=1
  '';
  buildPhase = ''
    $CC -O2 -o gen_init_cpio usr/gen_init_cpio.c
  '';
  installPhase = ''
    install -Dm755 gen_init_cpio $out/bin/gen_init_cpio
  '';
}
