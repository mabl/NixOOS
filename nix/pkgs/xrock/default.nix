# xrock: xboot's tool for Rockchip's mask ROM over USB (the 0x471/0x472 uploads of nix run .#ram-boot). Not in
# nixpkgs. A plain Makefile on libusb; only the program is installed, nothing else of the tree.
# One patch of ours, written for upstream (docs/patches.md): a failed or short upload is reported and fails the
# command (xrock returned nothing and exited 0 whatever libusb said). Drop when upstream takes an equivalent.
{
  lib,
  stdenv,
  fetchFromGitHub,
  pkg-config,
  libusb1,
}:
stdenv.mkDerivation {
  pname = "xrock";
  version = "0-unstable-2026-08-11";
  src = fetchFromGitHub {
    owner = "xboot";
    repo = "xrock";
    rev = "50effcef229a7e8ff85fde916e635cdd58fe8c09";
    hash = "sha256-doPAs4NIp5JFsFaP5vyqy/Or+cyD8pj3pXmzRYgsARA=";
  };
  patches = [ ./0001-maskrom-a-failed-or-short-upload-is-reported-and-fai.patch ];
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ libusb1 ];
  makeFlags = [ "CROSS=${stdenv.cc.targetPrefix}" ];
  installPhase = ''
    runHook preInstall
    install -Dm755 xrock $out/bin/xrock
    install -Dm644 LICENSE $out/share/licenses/xrock/LICENSE
    runHook postInstall
  '';
  meta = {
    description = "Tool for Rockchip SoCs in mask ROM or loader mode over USB";
    homepage = "https://github.com/xboot/xrock";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "xrock";
  };
}
