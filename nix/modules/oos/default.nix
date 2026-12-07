# The OOS userland: the patched source and the OOS package set built from it (nix/pkgs/oos).
{
  lib,
  config,
  inputs,
  hostPkgs,
  pkgsTarget,
  pkgsStatic,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.oos.source;
  inherit (config.oos.update) keyFile;
  series = import ../../../patches/series.nix { inherit lib; };
in
{
  options.oos.source = {
    input = mkOption {
      type = types.path;
      default = inputs.oos;
      defaultText = lib.literalExpression "inputs.oos";
      description = "Unpatched OOS tree.";
    };

    patches = mkOption {
      type = types.listOf types.path;
      description = "Patches applied to the OOS tree, in order; `patches/oos/series` first.";
    };

    src = mkOption {
      type = types.package;
      readOnly = true;
      default = hostPkgs.applyPatches (
        {
          name = "oos-src";
          src = cfg.input;
          inherit (cfg) patches;
        }
        # the keys OOS compiles in (oos_hal::update::TRUSTED_KEYS), when the configuration sets its own
        // lib.optionalAttrs (keyFile != null) {
          postPatch = "cp ${keyFile} keys/update.pub";
        }
      );
      description = "The patched OOS tree, with the configuration's trusted update keys (`oos.update.trustedKeys`).";
    };
  };

  config = {
    oos.source.patches = series "oos";

    system.build.oos = import ../../pkgs/oos {
      inherit hostPkgs pkgsStatic pkgsTarget;
      inherit (cfg) src;
      lockSrc = cfg.input;
      board = config.oos.board.family;
      mesa = config.system.build.mesa or null;
    };
  };
}
