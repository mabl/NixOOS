# Flake templates: `nix flake init -t <this flake>#NAME`.
{
  flake.templates.dev-access = {
    path = ../templates/dev-access;
    description = "A local flake of your own for OOS images with developer access (oos.devAccess): your key stays there";
  };
}
