# Developer access (oos.devAccess, OOS patch 0018): a variant of qemu-x86 with a test key and `allow = [ "10.0.2.2" ]`
# (the computer, as QEMU's user network shows it to the guest) in QEMU with KVM, seen from the computer through the
# `vm-x86` run script's port forwards (web 18080, SCPI 15555, SSH 10022). The key pair is made by a derivation of this
# check (`testKey`): a test key that opens nothing but this VM; a second key (`other`) is made in the sandbox.
#
#   build: the variant's rootfs trees (qemu-x86, the full card, the side-install) carry /etc/oos-ssh/dev-access
#     (`net.allow = 10.0.2.2`) and the test key in /etc/oos-ssh/authorized_keys; the default configurations carry
#     neither; the variant's evaluation warns (an explicit /0 as "any IPv4/IPv6 source"), the default's does not;
#     enabled without a key, without `allow`, with an empty one or with `onlink6` it does not evaluate (`refused`); a
#     prefix the firewall would leave out (`192.0.2.0/`) fails the build of the file (`badAllow`)
#   a fresh card with no SSH setting: SSH listens at the start (`on: developer access, keys only`); `ssh ... dmesg` with
#     the key and the documented client options (no host key kept) prints the kernel log; the password the guest made
#     in RAM and the other key are refused as authentication failures; no card SSH folder is made, /root/.ssh is the
#     folder in RAM
#   the banner in the kernel log names developer access, not "password or key"
#   a card SSH folder of its own (a host key, a password, a sentinel, the other key trusted there) and settings that say
#     otherwise (`remote.ssh = off`, `ssh.password = on`, `net.allow` without the computer), applied as oos-ui applies
#     them (the firewall again, SSH left alone), then SSH started again as a start with them starts it: SSH from the
#     computer with the image's key and the host key from RAM (not the card's), the other key still refused, also once
#     written into the folder in RAM (Dropbear reads the image's file); the web remote and SCPI dropped for the computer
#     (the settings' list rules every other port), the card's list in the firewall; `oos-ssh stop` (what the SSH switch
#     runs without developer access) leaves SSH on; the card folder byte for byte as it was, nothing added
#   the image's list without the computer (the file in the running image replaced), the settings' list with it: web
#     and SCPI answer, SSH does not reach the computer; a list of which nothing is usable (SSH started again): SSH off,
#     web still answers
#
# Not here: the rear USB port (no gadget in QEMU); its rule order (SSH's rules before the port's accept) is OOS's host
# test `test_dev_access`. The default build's SSH (off without a setting, guards, password and keys) is
# checks.vm-x86-network's.
{
  lib,
  hostPkgs,
  vm,
  testKey,
  # name -> rootfs tree of the variant, of the default configuration
  variantTrees,
  defaultTrees,
  # whether the variant's warnings name oos.devAccess, whether the default's do, whether `0.0.0.0/0 ::/0` is named
  variantWarns,
  defaultWarns,
  zeroWarns,
  # name -> whether that misconfiguration failed to evaluate
  refused,
  # the failed build of the file for `allow = [ "10.0.2.2" "192.0.2.0/" ]` (testers.testBuildFailure)
  badAllow,
}:
let
  sh = cmd: [ { send = "${cmd}\n"; } ];
  host = cmd: [ { host = "${helper} ${cmd}"; } ];
  ok = tag: cmd: sh "${cmd} && echo ${tag}-''OK" ++ [ { expect = "^${tag}-OK"; } ];
  state = s: [
    { send = "echo SSH-''STATE=$(cat /tmp/oos-ssh.state)\n"; }
    { expect = "^SSH-STATE=${s}$"; }
  ];
  # the settings file, and what oos-ui runs after a change of Allowed with developer access (ui/src/ui/remote.rs): the
  # firewall alone, SSH follows the image's list
  conf =
    lines:
    ok "APPLIED" "printf '%s\\n' ${lines} > /oos/system.conf; oos-firewall reload 2>> /tmp/fw.log";

  helper = hostPkgs.writeShellScript "vm-x86-dev-access-host" ''
    set -euo pipefail
    export PATH=${
      lib.makeBinPath [
        hostPkgs.coreutils
        hostPkgs.gnused
        hostPkgs.gnugrep
        hostPkgs.curl
        hostPkgs.python3
        hostPkgs.openssh
        hostPkgs.sshpass
      ]
    }
    w=$PWD/work
    # ssh takes a private key only when nobody else may read it (the store's copy is 0444)
    [ -e "$w/id" ] || install -m 600 ${testKey}/id "$w/id"
    [ -e "$w/other" ] || ssh-keygen -q -t ed25519 -N "" -C other@vm-x86-dev-access -f "$w/other"
    # as documented for a RAM boot: no host key kept (new ones at every start)
    opts=(-F /dev/null -p 10022 -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o LogLevel=ERROR)
    key() { timeout 30 ssh "''${opts[@]}" -o BatchMode=yes -o PasswordAuthentication=no -i "$1" root@127.0.0.1 "''${@:2}"; }
    # an authentication failure, not any failure: the server answered and offered public keys only
    denied() {
      if "$@" 2> "$w/denied.err"; then echo "logged in: $*"; exit 1; fi
      cat "$w/denied.err"
      grep -q 'Permission denied (publickey)' "$w/denied.err"
    }
    console() { sed -n "s/^$1=//p" "$CONSOLE_LOG" | tail -n 1; }
    web() { curl -sf --max-time 5 -o /dev/null http://127.0.0.1:18080/; }
    scpi() {
      python3 -c '
    import socket
    s = socket.create_connection(("127.0.0.1", 15555), 5)
    s.settimeout(5)
    s.sendall(b"*IDN?\n")
    line = s.makefile().readline()
    assert line.startswith("OOS,"), line
    print(line.strip())'
    }
    # the first line from the forwarded SSH port within 5 s (empty when nothing answers: QEMU accepts the connection on
    # the computer's side whatever the guest does)
    banner() {
      python3 -c '
    import socket
    s = socket.create_connection(("127.0.0.1", 10022), 5)
    s.settimeout(5)
    try:
        print(s.makefile("rb").readline().decode(errors="replace").strip())
    except (socket.timeout, ConnectionError):
        pass' 2> /dev/null || true
    }
    case "$1" in
      key-login)
        key "$w/id" dmesg > "$w/dmesg"
        grep -q 'Linux version' "$w/dmesg"
        [ "$(key "$w/id" id -u)" = 0 ]
        echo "the image's key: dmesg ($(wc -l < "$w/dmesg") lines), root" ;;
      no-password)
        pw=$(console SSH-PASSWORD)
        [ -n "$pw" ] || { echo "no password on the console"; exit 1; }
        denied timeout 30 sshpass -p "$pw" ssh "''${opts[@]}" -o PubkeyAuthentication=no -o PreferredAuthentications=password root@127.0.0.1 true
        echo "the password refused, only public keys offered" ;;
      other-key)
        denied key "$w/other" true
        echo "the other key refused" ;;
      install-other)
        # with the image's key, as root: the other key into a file Dropbear does not read
        key "$w/id" "cat >> $2" < "$w/other.pub"
        echo "the other key written to $2" ;;
      host-key)
        # the host key the server shows is the one in RAM, not the card folder's
        timeout 30 ssh-keyscan -p 10022 -t ed25519 127.0.0.1 2> /dev/null | grep -v '^#' | cut -d' ' -f2- > "$w/seen"
        ram=$(console RAM-HOSTKEY | cut -d' ' -f1-2)
        card=$(console CARD-HOSTKEY | cut -d' ' -f1-2)
        [ -n "$ram" ] && [ -n "$card" ] && [ "$ram" != "$card" ]
        [ "$(cut -d' ' -f1-2 "$w/seen")" = "$ram" ] || { echo "host key seen: $(cat "$w/seen")"; exit 1; }
        echo "the host key from /run/oos-ssh, not the card's" ;;
      blocked)
        ! web || { echo "the web remote answers"; exit 1; }
        ! scpi 2> /dev/null || { echo "SCPI answers"; exit 1; }
        echo "web remote and SCPI do not answer" ;;
      open) web; scpi; echo "web remote and SCPI answer" ;;
      ssh-unreachable)
        b=$(banner)
        case "$b" in SSH-*) echo "SSH answers: $b"; exit 1 ;; esac
        echo "no SSH banner" ;;
      *) echo "unknown step $1"; exit 2 ;;
    esac
  '';

  logins = host "key-login" ++ host "no-password" ++ host "other-key";
  sums = "find /oos/ssh -type f | sort | xargs sha256sum";

  script = hostPkgs.writeText "vm-x86-dev-access.json" (
    builtins.toJSON {
      command = [
        vm
        "--headless"
        "--state-dir"
        "state"
      ];
      timeout = 600;
      exits = true;
      steps = [
        { expect = "vm-x86: starting oos-image: oos-qemu-x86"; }
        { expect = "oos-oneshot: start count reset"; }
      ]
      # a fresh card: no SSH setting at all, SSH listens anyway
      ++ sh "echo; i=0; until grep -q '^on' /tmp/oos-ssh.state 2>/dev/null || [ $i -ge 300 ]; do sleep 0.2; i=$((i+1)); done; echo SSH-''PASSWORD=$(cat /run/oos-ssh/password); echo RAM-''HOSTKEY=$(cat /run/oos-ssh/dropbear_ed25519_host_key.pub)"
      ++ [ { expect = "^RAM-HOSTKEY=ssh-ed25519 "; } ]
      ++ state "on: developer access, keys only"
      ++ logins
      ++ ok "NO-CARD-FOLDER" "[ ! -e /oos/ssh ] && [ $(readlink /root/.ssh) = /run/oos-ssh ] && ! grep -qs 'remote.ssh *= *on' /oos/system.conf"
      # the banner (oos-info, on the panel and in the kernel log) names the access
      ++ ok "BANNER" "dmesg | grep -q 'developer access: image keys only, from the image' && ! dmesg | grep -q 'password or key'"

      # a card SSH folder of its own, and settings that say otherwise
      ++ ok "CARD-FOLDER" "mkdir -m 700 /oos/ssh && dropbearkey -t ed25519 -f /oos/ssh/dropbear_ed25519_host_key > /dev/null 2>&1 && dropbearkey -y -f /oos/ssh/dropbear_ed25519_host_key | grep '^ssh-' > /oos/ssh/dropbear_ed25519_host_key.pub && echo card-pw-sentinel > /oos/ssh/password && echo sentinel > /oos/ssh/sentinel"
      ++ host "install-other /oos/ssh/authorized_keys"
      ++ sh "${sums} > /tmp/card.sum; echo CARD-''HOSTKEY=$(cat /oos/ssh/dropbear_ed25519_host_key.pub)"
      ++ [ { expect = "^CARD-HOSTKEY=ssh-ed25519 "; } ]
      ++ conf "'remote.ssh = off' 'ssh.password = on' 'net.allow = 192.0.2.0/24'"
      ++ state "on: developer access, keys only"
      # and SSH started again with them, as a start with these settings starts it
      ++ ok "RESTARTED" "oos-ssh restart 2>> /tmp/oos-ssh.log"
      ++ state "on: developer access, keys only"
      # the settings' list in force for every other port, SSH from the image's list alone
      ++ ok "FW-SPLIT" "nft list chain inet oos_fw input > /tmp/fw.txt; grep -Eq 'tcp dport 22 ip saddr \\{? ?10\\.0\\.2\\.2 ?\\}? accept' /tmp/fw.txt && grep -q 'tcp dport 22 drop' /tmp/fw.txt && grep -Eq '^[[:space:]]*ip saddr \\{? ?192\\.0\\.2\\.0/24 ?\\}? accept' /tmp/fw.txt"
      ++ logins
      ++ host "host-key"
      ++ host "blocked"
      # a key written into the folder in RAM (and so ~/.ssh) does not log in
      ++ host "install-other /run/oos-ssh/authorized_keys"
      ++ host "other-key"
      # what the SSH switch runs without developer access
      ++ ok "STOP" "oos-ssh stop 2>> /tmp/oos-ssh.log; netstat -ltn | grep -q ':22 '"
      ++ state "on: developer access, keys only"
      ++ host "key-login"
      ++ ok "CARD-UNTOUCHED" "${sums} | cmp - /tmp/card.sum && [ $(ls /oos/ssh | wc -l) = 5 ]"

      # the image's list without the computer, the settings' list with it
      ++ sh "echo 'net.allow = 192.0.2.7' > /etc/oos-ssh/dev-access"
      ++ conf "'net.allow = 10.0.2.2'"
      ++ host "open"
      ++ host "ssh-unreachable"
      # a list of which nothing is usable: no SSH, the other services as the settings say (oos-ssh started again, as a
      # start of an image with that list starts it)
      ++ sh "echo 'net.allow = onlink6' > /etc/oos-ssh/dev-access"
      ++ conf "'net.allow = 10.0.2.2'"
      ++ ok "RESTARTED" "oos-ssh restart 2>> /tmp/oos-ssh.log"
      ++ state "off: developer access, net.allow names nothing usable"
      ++ host "open"
      ++ host "ssh-unreachable"
      ++ [ { reject = "Kernel panic"; } ]
      ++ sh "sync; poweroff";
    }
  );
