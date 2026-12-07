# The kernel's device trees (side-install and full card) describe only the board's VOP links (G-DISP-6): VOP-lit to
# DSI0 and VOP-big to HDMI, both ends of the other two absent. Linux does not honour status on graph endpoints, so a
# link left in the tree is a link DRM may take: with "disabled" endpoints the panel ran on VOP-big (bringup.md,
# 2026-12-05). No hardware: this shows the trees, not which VOP drives the panel.
{
  lib,
  hostPkgs,
  dtbs,
}:
hostPkgs.runCommand "check-dtb-vop-links" { nativeBuildInputs = [ hostPkgs.dtc ]; } ''
  set -euo pipefail
  dsi=/dsi@ff960000/ports/port@0
  hdmi=/hdmi@ff940000/ports/port@0
  vopb=/vop@ff900000/port
  vopl=/vop@ff8f0000/port
  for d in ${lib.concatStringsSep " " dtbs}; do
    echo "== $d"
    absent() {
      fdtget -p "$d" "''${1%/*}" > /dev/null || { echo "missing: ''${1%/*}"; exit 1; }
      if fdtget -p "$d" "$1" > /dev/null 2>&1; then
        echo "$1 is present"
        exit 1
      fi
      echo "$1: absent"
    }
    # the two links of the board, each end pointing at the other
    # each property read on its own, so that a missing node or property fails instead of comparing empty strings
    prop() {
      local v
      v=$(fdtget "$d" "$1" "$2") || { echo "missing: $1 $2" >&2; exit 1; }
      [ -n "$v" ] || { echo "empty: $1 $2" >&2; exit 1; }
      echo "$v"
    }
    link() {
      local r1 p1 r2 p2
      r1=$(prop "$1" remote-endpoint) || exit 1
      p1=$(prop "$1" phandle) || exit 1
      r2=$(prop "$2" remote-endpoint) || exit 1
      p2=$(prop "$2" phandle) || exit 1
      [ "$r1" = "$p2" ] || { echo "$1 does not point at $2"; exit 1; }
      [ "$r2" = "$p1" ] || { echo "$2 does not point at $1"; exit 1; }
      echo "$1 <-> $2"
    }
    link $vopl/endpoint@0 $dsi/endpoint@1
    link $vopb/endpoint@2 $hdmi/endpoint@0
    absent $dsi/endpoint@0
    absent $vopb/endpoint@1
    absent $hdmi/endpoint@1
    absent $vopl/endpoint@2
  done
  touch $out
''
