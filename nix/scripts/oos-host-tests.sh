# shellcheck shell=bash
# SRC (the patched tree), FAMILIES (the board families built), BWRAP and TEST_PATH come from the wrapper
# (nix/flake/apps.nix)
# shellcheck disable=SC2154
# oos-host-tests: the part of the apps perf-guard and stress-tests that runs OOS's test executables
# (nix/pkgs/oos/checks/test-binaries.nix) on this computer as `cargo test` runs them: each in its package's folder of
# a writable copy of the patched tree, mounted by bubblewrap (in a user namespace) at the absolute path the tree was
# built in, where cargo compiled paths into them (CARGO_MANIFEST_DIR, CARGO_BIN_EXE_*). One copy per board family:
# the families' executables lie at the same paths. Their environment is that of the checks' builds: the tools of a
# Nix build only, HOME and TMPDIR of their own, OOS_BOARD as they were built with.

# tree_setup TREE BINARIES...: the patched tree in the folder TREE with the executables of every BINARIES over it
tree_setup() {
  local tree=$1 b
  shift
  for b; do
    if [ -z "${root:-}" ]; then
      root=$(cat "$b/root")
    elif [ "$(cat "$b/root")" != "$root" ]; then
      echo "$b was built in $(cat "$b/root"), not in $root as the others" >&2
      return 1
    fi
  done
  cp -r "$SRC" "$tree"
  chmod -R u+w "$tree"
  for b; do
    cp -r "$b/tree/." "$tree/"
  done
  chmod -R u+w "$tree"
}

# in_tree TREE FAMILY CRATE PKG EXE ARG...: run the test executable EXE (a path in the tree) of CRATE, built for
# FAMILY, in the folder PKG, with TREE mounted at the tree's path
in_tree() {
  local tree=$1 family=$2 crate=$3 pkg=$4 exe=$5 d
  local mounts=() board=()
  shift 5
  # every top-level entry of this computer, and the tree at its path (bubblewrap makes the folders missing for it)
  for d in /*; do
    if [ -L "$d" ]; then
      mounts+=(--symlink "$(readlink "$d")" "$d")
    else
      mounts+=(--dev-bind "$d" "$d")
    fi
  done
  mounts+=(--bind "$tree" "$root")
  # as the checks: dsp knows no family, dho is built without OOS_BOARD
  if [ "$crate" != dsp ] && [ "$family" != dho ]; then
    board=("OOS_BOARD=$family")
  fi
  mkdir -p "$work/home" "$work/tmp"
  env -i PATH="$TEST_PATH" HOME="$work/home" TMPDIR="$work/tmp" CARGO_MANIFEST_DIR="$root/$pkg" "${board[@]}" \
    "$BWRAP" "${mounts[@]}" --chdir "$root/$pkg" -- "$root/$exe" "$@" < /dev/null
}

# run_target TREE FAMILY CRATE BINARIES KIND NAME ARG...: run the test executables of the targets KIND NAME (NAME
# empty: every target of KIND; KIND empty: every target) with ARG; fails on the first that fails, or when there is none
run_target() {
  local tree=$1 family=$2 crate=$3 binaries=$4 kind=$5 name=$6 pkg exe k n found=0
  shift 6
  while IFS=$'\t' read -r pkg exe k n; do
    if [ -n "$kind" ] && [ "$k" != "$kind" ]; then continue; fi
    if [ -n "$name" ] && [ "$n" != "$name" ]; then continue; fi
    found=1
    in_tree "$tree" "$family" "$crate" "$pkg" "$exe" "$@"
  done < "$binaries/tests"
  [ "$found" = 1 ] || {
    echo "no test executable of $crate for ${kind:-any kind} ${name:-any target}" >&2
    return 1
  }
}

# clean_work: remove the work folder (its trees are made writable first)
clean_work() {
  if [ -n "${work:-}" ] && [ -d "$work" ]; then
    chmod -R u+w "$work"
    rm -rf "$work"
  fi
}
