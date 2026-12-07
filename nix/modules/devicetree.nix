# The board's device tree: our DTS, compiled against the kernel's SoC .dtsi files and dt-bindings headers as our kernel
# patches leave them, with build-time overlays (profile differences such as the stock loader's reserved memory, or the
# opt-in PCIe Gen2 link).
{
  lib,
  config,
  hostPkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.oos.devicetree;
  kernel = config.oos.kernel;

  dtb =
    hostPkgs.runCommand "${cfg.name}.dtb"
      {
        nativeBuildInputs = [
          hostPkgs.dtc
          hostPkgs.patchutils
          hostPkgs.buildPackages.stdenv.cc
        ];
      }
      ''
        bash ${../scripts/compile-dtb.sh} --kernel-src ${kernel.src} --out $out \
          ${lib.concatMapStringsSep " " (p: "--patch ${p.patch}") kernel.patches} \
          ${if cfg.prebuilt != null then "--dtb ${cfg.prebuilt}" else "--dts ${cfg.source}"} \
          ${lib.concatMapStringsSep " " (o: "--overlay ${o}") cfg.overlays} \
          ${lib.optionalString (cfg.bootargs != null) "--bootargs ${lib.escapeShellArg cfg.bootargs}"}
      '';
in
{
  options.oos.devicetree = {
    name = mkOption {
      type = types.str;
      description = "Name of the device tree (file name without .dtb).";
    };

    source = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "The board DTS. It may include SoC .dtsi files of the kernel and files next to it.";
    };

    prebuilt = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "A device tree blob to start from instead of compiling `source` (QEMU's own).";
    };

    overlays = mkOption {
      type = types.listOf types.path;
      default = [ ];
      description = "Device tree overlays (.dtso) applied at build time, in order.";
    };

    bindings = mkOption {
      type = types.attrsOf types.path;
      default = { };
      example = {
        "pci/xlnx,xdma-temperature.yaml" = "/path/to/xlnx,xdma-temperature.yaml";
      };
      description = ''
        Binding schemas from outside the kernel tree (those of out-of-tree drivers), by their path under
        Documentation/devicetree/bindings, which their $id names. Only the schema check of the device tree uses them.
      '';
    };

    bootargs = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Written to /chosen/bootargs.";
    };

    dtb = mkOption {
      type = types.package;
      readOnly = true;
      default = dtb;
      description = "The final device tree blob.";
    };
  };

  config.system.build.dtb = dtb;
}
