#!/bin/sh
# vm-x86-wlan-ap: the access points of checks.vm-x86-wlan, run in the guest (its test variant,
# nix/tests/vm-x86-wlan-guest.nix). Those of OOS's tools/wlan-sim.sh: four simulated radios (mac80211_hwsim), wlan0 the
# scope's stick, which oos-wlan takes as it takes a USB stick's; on the others hostapd runs OOS-Test (WPA2, a password
# with `"`, `#`, a space and `\`), OOS-Open (open) and OOS-Hidden (WPA2, hidden name, no DHCP server: a network that
# does not answer must not stop oos-wlan), with busybox udhcpd for the first two. Unlike in wlan-sim each is in a
# network namespace of its own with a subnet of its own, so that nothing between the scope and an access point takes a
# shortcut (through the scope's own addresses, or out of another access point's radio): every frame crosses the
# simulated air to the network the scope joined. The subnets are quarters of 192.168.50.0/24 (oos-ui's test wants an
# address in 192.168.50.), each access point at the first address of its own (the router of its leases):
#   wlan1 OOS-Test   192.168.50.1/26    leases .10-.19
#   wlan2 OOS-Open   192.168.50.65/26   leases .74-.83
#   wlan3 OOS-Hidden 192.168.50.129/26  no DHCP
# Each namespace is held by a process whose pid is in /tmp/wlanN.ns.
set -eu

modprobe mac80211_hwsim radios=4
i=0
until [ -e /sys/class/net/wlan3 ] || [ $i -ge 50 ]; do
  sleep 0.1
  i=$((i + 1))
done

# a namespace for wlanN, held by a process; the phy goes over only once the process is in it
for n in 1 2 3; do
  unshare -n sleep 1000000 &
  ns=$!
  i=0
  while [ "$(readlink /proc/$ns/ns/net)" = "$(readlink /proc/self/ns/net)" ] && [ $i -lt 50 ]; do
    sleep 0.1
    i=$((i + 1))
  done
  echo $ns > /tmp/wlan$n.ns
  iw phy "$(cat /sys/class/net/wlan$n/phy80211/name)" set netns $ns
done
# in_ns N COMMAND...: in wlanN's namespace
in_ns() {
  ns_of=/tmp/wlan$1.ns
  shift
  nsenter -t "$(cat $ns_of)" -n "$@"
}

cat > /tmp/wlan1.conf << 'EOF'
interface=wlan1
driver=nl80211
ssid=OOS-Test
hw_mode=g
channel=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=se"cr#t p\ss
EOF
cat > /tmp/wlan2.conf << 'EOF'
interface=wlan2
driver=nl80211
ssid=OOS-Open
hw_mode=g
channel=6
EOF
cat > /tmp/wlan3.conf << 'EOF'
interface=wlan3
driver=nl80211
ssid=OOS-Hidden
hw_mode=g
channel=11
ignore_broadcast_ssid=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=hidden-pass
EOF
for n in 1 2 3; do
  in_ns $n ip link set lo up
  in_ns $n hostapd -B /tmp/wlan$n.conf > /tmp/hostapd-wlan$n.log 2>&1 || {
    cat /tmp/hostapd-wlan$n.log
    exit 1
  }
  in_ns $n ip addr add 192.168.50.$(((n - 1) * 64 + 1))/26 dev wlan$n
done
for n in 1 2; do
  b=$(((n - 1) * 64))
  printf 'interface wlan%s\nstart 192.168.50.%s\nend 192.168.50.%s\nlease_file /tmp/wlan%s.leases\npidfile /tmp/udhcpd-wlan%s.pid\nopt router 192.168.50.%s\nopt subnet 255.255.255.192\n' \
    $n $((b + 10)) $((b + 19)) $n $n $((b + 1)) > /tmp/wlan$n.dhcp
  : > /tmp/wlan$n.leases
  in_ns $n udhcpd /tmp/wlan$n.dhcp
done
echo "vm-x86-wlan-ap: OOS-Test on wlan1, OOS-Open on wlan2, OOS-Hidden on wlan3 (a namespace each)"
