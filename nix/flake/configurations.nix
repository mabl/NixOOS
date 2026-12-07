# OOS systems. Each configuration is evaluated for every build host (cross from another CPU, native on its own);
# legacyPackages.<host>.oosConfigurations.<name> holds the evaluated module system. `platform` is the CPU the system
# runs on (nix/lib mkOosSystem).
{ inputs, lib, ... }:
let
  oosLib = import ../lib { inherit inputs lib; };
  configurations = {
    mho98-side-install.module = ../../configurations/mho98-side-install.nix;
    mho98-card.module = ../../configurations/mho98-card.nix;
    qemu-virt.module = ../../configurations/qemu-virt.nix;
    qemu-x86 = {
      module = ../../configurations/qemu-x86.nix;
      platform = "x86_64";
    };
  };
in
{
  perSystem =
    { pkgs, ... }:
    {
      legacyPackages.oosConfigurations = lib.mapAttrs (
        _: c:
        oosLib.mkOosSystem {
          inherit pkgs;
          modules = [ c.module ];
          platform = c.platform or "aarch64";
        }
      ) configurations;
    };
}
