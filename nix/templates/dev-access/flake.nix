# OOS images with developer access (oos.devAccess; rigol_mho900_build's README, "Developer access"): SSH as root with
# your key from your networks at every start, whatever the scope's settings. Your own flake, outside the build
# repository and never committed to it: the key and the networks are yours. Put your public key next to this file
# (a directory that is no git repository, or `git add` the key in yours), set `allow` and the input's path, then
#   nix build .#boot-image-card     (or boot-image-side-install, card, side-install)
# The images are development images: keep them local.
{
  inputs.mho900.url = "git+file:///path/to/rigol_mho900_build";

  outputs =
    { mho900, ... }:
    let
      system = "x86_64-linux";
      devAccess = {
        enable = true;
        authorizedKeysFile = ./id_ed25519.pub;
        allow = [ "192.0.2.0/24" ];
      };
      build =
        name:
        (mho900.legacyPackages.${system}.oosConfigurations.${name}.extendModules {
          modules = [ { oos.devAccess = devAccess; } ];
        }).config.system.build;
    in
    {
      packages.${system} = {
        boot-image-card = (build "mho98-card").bootImage;
        boot-image-side-install = (build "mho98-side-install").bootImage;
        card = (build "mho98-card").sdImage;
        side-install = (build "mho98-side-install").sideInstall;
      };
    };
}
