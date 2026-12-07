# The package set of the build host, with the Rust toolchains of rust-overlay.
{ inputs, ... }:
{
  perSystem =
    { system, ... }:
    {
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        overlays = [ inputs.rust-overlay.overlays.default ];
        # the one unfree package: Rockchip's rkbin, for the full card's DDR init (oos.uboot.dramInit)
        config.allowUnfreePredicate = p: inputs.nixpkgs.lib.getName p == "rkbin";
      };
    };
}
