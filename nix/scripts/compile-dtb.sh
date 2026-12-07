#!/usr/bin/env bash
# compile-dtb.sh --kernel-src TARBALL [--patch FILE]... --out FILE (--dts DTS | --dtb DTB) [--overlay DTSO]...
#                [--bootargs TEXT]
# Build a board's device tree: compile its DTS against the kernel's SoC .dtsi files and dt-bindings headers (or start
# from a given blob), apply build-time overlays in order, set /chosen/bootargs. The kernel's patches (--patch, in
# order) apply as far as they change those files, so the tree is compiled against the headers the kernel is built
# with (a patch may add a dt-bindings constant the DTS uses).
set -euo pipefail

src="" out="" dts="" dtb="" bootargs="" overlays=() patches=()
while [ $# -gt 0 ]; do
  case "$1" in
    --kernel-src)
      src=$2
      shift 2
      ;;
    --patch)
      patches+=("$2")
      shift 2
      ;;
    --out)
      out=$2
      shift 2
      ;;
    --dts)
      dts=$2
      shift 2
      ;;
    --dtb)
      dtb=$2
      shift 2
      ;;
    --overlay)
      overlays+=("$2")
      shift 2
      ;;
    --bootargs)
      bootargs=$2
      shift 2
      ;;
    *)
      echo "compile-dtb: unknown argument $1" >&2
      exit 2
      ;;
  esac
done
[ -n "$src" ] && [ -n "$out" ] || {
  echo "compile-dtb: --kernel-src and --out are required" >&2
  exit 2
}
[ -n "$dts" ] || [ -n "$dtb" ] || {
  echo "compile-dtb: give --dts or --dtb" >&2
  exit 2
}

work=$(mktemp -d)
mkdir "$work/k"
tar -xf "$src" -C "$work/k" --strip-components=1 \
  --wildcards '*/include' '*/scripts/dtc/include-prefixes' '*/arch/arm64/boot/dts/rockchip'
for p in "${patches[@]}"; do
  filterdiff -p1 -i 'include/*' -i 'scripts/dtc/include-prefixes/*' -i 'arch/arm64/boot/dts/rockchip/*' "$p" |
    patch -s -p1 -N -d "$work/k"
done
inc=(-I "$work/k/include" -I "$work/k/arch/arm64/boot/dts/rockchip" -I "$work/k/scripts/dtc/include-prefixes")

# compile SOURCE OUTPUT: C preprocessor (dt-bindings), then dtc with symbols for overlays
compile() {
  cpp -nostdinc "${inc[@]}" -I "$(dirname "$1")" -undef -D__DTS__ -x assembler-with-cpp "$1" -o "$work/pre.dts"
  dtc -q -@ -I dts -O dtb -o "$2" "$work/pre.dts"
}

if [ -n "$dts" ]; then
  compile "$dts" "$work/0.dtb"
else
  install -m644 "$dtb" "$work/0.dtb"
fi
cur="$work/0.dtb"
n=0
for o in "${overlays[@]}"; do
  n=$((n + 1))
  compile "$o" "$work/ov$n.dtbo"
  fdtoverlay -i "$cur" -o "$work/$n.dtb" "$work/ov$n.dtbo"
  cur="$work/$n.dtb"
done
if [ -n "$bootargs" ]; then
  fdtput -t s "$cur" /chosen bootargs "$bootargs"
fi
cp "$cur" "$out"
rm -rf "$work"
