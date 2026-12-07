# The test executables of one OOS crate for one board family, built by `cargo test --no-run` with the checks' toolchain
# and vendored crates (cargo-setup.nix) and not run: the apps perf-guard and stress-tests run them on the build host
# (nix/scripts/oos-host-tests.sh), where their timing means something and nothing is cached.
#
#   $out/root   the absolute path of the tree they were built in: cargo compiles paths in it into them
#               (CARGO_MANIFEST_DIR, CARGO_BIN_EXE_*), so they run in a copy of the tree at that path
#   $out/tree/  every executable cargo made (test executables and the programs the tests run), at its path in the tree
#   $out/tests  one line per test executable: its package's folder, its path, its target's kind and name (tab-separated)
{
  lib,
  stdenv,
  toolchain,
  cargoSetupHook,
  jq,
  src,
  crate,
  # as the checks: dho is built without OOS_BOARD, another family with OOS_BOARD=<family>; null for dsp
  family ? null,
  # `cargo test --release` (tools/perf-guard.sh); otherwise the test profile, as `cargo test`
  release ? false,
  # which tests: e.g. [ "--workspace" ] or [ "--lib" "--test" "NAME" ]
  cargoArgs ? [ ],
  # the crate's vendored dependencies (importCargoLock)
  cargoDeps,
}:
let
  name = "oos-test-binaries-${crate}${
    lib.optionalString (family != null) "-${family}"
  }${lib.optionalString release "-release"}";
  args = lib.escapeShellArgs (lib.optional release "--release" ++ cargoArgs);
in
stdenv.mkDerivation {
  inherit name src cargoDeps;
  cargoRoot = crate;
  nativeBuildInputs = [
    cargoSetupHook
    toolchain
    jq
  ];

  env = lib.optionalAttrs (family != null && family != "dho") { OOS_BOARD = family; };

  dontConfigure = true;
  dontFixup = true;
  buildPhase = ''
    runHook preBuild
    root=$PWD
    (cd ${crate} && cargo test --locked --offline --no-run --message-format=json-render-diagnostics ${args}) \
      > "$NIX_BUILD_TOP/artifacts.json"
    ${lib.optionalString (lib.elem "--workspace" cargoArgs) ''
      # the apps run the executables, not rustdoc: a doc test would be left out, so there must be none
      if (cd ${crate} && cargo test --locked --offline --doc ${args} -- --list) > "$NIX_BUILD_TOP/doc.txt" 2> "$NIX_BUILD_TOP/doc.err"; then
        if grep ': test$' "$NIX_BUILD_TOP/doc.txt"; then
          echo "${name}: ${crate} has doc tests, which the apps would not run" >&2
          exit 1
        fi
      elif ! grep -q 'no library targets found' "$NIX_BUILD_TOP/doc.err"; then
        cat "$NIX_BUILD_TOP/doc.err" >&2
        exit 1
      fi
    ''}
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/tree
    echo "$root" > $out/root
    touch $out/tests
    jq -r 'select(.reason == "compiler-artifact" and .executable != null)
      | [.executable, .manifest_path, (.target.kind | join(",")), .target.name, .profile.test] | @tsv' \
      "$NIX_BUILD_TOP/artifacts.json" > "$NIX_BUILD_TOP/executables"
    while IFS=$'\t' read -r exe manifest kind target test; do
      case $exe in
        "$root"/*) ;;
        *) echo "${name}: $exe is outside the tree $root" >&2; exit 1 ;;
      esac
      rel=''${exe#"$root"/}
      install -D -m755 "$exe" "$out/tree/$rel"
      if [ "$test" = true ]; then
        pkg=$(dirname "''${manifest#"$root"/}")
        printf '%s\t%s\t%s\t%s\n' "$pkg" "$rel" "$kind" "$target" >> $out/tests
      fi
    done < "$NIX_BUILD_TOP/executables"
    [ -s $out/tests ] || { echo "${name}: cargo made no test executable" >&2; exit 1; }
    runHook postInstall
  '';

  meta.description =
    "OOS ${crate}: the test executables of `cargo test${lib.optionalString release " --release"}`"
    + lib.optionalString (family != null) " for the board family ${family}";
}
