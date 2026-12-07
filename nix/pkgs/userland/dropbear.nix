# Dropbear as OOS's image has it: one multi-call binary (dropbear, dropbearkey, scp), SFTP through /bin/sftp-server,
# no agent or X11 forwarding, no login records.
{
  lib,
  stdenv,
  dropbear,
}:
stdenv.mkDerivation {
  pname = "dropbear-oos";
  inherit (dropbear) version src;

  postPatch = ''
    cat > localoptions.h <<EOF
    #define DROPBEAR_SFTPSERVER 1
    #define SFTPSERVER_PATH "/bin/sftp-server"
    #define DROPBEAR_SVR_AGENTFWD 0
    #define DROPBEAR_X11FWD 0
    #define DO_MOTD 0
    #define DROPBEAR_PIDFILE "/run/dropbear.pid"
    #define DEFAULT_PATH "/bin:/sbin"
    #define DEFAULT_ROOT_PATH "/bin:/sbin"
    EOF
  '';

  configureFlags = [
    "--enable-static"
    "--disable-zlib"
    "--disable-lastlog"
    "--disable-utmp"
    "--disable-utmpx"
    "--disable-wtmp"
    "--disable-wtmpx"
    "--disable-pututline"
    "--disable-pututxline"
  ];

  makeFlags = [
    "MULTI=1"
    "STATIC=1"
  ];
  # one make argument with spaces: not through makeFlags, which splits at spaces
  preBuild = ''
    makeFlagsArray+=("PROGRAMS=dropbear dropbearkey scp")
  '';

  enableParallelBuilding = true;
  # the symbol tables too, as OOS strips its programs (nixpkgs strips debug sections only)
  stripAllList = [ "bin" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 dropbearmulti $out/bin/dropbearmulti
    for p in dropbear dropbearkey scp; do ln -s dropbearmulti $out/bin/$p; done
    install -Dm644 LICENSE $out/share/licenses/dropbear/LICENSE
    # LICENSE refers to these for the bundled LibTomCrypt and LibTomMath
    install -Dm644 libtomcrypt/LICENSE $out/share/licenses/dropbear/libtomcrypt-LICENSE
    install -Dm644 libtommath/LICENSE $out/share/licenses/dropbear/libtommath-LICENSE
    runHook postInstall
  '';

  meta = {
    description = "Dropbear SSH server, configured as OOS's image";
    # as LICENSE lists them: Dropbear's own code (MIT) first, then the parts taken from elsewhere: OpenSSH's
    # loginrec, atomicio and strlcat (BSD-2-Clause), LibTomCrypt (public domain or WTFPL), LibTomMath (Unlicense),
    # TweetNaCl's curve25519 (public domain); PuTTY's import code is MIT as well
    license = with lib.licenses; [
      mit
      bsd2
      wtfpl
      unlicense
      publicDomain
    ];
  };
}
