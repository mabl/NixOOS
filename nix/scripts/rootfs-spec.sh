#!/usr/bin/env bash
# rootfs-spec.sh TREE MODES OUT: write a gen_init_cpio spec for the file tree TREE.
# Every entry is owned by root; modes are those of the tree with owner write added, except the paths listed in
# MODES ("PATH OCTAL" per line). /dev/console is added as a device node (the kernel opens it before /init runs).
set -euo pipefail

tree=${1:?usage: rootfs-spec.sh TREE MODES OUT}
modes=${2:?}
out=${3:?}

mode_of() { # path in the archive, mode from the tree
  local m
  m=$(awk -v p="$1" '$1 == p { print $2 }' "$modes")
  if [ -n "$m" ]; then echo "$m"; else printf '%o' $((0$2 | 0200)); fi
}

{
  cd "$tree"
  # the root itself, as OOS's `find . | cpio` has it: without the entry / keeps the kernel's tmpfs mode 1777, and
  # Dropbear refuses every key below a / that others may write to
  echo "dir . $(mode_of / 755) 0 0"
  find . -mindepth 1 -type d | LC_ALL=C sort | while read -r p; do
    echo "dir ${p#.} $(mode_of "${p#.}" 755) 0 0"
  done
  find . -type f | LC_ALL=C sort | while read -r p; do
    echo "file ${p#.} $tree/${p#./} $(mode_of "${p#.}" "$(stat -c %a "$p")") 0 0"
  done
  find . -type l | LC_ALL=C sort | while read -r p; do
    echo "slink ${p#.} $(readlink "$p") 777 0 0"
  done
  echo "nod /dev/console 600 0 0 c 5 1"
} > "$out"
