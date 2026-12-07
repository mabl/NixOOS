# OOS's host checks, the layers of its tools/check.sh as derivations of their own (check.sh is not run): cargo and
# OOS's checker scripts are called directly, one (layer, crate, board family) each.
#
#   oos-fmt-<crate>                cargo fmt --check                                       (layer fmt)
#   oos-clippy-<crate>[-<family>]  cargo clippy --workspace --all-targets -D warnings      (layer clippy)
#   oos-test-<crate>[-<family>]    cargo test --workspace, a warning fails                 (layer test)
#   oos-target-<crate>-<family>    cargo check --target aarch64-unknown-linux-musl         (layer target)
#   oos-deps-<crate>               cargo tree: libc and oos-* only (ADR 0021)              (layer target)
#   oos-test-tools-<family>        unittest discover tools/tests, less check.sh's own tests (layer test, part tools)
#   oos-text, oos-text-<checker>   file style; adr-index, changelog, link-check, busybox-applets (layer text)
#   oos-syntax                     Python, shell and workflow YAML parse                   (layer syntax)
#   oos-ratchet, oos-scpi-coverage, oos-http-coverage, oos-code-metrics, oos-layers
#                                  the numbers that only go down, one checker each         (layer ratchet)
#
# Not here: the layer sim (replaced by the behaviour checks), and check.sh's counts that are not enforced
# (duplicates.py, one-way.py).
{
  # the build host's package set (not callPackage: the result is an attribute set of checks, not a package)
  pkgs,
  src,
  # the unpatched tree, for evaluation-time reads (families, Cargo.lock, rust-toolchain.toml)
  lockSrc,
}:
let
  inherit (pkgs)
    lib
    callPackage
    rustPlatform
    dash
    ruby
    jq
    openssh
    ;
  inherit (import ./cargo-setup.nix { inherit pkgs lockSrc; }) crates toolchain cargoDepsOf;
  # the families of rootfs/board/ (tools/lib/board.sh), dho first
  families =
    let
      all = lib.filter (f: builtins.pathExists (lockSrc + "/rootfs/board/${f}/etc/oos-board")) (
        lib.attrNames (
          lib.filterAttrs (_: t: t == "directory") (builtins.readDir (lockSrc + "/rootfs/board"))
        )
      );
    in
    lib.optional (lib.elem "dho" all) "dho" ++ lib.remove "dho" all;
  # dsp knows no board: built once, without OOS_BOARD
  familiesOf = crate: if crate == "dsp" then [ null ] else families;

  # checks that fail on the unpatched tree too (OOS's own debt, not our patches): name = reason. Each is verified to
  # fail on the base commit; it must keep failing, and fails once OOS fixes it, so the entry is then removed.
  knownFailures = { };
  known = name: {
    expectFailure = knownFailures ? ${name};
    reason = knownFailures.${name} or null;
  };

  # the tests of tools/tests that run tools/check.sh (excluded from oos-test-tools-*)
  checkShTests = [
    "test_board_family.Tools.test_check_builds_for_the_families"
    "test_board_family.CheckPerFamily"
  ];

  cargoCheck =
    layer: crate: family:
    let
      c = callPackage ./cargo.nix (
        {
          inherit
            src
            toolchain
            crate
            family
            layer
            ;
          inherit (rustPlatform) cargoSetupHook;
          cargoDeps = cargoDepsOf.${crate};
        }
        // known "oos-${layer}-${crate}${lib.optionalString (family != null) "-${family}"}"
      );
    in
    lib.nameValuePair c.name c;

  treeCheck =
    name: args:
    lib.nameValuePair name (callPackage ./tree.nix ({ inherit src name; } // known name // args));

  python = layer: checker: args: description: {
    command = "python3 -I tools/${checker}.py ${args}";
    description = "tools/check.sh layer ${layer}: ${description} (tools/${checker}.py)";
  };
in
lib.listToAttrs (
  map (c: cargoCheck "fmt" c null) crates
  ++ map (c: cargoCheck "deps" c null) crates
  ++ lib.concatMap (
    c:
    lib.concatMap (f: [
      (cargoCheck "clippy" c f)
      (cargoCheck "test" c f)
    ]) (familiesOf c)
  ) crates
  ++ lib.concatMap (c: map (cargoCheck "target" c) families) [
    "ui"
    "fpgad"
  ]
  ++ map (
    f:
    treeCheck "oos-test-tools-${f}" {
      # less the tests of check.sh itself, the runner these checks replace: they run the real `check.sh families`
      # and a copy of check.sh's layers test, clippy and target (with a stand-in cargo); never run from Nix
      # test_boardconf builds the oos-update it runs oos-oneshot with (`cargo build --locked` in fpgad/): cargo
      # takes fpgad's vendored dependencies from a CARGO_HOME of its own, outside the tree
      command = ''
        export CARGO_HOME=$NIX_BUILD_TOP/cargo-home CARGO_TARGET_DIR=$NIX_BUILD_TOP/cargo-target
        mkdir -p "$CARGO_HOME"
        printf '[source.crates-io]\nreplace-with = "vendored-sources"\n[source.vendored-sources]\ndirectory = "%s"\n' \
          ${cargoDepsOf.fpgad} > "$CARGO_HOME/config.toml"
        python3 ${../../../scripts/oos-unittest.py} tools/tests ${lib.concatStringsSep " " checkShTests}
      '';
      description = "tools/check.sh layer test, part tools, for the board family ${f}";
      env = lib.optionalAttrs (f != "dho") { OOS_BOARD = f; };
      # jq for the pull-request scripts' tests, ssh-keygen for the comparison in test_ssh_keys, cargo and a linker
      # for test_boardconf's oos-update
      nativeBuildInputs = [
        jq
        openssh
        toolchain
        pkgs.stdenv.cc
      ];
    }
  ) families
  ++ [
    (treeCheck "oos-text" {
      command = "bash ${../../../scripts/oos-text.sh}";
      description = "tools/check.sh layer text: line ends, final newlines, SPDX lines, tabs, licence copies";
    })
    (treeCheck "oos-text-adr-index" (
      python "text" "adr-index" "--check" "the index of the decision records"
    ))
    (treeCheck "oos-text-changelog" (python "text" "changelog" "--check" "the form of changelog.d/"))
    (treeCheck "oos-text-link-check" (python "text" "link-check" "" "every link and named file exists"))
    (treeCheck "oos-text-busybox-applets" (
      python "text" "busybox-applets" "" "every applet called is in rootfs/busybox.config"
    ))
    (treeCheck "oos-syntax" {
      command = "bash ${../../../scripts/oos-syntax.sh}";
      description = "tools/check.sh layer syntax: Python, shell scripts, workflow YAML";
      nativeBuildInputs = [
        dash
        ruby
      ];
    })
    (treeCheck "oos-ratchet" {
      command = "dash tools/ratchet.sh";
      description = "tools/check.sh layer ratchet: long Rust files, lint allows and unsafe per crate (tools/ratchet.sh, tools/ratchet.txt)";
      nativeBuildInputs = [ dash ];
    })
    (treeCheck "oos-scpi-coverage" (
      python "ratchet" "scpi-coverage" "--enforce"
        "remote commands and settings without coverage (tools/scpi-coverage.txt)"
    ))
    (treeCheck "oos-http-coverage" (
      python "ratchet" "http-coverage" "" "every HTTP route and MCP tool has its entry in docs/http.md"
    ))
    (treeCheck "oos-code-metrics" (
      python "ratchet" "code-metrics" "--enforce"
        "long functions, unwraps, module headers, menu arms, loose UI fields (tools/code-metrics.txt)"
    ))
    (treeCheck "oos-layers" (
      python "ratchet" "layers" "--enforce" "code that crosses a layer (tools/layers.txt)"
    ))
  ]
)
