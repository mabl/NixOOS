# The TEST variant of qemu-x86 that checks.vm-x86-wlan starts (extendModules): the image as it is, plus what the
# access points' side of the test needs and the scope never carries: hostapd and iw (nixpkgs, static), the access
# points' set-up (vm-x86-wlan-ap.sh) and oos-ui's unit tests (system.build.oos.ui-tests) for its test `live_radio`.
# The DHCP server is the image's own busybox udhcpd.
{
  config,
  hostPkgs,
  pkgsStatic,
  ...
}:
let
  license = hostPkgs.callPackage ../pkgs/license-files.nix { };
  file = source: {
    inherit source;
    mode = "0755";
  };
in
{
  oos.rootfs.files = {
    "/bin/hostapd" = file "${pkgsStatic.hostapd}/bin/hostapd";
    "/bin/iw" = file "${pkgsStatic.iw}/bin/iw";
    "/bin/vm-x86-wlan-ap" = file ./vm-x86-wlan-ap.sh;
    "/bin/oos-ui-test" = file "${config.system.build.oos.ui-tests}/bin/oos-ui-test";
  };
  oos.rootfs.licensePackages = [
    (license {
      name = "hostapd";
      package = pkgsStatic.hostapd;
      files = [ "COPYING" ];
    })
    (license {
      name = "iw";
      package = pkgsStatic.iw;
      files = [ "COPYING" ];
    })
  ];
}
