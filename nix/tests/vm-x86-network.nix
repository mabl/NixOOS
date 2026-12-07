# SSH and the firewall of the whole OOS system in QEMU with KVM, seen from the computer (in place of OOS's
# tools/ssh-sim.sh and the part of tools/fw-sim.sh a network can show). The `vm-x86` app, headless, on a fresh card;
# the computer's side is the sandbox, through QEMU's user networking (the guest sees it as 10.0.2.2) and the app's
# port forwards (web 18080, SCPI 15555, SSH 10022). The settings are changed in /oos/system.conf, then the commands
# oos-ui runs for Remote services (`oos-firewall reload`, `oos-ssh start|restart`) are run on the console.
#
#   no net.allow: the firewall admits this network only (link-local and the prefixes on the link: the DHCP lease's
#     10.0.2.0/24 in the set onlink4, which the watcher fills), so the web remote and SCPI answer the computer, an
#     address outside is not in the set; SSH off by default (no listener); switched on, no listener without net.allow,
#     nor with net.allow while the firewall is not loaded (oos-ssh's guards)
#   net.allow without the computer: web and SCPI dropped, still answered on the guest's loopback; SSH switched on
#     listens but its banner does not reach the computer (the probe sees it once the computer is allowed)
#   net.allow with the computer: web, SCPI and SSH answer. Password login with the password the guest made (read from
#     the console), a wrong one refused, the host key the client saw is the one in /oos/ssh; the SSH folder's modes;
#     ssh-copy-id of a key made in this sandbox (never in the store), key login runs a command, sftp put and get,
#     scp (SFTP) and legacy scp -O of a 300 kB file, compared
#   ssh.password = off: keys only, the password refused, the key taken; with no trusted key left the password stays
#     on (the lock-out guard); remote.ssh = off: no listener; the password is nowhere in oos-ssh's log
#   a list of which nothing parses: inbound closed (log), the computer dropped; no list: this network only again, the
#     computer answered
{
  hostPkgs,
  vm,
}:
let
  sh = cmd: [
    { send = "${cmd}\n"; }
  ];
  host = cmd: [ { host = "${helper} ${cmd}"; } ];
  # the settings file, and the commands oos-ui runs for each change (ui/src/remote.rs)
  conf = lines: sh "printf '%s\\n' ${lines} > /oos/system.conf";
  state = s: [
    { send = "echo SSH-''STATE=$(cat /tmp/oos-ssh.state)\n"; }
    { expect = "^SSH-STATE=${s}$"; }
  ];

  # the computer's side: curl, Python (SCPI), OpenSSH's client, sshpass; ./work is the sandbox's folder for the key
  helper = hostPkgs.writeShellScript "vm-x86-network-host" ''
    set -euo pipefail
    export PATH=${
      hostPkgs.lib.makeBinPath [
        hostPkgs.coreutils
        hostPkgs.diffutils
        hostPkgs.gnused
        hostPkgs.gnugrep
        hostPkgs.curl
        hostPkgs.python3
        hostPkgs.openssh
        hostPkgs.sshpass
      ]
    }
    w=$PWD/work
    opts=(-F /dev/null -p 10022 -o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=$w/known_hosts" -o ConnectTimeout=10)
    password() { sed -n 's/^SSH-PASSWORD=//p' "$CONSOLE_LOG" | tail -n 1; }
    pw() { timeout 30 sshpass -p "$1" ssh "''${opts[@]}" -o PubkeyAuthentication=no -o PreferredAuthentications=password root@127.0.0.1 "''${@:2}"; }
    key() { timeout 30 ssh "''${opts[@]}" -o BatchMode=yes -o PasswordAuthentication=no -o PreferredAuthentications=publickey -i "$w/id" root@127.0.0.1 "$@"; }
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
    # the first line from the forwarded SSH port within 5 s (empty when nothing answers: QEMU accepts the connection
    # on the computer's side whatever the guest does)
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
      open) web; scpi; echo "web remote and SCPI answer" ;;
      blocked)
        ! web || { echo "the web remote answers"; exit 1; }
        ! scpi 2> /dev/null || { echo "SCPI answers"; exit 1; }
        echo "web remote and SCPI do not answer" ;;
      ssh-unreachable)
        b=$(banner)
        case "$b" in SSH-*) echo "SSH answers: $b"; exit 1 ;; esac
        echo "no SSH banner" ;;
      password)
        # the positive control of ssh-unreachable: the same probe sees Dropbear's banner here
        b=$(banner)
        case "$b" in SSH-2.0-dropbear*) echo "banner: $b" ;; *) echo "no Dropbear banner: '$b'"; exit 1 ;; esac
        [ -n "$(password)" ] || { echo "no password on the console"; exit 1; }
        [ "$(pw "$(password)" 'echo in; id -u')" = "$(printf 'in\n0')" ]
        ! pw wrong-password true 2> /dev/null || { echo "a wrong password taken"; exit 1; }
        # the host key the client saw is the one in the guest's SSH folder (printed on the console)
        sed -n 's/^HOSTKEY=//p' "$CONSOLE_LOG" | tail -n 1 > "$w/host.pub"
        ssh-keygen -lF '[127.0.0.1]:10022' -f "$w/known_hosts" | grep -qF "$(ssh-keygen -lf "$w/host.pub" | cut -d' ' -f2)"
        echo "password login; a wrong password refused; the host key is the guest's" ;;
      copy-id)
        ssh-keygen -q -t ed25519 -N "" -C tester@vm-x86-network -f "$w/id"
        ! key true 2> /dev/null || { echo "key login before the key was trusted"; exit 1; }
        SSHPASS=$(password) timeout 60 sshpass -e ssh-copy-id "''${opts[@]:2}" -i "$w/id.pub" root@127.0.0.1
        [ "$(key 'echo key; id -u')" = "$(printf 'key\n0')" ]
        head -c 300000 /dev/urandom > "$w/big"
        printf 'put %s /tmp/big\nget /tmp/big %s\n' "$w/big" "$w/big.sftp" > "$w/batch"
        timeout 60 sftp -P 10022 -F /dev/null -o "UserKnownHostsFile=$w/known_hosts" -o BatchMode=yes -i "$w/id" -b "$w/batch" root@127.0.0.1
        cmp "$w/big" "$w/big.sftp"
        timeout 60 scp -P 10022 -F /dev/null -o "UserKnownHostsFile=$w/known_hosts" -o BatchMode=yes -i "$w/id" root@127.0.0.1:/tmp/big "$w/big.scp"
        cmp "$w/big" "$w/big.scp"
        # legacy scp (-O): the image's own scp (Dropbear's) on the scope's side, both ways
        echo payload > "$w/f"
        timeout 60 scp -O -P 10022 -F /dev/null -o "UserKnownHostsFile=$w/known_hosts" -o BatchMode=yes -i "$w/id" "$w/f" root@127.0.0.1:/tmp/f
        [ "$(key 'cat /tmp/f')" = payload ]
        timeout 60 scp -O -P 10022 -F /dev/null -o "UserKnownHostsFile=$w/known_hosts" -o BatchMode=yes -i "$w/id" root@127.0.0.1:/tmp/big "$w/big.scp-O"
        cmp "$w/big" "$w/big.scp-O"
        [ "$(key 'sha256sum /tmp/big' | cut -d' ' -f1)" = "$(sha256sum < "$w/big" | cut -d' ' -f1)" ]
        echo "ssh-copy-id, key login, sftp put and get, scp (SFTP) and scp -O: the same files" ;;
      keys-only)
        ! pw "$(password)" true 2> /dev/null || { echo "the password taken with ssh.password = off"; exit 1; }
        key true
        echo "keys only: the password refused, the key taken" ;;
      password-kept)
        pw "$(password)" true
        echo "no trusted key: password login still taken" ;;
      *) echo "unknown step $1"; exit 2 ;;
    esac
  '';

  script = hostPkgs.writeText "vm-x86-network.json" (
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
      ++ sh "echo; i=0; until grep -q 'web remote on port 8080' /tmp/oos-ui.log 2>/dev/null; do i=$((i+1)); [ $i -lt 600 ] || break; sleep 0.1; done; grep -q 'web remote on port' /tmp/oos-ui.log && echo UI-''LISTENING || tail -20 /tmp/oos-ui.log"
      ++ [ { expect = "^UI-LISTENING"; } ]
      # the image's defaults: no net.allow, the firewall admits this network only (the watcher adds the lease's prefix
      # within its period of 10 s), SSH off
      ++ sh "i=0; until nft get element inet oos_fw onlink4 '{ 10.0.2.2 }' >/dev/null 2>&1 || [ $i -ge 30 ]; do sleep 1; i=$((i+1)); done; nft list chain inet oos_fw input | grep -q 'policy drop' && nft get element inet oos_fw onlink4 '{ 10.0.2.2 }' >/dev/null && ! nft get element inet oos_fw onlink4 '{ 192.0.2.1 }' >/dev/null 2>&1 && echo THIS-''NETWORK-ONLY"
      ++ [ { expect = "^THIS-NETWORK-ONLY"; } ]
      ++ host "open"
      ++ state "off"
      ++ host "ssh-unreachable"
      # oos-ssh's guards (ssh-sim): switched on, it does not listen without net.allow, nor with net.allow while the
      # firewall is not loaded (the table of the start without a list removed for it)
      ++ conf "'remote.ssh = on'"
      ++ sh "oos-ssh start 2>> /tmp/oos-ssh.log; netstat -ltn | grep -q ':22 ' || echo SSH-''NOT-LISTENING"
      ++ [ { expect = "^SSH-NOT-LISTENING"; } ]
      ++ state "off: needs net.allow"
      ++ conf "'remote.ssh = on' 'net.allow = 192.0.2.0/24'"
      ++ sh "nft delete table inet oos_fw; oos-ssh start 2>> /tmp/oos-ssh.log; netstat -ltn | grep -q ':22 ' || echo SSH-''NOT-LISTENING"
      ++ [ { expect = "^SSH-NOT-LISTENING"; } ]
      ++ state "off: firewall not loaded"
      ++ host "ssh-unreachable"

      # net.allow without the computer, the firewall loaded
      ++ sh "oos-firewall reload; echo FW-''RC=$?"
      ++ [ { expect = "^FW-RC=0"; } ]
      ++ host "blocked"
      ++ sh "wget -q -O /dev/null http://127.0.0.1:8080/ && echo '*IDN?' | nc -w 3 127.0.0.1 5555 | grep -q '^OOS,' && echo LOOPBACK-''ANSWERS"
      ++ [ { expect = "^LOOPBACK-ANSWERS"; } ]
      # SSH needs net.allow and the firewall, and has both now: it listens, the firewall drops the computer
      ++ sh "oos-ssh start 2>> /tmp/oos-ssh.log; netstat -ltn | grep -q ':22 ' && echo SSH-''LISTENS"
      ++ [ { expect = "^SSH-LISTENS"; } ]
      ++ state "on: password and keys"
      ++ host "ssh-unreachable"

      # net.allow with the computer: everything answers; the password and the host key from the console
      ++ conf "'remote.ssh = on' 'net.allow = 10.0.2.2'"
      ++ sh "oos-firewall reload && oos-ssh restart 2>> /tmp/oos-ssh.log; echo FW-''RC=$?"
      ++ [ { expect = "^FW-RC=0"; } ]
      ++ state "on: password and keys"
      ++ host "open"
      ++ sh "echo SSH-''PASSWORD=$(cat /oos/ssh/password); echo HOST''KEY=$(cat /oos/ssh/dropbear_ed25519_host_key.pub)"
      ++ [ { expect = "^HOSTKEY=ssh-ed25519 "; } ]
      # the SSH folder as ssh-sim checks it: the password's form, the modes, /root/.ssh; and / as Dropbear wants it
      # for a key (not writable by others: the initramfs's own entry for /)
      ++ sh "[ $(stat -c %a /) = 755 ] && grep -Eqx '[a-hj-km-np-z2-9]{4}(-[a-hj-km-np-z2-9]{4}){3}' /oos/ssh/password && [ $(stat -c %a /oos/ssh) = 700 ] && for f in password dropbear_ed25519_host_key dropbear_ecdsa_host_key authorized_keys; do [ $(stat -c %a /oos/ssh/$f) = 600 ] || exit 1; done && [ $(readlink /root/.ssh) = /oos/ssh ] && echo SSH-''FOLDER-OK"
      ++ [ { expect = "^SSH-FOLDER-OK"; } ]
      ++ host "password"
      ++ host "copy-id"
      ++ sh "grep -c 'tester@vm-x86-network' /oos/ssh/authorized_keys | sed 's/^/TRUSTED-''KEYS=/'"
      ++ [ { expect = "^TRUSTED-KEYS=1$"; } ]

      # keys only, then off
      ++ conf "'remote.ssh = on' 'net.allow = 10.0.2.2' 'ssh.password = off'"
      ++ sh "oos-ssh restart 2>> /tmp/oos-ssh.log"
      ++ state "on: keys only"
      ++ host "keys-only"
      # no trusted key left (a comment, a stray line): the password stays on, root is not locked out
      ++ sh "cp /oos/ssh/authorized_keys /tmp/ak; printf '# ssh-ed25519 AAAAC3 commented out\\n\\nnot a key\\n' > /oos/ssh/authorized_keys; oos-ssh restart 2>> /tmp/oos-ssh.log"
      ++ state "on: password kept, no key"
      ++ host "password-kept"
      ++ sh "cp /tmp/ak /oos/ssh/authorized_keys; oos-ssh restart 2>> /tmp/oos-ssh.log"
      ++ state "on: keys only"
      ++ conf "'remote.ssh = off' 'net.allow = 10.0.2.2'"
      ++ sh "oos-ssh restart 2>> /tmp/oos-ssh.log; netstat -ltn | grep -q ':22 ' || echo SSH-''NOT-LISTENING"
      ++ [ { expect = "^SSH-NOT-LISTENING"; } ]
      ++ state "off"
      ++ host "ssh-unreachable"
      ++ sh "grep -qF $(cat /oos/ssh/password) /tmp/oos-ssh.log || echo PASSWORD-''NOT-IN-LOG"
      ++ [ { expect = "^PASSWORD-NOT-IN-LOG"; } ]

      # a list of which nothing parses closes the scope rather than opening it
      ++ conf "'net.allow = 192.0.2.0/ 2001:db8:::1'"
      ++ sh "oos-firewall reload 2>&1 | tail -n 2"
      ++ [ { expect = "net.allow names nothing usable: inbound closed except loopback"; } ]
      ++ host "blocked"
      # no list: this network only, as a start without one, the lease's prefix in the set at once (the log through a
      # file: the watcher reload starts keeps its standard error, a pipe would stay open)
      ++ conf "'ntp = on'"
      ++ sh "oos-firewall reload 2> /tmp/fw-reload.log; tail -n 1 /tmp/fw-reload.log"
      ++ [
        {
          expect = "inbound only from this network: .*the IPv4 prefixes on the link \\(10\\.0\\.2\\.0/24\\)";
        }
      ]
      ++ host "open"
      ++ [ { reject = "Kernel panic"; } ]
      ++ sh "sync; poweroff";
    }
  );
in
hostPkgs.runCommand "test-vm-x86-network"
  {
    nativeBuildInputs = [ hostPkgs.python3 ];
    requiredSystemFeatures = [ "kvm" ];
  }
  ''
    set -euo pipefail
    export HOME=$TMPDIR
    # ssh-copy-id works in ~/.ssh
    mkdir -p $out work "$HOME/.ssh"
    python3 ${./qemu-driver.py} ${script} $out/console.log | tee $out/driver.log
    grep -q 'all steps passed (QEMU ended, status 0)' $out/driver.log
  ''
