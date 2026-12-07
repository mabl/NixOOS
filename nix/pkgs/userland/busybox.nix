# The image's static busybox: busybox's defconfig with OOS's rootfs/busybox.config over it, as OOS builds it.
# The build fails when a line of that file did not take (an option of another version, one its dependencies
# overrule), or when the applets differ from OOS's rootfs/busybox.applets.
{
  lib,
  stdenv,
  buildPackages,
  busybox,
  oosSrc,
}:
stdenv.mkDerivation {
  pname = "busybox-oos";
  inherit (busybox) version src;

  depsBuildBuild = [ buildPackages.stdenv.cc ];
  nativeBuildInputs = [ buildPackages.perl ];

  makeFlags = [
    "CROSS_COMPILE=${stdenv.cc.targetPrefix}"
    "HOSTCC=${buildPackages.stdenv.cc.targetPrefix}cc"
    "CONFIG_STATIC=y"
  ];

  postPatch = ''
    patchShebangs scripts applets
  '';

  configurePhase = ''
    runHook preConfigure
    make $makeFlags defconfig > config.log
    grep '^CONFIG_' ${oosSrc}/rootfs/busybox.config > lines
    while IFS='=' read -r k v; do
      sed -i -e "/^$k=/d" -e "/^# $k is not set\$/d" .config
      if [ "$v" = n ]; then echo "# $k is not set"; else echo "$k=$v"; fi >> .config
    done < lines
    # static, with the build's paths out of the binary
    sed -i -e '/^CONFIG_STATIC=/d' -e '/^# CONFIG_STATIC is not set/d' .config
    echo CONFIG_STATIC=y >> .config
    # (yes ends with SIGPIPE when oldconfig is done; that is not a failure)
    { yes "" || true; } | make $makeFlags oldconfig >> config.log
    bad=$(while IFS='=' read -r k v; do
      if [ "$v" = n ]; then l="# $k is not set"; else l="$k=$v"; fi
      grep -qxF "$l" .config || echo "$k=$v"
    done < lines; true)
    if [ -n "$bad" ]; then echo "lines of rootfs/busybox.config that did not take: $bad"; exit 1; fi
    runHook postConfigure
  '';

  enableParallelBuilding = true;

  # OOS's check of the applets (rootfs/build-busybox.sh): the built ones are the plain lines of
  # rootfs/busybox.applets, all applets of the source are its lines together. The binary is for the target, so the
  # built applets are taken as applets/busybox.mkll takes them, from the configuration and applets.h the binary was
  # compiled from (busybox.mkll itself leaves out the applet `busybox`, which `busybox --list` names).
  postBuild = ''
    ${buildPackages.stdenv.cc.targetPrefix}cc -E -DMAKE_LINKS -include include/autoconf.h include/applets.h |
      awk '/^[ \t]*LINK/ { f = $3; gsub("\"", "", f); print f }' | sort > built
    grep -v -e '^#' -e '^$' -e '^-' ${oosSrc}/rootfs/busybox.applets | sort > listed
    find . -name '*.c' -exec cat {} + | grep -E '^//applet:' | grep -oE 'APPLET[A-Z_]*\( *[^ ,()]+ *,' |
      sed -E 's/^APPLET[A-Z_]*\( *//; s/ *,$//' | sort -u > known
    grep -v -e '^#' -e '^$' ${oosSrc}/rootfs/busybox.applets | sed 's/^-//' | sort > all
    if ! cmp -s built listed || ! cmp -s known all; then
      echo "rootfs/busybox.applets differs from the build (+ built, - listed):"
      comm -13 listed built | sed 's/^/+/'
      comm -23 listed built | sed 's/^/-/'
      echo "and from the applets of busybox $version (+ in the source, - listed):"
      comm -13 all known | sed 's/^/+/'
      comm -23 all known | sed 's/^/-/'
      exit 1
    fi
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 busybox $out/bin/busybox
    install -Dm644 LICENSE $out/share/licenses/busybox/LICENSE
    install -Dm644 .config $out/share/busybox/config
    runHook postInstall
  '';

  # the link map of an executable the build links under another name (nix/pkgs/userland/link-map.nix)
  passthru.linkMaps."bin/busybox" = "busybox_unstripped.map";

  meta = {
    description = "Static busybox with the OOS image's configuration";
    license = lib.licenses.gpl2Only;
  };
}
