# One layer of tools/check.sh for one OOS crate and board family, with cargo called directly (check.sh is not run).
# As check.sh: `dho` is built without OOS_BOARD, another family with OOS_BOARD=<family>; clippy, test and target fail
# on a compiler or Clippy warning too (check.sh's `strict`: a line of standard error that starts with `warning`).
{
  lib,
  stdenv,
  toolchain,
  cargoSetupHook,
  src,
  crate,
  # dho, mho, ...; null for a layer that does not depend on the family (fmt, deps) and for dsp, which knows no board
  family ? null,
  # fmt clippy test target deps
  layer,
  # the crate's vendored dependencies (importCargoLock), shared by its derivations
  cargoDeps,
  expectFailure ? false,
  reason ? null,
}:
let
  musl = "aarch64-unknown-linux-musl";
  commands = {
    fmt = "cargo fmt --check";
    clippy = "strict cargo clippy --locked --offline --workspace --all-targets -- -D warnings";
    test = "strict cargo test --locked --offline --workspace";
    target = "strict cargo check --locked --offline --target ${musl}";
    # ADR 0021: what runs on the scope depends on libc only; hal and dsp on every platform
    deps = ''
      cargo tree --locked --offline --target ${
        if
          lib.elem crate [
            "hal"
            "dsp"
          ]
        then
          "all"
        else
          musl
      } -e normal --prefix none > "$NIX_BUILD_TOP/tree" || { echo "cargo tree failed"; exit 1; }
      [ -s "$NIX_BUILD_TOP/tree" ] || { echo "cargo tree printed nothing"; exit 1; }
      other=$(awk '{print $1}' "$NIX_BUILD_TOP/tree" | sort -u | grep -v -e '^libc$' -e '^oos-' || true)
      if [ -n "$other" ]; then
        echo "${crate} depends on" $other "(docs/adr/process/0021)"
        exit 1
      fi
      echo "${crate} depends on: $(awk '{print $1}' "$NIX_BUILD_TOP/tree" | sort -u | tr '\n' ' ')"
    '';
  };
  name = "oos-${layer}-${crate}${lib.optionalString (family != null) "-${family}"}";
in
assert lib.hasAttr layer commands;
stdenv.mkDerivation {
  inherit name src cargoDeps;
  cargoRoot = crate;
  nativeBuildInputs = [
    cargoSetupHook
    toolchain
  ];

  env = lib.optionalAttrs (family != null && family != "dho") { OOS_BOARD = family; };

  dontConfigure = true;
  dontFixup = true;
  buildPhase = ''
    runHook preBuild
    strict() {
      if ! "$@" 2> "$NIX_BUILD_TOP/stderr"; then
        cat "$NIX_BUILD_TOP/stderr" >&2
        return 1
      fi
      cat "$NIX_BUILD_TOP/stderr" >&2
      if grep -q '^warning' "$NIX_BUILD_TOP/stderr"; then
        echo "${name}: warnings above ($*)" >&2
        return 1
      fi
    }
    run() (
      set -e
      cd ${crate}
      ${commands.${layer}}
    )
    ${import ./run.nix { inherit name expectFailure reason; }}
    runHook postBuild
  '';

  installPhase = ''
    mkdir -p $out
    cp "$NIX_BUILD_TOP/log" $out/log
  '';

  meta.description =
    "OOS ${crate}: tools/check.sh layer ${layer}"
    + lib.optionalString (family != null) " for the board family ${family}";
}
