# `nix develop`: the tools for working on this repository and on a card, with nix-output-monitor for builds.
# `nix develop .#oos`: for working on OOS itself (in an OOS checkout), with the Rust that OOS pins, built for this
# computer (OOS_BOARD=mho).
{ inputs, ... }:
{
  perSystem =
    {
      pkgs,
      lib,
      config,
      ...
    }:
    let
      lockSrc = inputs.oos;
      # OOS's rust-toolchain.toml, with the sources and rust-analyzer for an editor
      pin = (lib.importTOML (lockSrc + "/rust-toolchain.toml")).toolchain;
      toolchain = pkgs.rust-bin.fromRustupToolchain (
        pin
        // {
          components = pin.components or [ ] ++ [
            "rust-src"
            "rust-analyzer"
          ];
        }
      );
      # the crates.io dependencies of every OOS crate, as the pinned lock files name them
      vendor = pkgs.symlinkJoin {
        name = "oos-cargo-vendor";
        paths =
          map (crate: pkgs.rustPlatform.importCargoLock { lockFile = lockSrc + "/${crate}/Cargo.lock"; })
            [
              "hal"
              "dsp"
              "ui"
              "fpgad"
            ];
      };
    in
    {
      devShells.default = pkgs.mkShellNoCC {
        packages = [
          pkgs.nix-output-monitor
          pkgs.just
          pkgs.dtc
          pkgs.ubootTools
          pkgs.rkdeveloptool
          pkgs.gptfdisk
          pkgs.util-linux
          pkgs.e2fsprogs
          pkgs.python3
          pkgs.jq
          pkgs.qemu
          config.treefmt.build.wrapper
        ];
      };

      # Cargo runs offline from a CARGO_HOME of its own (under XDG_CACHE_HOME) whose config takes the crates from the
      # vendored lock files; `unset CARGO_HOME` in the shell for crates the pinned lock files do not have.
      devShells.oos = pkgs.mkShell {
        packages = [
          toolchain
          pkgs.python3
          pkgs.git
          pkgs.jq
        ];
        env.OOS_BOARD = "mho";
        shellHook = ''
          export CARGO_HOME="''${XDG_CACHE_HOME:-$HOME/.cache}/oos-devshell/cargo"
          mkdir -p "$CARGO_HOME"
          cat > "$CARGO_HOME/config.toml" <<EOF
          [source.crates-io]
          replace-with = "oos-vendored"
          [source.oos-vendored]
          directory = "${vendor}"
          EOF
        '';
      };
    };
}
