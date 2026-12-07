# nix/scripts/check-kconfig.sh on a made-up .config and Kconfig tree: a fragment whose every line took passes; a
# value that did not take, a symbol requested off that is set or exists nowhere (also not in the tree's Kconfig
# files), and a malformed line each fail.
{ hostPkgs }:
hostPkgs.runCommand "check-kconfig-script" { } ''
  set -euo pipefail
  check() { bash ${../scripts/check-kconfig.sh} frag cfg "$@"; }
  mkdir -p tree/sub
  printf 'config FOO\n\tbool\nmenuconfig BAR\n  config DEEP\n' > tree/sub/Kconfig
  printf 'CONFIG_FOO=y\n# CONFIG_BAR is not set\nCONFIG_S="x"\n' > cfg
  pass() { printf "$1" > frag; check "''${@:2}" || { echo "refused: $1"; exit 1; }; }
  fail() { printf "$1" > frag; if check "''${@:3}" 2> err; then echo "passed: $1"; exit 1; fi; grep -q "$2" err; }
  pass 'CONFIG_FOO=y\n# CONFIG_BAR is not set\n\n# a comment\nCONFIG_S="x"\n'
  pass '# CONFIG_DEEP is not set\n' tree
  fail '# CONFIG_DEEP is not set\n' "no such symbol"
  fail '# CONFIG_GONE is not set\n' "no such symbol" tree
  fail '# CONFIG_FOO is not set\n' "but set"
  fail 'CONFIG_FOO=m\n' "got: CONFIG_FOO=y"
  fail 'CONFIG_FOO=y\nFOO=y\n' "line 2 of frag is malformed"
  fail '# CONFIG_BAR is not sett\n' "malformed"
  fail 'CONFIG_FOO=\n' "malformed"
  touch $out
''
