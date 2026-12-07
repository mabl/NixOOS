# What the OOS patches do to OOS's behaviour: the patched OOS tree against the unpatched one, both built natively for
# the build host from the same configuration (the MHO family), compared by nix/scripts/compare-base.py as OOS's
# tools/compare-base.sh compares two trees (pictures, stored files, remote answers, register sequences, the live run
# where the family has one). This replaces the script's orchestration (git worktrees, cargo, cached sums): Nix
# builds the base. Every difference must be in compare-base.json with the patch that explains it; the one entry is the
# MHO900's plan matrix, its `oos-fpgad help` naming the read-only commands of 0025/0026 and bringup's steps of
# 0028–0030 and 0033 (README.md, Checks).
{
  hostPkgs,
  # the package sets (system.build.oos) of the patched and the unpatched tree
  new,
  base,
  board,
}:
let
  side = oos: "${oos.src} ${oos.ui-native}/bin/oos-ui ${oos.fpgad-native}/bin/oos-fpgad";
in
hostPkgs.runCommand "oos-compare-base"
  {
    nativeBuildInputs = [ hostPkgs.python3 ];
  }
  ''
    set -euo pipefail
    python3 ${../scripts/compare-base.py} \
      --base ${side base} \
      --new ${side new} \
      --board ${board} \
      --allowlist ${./compare-base.json} \
      --patches ${../../patches/oos} \
      --out $out
  ''
