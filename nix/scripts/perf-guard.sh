# shellcheck shell=bash
# PERF (family/crate -> test executables built in release, an associative array) comes from the wrapper
# (nix/flake/apps.nix); the functions from nix/scripts/oos-host-tests.sh
# shellcheck disable=SC2154
# perf-guard: the tests OOS's tools/perf-guard.sh runs (layer `speed` of its docs/adr/process/0020), with its filters
# and flags, from test executables Nix built in release from the patched tree, run here on this computer: timing
# guards measure, so they need a computer that does nothing else, and their result is never cached. For each board
# family of FAMILIES: dho first, as perf-guard.sh runs without OOS_BOARD (hal's equivalence tests are dho code and
# exist only there), then the configuration's.
#  1. deterministic guards: hal's allocation counts and early trigger end, and the equivalence tests of the fast paths
#  2. timing guards: the `#[ignore]` tests that compare a fast path with a copy of the path it replaced, one thread,
#     asserting ratios (in oos-ui those whose name contains `perf_guard`)
# Stops at the first guard that fails.
main() {
  local f tree hal ui
  if [ $# -gt 0 ]; then
    echo "usage: perf-guard" >&2
    echo "Runs OOS's performance guards (tools/perf-guard.sh) on this computer; best on one that does nothing else." >&2
    exit 2
  fi
  work=$(mktemp -d)
  trap clean_work EXIT
  for f in $FAMILIES; do
    tree=$work/tree-$f hal=${PERF["$f/hal"]} ui=${PERF["$f/ui"]}
    tree_setup "$tree" "$hal" "$ui"

    echo "== $f: hal: deterministic guards"
    run_target "$tree" "$f" hal "$hal" test alloc_batch --quiet
    run_target "$tree" "$f" hal "$hal" test early_trigger_end --quiet
    run_target "$tree" "$f" hal "$hal" lib "" --quiet \
      fused_decode_equals_deinterleave_and_volts decode_into_kept_vectors_equals_decode unpad_in_place_equals_unpad \
      prearm_writes_the_same_sequence_as_the_plain_batch_loop dma_buf_is_reused_aligned_and_exact_with_short_reads

    echo "== $f: hal: timing guards"
    run_target "$tree" "$f" hal "$hal" test perf_ratio --quiet --ignored --nocapture --test-threads=1

    echo "== $f: ui: timing guards"
    run_target "$tree" "$f" ui "$ui" "" "" --quiet --ignored --nocapture --test-threads=1 perf_guard
  done
  echo "perf guards: all passed ($FAMILIES)"
}
