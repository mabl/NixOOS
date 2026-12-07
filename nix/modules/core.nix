# Options every other module builds on.
{
  lib,
  config,
  oosLib,
  ...
}:
let
  inherit (lib) mkOption types;
in
{
  options = {
    warnings = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Printed once when any of the system's results (`system.build`) is evaluated, as in NixOS.";
    };

    assertions = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            assertion = mkOption { type = types.bool; };
            message = mkOption { type = types.str; };
          };
        }
      );
      default = [ ];
      description = "Conditions every result (`system.build`) needs; a failed one stops the evaluation with its message.";
    };

    system.build = mkOption {
      type = types.lazyAttrsOf types.unspecified;
      default = { };
      description = "Everything the system builds: kernel, initramfs, images, update packages.";
      # every result checks the assertions and prints the warnings first, once per evaluation (NixOS does this for
      # system.build.toplevel)
      apply =
        builds:
        let
          failed = map (a: a.message) (lib.filter (a: !a.assertion) config.assertions);
          checked =
            if failed != [ ] then
              throw "Failed assertions:\n${lib.concatMapStrings (m: "- ${m}\n") failed}"
            else
              lib.showWarnings config.warnings true;
        in
        lib.mapAttrs (_: builtins.seq checked) builds;
    };

    oos = {
      name = mkOption {
        type = types.strMatching "[a-z0-9-]+";
        description = "Name of the configuration; part of file names.";
      };

      buildDate = mkOption {
        type = types.strMatching "[0-9]{8}-[0-9]{6}";
        default = oosLib.sourceDate;
        defaultText = lib.literalMD "the newest commit time of this flake, OOS and nixpkgs";
        description = "First word of the build id. OOS refuses an update whose first word sorts below the installed one.";
      };

      buildId = mkOption {
        type = types.str;
        readOnly = true;
        default = "${config.oos.buildDate} kernel ${config.oos.kernel.package.modDirVersion}";
        description = "The build id written to /etc/oos-build and into the update package.";
      };
    };
  };
}
