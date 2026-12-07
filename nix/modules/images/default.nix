# What a configuration delivers: the signed update package, and per boot backend the side-install bundle or the
# full card image.
{
  imports = [
    ./update.nix
    ./side-install.nix
    ./sd-card.nix
  ];
}
