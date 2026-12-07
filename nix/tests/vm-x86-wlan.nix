# WLAN in the whole OOS system in QEMU with KVM (in place of OOS's tools/wlan-sim.sh): the `vm-x86` run script,
# headless, on a fresh card of qemu-x86's test variant (./vm-x86-wlan-guest.nix: hostapd, iw, oos-ui's unit tests; the
# kernel is qemu-x86's, with mac80211_hwsim as a module). The image's own oos-wlan (started by rcS), wpa_supplicant,
# wpa_cli, busybox udhcpc with OOS's udhcpc.script and the kernel's cfg80211 and mac80211 are the scope's side.
#
#   the radios come up (vm-x86-wlan-ap.sh: wlan-sim's access points, each in a network namespace and a subnet of its
#     own); cfg80211 loads /lib/firmware/regulatory.db with its signature (no regdb error in the kernel log) and takes
#     a country from it (`iw reg set DE` gives DE's rules, which only the database has)
#   oos-wlan finds wlan0 and starts wpa_supplicant with its copy in RAM, /run/oos-wlan/wpa_supplicant.conf (OOS keeps
#     the saved networks in /oos/wlan and copies them there once a boot)
#   oos-ui's test `live_radio` (ui/src/ui/wlan.rs, oos-ui's own join code), as wlan-sim runs it: the scan with the
#     security of each network and no hidden name; a wrong password refused and not saved; WPA2 with `"`, `#`, a space
#     and `\` in the password, an address by DHCP, the key saved and not the password; a second network and back without
#     a password; the hidden network by name; forgetting the current one falls back to a saved one; wpa_supplicant
#     killed, oos-wlan starts it again and it joins by itself
#   traffic over the simulated air: the default route of the lease on wlan0 (metric 20, udhcpc.script), the access
#     point of the network joined last answers ping at that router
#   the stick pulled (the module removed): oos-wlan says so and stops wpa_supplicant
{
  hostPkgs,
  vm,
}:
let
  sh = cmd: [
    { send = "${cmd}\n"; }
  ];

  script = hostPkgs.writeText "vm-x86-wlan.json" (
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
      # rcS is through (oos-wlan waits for the end of the start-up) when oos-ui listens
      ++ sh "echo; i=0; until grep -q 'web remote on port 8080' /tmp/oos-ui.log 2>/dev/null; do i=$((i+1)); [ $i -lt 600 ] || break; sleep 0.1; done; grep -q 'web remote on port' /tmp/oos-ui.log && echo UI-''LISTENING || tail -20 /tmp/oos-ui.log"
      ++ [ { expect = "^UI-LISTENING"; } ]
      ++ sh "ps | grep -q '[o]os-wlan' && [ ! -e /sys/class/net/wlan0 ] && echo OOS-''WLAN-RUNS"
      ++ [ { expect = "^OOS-WLAN-RUNS"; } ]

      # the kernel's module requests reach busybox's modprobe (G-MOD-2)
      ++ sh "echo MODPROBE-''PATH=$(cat /proc/sys/kernel/modprobe); [ -x $(cat /proc/sys/kernel/modprobe) ] && echo MODPROBE-''THERE"
      ++ [
        { expect = "^MODPROBE-PATH=/bin/modprobe"; }
        { expect = "^MODPROBE-THERE"; }
      ]
      ++ sh "vm-x86-wlan-ap && echo AP-''UP"
      ++ [
        { expect = "^vm-x86-wlan-ap: OOS-Test on wlan1"; }
        { expect = "^AP-UP"; }
      ]
      # the regulatory database: loaded, its signature taken (else cfg80211 knows only the world domain and asks CRDA,
      # which the image does not have)
      ++ sh "iw reg set DE; i=0; until iw reg get | grep -q '^country DE' || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done; iw reg get | grep '^country' | sed 's/^/REG-''/'; dmesg | grep -i -E 'regulatory|regdb|x\\.509' | sed 's/^/KERNEL: /'"
      ++ [
        { expect = "^REG-country DE: DFS-ETSI"; }
        { reject = "failed to load regulatory\\.db"; }
        { reject = "regulatory\\.db is malformed or signature is missing/invalid"; }
      ]
      ++ sh "i=0; until grep -q 'wpa_supplicant runs' /tmp/oos-wlan.log || [ $i -ge 20 ]; do sleep 0.5; i=$((i+1)); done; sed 's/^/OOS-''WLAN-LOG: /' /tmp/oos-wlan.log"
      ++ [
        {
          expect = "^OOS-WLAN-LOG: oos-wlan: wpa_supplicant runs \\(/run/oos-wlan/wpa_supplicant\\.conf\\)";
        }
      ]

      # oos-ui's join code against the access points, as wlan-sim runs it
      ++ sh "cd /tmp; timeout 240 oos-ui-test --ignored --exact --nocapture --test-threads=1 ui::wlan::tests::live_radio 2>&1; echo LIVE-''RC=$?; cd /"
      ++ [
        { expect = "^ok: address over DHCP"; }
        { expect = "^LIVE RADIO TEST PASSED"; }
        { expect = "test result: ok\\. 1 passed"; }
        { expect = "^LIVE-RC=0"; }
      ]

      # traffic: the access point of the network joined last (OOS-Test or OOS-Open, either is a valid end of
      # live_radio; each in a namespace and a subnet of its own) answers over wlan0 at the router of the lease
      ++ sh "wpa_cli -p /run/wpa_supplicant -i wlan0 status | grep '^ssid=' | sed 's/^/JOINED-''/'; ip route | grep 'dev wlan0' | sed 's/^/ROUTE-''/'; gw=$(ip route | sed -n 's/^default via \\([0-9.]*\\) dev wlan0 .*/\\1/p'); ping -c 3 -W 3 -I wlan0 $gw && echo PING-''OK $gw"
      ++ [
        { expect = "^JOINED-ssid=OOS-(Test|Open)$"; }
        { expect = "^ROUTE-default via 192\\.168\\.50\\.(1|65) dev wlan0 +metric 20"; }
        { expect = "^PING-OK 192\\.168\\.50\\.(1|65)$"; }
      ]

      # the stick pulled
      ++ sh "rmmod mac80211_hwsim; i=0; until grep -q 'stick gone' /tmp/oos-wlan.log || [ $i -ge 20 ]; do sleep 0.5; i=$((i+1)); done; sed 's/^/OOS-''WLAN-LOG: /' /tmp/oos-wlan.log; pidof wpa_supplicant || echo WPA-''STOPPED"
      ++ [
        { expect = "^OOS-WLAN-LOG: oos-wlan: joined OOS-Test"; }
        { expect = "^OOS-WLAN-LOG: oos-wlan: stick gone"; }
        { expect = "^WPA-STOPPED"; }
      ]
      ++ sh "dmesg | grep -E 'WARNING:|BUG:|Oops' | sed 's/^/KERNEL-''PROBLEM: /'; echo DMESG-''DONE"
      ++ [
        { expect = "^DMESG-DONE"; }
        { reject = "^KERNEL-PROBLEM: "; }
        { reject = "Kernel panic"; }
      ]
      ++ sh "sync; poweroff";
    }
  );
in
hostPkgs.runCommand "test-vm-x86-wlan"
  {
    nativeBuildInputs = [ hostPkgs.python3 ];
    requiredSystemFeatures = [ "kvm" ];
  }
  ''
    set -euo pipefail
    mkdir -p $out
    python3 ${./qemu-driver.py} ${script} $out/console.log | tee $out/driver.log
    grep -q 'all steps passed (QEMU ended, status 0)' $out/driver.log
  ''
