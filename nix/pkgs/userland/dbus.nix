# D-Bus as OOS's image has it (rootfs/build-bluez.sh): the system bus for bluetoothd and oos-ui, expat the only
# library; no AppArmor, SELinux, libaudit/libcap-ng, systemd, X11 autolaunch or user session. The image takes
# dbus-daemon; bluetoothd links the static libdbus-1 of the same build.
{
  lib,
  stdenv,
  dbus,
  meson,
  ninja,
  pkg-config,
  python3,
  expat,
}:
stdenv.mkDerivation {
  pname = "dbus-oos";
  # nixpkgs' patches: getgrouplist where the C library has none, and install_datadir/install_sysconfdir (below)
  inherit (dbus) version src patches;

  strictDeps = true;
  nativeBuildInputs = [
    meson
    ninja
    pkg-config
    python3
  ];
  buildInputs = [ expat ];

  postPatch = ''
    patchShebangs meson_post_install.py test/data/copy_data_for_tests.py
  '';

  mesonFlags = [
    "--sysconfdir=/etc"
    "--localstatedir=/var"
    # the files meant for /etc and /usr/share go to the package; oos-bt gives dbus-daemon OOS's own configuration
    "-Dinstall_sysconfdir=${placeholder "out"}/etc"
    "-Dinstall_datadir=${placeholder "out"}/share"
    "-Druntime_dir=/run"
    "-Dsystem_socket=/run/dbus/system_bus_socket"
    "-Ddbus_user=root"
    "-Dsystemd=disabled"
    "-Dx11_autolaunch=disabled"
    "-Dselinux=disabled"
    "-Dapparmor=disabled"
    "-Dlibaudit=disabled"
    "-Dlaunchd=disabled"
    "-Dkqueue=disabled"
    "-Dvalgrind=disabled"
    "-Depoll=enabled"
    "-Dinotify=enabled"
    "-Duser_session=false"
    "-Dmodular_tests=disabled"
    "-Ddoxygen_docs=disabled"
    "-Dxml_docs=disabled"
    "-Dducktype_docs=disabled"
    "-Dqt_help=disabled"
    "-Drelocation=disabled"
  ];

  env = {
    NIX_CFLAGS_COMPILE = "-Os -ffunction-sections -fdata-sections";
    NIX_LDFLAGS = "--gc-sections";
  };

  # the symbol tables too, as OOS strips its programs (nixpkgs strips debug sections only)
  stripAllList = [ "bin" ];

  postInstall = ''
    install -Dm644 ../COPYING $out/share/licenses/dbus/COPYING
  '';

  meta = {
    inherit (dbus.meta) homepage;
    description = "D-Bus (dbus-daemon, static libdbus-1), configured as OOS's image";
    # COPYING: AFL-2.1 or GPL-2.0-or-later, at the choice of the user
    license =
      with lib.licenses;
      OR [
        afl21
        gpl2Plus
      ];
  };
}
