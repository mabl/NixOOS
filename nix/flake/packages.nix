# Flake packages: the artefacts of the configurations under short names.
{ inputs, ... }:
{
  perSystem =
    { config, pkgs, ... }:
    let
      systems = config.legacyPackages.oosConfigurations;
      side = systems.mho98-side-install.config.system.build;
      card = systems.mho98-card.config.system.build;
    in
    {
      packages = {
        default = card.sdImage;

        # what goes on a card
        side-install = side.sideInstall;
        card = card.sdImage;
        update-package = side.updatePackage;
        card-update-package = card.updatePackage;
        inherit (side) gel;
        # the boot images themselves (Android boot image v0 with info.txt): what nix run .#ram-boot -- --boot takes
        boot-image-card = card.bootImage;
        boot-image-side-install = side.bootImage;

        # what the images hold: packages, licences, sources (both configurations; nix/modules/inventory.nix)
        inventory = pkgs.callPackage ../pkgs/inventory.nix {
          name = "inventory";
          data = [
            side.inventoryData
            card.inventoryData
          ];
        };
        # their corresponding source, to pass on with the images (nix/pkgs/sources.nix)
        sources = pkgs.callPackage ../pkgs/sources.nix {
          name = "sources";
          inherit (config.packages) inventory;
          sourceInputs = side.sourceInputs ++ card.sourceInputs;
          inherit inputs;
        };

        # parts
        inherit (side) kernel;
        kernel-config = side.kernelConfig;
        kernel-modules = side.kernelModules;
        inherit (side) dtb;
        card-dtb = card.dtb;
        inherit (side) initramfs;
        inherit (card) uboot;
        tf-a = card.bl31;
        mesa-panfrost = side.mesa;

        # the OOS package set
        oos-ui = side.oos.ui;
        oos-fpgad = side.oos.fpgad;
        oos-hw = side.oos.hw;
        oos-gpu = side.oos.gpu;
        oos-rootfs-files = side.oos.rootfs-files;
        # the image and card tools with the bring-up and test tools
        oos-tools = pkgs.symlinkJoin {
          name = "oos-tools-${systems.mho98-side-install.config.oos.board.family}";
          paths = [
            side.oos.tools
            side.oos.bringup-tools
          ];
          meta.mainProgram = "oos-bootimg";
        };
        oos-update-tool = side.oos.update-tool;
        oos-system-conf-check = side.oos.system-conf-check;
        oos-ui-native = side.oos.ui-native;
        oos-src = side.oos.src;
      };
    };
}
