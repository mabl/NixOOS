# The end of a check's build phase: the shell function `run` (the check's command) run and logged to $NIX_BUILD_TOP/log.
# A known failure (knownFailures in default.nix: it fails on the unpatched tree too) must fail, and the check fails
# once it passes, so the entry is removed when OOS fixes it.
{
  name,
  expectFailure ? false,
  reason ? null,
}:
assert expectFailure -> reason != null;
if expectFailure then
  ''
    if run > "$NIX_BUILD_TOP/log" 2>&1; then
      cat "$NIX_BUILD_TOP/log"
      echo "${name} passes now: remove it from knownFailures (nix/pkgs/oos/checks/default.nix)" >&2
      exit 1
    fi
    cat "$NIX_BUILD_TOP/log"
    echo "${name}: fails, as known on the unpatched tree too: ${reason}"
  ''
else
  ''
    set -o pipefail
    run 2>&1 | tee "$NIX_BUILD_TOP/log"
  ''
