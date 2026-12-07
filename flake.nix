{
  description = "NixOOS: Nix-built images for the Rigol MHO900 running OOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The OOS userland (MHO900 work branch). Patched in patches/oos.
    oos = {
      url = "github:dekajoule/oos?ref=oos-mho";
      flake = false;
    };
    # XDMA character driver for the FPGA's PCIe endpoint.
    xdma = {
      url = "github:Prandr/dma_ip_drivers?ref=reworked_xdma_main";
      flake = false;
    };
    # Latest TF-A release; nixpkgs still carries an older one. libfdt is a git submodule.
    tf-a = {
      url = "git+https://github.com/ARM-software/arm-trusted-firmware?ref=refs/tags/v2.16.0&submodules=1";
      flake = false;
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      imports = [ ./nix/flake ];
    };
}
