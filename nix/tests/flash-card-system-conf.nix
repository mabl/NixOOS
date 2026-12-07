# flash-card --system-conf (nix/scripts/flash-card.sh) on image files: the settings file lands in the card's oosdata
# filesystem as /system.conf (OOS's /oos/system.conf), byte for byte, root's and mode 0644, the filesystem clean, and
# outside the oosdata partition the card equals one written without the option; also with a temporary folder whose
# path holds a space. The file is checked with OOS's own parsers (oos-system-conf-check): settings OOS takes in every
# spelling it takes pass (`remote.ssh = true`, an empty `eth.mac`); a file with a line OOS rejects or ignores (an
# unknown key, a value OOS does not take: `remote.ssh = yes`, `tz = Europe/Amsterdam`, a `usb.net.prefix` that is no
# /29 network; a line without `=`), not UTF-8, a missing file and a folder are refused before anything is written:
# no target file appears.
{
  hostPkgs,
  flashCard,
  sdImage,
}:
hostPkgs.runCommand "check-flash-card-system-conf"
  {
    nativeBuildInputs = with hostPkgs; [
      e2fsprogs
      jq
    ];
  }
  ''
    set -euo pipefail
    flash=${flashCard}
    layout=${sdImage}/layout.json
    total=$(jq -r .totalSectors $layout)
    start=$(jq -r '.partitions[] | select(.name == "oosdata") | .start' $layout)
    size=$(jq -r '.partitions[] | select(.name == "oosdata") | .size' $layout)
    end=$((start + size))
    mkdir new

    cat > system.conf <<'EOF'
    # the bench scope's settings
    net.allow = 192.0.2.0/24 fd00::/8
    remote.ssh = true
    ssh.password = 0
    eth.mac =
    net.name = bench
    tz = CET-1CEST,M3.5.0,M10.5.0/3
    EOF
    sed -i 's/^    //' system.conf

    echo "== with and without --system-conf"
    "$flash" --no-unit-data --yes new/plain.img
    mkdir "tmp dir"
    TMPDIR="$PWD/tmp dir" "$flash" --no-unit-data --system-conf system.conf --yes new/conf.img | tee out.txt
    [ -z "$(ls -A "tmp dir")" ] || { echo "FAIL: temporary files left"; exit 1; }
    grep -q "with system.conf as /oos/system.conf" out.txt
    cmp -n $((start * 512)) new/plain.img new/conf.img
    cmp -i $((end * 512)) -n $(((total - end) * 512)) new/plain.img new/conf.img
    ! cmp -s new/plain.img new/conf.img || { echo "FAIL: nothing written"; exit 1; }
    dd if=new/conf.img of=oosdata.ext2 bs=4M iflag=skip_bytes,count_bytes skip=$((start * 512)) \
      count=$((size * 512)) conv=sparse status=none
    e2fsck -fn oosdata.ext2
    debugfs -R "cat /system.conf" oosdata.ext2 2> /dev/null | cmp - system.conf
    debugfs -R "stat /system.conf" oosdata.ext2 2> /dev/null > stat.txt
    grep -Eq "Mode: +0644" stat.txt || { cat stat.txt; echo "FAIL: mode"; exit 1; }
    grep -Eq "User: +0 +Group: +0" stat.txt || { cat stat.txt; echo "FAIL: owner"; exit 1; }
    grep -Eq "Size: +$(stat -c %s system.conf)$" stat.txt || { cat stat.txt; echo "FAIL: size"; exit 1; }

    echo "== the read-back: an empty file that was not written is no success"
    : > empty.conf
    truncate -s 8M nofs.img
    for args in "nofs.img empty.conf 0" "oosdata.ext2 empty.conf 0"; do
      # shellcheck disable=SC2086
      if (
        source ${../scripts/flash-card.sh}
        write_system_conf $args
      ) 2> wsc.txt; then
        cat wsc.txt; echo "FAIL: write_system_conf $args succeeded"; exit 1
      fi
      cat wsc.txt
      grep -q "data partition" wsc.txt || { echo "FAIL: not reported"; exit 1; }
    done

    echo "== refused before writing"
    refuse() { # PATTERN FILE
      echo "-- $2"
      if "$flash" --no-unit-data --system-conf "$2" --yes new/x.img > out.txt 2>&1; then
        cat out.txt; echo "FAIL: taken"; exit 1
      fi
      cat out.txt
      grep -q -- "$1" out.txt || { echo "FAIL: expected '$1'"; exit 1; }
      [ ! -e new/x.img ] || { echo "FAIL: a card was written"; exit 1; }
      ! grep -q "writing the card image" out.txt || { echo "FAIL: writing started"; exit 1; }
    }
    printf 'remote.ssh = on\nremote.shh = on\n' > typo.conf
    refuse "typo.conf:2: remote.shh is not a key OOS reads" typo.conf
    printf 'remote.ssh = yes\n' > value.conf
    refuse 'value.conf:1: remote.ssh: "yes" not taken' value.conf
    printf '# Amsterdam\ntz = Europe/Amsterdam\n' > tz.conf
    refuse 'tz.conf:2: tz: "Europe/Amsterdam" not taken' tz.conf
    printf 'usb.net.prefix = 10.9.9.9/29\n' > prefix.conf
    refuse 'usb.net.prefix = "10.9.9.9/29": a /29 network' prefix.conf
    printf 'net.allow 192.0.2.0/24\n' > noeq.conf
    refuse "not key = value" noeq.conf
    printf 'net.name = b\377d\n' > binary.conf
    refuse "not UTF-8" binary.conf
    refuse "cannot open" missing.conf
    mkdir folder.conf
    refuse "not a regular file" folder.conf

    mkdir $out
    echo ok > $out/result
  ''
