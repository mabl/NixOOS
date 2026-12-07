# The OOS boot image: an Android boot image v0 (kernel, initramfs, device tree), packed by OOS's oos-bootimg.py.
# The stock loader wants the device tree in a Rockchip RSCE container and checks the image's SHA-1 id; our U-Boot
# takes the raw device tree. The kernel command line goes into the device tree's /chosen/bootargs (the stock
# loader reads it there) and into the header.
{
  lib,
  config,
  hostPkgs,
  ...
}:
let
  board = config.oos.board;
  backend = config.oos.boot.backend;
  name = "${config.oos.name}.img";

  image = hostPkgs.runCommand name { nativeBuildInputs = [ config.system.build.oos.tools ]; } ''
    mkdir -p $out
    oos-bootimg build \
      --kernel ${config.system.build.kernel}/${config.system.build.kernel.target} \
      --dtb ${config.system.build.dtb} \
      --ramdisk ${config.system.build.initramfs} \
      --name ${board.imageName} \
      ${lib.optionalString (backend == "uboot") "--raw-dtb"} \
      --out $out/${name} > $out/info.txt
    cat $out/info.txt
    oos-bootimg info $out/${name} > /dev/null
  '';
in
{
  config = {
    oos.devicetree.bootargs = lib.concatStringsSep " " config.oos.boot.kernelParams;

    system.build.bootImage = image;
  };
}
