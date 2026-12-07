# OpenSSH's sftp-server alone (Dropbear's SFTP subsystem), without OpenSSL, as OOS builds it
# (rootfs/build-sftp-server.sh), from nixpkgs' OpenSSH source.
{
  lib,
  stdenv,
  openssh,
}:
stdenv.mkDerivation {
  pname = "sftp-server";
  inherit (openssh) version src;

  configureFlags = [
    "--without-openssl"
    "--without-zlib"
    "--disable-lastlog"
    "--disable-utmp"
    "--disable-utmpx"
    "--disable-wtmp"
    "--disable-wtmpx"
    "--without-pam"
    "--without-selinux"
    "--without-kerberos5"
    "--without-libedit"
    "--without-security-key-builtin"
  ];

  buildFlags = [ "sftp-server" ];
  enableParallelBuilding = true;
  # the symbol tables too, as OOS strips its programs (nixpkgs strips debug sections only)
  stripAllList = [ "bin" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 sftp-server $out/bin/sftp-server
    install -Dm644 LICENCE $out/share/licenses/openssh-sftp-server/LICENCE
    runHook postInstall
  '';

  meta = {
    description = "OpenSSH sftp-server";
    homepage = "https://www.openssh.com/";
    # as OpenSSH's LICENCE (installed whole) lists them: mostly BSD-2-Clause, parts BSD-3-Clause, ISC and public domain
    license = with lib.licenses; [
      bsd2
      bsd3
      isc
      publicDomain
    ];
  };
}
