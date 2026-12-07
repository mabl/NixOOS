# OOS's tools/image-manifest.py (oos-image-manifest of package oos-tools) on the side-install configuration's kernel,
# device tree and initramfs: the initramfs is two archives (the main one, then the GPU helper's, made by makeInitrdNG:
# its files under /nix/store, linked from /bin/oos-gpu and /lib/mesa), and the manifest lists the files of both
# (OOS 0014): bin/oos-ui of the first; bin/oos-gpu, the helper itself and Mesa's libraries of the second; each once.
{
  hostPkgs,
  tools, # bring-up tools of the configuration (nix/pkgs/oos/bringup-tools.nix)
  system, # the side-install configuration's config
}:
let
  build = system.system.build;
in
hostPkgs.runCommand "check-image-manifest" { } ''
  set -euo pipefail
  ${tools}/bin/oos-image-manifest ${build.kernel}/Image ${build.dtb} ${build.initramfs} > manifest.txt
  wc -l manifest.txt
  # symbolic links carry gen_init_cpio's NUL in their target: -a
  once() { [ "$(grep -ac "  initramfs/$1$" manifest.txt)" = 1 ] || { echo "FAIL: $1 not listed once"; exit 1; }; }
  once bin/oos-ui
  once bin/busybox
  once bin/oos-gpu
  once lib/mesa
  grep -aq "^-> ${build.oos.gpu}/bin/oos-gpu  [0-7]*  initramfs/bin/oos-gpu$" manifest.txt ||
    { echo "FAIL: bin/oos-gpu is not the GPU helper's link"; exit 1; }
  grep -aEq "^[0-9a-f]{64}  [0-7]{4}  initramfs${build.oos.gpu}/bin/oos-gpu$" manifest.txt ||
    { echo "FAIL: the GPU helper itself is not listed"; exit 1; }
  grep -aEq "^[0-9a-f]{64}  [0-7]{4}  initramfs${build.mesa}/lib/libEGL\.so" manifest.txt ||
    { echo "FAIL: Mesa's libraries are not listed"; exit 1; }
  mkdir $out
  cp manifest.txt $out/
''
