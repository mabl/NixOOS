# Per-unit options in place of OOS's unit profile (nix/modules/unit.nix, README.md): a variant of the full card
# configuration with capability limits, image defaults of system settings and an SSH key carries exactly the expected
# /etc/oos/limits.conf, /etc/oos/system.conf and /etc/oos-ssh/authorized_keys (the key in canonical form) in its
# rootfs tree, which the default configuration does not have. What is refused: a network key in the image's settings
# at evaluation time, before any derivation holds it (`networkRefused`, from nix/flake/checks.nix); a value or a key OOS
# would not take by OOS's own parsers (oos-system-conf-check); by OOS's ssh-keys.py a private key, a key with options
# and a non-Ed25519 key.
{
  lib,
  hostPkgs,
  default, # the full card configuration's config
  variant, # the same with oos.unit.* and an SSH key set (nix/flake/checks.nix)
  testKey, # the public key given to the variant (an OpenSSH line with extra spaces)
  networkRefused, # key -> whether a variant with that key in oos.unit.extraConf.system fails to evaluate
  otherEvaluates, # whether the same with `graphics` evaluates (the control)
}:
hostPkgs.runCommand "check-unit-conf"
  {
    nativeBuildInputs = [
      hostPkgs.python3Minimal
      hostPkgs.openssh
    ];
  }
  ''
    set -euo pipefail
    tree=${variant.oos.rootfs.tree}
    check=${lib.getExe variant.system.build.oos.system-conf-check}
    keys=${variant.oos.source.src}/tools/ssh-keys.py

    echo "== the variant's files"
    printf '%s\n' "# Capabilities of this unit's hardware (oos.unit.limits; OOS docs/models.md 4.2)" \
      "channels = 2" "la = no" "afg = no" > limits.want
    diff -u limits.want $tree/etc/oos/limits.conf
    printf '%s\n' "# Image defaults of OOS's system settings (oos.unit.extraConf.system); /oos/system.conf wins over them" \
      "acq.compress = on" "backlight = 80" "graphics = cpu" > system.want
    diff -u system.want $tree/etc/oos/system.conf
    $check $tree/etc/oos/system.conf
    echo "${testKey}" | tr -s ' ' | sed 's/^ //; s/ $//' > keys.want
    diff -u keys.want $tree/etc/oos-ssh/authorized_keys
    for f in etc/oos/limits.conf etc/oos/system.conf; do
      [ ! -e ${default.oos.rootfs.tree}/$f ] || { echo "the default configuration has $f"; exit 1; }
    done

    echo "== network keys in the image: refused at evaluation"
    ${lib.boolToString otherEvaluates} || { echo "the control (graphics) did not evaluate"; exit 1; }
    ${lib.concatStrings (
      lib.mapAttrsToList (k: refused: ''
        ${lib.boolToString refused} || { echo "${k} in oos.unit.extraConf.system evaluated"; exit 1; }
        echo "${k}: refused"
      '') networkRefused
    )}

    echo "== values and keys OOS would not take: refused by OOS's parsers"
    refused() { # FILE PATTERN
      if $check "$1" 2> out.txt; then echo "$1 taken"; exit 1; fi
      cat out.txt
      grep -qF -- "$2" out.txt || { echo "$1 refused for another reason"; exit 1; }
    }
    echo "graphics = vulkan" > bad.conf
    refused bad.conf 'graphics: "vulkan" not taken'
    echo "acq.compres = on" > typo.conf
    refused typo.conf "acq.compres is not a key OOS reads"
    echo "zone.batch = 4" > dho.conf
    refused dho.conf "read only on the DHO800/DHO900"

    echo "== ssh-keys.py: only bare Ed25519 public keys"
    ssh-keygen -q -t ed25519 -N "" -f priv
    ssh-keygen -q -t rsa -b 2048 -N "" -f rsa
    printf 'command="true" %s\n' "$(cat priv.pub)" > options.pub
    for f in priv rsa.pub options.pub; do
      if python3 $keys validate $f --out k/authorized_keys 2> out.txt; then echo "$f taken"; exit 1; fi
      cat out.txt
      [ ! -e k/authorized_keys ] || { echo "$f written"; exit 1; }
    done

    touch $out
  ''
