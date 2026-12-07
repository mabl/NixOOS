# The kernel: latest upstream stable from nixpkgs, our patch series, a generated configuration and the
# out-of-tree modules, merged into one depmod'ed module tree for the initramfs.
{
  lib,
  config,
  pkgsTarget,
  oosLib,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.oos.kernel;
  series = import ../../../patches/series.nix { inherit lib; };

  toKernelPatch = p: {
    name = lib.removeSuffix ".patch" (baseNameOf (toString p));
    patch = p;
  };

  configfile = pkgsTarget.callPackage ../../pkgs/linux/config.nix {
    inherit (cfg) src version;
    patches = map (p: p.patch) cfg.patches;
    settings = cfg.config;
    inherit oosLib;
  };

  package = pkgsTarget.linuxManualConfig {
    inherit (cfg) src version;
    modDirVersion = lib.versions.pad 3 cfg.version;
    inherit configfile;
    kernelPatches = cfg.patches;
    # what the build needs to know about the configuration, without reading the generated file
    config = lib.mapAttrs' (n: v: lib.nameValuePair "CONFIG_${n}" v) (
      lib.filterAttrs (_: v: v == "y" || v == "m") cfg.config
    );
    extraMakeFlags = [
      "KBUILD_BUILD_USER=oos"
      "KBUILD_BUILD_HOST=oos"
    ];
  };

  kernelPackages = pkgsTarget.linuxPackagesFor package;

  modules =
    pkgsTarget.buildPackages.runCommand "linux-modules-${package.modDirVersion}"
      {
        nativeBuildInputs = [ pkgsTarget.buildPackages.kmod ];
      }
      ''
        v=${package.modDirVersion}
        mkdir -p $out/lib/modules
        cp -r ${package.modules}/lib/modules/$v $out/lib/modules/$v
        chmod -R u+w $out
        rm -f $out/lib/modules/$v/build $out/lib/modules/$v/source
        ${lib.concatMapStrings (m: ''
          cp -r ${m}/lib/modules/$v/. $out/lib/modules/$v/
          chmod -R u+w $out
        '') cfg.extraModules}
        depmod -b $out $v
        # every module OOS's scripts and programs load by name must resolve (built in or a module with its
        # dependencies)
        for m in ${lib.escapeShellArgs cfg.requiredModules}; do
          modprobe -d $out -S $v --show-depends "$m" > /dev/null \
            || { echo "kernel module $m (oos.kernel.requiredModules) is neither built in nor in the module tree"; exit 1; }
        done
      '';
in
{
  imports = [ ./oos-config.nix ];

  options.oos.kernel = {
    src = mkOption {
      type = types.package;
      default = pkgsTarget.linux_latest.src;
      defaultText = lib.literalExpression "pkgs.linux_latest.src";
      description = "Kernel source: the latest stable release packaged in nixpkgs.";
    };

    version = mkOption {
      type = types.str;
      default = pkgsTarget.linux_latest.version;
      defaultText = lib.literalExpression "pkgs.linux_latest.version";
      description = "Version of the kernel source.";
    };

    patches = mkOption {
      type = types.listOf (types.attrsOf types.unspecified);
      description = "Kernel patches ({ name, patch }), in order; `patches/linux/series` first.";
    };

    config = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = ''
        Kernel configuration symbols (without CONFIG_) on top of alldefconfig: "y", "m", "n" or a literal value.
        The build fails if a symbol does not end up with the requested value.
      '';
    };

    extraModules = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = "Out-of-tree module packages installing into lib/modules/<version>.";
    };

    requiredModules = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Module names the image loads with modprobe; the module tree's build fails if one is missing.";
    };

    configfile = mkOption {
      type = types.package;
      readOnly = true;
      default = configfile;
      description = "The generated .config.";
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = package;
      description = "The kernel.";
    };

    packages = mkOption {
      type = types.raw;
      readOnly = true;
      default = kernelPackages;
      description = "linuxPackagesFor the kernel, for out-of-tree modules.";
    };

    modules = mkOption {
      type = types.package;
      readOnly = true;
      default = modules;
      description = "All modules (in-tree and extra) with modules.dep.";
    };
  };

  config = {
    oos.kernel.patches = lib.mkMerge [
      (map toKernelPatch (series "linux"))
      (lib.mkIf config.oos.hardware.pcie.allowGen2 (
        lib.mkAfter [ (toKernelPatch ../../../patches/linux/optional/pcie-gen2-mho900.patch) ]
      ))
    ];

    system.build = {
      kernel = package;
      kernelConfig = configfile;
      kernelModules = modules;
    };
  };
}