in
hostPkgs.runCommand "test-vm-x86-dev-access"
  {
    nativeBuildInputs = [ hostPkgs.python3 ];
    requiredSystemFeatures = [ "kvm" ];
  }
  ''
    set -euo pipefail
    export HOME=$TMPDIR

    echo "== the images' files"
    want=${hostPkgs.writeText "dev-access.want" "net.allow = 10.0.2.2\n"}
    ${lib.concatStrings (
      lib.mapAttrsToList (name: tree: ''
        cmp $want ${tree}/etc/oos-ssh/dev-access
        cut -d' ' -f1-2 ${testKey}/id.pub | cmp - <(cut -d' ' -f1-2 ${tree}/etc/oos-ssh/authorized_keys)
        echo "${name}: dev-access and the test key"
      '') variantTrees
    )}
    ${lib.concatStrings (
      lib.mapAttrsToList (name: tree: ''
        for f in etc/oos-ssh/dev-access etc/oos-ssh/authorized_keys; do
          [ ! -e ${tree}/$f ] || { echo "the default ${name} has $f"; exit 1; }
        done
        echo "${name} (default): neither"
      '') defaultTrees
    )}
    ${lib.boolToString variantWarns} || { echo "the variant's evaluation does not warn"; exit 1; }
    ! ${lib.boolToString defaultWarns} || { echo "the default's evaluation warns of developer access"; exit 1; }
    ${lib.boolToString zeroWarns} || { echo "the warning does not name any IPv4 and IPv6 source for /0"; exit 1; }
    ${lib.concatStrings (
      lib.mapAttrsToList (k: r: ''
        ${lib.boolToString r} || { echo "developer access ${k} evaluated"; exit 1; }
        echo "${k}: refused"
      '') refused
    )}

    grep -q 'oos.devAccess.allow: .*left out: 192.0.2.0/' ${badAllow}/testBuildFailure.log
    echo "a prefix the firewall would leave out: the build fails"

    echo "== in QEMU"
    mkdir -p $out work
    python3 ${./qemu-driver.py} ${script} $out/console.log | tee $out/driver.log
    grep -q 'all steps passed (QEMU ended, status 0)' $out/driver.log
  ''
