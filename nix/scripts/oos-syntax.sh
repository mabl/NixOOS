#!/usr/bin/env bash
# oos-syntax.sh: OOS's tools/check.sh layer `syntax`, run in the root of an OOS git tree: every tracked Python file
# parses, every shell script of OOS's own passes `sh -n` (bash -n for a bash script), every workflow file is YAML.
# `outside` and `shell_scripts` are check.sh's own (nix/scripts/oos-text.sh has the same).
set -euo pipefail

outside() {
  grep -v -e '^LICENSE$' -e '^kernel/modules/' -e '^kernel/patches/' -e '^kernel/tools/git-log-answers.txt$' \
    -e '^rootfs/initramfs/lib/firmware/' -e '^rootfs/initramfs/etc/licenses/.*\.txt$' || true
}

shell_scripts() {
  git ls-files | outside | while IFS= read -r f; do
    [ -f "$f" ] || continue
    case $f in
      *.sh) echo "$f" ;;
      *) if head -n 1 "$f" 2> /dev/null | grep -qE '^#!.*[/ ](ba|da)?sh( |$)'; then echo "$f"; fi ;;
    esac
  done
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

git ls-files '*.py' | outside > "$tmp/py"
while IFS= read -r f; do
  python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])' "$f" || {
    echo "syntax: $f"
    exit 1
  }
done < "$tmp/py"

shell_scripts > "$tmp/sh"
while IFS= read -r f; do
  # sh is dash, as on OOS's CI (Ubuntu)
  case $(head -n 1 "$f") in *bash*) sh=bash ;; *) sh=dash ;; esac
  $sh -n "$f" || {
    echo "syntax: $f"
    exit 1
  }
done < "$tmp/sh"

n=0
for f in .github/workflows/*.yml; do
  ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$f" || {
    echo "syntax: $f"
    exit 1
  }
  n=$((n + 1))
done
echo "$(wc -l < "$tmp/py") Python files, $(wc -l < "$tmp/sh") shell scripts, $n workflow files"
