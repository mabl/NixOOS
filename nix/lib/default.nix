# Library of this flake: the system builder and small helpers shared by modules and packages.
{ inputs, lib }:
let
  # "20261124210917" -> "20261124-210917"
  stamp = d: "${builtins.substring 0 8 d}-${builtins.substring 8 6 d}";

  # Newest commit time of the sources an image is built from. OOS compares the first word of a build id as text
  # to refuse downgrades, so it must grow with the sources and never fall back to 1980.
  sourceDate =
    let
      dates = lib.filter (d: d != null) (
        map (i: i.lastModifiedDate or null) [
          inputs.self
          inputs.oos
          inputs.nixpkgs
        ]
      );
    in
    stamp (lib.foldl' (a: b: if b > a then b else a) "19700101000000" dates);
in
{
  inherit sourceDate;

  # Evaluate an OOS system: a module tree whose result is config.system.build. `platform` is the CPU the system runs
  # on ("aarch64": the scope and QEMU's virt machine; "x86_64": the virtual machine of configurations/qemu-x86.nix);
  # native when the build host has that CPU, else cross. It is an argument, not an option: the package sets passed
  # to the modules cannot depend on their own configuration.
  mkOosSystem =
    {
      pkgs,
      modules,
      platform ? "aarch64",
      extraSpecialArgs ? { },
    }:
    let
      targets = {
        aarch64 = {
          native = p: p.isAarch64;
          cross = "aarch64-multiplatform";
        };
        x86_64 = {
          native = p: p.isx86_64;
          cross = "gnu64";
        };
      };
      target = targets.${platform} or (throw "mkOosSystem: unknown platform ${platform}");
      pkgsTarget =
        if target.native pkgs.stdenv.hostPlatform then pkgs else pkgs.pkgsCross.${target.cross};
    in
    lib.evalModules {
      modules = [ ../modules ] ++ modules;
      specialArgs = {
        inherit inputs;
        hostPkgs = pkgs;
        inherit pkgsTarget;
        inherit (pkgsTarget) pkgsStatic;
        oosLib = import ./. { inherit inputs lib; };
      }
      // extraSpecialArgs;
    };

  # Kconfig fragment text from an attribute set of symbol -> value ("y", "m", "n" or a literal value).
  kconfigFragment =
    attrs:
    lib.concatStrings (
      lib.mapAttrsToList (
        k: v: if v == "n" then "# CONFIG_${k} is not set\n" else "CONFIG_${k}=${v}\n"
      ) attrs
    );
}
