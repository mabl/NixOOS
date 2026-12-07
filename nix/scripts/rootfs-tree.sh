#!/usr/bin/env bash
# rootfs-tree.sh MANIFEST OUT: build the initramfs file tree OUT from a JSON manifest
#   { "files":       [ { "target": "/bin/x", "source": "/nix/store/...", "mode": "0755" }, ... ],
#     "symlinks":    [ { "target": "/bin/sh", "link": "busybox" }, ... ],
#     "directories": [ "/proc", ... ],
#     "licenses":    [ "/nix/store/<package>", ... ] }
# Files are copied in manifest order (a later one wins); a directory source is copied with the modes of its files.
# Licence texts: every package's share/licenses/<name>/ becomes /etc/licenses/<name>/.
set -euo pipefail

manifest=${1:?usage: rootfs-tree.sh MANIFEST OUT}
out=${2:?}
mkdir -p "$out"

jq -r '.files[] | [.target, .source, .mode] | @tsv' "$manifest" | while IFS=$'\t' read -r target source mode; do
  dest="$out$target"
  mkdir -p "$(dirname "$dest")"
  if [ -d "$source" ]; then
    mkdir -p "$dest"
    cp -rL --no-preserve=ownership "$source/." "$dest/"
    chmod -R u+w "$dest"
  else
    rm -f "$dest"
    cp -L --no-preserve=mode,ownership "$source" "$dest"
    chmod "$mode" "$dest"
  fi
done

jq -r '.symlinks[] | [.target, .link] | @tsv' "$manifest" | while IFS=$'\t' read -r target link; do
  mkdir -p "$(dirname "$out$target")"
  ln -sfn "$link" "$out$target"
done

jq -r '.directories[]' "$manifest" | while read -r d; do mkdir -p "$out$d"; done

mkdir -p "$out/etc/licenses"
jq -r '.licenses[]' "$manifest" | while read -r p; do
  [ -d "$p/share/licenses" ] || continue
  for l in "$p"/share/licenses/*; do
    name=$(basename "$l")
    rm -rf "$out/etc/licenses/$name"
    cp -rL --no-preserve=ownership "$l" "$out/etc/licenses/"
    chmod -R u+w "$out/etc/licenses/$name"
  done
done
