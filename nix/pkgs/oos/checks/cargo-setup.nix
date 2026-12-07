# What every cargo run on the OOS tree here shares: the crates, the Rust toolchain OOS pins in rust-toolchain.toml and
# each crate's vendored dependencies. Used by the cargo checks (default.nix, cargo.nix) and by the test executables of
# the apps perf-guard and stress-tests (test-binaries.nix).
{
  pkgs,
  # the unpatched tree, for evaluation-time reads (Cargo.lock, rust-toolchain.toml)
  lockSrc,
}:
let
  inherit (pkgs) lib rustPlatform;
in
rec {
  crates = [
    "hal"
    "dsp"
    "ui"
    "fpgad"
  ];
  toolchain = pkgs.rust-bin.fromRustupToolchainFile (lockSrc + "/rust-toolchain.toml");
  cargoDepsOf = lib.genAttrs crates (
    crate: rustPlatform.importCargoLock { lockFile = lockSrc + "/${crate}/Cargo.lock"; }
  );
}
