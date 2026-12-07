# The image's userland besides OOS: static musl programs from nixpkgs sources, configured as OOS's image has them
# (rootfs/build-*.sh), with only the libraries OOS links.
{
  config,
  hostPkgs,
  pkgsStatic,
  pkgsTarget,
  ...
}:
let
  s = pkgsStatic;
  license = hostPkgs.callPackage ../../pkgs/license-files.nix { };
  # the programs with the link maps of their executables (output linkmap; system.build.inventory)
  withLinkMap = hostPkgs.callPackage ../../pkgs/userland/link-map.nix { };
  program = path: args: withLinkMap (s.callPackage path args);
  dbus = program ../../pkgs/userland/dbus.nix { };
in
{
  config.system.build.userland = {
    busybox = program ../../pkgs/userland/busybox.nix { oosSrc = config.oos.source.src; };
    dropbear = program ../../pkgs/userland/dropbear.nix { };
    sftp-server = program ../../pkgs/userland/sftp-server.nix { };
    nftables = program ../../pkgs/userland/nftables.nix { };
    kexec-tools = program ../../pkgs/userland/kexec-tools.nix { };
    wpa_supplicant = program ../../pkgs/userland/wpa_supplicant.nix { };
    inherit dbus;
    # libdbus-1 of the same slim build
    bluez = program ../../pkgs/userland/bluez.nix { inherit dbus; };
    e2fsprogs = program ../../pkgs/userland/e2fsprogs.nix { };
    inherit (s) wireless-regdb;

    # licence texts of the nixpkgs packages above, which do not install them
    licenses = {
      wireless-regdb = license {
        name = "wireless-regdb";
        package = s.wireless-regdb;
        files = [ "LICENSE" ];
      };
      # linked into the static programs: expat (dbus-daemon), GLib and the sysprof capture library GLib takes
      # (bluetoothd, btmon), libmnl and libnftnl (nft), libnl (wpa_supplicant, wpa_cli)
      expat = license {
        name = "expat";
        package = s.expat;
        files = [ "COPYING" ];
      };
      glib = license {
        name = "glib";
        package = s.glib;
        # a link to LICENSES/LGPL-2.1-or-later.txt
        files = [ "COPYING" ];
      };
      libsysprof-capture = license {
        name = "libsysprof-capture";
        package = s.libsysprof-capture;
        # sysprof's library under its own licence (the program is GPL-3.0)
        files = [ "src/libsysprof-capture/COPYING" ];
      };
      libmnl = license {
        name = "libmnl";
        package = s.libmnl;
        files = [ "COPYING" ];
      };
      libnftnl = license {
        name = "libnftnl";
        package = s.libnftnl;
        files = [ "COPYING" ];
      };
      libnl = license {
        name = "libnl";
        package = s.libnl;
        files = [ "COPYING" ];
      };
      # the GPU helper's glibc closure (besides Mesa, which installs its own)
      glibc = license {
        name = "glibc";
        package = pkgsTarget.glibc;
        # GPL-2.0, GPL-3.0 and LGPL-2.1 texts (named so since 2.44), and what is under other licences
        files = [
          "COPYINGv2"
          "COPYINGv3"
          "COPYING.LESSERv2"
          "COPYING.LIB"
          "LICENSES"
        ];
      };
      gcc = license {
        name = "gcc";
        package = pkgsTarget.stdenv.cc.cc;
        files = [
          "COPYING3"
          "COPYING3.LIB"
          "COPYING.RUNTIME"
        ];
      };
      libdrm = license {
        name = "libdrm";
        package = pkgsTarget.libdrm;
        # its licence stands in this header, after a first comment without it
        files = [ "xf86drm.h" ];
      };
      zlib = license {
        name = "zlib";
        package = pkgsTarget.zlib;
        files = [ "LICENSE" ];
      };
    };
  };
}
