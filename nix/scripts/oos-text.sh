#!/usr/bin/env bash
# oos-text.sh: the file checks of OOS's tools/check.sh layer `text` (ADR 0019), run in the root of an OOS git tree:
# no spaces at a line's end, a newline at the end of every text file, an SPDX line in the first five lines of every
# Rust, Python, C and shell file of OOS's own, no Rust indented with tabs, and the licence texts of the image equal
# to the files they copy. The Python checkers of the same layer are checks of their own (nix/pkgs/oos/checks).
set -euo pipefail

# what OOS took from elsewhere (check.sh's `outside`)
outside() {
  grep -v -e '^LICENSE$' -e '^kernel/modules/' -e '^kernel/patches/' -e '^kernel/tools/git-log-answers.txt$' \
    -e '^rootfs/initramfs/lib/firmware/' -e '^rootfs/initramfs/etc/licenses/.*\.txt$' || true
}

# every tracked shell script of OOS's own: *.sh and every file whose first line starts a shell
shell_scripts() {
  git ls-files | outside | while IFS= read -r f; do
    [ -f "$f" ] || continue
    case $f in
      *.sh) echo "$f" ;;
      *) if head -n 1 "$f" 2> /dev/null | grep -qE '^#!.*[/ ](ba|da)?sh( |$)'; then echo "$f"; fi ;;
    esac
  done
}

report() {
  if [ -s "$2" ]; then
    echo "$1"
    sed 's/^/  /' "$2"
    bad=1
  fi
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bad=0

git ls-files -z | xargs -0 grep -IlE '[[:space:]]+$' 2> /dev/null | outside > "$tmp/trail" || true
report "spaces or tabs at the end of a line (or CR line ends):" "$tmp/trail"

git ls-files -z | xargs -0 grep -Il '' 2> /dev/null | outside > "$tmp/text" || true
: > "$tmp/eof"
while IFS= read -r f; do
  [ -s "$f" ] || continue
  [ "$(tail -c 1 "$f" | od -An -c | tr -d ' ')" = '\n' ] || echo "$f" >> "$tmp/eof"
done < "$tmp/text"
report "no newline at the end of the file:" "$tmp/eof"

{
  git ls-files '*.rs' '*.py' '*.c' '*.h' | outside
  shell_scripts
} | sort -u | while IFS= read -r f; do
  head -n 5 "$f" | grep -q 'SPDX-License-Identifier:' || echo "$f"
done > "$tmp/spdx"
report "no SPDX-License-Identifier line in the first five lines:" "$tmp/spdx"

git ls-files '*.rs' | xargs grep -l "$(printf '^\t')" > "$tmp/tabs" 2> /dev/null || true
report "Rust indented with tabs:" "$tmp/tabs"

while read -r a b; do
  cmp -s "$a" "$b" || echo "$b differs from $a"
done > "$tmp/copies" << COPIES
LICENSE rootfs/initramfs/etc/licenses/GPL-2.0.txt
THIRD-PARTY-LICENSES.md rootfs/initramfs/etc/licenses/THIRD-PARTY-LICENSES.md
ui/tools/fonts/LICENSE-Roboto.txt rootfs/initramfs/etc/licenses/Apache-2.0.txt
kernel/firmware/LICENSE.wireless-regdb rootfs/initramfs/etc/licenses/wireless-regdb.txt
COPIES
report "a licence text in the image tree is not the copy it should be (THIRD-PARTY-LICENSES.md):" "$tmp/copies"

if [ "$bad" != 0 ]; then
  echo "text: see docs/adr/process/0019-one-style-for-text-files-and-commits.md"
  exit 1
fi
echo "text: $(wc -l < "$tmp/text") text files, no findings"
