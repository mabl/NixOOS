#!/usr/bin/env bash
# dtbs-check.sh NAME DTS CONFIG OUT [REFERENCE_BOARD...]: run the kernel's schema check (CHECK_DTBS=y) on a board DTS,
# in a kernel tree (the current directory) with the binding patches applied. Messages that the same check gives for
# upstream reference boards come from the SoC .dtsi and are not counted. Writes ours.txt, upstream.txt and the logs
# to OUT; fails when the board's tree has messages of its own.
set -euo pipefail

name=${1:?usage: dtbs-check.sh NAME DTS CONFIG OUT [REFERENCE_BOARD...]}
dts=${2:?}
config=${3:?}
out=${4:?}
shift 4
refs=("$@")

make_() { make ARCH=arm64 CROSS_COMPILE="${CROSS_COMPILE?}" "$@"; }

dir=arch/arm64/boot/dts/rockchip
mkdir -p "$out"

cp "$dts" "$dir/$name.dts"
# the Makefile may end without a newline; $(CONFIG_ARCH_ROCKCHIP) is make's, not the shell's
# shellcheck disable=SC2016
printf '\ndtb-$(CONFIG_ARCH_ROCKCHIP) += %s.dtb\n' "$name" >> "$dir/Makefile"
install -m644 "$config" .config
make_ olddefconfig > "$out/config.log" 2>&1 || {
  cat "$out/config.log" >&2
  exit 1
}

# schema messages of one board, without paths, one per line
check() {
  local board=$1 log="$out/$1.log"
  if ! make_ CHECK_DTBS=y "rockchip/$board.dtb" > "$log" 2>&1; then
    echo "dtbs-check: the check of $board failed, last lines of $log:" >&2
    tail -30 "$log" >&2
    exit 1
  fi
  # dtc: "path/file.dtsi:12.3-45: Warning (check): /node: text"; dt-validate: "path/board.dtb: node: text".
  # Without the leading path, line numbers and the board's own file name, so boards can be compared.
  { grep -E '^[^ ]+: (Warning|Error) \(|^[^ ]+\.dtb: ' "$log" || true; } |
    sed -E 's|^[^ ]*/([^/ ]+): |\1: |; s|^([^ :]+):[0-9][0-9.-]*: |\1: |; s|^[^ :]+\.dtb: ||' |
    LC_ALL=C sort -u
}

check "$name" > "$out/ours.txt"
for b in "${refs[@]}"; do check "$b"; done | LC_ALL=C sort -u > "$out/upstream.txt"
LC_ALL=C comm -23 "$out/ours.txt" "$out/upstream.txt" > "$out/new.txt"

echo "dtbs-check: $(wc -l < "$out/ours.txt") schema messages for $name," \
  "$(LC_ALL=C comm -12 "$out/ours.txt" "$out/upstream.txt" | wc -l) of them also on the reference boards"
if [ -s "$out/new.txt" ]; then
  echo "dtbs-check: messages only $name has:" >&2
  cat "$out/new.txt" >&2
  exit 1
fi
