# shellcheck shell=bash
# SYSTEM comes from the wrapper (nix/flake/apps.nix)
# shellcheck disable=SC2154
# check-reproducible: builds every part of the configurations (system.build.reproducibleParts,
# nix/modules/reproducible.nix) a second time with `nix build --rebuild` and compares the outputs bit for bit. A part
# that differs keeps both outputs (OUT and OUT.check, --keep-failed) and gets a diffoscope report in the report folder.
usage() {
  cat << EOF
usage: check-reproducible [--flake REF] [--cores N] [--max-jobs N] [--report DIR] [--part NAME]... [CONFIG...]

Builds the parts of each configuration (default: mho98-side-install mho98-card) if needed, then each part again
(nix build --rebuild), and prints OK or DIFFERS per part. A part that differs keeps both outputs and gets a
diffoscope report in DIR (default ./reproducible-report). REF: the flake (default: . , the checkout). --part: only
the parts of that name (system.build.reproducibleParts), e.g. --part dtb.
EOF
  exit 2
}

# diffoscope from the flake's nixpkgs, once: its path, or "none" (why on standard error)
find_diffoscope() {
  local d err
  if [ -z "$diffoscope" ]; then
    err=$(mktemp)
    if d=$(nix build --no-link --print-out-paths --inputs-from "$flake" "nixpkgs#diffoscopeMinimal^out" 2> "$err") &&
      [ -x "$d/bin/diffoscope" ]; then
      diffoscope=$d/bin/diffoscope
    else
      diffoscope=none
      echo "check-reproducible: no diffoscope (nixpkgs#diffoscopeMinimal did not build):" >&2
      tail -n 5 "$err" >&2
    fi
    rm -f "$err"
  fi
}

# compare NAME OUT CHECK: a diffoscope report of the two outputs in the report folder; prints one line for the results
# (on standard output), its progress on standard error
compare() {
  local name=$1 out=$2 check=$3 file drc=0
  find_diffoscope
  if [ "$diffoscope" = none ]; then
    echo "no diffoscope report, compare $out with $check"
    return
  fi
  file="$report/$(tr '/' '_' <<< "$name")-$(basename "$out").txt"
  # exit status 0: no differences, 1: differences (the report), anything else: diffoscope failed
  "$diffoscope" --text "$file" "$out" "$check" > /dev/null 2> "$file.err" || drc=$?
  case "$drc" in
    0)
      echo "diffoscope finds no difference in the content (metadata only?), compare $out with $check"
      rm -f "$file.err"
      ;;
    1)
      echo "$name: diffoscope report $file" >&2
      head -n 40 "$file" >&2
      [ -s "$file.err" ] || rm -f "$file.err"
      echo "report $file"
      ;;
    *)
      echo "$name: diffoscope failed (exit status $drc):" >&2
      tail -n 20 "$file.err" >&2
      echo "diffoscope failed ($drc, $file.err), compare $out with $check"
      ;;
  esac
}

main() {
  local configs=() parts=() c names drv name log rc=0 notes
  flake=. report=./reproducible-report opts=() diffoscope=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --flake)
        flake="${2:?}"
        shift 2
        ;;
      --cores | --max-jobs)
        opts+=("$1" "${2:?}")
        shift 2
        ;;
      --report)
        report="${2:?}"
        shift 2
        ;;
      --part)
        parts+=("${2:?}")
        shift 2
        ;;
      -h | --help) usage ;;
      -*)
        echo "unknown option $1" >&2
        usage
        ;;
      *)
        configs+=("$1")
        shift
        ;;
    esac
  done
  [ ${#configs[@]} -gt 0 ] || configs=(mho98-side-install mho98-card)

  # every part once (a derivation two configurations share is built and checked once), under its first name
  declare -A seen=()
  local drvs=() labels=()
  for c in "${configs[@]}"; do
    names=$(nix eval --json "$flake#legacyPackages.$SYSTEM.oosConfigurations.$c.config.system.build.reproducibleParts" \
      --apply 'builtins.mapAttrs (n: d: d.drvPath)') || {
      echo "check-reproducible: cannot evaluate $c" >&2
      exit 1
    }
    while read -r name drv; do
      if [ ${#parts[@]} -gt 0 ] && [[ " ${parts[*]} " != *" $name "* ]]; then continue; fi
      if [ -z "${seen[$drv]:-}" ]; then
        seen[$drv]=1
        drvs+=("$drv")
        labels+=("$c/$name")
      fi
    done < <(jq -r 'to_entries[] | "\(.key) \(.value)"' <<< "$names")
  done

  [ ${#drvs[@]} -gt 0 ] || {
    echo "check-reproducible: no such part" >&2
    exit 2
  }
  echo "== building ${#drvs[@]} parts (those not built yet)"
  nix build --no-link "${opts[@]}" "${drvs[@]/%/^*}"

  mkdir -p "$report"
  local results=() i pairs out check
  for i in "${!drvs[@]}"; do
    drv=${drvs[i]} name=${labels[i]}
    echo "== $name: building again"
    log=$(mktemp)
    if nix build --no-link --rebuild --keep-failed "${opts[@]}" "$drv^*" 2> "$log"; then
      results+=("OK       $name")
    elif grep -q "may not be deterministic" "$log"; then
      rc=1
      # nix quotes the paths with ' or " (by version)
      pairs=$(grep -oE "output [\"'][^\"']*[\"'] differs from [\"'][^\"']*[\"']" "$log" | tr -d "\"'" |
        sed 's/^output \(.*\) differs from \(.*\)$/\1 \2/' || true)
      notes=()
      find_diffoscope
      while read -r out check; do
        [ -n "$out" ] || continue
        echo "$name: $out differs from $check (both kept)"
        notes+=("$(compare "$name" "$out" "$check")")
      done <<< "$pairs"
      [ ${#notes[@]} -gt 0 ] || notes=("the differing outputs not found in nix's message; see above")
      results+=("DIFFERS  $name: ${notes[*]}")
      { grep -v "^checking outputs" "$log" || true; } | tail -n 5 >&2
    else
      results+=("ERROR    $name")
      rc=1
      tail -n 20 "$log"
    fi
    rm -f "$log"
  done

  echo "== results"
  printf '%s\n' "${results[@]}"
  return $rc
}
