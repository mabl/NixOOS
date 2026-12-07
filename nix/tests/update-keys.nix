# Signing with a key of one's own (oos.update.trustedKeys, system.build.signUpdate): a variant of the side-install
# configuration that trusts only the TEST key in ./update-keys (a fixed pair, so the variant's key list is known at
# evaluation time; its private half is public on purpose and no real build trusts it).
#
#  1. the variant's sign-update signs its image with the test key, and refuses the community key and a key fresh
#     from `oos-update keygen` (nothing written, an existing OUT byte-identical), and the key itself as OUT;
#  2. the variant's oos-update, for the build host and for the scope (aarch64, under qemu-user), takes the
#     test-signed package and refuses the community-signed one (the variant's own store-built package) for its key;
#  3. the default build's oos-update, both, refuses the test-signed package and takes the community-signed one;
#  4. oos-ui (web upload) has the test key compiled in in the variant only;
#  5. the GEL that sign-update --gel writes holds the variant's aarch64 oos-update, which verifies the bundled
#     package; the default GEL's oos-update refuses that package.
{
  hostPkgs,
  default, # the side-install configuration's config
  variant, # the same with trustedKeys = [ the test key ]
}:
let
  signUpdate = "${variant.system.build.signUpdate}/bin/sign-update-${variant.oos.name}";
  gelName = "${variant.oos.board.gelStem}_Install.GEL";
in
hostPkgs.runCommand "check-update-keys"
  {
    nativeBuildInputs = [ hostPkgs.gnutar ];
  }
  ''
    set -euo pipefail
    qemu=${hostPkgs.pkgsStatic.qemu-user}/bin/qemu-aarch64
    testkey=${./update-keys/TEST-ONLY-signing.key}
    community=${variant.oos.update.signingKey}
    testpub=$(grep -v '^#' ${./update-keys/TEST-ONLY-update.pub} | cut -d ' ' -f 1)
    host_variant=${variant.system.build.oos.update-tool}/bin/oos-update
    host_default=${default.system.build.oos.update-tool}/bin/oos-update
    scope_variant="$qemu ${variant.system.build.oos.fpgad}/bin/oos-update"
    scope_default="$qemu ${default.system.build.oos.fpgad}/bin/oos-update"

    takes() { # UPDATER PACKAGE
      echo "-- $1: $2"
      $1 verify "$2" --backend stock-recovery
    }
    refuses() { # UPDATER PACKAGE
      echo "-- $1: $2 (refused)"
      if $1 verify "$2" --backend stock-recovery > out.txt 2>&1; then cat out.txt; echo "taken"; exit 1; fi
      cat out.txt
      grep -q "signed with an unknown key" out.txt || { echo "refused for another reason"; exit 1; }
    }

    echo "== 1. sign-update"
    ${signUpdate} "$testkey" test.oosupd
    if ${signUpdate} "$community" community-own.oosupd; then echo "community key not refused"; exit 1; fi
    [ ! -e community-own.oosupd ] || { echo "a refused signature left a package"; exit 1; }
    # a refusal leaves an existing OUT byte-identical (nothing staged left behind); KEY as OUT is refused
    echo sentinel > existing.oosupd
    cp existing.oosupd sentinel
    if ${signUpdate} "$community" existing.oosupd; then echo "community key not refused"; exit 1; fi
    cmp existing.oosupd sentinel || { echo "a refusal changed OUT"; exit 1; }
    cp "$testkey" own.key
    if ${signUpdate} own.key own.key; then echo "KEY as OUT not refused"; exit 1; fi
    cmp own.key "$testkey" || { echo "KEY as OUT changed the key"; exit 1; }
    ln -s own.key key-link
    if ${signUpdate} own.key key-link; then echo "KEY as OUT (another name) not refused"; exit 1; fi
    cmp own.key "$testkey"
    if ls -A | grep -q '^\.sign-update\.'; then echo "staging left behind"; exit 1; fi
    $host_variant keygen --out fresh.key
    if ${signUpdate} fresh.key fresh.oosupd; then echo "a fresh key not refused"; exit 1; fi
    [ ! -e fresh.oosupd ] || { echo "a refused signature left a package"; exit 1; }
    cp ${variant.system.build.updatePackage}/${variant.oos.name}.oosupd community.oosupd

    echo "== 2. the variant's oos-update"
    for upd in "$host_variant" "$scope_variant"; do
      takes "$upd" test.oosupd
      refuses "$upd" community.oosupd
    done

    echo "== 3. the default build's oos-update"
    for upd in "$host_default" "$scope_default"; do
      refuses "$upd" test.oosupd
      takes "$upd" community.oosupd
    done

    echo "== 4. oos-ui"
    grep -q "$testpub" ${variant.system.build.oos.ui}/bin/oos-ui || { echo "the variant's oos-ui lacks the test key"; exit 1; }
    ! grep -q "$testpub" ${default.system.build.oos.ui}/bin/oos-ui || { echo "the default oos-ui has the test key"; exit 1; }

    echo "== 5. GEL"
    mkdir gel
    if ${signUpdate} --gel "$community" gel; then echo "community key not refused (GEL)"; exit 1; fi
    [ -z "$(ls -A gel)" ] || { echo "a refused GEL left a file"; exit 1; }
    echo sentinel > gel/${gelName}
    if ${signUpdate} --gel "$community" gel; then echo "community key not refused (GEL)"; exit 1; fi
    cmp gel/${gelName} sentinel || { echo "a refused GEL changed the existing one"; exit 1; }
    [ "$(ls -A gel)" = ${gelName} ] || { echo "a refused GEL left a file"; exit 1; }
    ${signUpdate} --gel "$testkey" gel
    ! cmp -s gel/${gelName} sentinel || { echo "the GEL was not replaced"; exit 1; }
    mkdir x
    tar -xzf gel/${gelName} -C x
    cmp x/oos/oos-update ${variant.system.build.oos.fpgad}/bin/oos-update
    takes "$qemu x/oos/oos-update" x/oos/oos.oosupd
    mkdir d
    tar -xzf ${default.system.build.gel}/${gelName} -C d
    refuses "$qemu d/oos/oos-update" x/oos/oos.oosupd

    mkdir $out
    echo "update keys passed" | tee $out/result
  ''
