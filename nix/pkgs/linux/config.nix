# Generate a kernel .config: alldefconfig plus a fragment, through the kernel's own merge_config.sh. The build fails
# when a requested symbol did not end up with the requested value (a dependency is missing, a symbol was renamed).
{
  stdenv,
  buildPackages,
  bison,
  flex,
  perl,
  python3,
  src,
  version,
  patches ? [ ],
  # attribute set symbol -> "y" | "m" | "n" | literal value
  settings,
  oosLib,
}:
let
  fragment = builtins.toFile "oos.config" (oosLib.kconfigFragment settings);
in
stdenv.mkDerivation {
  pname = "linux-config";
  inherit version src patches;

  depsBuildBuild = [ buildPackages.stdenv.cc ];
  nativeBuildInputs = [
    bison
    flex
    perl
    python3
  ];

  makeFlags = [
    "ARCH=${stdenv.hostPlatform.linuxArch}"
    "CROSS_COMPILE=${stdenv.cc.targetPrefix}"
    "HOSTCC=${buildPackages.stdenv.cc.targetPrefix}cc"
  ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export ARCH=${stdenv.hostPlatform.linuxArch} CROSS_COMPILE=${stdenv.cc.targetPrefix}
    export HOSTCC=${buildPackages.stdenv.cc.targetPrefix}cc
    # alldefconfig as the base (every symbol at its default: core features and CPU errata on, drivers mostly
    # off), the fragment on top
    scripts/kconfig/merge_config.sh -O . ${fragment} > merge.log 2>&1 || { cat merge.log; exit 1; }

    # part of the build, not a check phase: check phases do not run when cross-compiling
    bash ${../../scripts/check-kconfig.sh} ${fragment} .config .
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    cp .config $out
    runHook postInstall
  '';
}
