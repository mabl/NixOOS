# shellcheck shell=bash
# TESTS (family/crate -> test executables, an associative array; dsp under every family, built once) comes from the
# wrapper (nix/flake/apps.nix); the functions from nix/scripts/oos-host-tests.sh
# shellcheck disable=SC2154
# stress-tests: what OOS's tools/stress-tests.sh does, with test executables Nix built from the patched tree: the tests
# of all four crates again and again next to busy processes (two for every processor), to find the test that depends
# on how fast the computer is (OOS's docs/adr/process/0020: such a test is fixed, not run again). Each round runs hal,
# ui and fpgad for every board family of FAMILIES (dho, as stress-tests.sh without OOS_BOARD, and the
# configuration's), dsp once. Every test executable of a crate runs in every round, also after one failed
# (`cargo test --no-fail-fast`); names every test that failed in any round with the number of rounds it failed in, and
# exits 1 when one did. The busy processes are ended when the script ends, however it ends. Needs minutes.
main() {
  local rounds=${1:-5} n i r f c label pkg exe failed
  if [ $# -gt 1 ] || [[ ! $rounds =~ ^[1-9][0-9]*$ ]]; then
    echo "usage: stress-tests [ROUNDS]" >&2
    echo "Runs the tests of hal, dsp, ui and fpgad ROUNDS times (default 5) next to two busy processes per processor." >&2
    exit 2
  fi
  pids=()
  work=$(mktemp -d)
  trap 'stop_busy; clean_work' EXIT
  trap 'exit 130' INT TERM
  for f in $FAMILIES; do
    tree_setup "$work/tree-$f" "${TESTS["$f/hal"]}" "${TESTS["$f/dsp"]}" "${TESTS["$f/ui"]}" "${TESTS["$f/fpgad"]}"
  done

  n=$(getconf _NPROCESSORS_ONLN 2> /dev/null || echo 4)
  for ((i = 0; i < n * 2; i++)); do
    sh -c 'while :; do :; done' &
    pids+=("$!")
  done
  echo "== $rounds rounds next to $((n * 2)) busy processes (families: $FAMILIES)"

  : > "$work/failed"
  for ((r = 1; r <= rounds; r++)); do
    for f in $FAMILIES; do
      for c in hal dsp ui fpgad; do
        # dsp knows no family: once a round, in the first family's tree
        if [ "$c" = dsp ] && [ "$f" != "${FAMILIES%% *}" ]; then continue; fi
        if [ "$c" = dsp ]; then label=dsp; else label=$c-$f; fi
        failed=0
        while IFS=$'\t' read -r pkg exe _ _; do
          if ! in_tree "$work/tree-$f" "$f" "$c" "$pkg" "$exe" > "$work/out" 2>&1; then
            failed=1
            if grep -qE '^test .* \.\.\. FAILED$' "$work/out"; then
              grep -E '^test .* \.\.\. FAILED$' "$work/out" |
                sed -E "s/^test (.*) \.\.\. FAILED\$/$label \1/" >> "$work/failed"
            else
              echo "$label ${exe##*/} (no test named: the executable failed as a whole)" >> "$work/failed"
            fi
          fi
        done < "${TESTS["$f/$c"]}/tests"
        [ "$failed" = 0 ] || echo "round $r, $label: failed"
      done
    done
    echo "round $r done"
  done

  if [ -s "$work/failed" ]; then
    echo "== tests that failed, and in how many of $rounds rounds:"
    sort "$work/failed" | uniq -c | sort -rn
    exit 1
  fi
  echo "== every test passed in all $rounds rounds"
}

# stop_busy: end the busy processes
stop_busy() {
  if [ "${#pids[@]}" -gt 0 ]; then
    kill "${pids[@]}" 2> /dev/null || true
  fi
}
