# The parts of a configuration that must build bit for bit the same every time: what `nix run .#check-reproducible`
# builds a second time (`nix build --rebuild`) and compares. From the kernel and the programs up to the images, so that
# a difference shows in the part that makes it, not only in the image that holds it.
{ lib, config, ... }:
let
  build = config.system.build;
  has = n: build ? ${n} && build.${n} != null;
  part = name: n: lib.optionalAttrs (has n) { ${name} = build.${n}; };
  # derivations under PREFIX-<their name>
  named = prefix: ds: lib.listToAttrs (map (d: lib.nameValuePair "${prefix}-${lib.getName d}" d) ds);
  oos = lib.filterAttrs (_: lib.isDerivation) {
    oos-ui = build.oos.ui;
    # oos-fpgad, oos-update and mho-poll
    oos-fpgad = build.oos.fpgad;
    oos-hw = build.oos.hw;
    oos-gpu = build.oos.gpu;
  };
in
{
  config.system.build.reproducibleParts =
    part "kernel" "kernel"
    // part "kernel-config" "kernelConfig"
    // part "kernel-modules" "kernelModules"
    # the out-of-tree modules the module tree copies in (oos.kernel.extraModules: XDMA)
    // named "kernel-module" config.oos.kernel.extraModules
    // part "dtb" "dtb"
    # the archives the initramfs is concatenated from (main, then oos.rootfs.extraArchives: the GPU helper's)
    // lib.listToAttrs (map (d: lib.nameValuePair (lib.getName d) d) config.oos.rootfs.archives)
    // part "initramfs" "initramfs"
    // oos
    // lib.filterAttrs (_: lib.isDerivation) build.userland
    // part "mesa" "mesa"
    // part "uboot" "uboot"
    // part "tf-a" "bl31"
    // part "boot-image" "bootImage"
    // part "update-package" "updatePackage"
    // part "gel" "gel"
    // part "side-install" "sideInstall"
    // part "oosdata-fs" "oosdataFs"
    // part "card-image" "sdImage";
}
