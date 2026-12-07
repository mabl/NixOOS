# shellcheck shell=bash
# BASE and THIS (each a folder with bin/oos-ui, bin/oos-fpgad, bin/oos-update), BASE_NAME and THIS_NAME come from the
# wrapper (nix/pkgs/scope-binaries.nix)
# shellcheck disable=SC2154
# scope-binaries: whether a change changes the programs that run on the scope at all (OOS's tools/scope-binaries.sh,
# its docs/adr/process/0041 and 0068). Compares the image's three programs of two trees byte for byte, each built as
# for the image but without the places of their panics and their symbol table (system.build.oos.scope-binaries).
# Prints SAME or DIFFERENT and both SHA-256 for each program. Exit 0: all the same. 1: a program differs.
main() {
  local p a b differ=0
  if [ $# -gt 0 ]; then
    echo "usage: scope-binaries" >&2
    echo "Compares oos-ui, oos-fpgad and oos-update of the patched tree with the base's, byte for byte." >&2
    exit 2
  fi
  echo "base: $BASE_NAME"
  echo "this: $THIS_NAME"
  for p in oos-ui oos-fpgad oos-update; do
    a=$(sha256sum < "$BASE/bin/$p")
    b=$(sha256sum < "$THIS/bin/$p")
    a=${a%% *} b=${b%% *}
    if [ "$a" = "$b" ]; then
      printf 'SAME       %-10s  base %s  this %s\n' "$p" "$a" "$b"
    else
      printf 'DIFFERENT  %-10s  base %s  this %s\n' "$p" "$a" "$b"
      differ=1
    fi
  done
  if [ "$differ" = 0 ]; then
    echo "the programs for the scope are byte-identical to the base's: the change needs no run on a unit for them"
  else
    echo "the programs for the scope differ from the base's"
  fi
  return "$differ"
}
