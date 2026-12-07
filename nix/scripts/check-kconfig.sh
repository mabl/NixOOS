#!/usr/bin/env bash
# check-kconfig.sh FRAGMENT CONFIG [TREE]: every line of a Kconfig fragment must have taken in the resulting .config.
#   CONFIG_X=v              must appear exactly so
#   # CONFIG_X is not set   CONFIG_X must not be set, and must exist: in CONFIG (set or not set) or, for a symbol
#                           whose dependencies are unmet, in a Kconfig file of TREE (a renamed or misspelt symbol
#                           would otherwise pass)
#   blank lines and comments are skipped (a comment starting `# CONFIG_` must be the line above); anything else is
#   malformed and fails.
# Used for the kernel and for U-Boot. Lists every mismatch, then fails.
set -euo pipefail

fragment=${1:?usage: check-kconfig.sh FRAGMENT CONFIG [TREE]}
config=${2:?usage: check-kconfig.sh FRAGMENT CONFIG [TREE]}
tree=${3:-}

known() {
  grep -qE "^(# )?$1[= ]" "$config" && return 0
  [ -n "$tree" ] && grep -rqE "^[[:space:]]*(menu)?config[[:space:]]+${1#CONFIG_}[[:space:]]*$" --include='Kconfig*' "$tree"
}

bad=0
n=0
while IFS= read -r line || [ -n "$line" ]; do
  n=$((n + 1))
  if [[ $line =~ ^\#\ (CONFIG_[A-Za-z0-9_]+)\ is\ not\ set$ ]]; then
    sym=${BASH_REMATCH[1]}
    if grep -q "^$sym=" "$config"; then
      echo "requested off, but set: $(grep "^$sym=" "$config")" >&2
      bad=1
    elif ! known "$sym"; then
      echo "requested off, but no such symbol: $sym${tree:+ (not in $config nor in a Kconfig file of $tree)}" >&2
      bad=1
    fi
  elif [[ $line =~ ^(CONFIG_[A-Za-z0-9_]+)=.+$ ]]; then
    if ! grep -qxF "$line" "$config"; then
      got=$(grep -E "^(# )?${BASH_REMATCH[1]}[= ]" "$config" || echo "missing")
      echo "requested $line, got: $got" >&2
      bad=1
    fi
  elif [[ $line =~ ^[[:space:]]*$ ]] || [[ $line == \#* && $line != "# CONFIG_"* ]]; then
    :
  else
    echo "line $n of $fragment is malformed: $line" >&2
    bad=1
  fi
done < "$fragment"

if [ "$bad" != 0 ]; then
  echo "check-kconfig: $config does not match $fragment (see above)" >&2
  exit 1
fi
echo "check-kconfig: every line of the fragment took"
