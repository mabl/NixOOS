# One Rust crate of the OOS tree (ui or fpgad), built for the board family `board`.
# Called from the package set of the platform the binaries run on (static musl for the scope, the build host for
# host tools); the toolchain is the one OOS pins in rust-toolchain.toml.
{
  lib,
  stdenv,
  makeRustPlatform,
  buildPackages,
  src,
  # unpatched input: Cargo.lock and Cargo.toml are read at evaluation time from here
  lockSrc,
  crate,
  board ? "mho",
  binaries ? null,
  # cargo features (`--features`), such as OOS's `oos-hal/sim` for a test build; none for the programs of an image
  features ? [ ],
  # the crate's unit tests as one executable, bin/<crate>-test, built with OOS's test profile (`cargo test --no-run`)
  # and not run: for a test inside a virtual machine (checks.vm-x86-wlan)
  testBinary ? false,
  # built as OOS's tools/scope-binaries.sh builds the programs it compares (its ADR 0068): without the places of their
  # panics (`-Zlocation-detail=none`, an unstable flag the pinned release takes with RUSTC_BOOTSTRAP) and without
  # their symbol table (`-Cstrip=symbols`), the tree's path replaced by /oos; for comparison only, never in an image
  forComparison ? false,
}:
let
  target = stdenv.hostPlatform.rust.rustcTarget;
  toolchainFile = lockSrc + "/rust-toolchain.toml";
  pinned = (lib.importTOML toolchainFile).toolchain;
  # OOS pins the scope's target (aarch64 musl); another one (x86_64 musl for the virtual machine) is added
  toolchain =
    if lib.elem target (pinned.targets or [ ]) || target == stdenv.buildPlatform.rust.rustcTarget then
      buildPackages.rust-bin.fromRustupToolchainFile toolchainFile
    else
      buildPackages.rust-bin.fromRustupToolchain (
        pinned // { targets = (pinned.targets or [ ]) ++ [ target ]; }
      );
  rustPlatform = makeRustPlatform {
    rustc = toolchain;
    cargo = toolchain;
  };
  manifest = lib.importTOML (lockSrc + "/${crate}/Cargo.toml");
  targetEnv = lib.toUpper (builtins.replaceStrings [ "-" ] [ "_" ] target);
in
rustPlatform.buildRustPackage (
  {
    pname =
      manifest.package.name
      + lib.concatMapStrings (f: "-" + lib.last (lib.splitString "/" f)) features
      + lib.optionalString testBinary "-test"
      + lib.optionalString forComparison "-compare";
    inherit (manifest.package) version;
    inherit src;

    cargoRoot = crate;
    buildAndTestSubdir = crate;
    cargoLock.lockFile = lockSrc + "/${crate}/Cargo.lock";

    # The crate's .cargo/config.toml stays: cargo applies its flags for the scope's target, as OOS builds it (each
    # crate its own target CPU: ui cortex-a53, fpgad cortex-a72; the static C runtime). Its linker (rust-lld) gives
    # way to the Nix cross compiler that nixpkgs' cargo build hook names in CARGO_TARGET_<target>_LINKER. Cargo joins
    # the target flags of nixpkgs' hook config (for a static target `+crt-static`, also for x86_64 musl, and
    # `-Cforce-frame-pointers=yes`), of the crate's file and of the variable here, in that order.
    env = {
      OOS_BOARD = board;
    }
    // lib.optionalAttrs forComparison {
      "CARGO_TARGET_${targetEnv}_RUSTFLAGS" = "-Zlocation-detail=none -Cstrip=symbols";
      RUSTC_BOOTSTRAP = "1";
    };

    cargoBuildFlags =
      lib.optionals (binaries != null) (
        lib.concatMap (b: [
          "--bin"
          b
        ]) binaries
      )
      ++ lib.optionals (features != [ ]) [
        "--features"
        (lib.concatStringsSep "," features)
      ];

    doCheck = false;
    auditable = false;

    # the toolchain whose standard library is linked in (system.build.inventory)
    passthru = { inherit toolchain; };

    meta = {
      description = manifest.package.description or "OOS ${crate}";
      license = lib.licenses.gpl2Plus;
      homepage = "https://github.com/dekajoule/oos";
    };
  }
  // lib.optionalAttrs forComparison {
    preBuild = ''
      export CARGO_TARGET_${targetEnv}_RUSTFLAGS="$CARGO_TARGET_${targetEnv}_RUSTFLAGS --remap-path-prefix=$PWD=/oos"
    '';
  }
  // lib.optionalAttrs testBinary {
    # `cargo build --tests --profile test` is `cargo test --no-run`. The crate has no library and no integration tests:
    # its one test executable is <crate>-<hash> in the profile's folder `debug` (deps/, or build/<crate>/<hash>/out/ in
    # cargo's newer build folder layout)
    buildType = "test";
    cargoBuildFlags = [ "--tests" ];
    installPhase = ''
      runHook preInstall
      exe=$(find target/${target}/debug -type f -executable -name '${
        builtins.replaceStrings [ "-" ] [ "_" ] manifest.package.name
      }-*')
      [ -n "$exe" ] && [ "$(echo "$exe" | wc -l)" = 1 ] || { echo "not one test executable: $exe"; exit 1; }
      install -Dm755 "$exe" $out/bin/${manifest.package.name}-test
      runHook postInstall
    '';
  }
)
