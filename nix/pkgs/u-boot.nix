# U-Boot for a board of this build: on the RK3399 idbloader.img (the DRAM init: Rockchip's DDR init as an external
# TPL, or U-Boot's TPL with its open DRAM init; then SPL) and U-Boot proper with TF-A's BL31 in u-boot.itb; for QEMU
# u-boot.bin.
# Our patch series (patches/u-boot) applies to the source; board files (control DTS, -u-boot.dtsi, default
# environment) are added to the tree, not patched in; the configuration is a defconfig plus a fragment, and the
# build fails if a line of the fragment does not take.
{
  lib,
  buildUBoot,
  bl31,
  # Rockchip's DDR init for binman's rockchip-tpl entry (CONFIG_ROCKCHIP_EXTERNAL_TPL), or null
  rockchipTpl ? null,
  defconfig,
  # applied in order, before the board files are added
  patches ? [ ],
  # Kconfig lines (CONFIG_X=v, "# CONFIG_X is not set")
  config,
  # files copied into the tree: { "arch/arm/dts/foo.dts" = ./foo.dts; }
  boardFiles,
  # device trees to add to arch/arm/dts/Makefile
  dtbs ? [ ],
  filesToInstall,
}:
let
  fragment = lib.concatStringsSep "\n" config + "\n";
in
(buildUBoot {
  inherit defconfig;
  extraPatches = patches;
  extraConfig = fragment;
  env =
    lib.optionalAttrs (bl31 != null) { BL31 = "${bl31}/bl31.elf"; }
    // lib.optionalAttrs (rockchipTpl != null) { ROCKCHIP_TPL = rockchipTpl; };

  filesToInstall = filesToInstall ++ [ ".config" ];

  extraMeta.platforms = [ "aarch64-linux" ];
}).overrideAttrs
  (old: {
    # after buildUBoot's own postPatch (shebangs, dtc flags)
    postPatch = old.postPatch + ''
      patchShebangs arch/arm/mach-rockchip
      ${lib.concatStrings (
        lib.mapAttrsToList (dst: src: ''
          install -Dm644 ${src} ${dst}
        '') boardFiles
      )}
      ${lib.concatMapStrings (d: ''
        echo 'dtb-y += ${d}' >> arch/arm/dts/Makefile
      '') dtbs}
    '';

    postConfigure = ''
      make olddefconfig
      bash ${../scripts/check-kconfig.sh} ${builtins.toFile "u-boot.fragment" fragment} .config .
    '';
  })
