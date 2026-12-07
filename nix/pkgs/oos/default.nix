# The OOS package set for one board family: every part of the OOS userland as a derivation of its own, built for
# the platform it runs on (static musl for the scope, glibc for the GPU helper, the build host for the tools).
{
  hostPkgs,
  pkgsStatic,
  pkgsTarget,
  # the patched OOS tree, and the unpatched one for evaluation-time reads (Cargo.lock, rust-toolchain.toml)
  src,
  lockSrc,
  # OOS board family (OOS_BOARD)
  board,
  # Mesa for the GPU helper; null leaves the helper out
  mesa ? null,
}:
let
  rust =
    pkgs: args:
    pkgs.callPackage ./rust.nix (
      {
        inherit src lockSrc board;
      }
      // args
    );
  ui = rust pkgsStatic {
    crate = "ui";
  };
  fpgad = rust pkgsStatic {
    crate = "fpgad";
  };
  # oos-ui's unit tests as tools/wlan-sim.sh builds them, static for the image's platform (checks.vm-x86-wlan); in
  # no image but the test variant of qemu-x86
  ui-tests = rust pkgsStatic {
    crate = "ui";
    testBinary = true;
  };
  # the image's three programs as OOS's tools/scope-binaries.sh builds them to compare two trees (rust.nix)
  scope-binaries =
    let
      ui = rust pkgsStatic {
        crate = "ui";
        forComparison = true;
      };
      fpgad = rust pkgsStatic {
        crate = "fpgad";
        forComparison = true;
      };
    in
    hostPkgs.runCommand "oos-scope-binaries-${board}" { } ''
      mkdir -p $out/bin
      ln -s ${ui}/bin/oos-ui ${fpgad}/bin/oos-fpgad ${fpgad}/bin/oos-update $out/bin/
    '';
  cargoSetup = import ./checks/cargo-setup.nix {
    pkgs = hostPkgs;
    inherit lockSrc;
  };
  testBinaries =
    args:
    hostPkgs.callPackage ./checks/test-binaries.nix (
      {
        inherit src;
        inherit (cargoSetup) toolchain;
        inherit (hostPkgs.rustPlatform) cargoSetupHook;
        cargoDeps = cargoSetup.cargoDepsOf.${args.crate};
      }
      // args
    );
  ui-native = rust hostPkgs { crate = "ui"; };
  fpgad-native = rust hostPkgs { crate = "fpgad"; };
  update-tool = rust hostPkgs {
    crate = "fpgad";
    binaries = [ "oos-update" ];
  };
  # oos-update for the scope with OOS's `sim` feature, whose one use in oos-update's code is that it opens a card image
  # file (on the scope's CPU it opens nothing but the board's SD card otherwise): for checks.gel-install, never in an
  # image
  update-tool-sim = rust pkgsStatic {
    crate = "fpgad";
    binaries = [ "oos-update" ];
    features = [ "oos-hal/sim" ];
  };
in
{
  inherit src;

  # the programs on the scope
  inherit ui fpgad;
  hw = pkgsStatic.callPackage ./hw.nix { inherit src; };
  gpu = if mesa == null then null else pkgsTarget.callPackage ./gpu.nix { inherit src mesa; };

  # OOS's initramfs tree and the board's files, as they go into the image
  rootfs-files = hostPkgs.callPackage ./rootfs-files.nix { inherit src board; };

  # on the build host: packing and signing update packages, the image and card tools
  inherit update-tool update-tool-sim;
  tools = hostPkgs.callPackage ./tools.nix { inherit src board; };
  # OOS's bring-up and test tools for a scope (package oos-tools with `tools`)
  bringup-tools = hostPkgs.callPackage ./bringup-tools.nix {
    inherit
      src
      board
      ui
      fpgad
      ui-native
      ;
  };
  # system.conf checked with OOS's own parsers (flash-card --system-conf, the image's defaults)
  system-conf-check = hostPkgs.callPackage ./system-conf-check.nix {
    inherit src board;
    inherit (update-tool) toolchain;
  };
  # the user interface for the build host, for `oos-ui --serve` (demo signal, web remote, SCPI; `nix run .#demo`)
  inherit ui-native;
  # oos-fpgad for the build host: its offline commands (the register sequences of checks.compare-base)
  inherit fpgad-native;
  inherit ui-tests;

  # the image's programs without panic places and symbol table, to compare with another tree's (app scope-binaries)
  inherit scope-binaries;
  # the test executables of OOS's crates, run on the build host by the apps perf-guard and stress-tests
  # (checks/test-binaries.nix); for `dho`, the family OOS's scripts build without OOS_BOARD (some guards, such as hal's
  # equivalence tests, are dho code), and for this family
  test-binaries =
    hostPkgs.lib.genAttrs
      (hostPkgs.lib.unique [
        "dho"
        board
      ])
      (family: {
        # every test of the four crates, as tools/stress-tests.sh builds them (`cargo test --workspace`)
        all = hostPkgs.lib.genAttrs cargoSetup.crates (
          crate:
          testBinaries {
            inherit crate;
            family = if crate == "dsp" then null else family;
            cargoArgs = [ "--workspace" ];
          }
        );
        # what tools/perf-guard.sh runs, in release: hal's two allocation guards, its unit tests (the equivalence tests
        # are among them) and its timing guards; oos-ui's tests (its timing guards are among them)
        perf = {
          hal = testBinaries {
            crate = "hal";
            inherit family;
            release = true;
            cargoArgs = [
              "--lib"
              "--test"
              "alloc_batch"
              "--test"
              "early_trigger_end"
              "--test"
              "perf_ratio"
            ];
          };
          ui = testBinaries {
            crate = "ui";
            inherit family;
            release = true;
          };
        };
      });

  # OOS's host checks: the layers of tools/check.sh, for every board family (nix/pkgs/oos/checks)
  checks = import ./checks {
    pkgs = hostPkgs;
    inherit src lockSrc;
  };
}
