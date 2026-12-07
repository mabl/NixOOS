# Mesa with only what OOS's GPU helper uses: Panfrost (Mali-T860), EGL (device and surfaceless platforms) and
# GLES. No LLVM, no Vulkan, no X11 or Wayland, no glvnd: a few tens of MB instead of nixpkgs' full Mesa (> 1 GB with
# its closure). Mesa's build-time compilers come from the build platform's Mesa, as in nixpkgs.
{
  lib,
  stdenv,
  buildPackages,
  mesa,
  meson,
  ninja,
  pkg-config,
  bison,
  flex,
  python3Packages,
  glslang,
  libdrm,
  expat,
  zlib,
}:
stdenv.mkDerivation {
  pname = "mesa-panfrost";
  inherit (mesa) version src;

  nativeBuildInputs = [
    meson
    ninja
    pkg-config
    bison
    flex
    python3Packages.python
    python3Packages.packaging
    python3Packages.pycparser
    python3Packages.mako
    python3Packages.ply
    python3Packages.pyyaml
    (lib.getBin glslang)
  ]
  ++ lib.optional (stdenv.buildPlatform != stdenv.hostPlatform) buildPackages.mesa.cross_tools;

  buildInputs = [
    libdrm
    expat
    zlib
  ];

  mesonAutoFeatures = "disabled";
  mesonFlags = [
    (lib.mesonOption "gallium-drivers" "panfrost")
    (lib.mesonOption "vulkan-drivers" "")
    (lib.mesonOption "platforms" "")
    (lib.mesonEnable "egl" true)
    (lib.mesonEnable "gbm" true)
    (lib.mesonEnable "gles1" false)
    (lib.mesonEnable "gles2" true)
    (lib.mesonBool "opengl" false)
    (lib.mesonEnable "glx" false)
    (lib.mesonEnable "glvnd" false)
    (lib.mesonEnable "llvm" false)
    (lib.mesonBool "gallium-rusticl" false)
    (lib.mesonBool "teflon" false)
    (lib.mesonBool "libgbm-external" false)
    (lib.mesonOption "video-codecs" "")
    (lib.mesonOption "tools" "")
    (lib.mesonBool "build-tests" false)
    (lib.mesonOption "mesa-clc" "system")
    (lib.mesonOption "precomp-compiler" "system")
  ];

  postInstall = ''
    install -Dm644 ../docs/license.rst $out/share/licenses/mesa/license.rst
  '';

  meta = {
    description = "Mesa with Panfrost, EGL and GLES only";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
