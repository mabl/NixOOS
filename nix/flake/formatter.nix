# `nix fmt` and the formatting check (checks.treefmt): formatters, and linters that fail on a finding.
# Their settings are in the files at the top of the repository (.editorconfig, .ruff.toml, .rumdl.toml, .typos.toml).
{
  perSystem =
    { pkgs, lib, ... }:
    let
      shellScripts = [
        "nix/scripts/*.sh"
        "boards/**/*.sh"
      ];
    in
    {
      treefmt = {
        projectRootFile = "flake.nix";
        programs = {
          nixfmt.enable = true;
          statix.enable = true;
          deadnix.enable = true;
          shellcheck = {
            enable = true;
            includes = shellScripts;
          };
          # No style flags: shfmt then takes the style from .editorconfig's [*.sh] section. (treefmt-nix's
          # `useEditorConfig` would say so, but its assertion reads the option it defines: infinite recursion.)
          shfmt = {
            enable = true;
            includes = shellScripts;
          };
          # The lint (line length) sees the formatted code.
          ruff-format = {
            enable = true;
            priority = 1;
          };
          ruff-check = {
            enable = true;
            priority = 2;
          };
          rumdl-check.enable = true;
          prettier = {
            enable = true;
            includes = [ "*.json" ];
            settings.printWidth = 120;
          };
          typos = {
            enable = true;
            autoFix = false;
          };
        };
        settings.formatter = {
          rumdl-check.options = [ "--no-cache" ];
          # Indentation style, not its width: the formatters own the code's indentation, and docstrings, heredocs
          # and Markdown align text to what it continues.
          editorconfig-checker = {
            command = lib.getExe pkgs.editorconfig-checker;
            options = [
              "-disable-indent-size"
              "-no-color"
            ];
            includes = [ "*" ];
          };
          # Relative links and their anchors (#heading) in the docs, without network.
          # lychee loads CA certificates for its HTTP client even with --offline; in the sandbox of checks.treefmt
          # it gets them as in nixpkgs' testers.lycheeLinkCheck, from cacert.
          lychee = {
            command = pkgs.writeShellScriptBin "lychee" ''
              export SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
              exec ${lib.getExe pkgs.lychee} "$@"
            '';
            options = [
              "--offline"
              "--include-fragments"
              "--no-progress"
            ];
            includes = [ "*.md" ];
          };
        };
        settings.global.excludes = [
          "patches/**/*.patch"
          "patches/*/series"
          "flake.lock"
          "*.dts"
          "*.dtso"
        ];
      };
    };
}
