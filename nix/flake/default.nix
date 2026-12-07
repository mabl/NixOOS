# flake-parts entry: every part of the flake is its own module.
{ inputs, ... }:
{
  imports = [
    inputs.treefmt-nix.flakeModule
    ./nixpkgs.nix
    ./configurations.nix
    ./packages.nix
    ./checks.nix
    ./apps.nix
    ./devshell.nix
    ./formatter.nix
    ./templates.nix
  ];
}
