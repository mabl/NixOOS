# The signed update package (.oosupd) of the boot image: OOS's own format, packed and signed by the build host's
# oos-update. A running OOS installs it through its web page or `oos-update install`; the package's signed target names
# its board family and boot backend (`mho900-recovery` for the stock loader, `mho900-uboot` for the full card), so it
# installs neither on another family nor on a card started the other way.
#
# The keys a build trusts are compiled into OOS (keys/update.pub, read by oos_hal::update): `trustedKeys` replaces that
# file in the source every OOS program of the configuration is built from, so oos-update on the scope and in the GEL,
# oos-ui's web upload and the build host's oos-update all take the same keys. `signUpdate` signs the configuration's
# image with a private key that stays outside the store (`nix run .#sign-update`).
{
  lib,
  config,
  hostPkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.oos.update;
  build = config.system.build;
  inherit (config.oos.boot) backend;
  name = "${config.oos.name}.oosupd";
  image = "${build.bootImage}/${config.oos.name}.img";
  stock = backend == "stock-recovery";
in
{
  options.oos.update = {
    signingKey = mkOption {
      type = types.path;
      default = config.oos.source.src + "/keys/community-signing.key";
      defaultText = lib.literalMD "OOS's public community key (`keys/community-signing.key`), trusted by every OOS build";
      description = ''
        Key the update package is signed with. It ends up in the Nix store, so only use a public key here; sign
        with a private key outside the store with `nix run .#sign-update`.
      '';
    };

    trustedKeys = mkOption {
      type = types.nullOr (types.nonEmptyListOf (types.strMatching "[0-9a-fA-F]{64}([[:space:]]+#.*)?"));
      default = null;
      example = [
        "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  # id 0123456789abcdef, my key"
      ];
      description = ''
        Ed25519 public keys the build's OOS accepts update packages from, one line of OOS's key file
        (`keys/update.pub`) each: 64 hex digits, optionally followed by `# comment`, as `oos-update keygen` prints it.
        They replace OOS's keys; null keeps OOS's `keys/update.pub` (its maintainer key and the public community
        key). Every OOS program of the configuration is built with them: oos-update on the scope and in the GEL,
        oos-ui's web upload and the build host's oos-update. The package built in the store (`updatePackage`) is
        signed with `signingKey`; with keys of your own, sign with `nix run .#sign-update`.
      '';
    };

    keyFile = mkOption {
      type = types.nullOr types.package;
      readOnly = true;
      internal = true;
      default =
        if cfg.trustedKeys == null then
          null
        else
          hostPkgs.writeText "update.pub" ''
            # Ed25519 public keys this build trusts for update packages (oos.update.trustedKeys), in place of OOS's own.
            ${lib.concatLines cfg.trustedKeys}'';
      description = "OOS's keys/update.pub as `trustedKeys` makes it; null: OOS's own.";
    };
  };

  config.system.build = {
    updatePackage = hostPkgs.runCommand name { } ''
      mkdir -p $out
      ${build.oos.update-tool}/bin/oos-update pack \
        --image ${image} \
        --build ${lib.escapeShellArg config.oos.buildId} \
        --backend ${backend} \
        --key ${cfg.signingKey} \
        --out $out/${name}
    '';

    # `sign-update [--gel] KEY OUT`: the update package of this configuration's image signed with KEY (a file that
    # `oos-update keygen` wrote), or with --gel the stock updater's install file holding it; refused when the
    # configuration does not trust KEY, as every unit running it would refuse the package
    signUpdate = hostPkgs.writeShellApplication {
      name = "sign-update-${config.oos.name}";
      runtimeInputs = [
        build.oos.update-tool
        hostPkgs.coreutils
      ]
      ++ lib.optional stock build.oos.tools;
      text = ''
        usage() {
          echo "usage: sign-update [--gel] KEY OUT" >&2
          echo "Signs the image of ${config.oos.name} (boot backend ${backend}) with KEY, a private key outside the" >&2
          echo "Nix store (oos-update keygen), into the update package OUT (.oosupd); with --gel into the stock" >&2
          echo "updater's install file OUT (a folder takes the standard name ${config.oos.board.gelStem}_Install.GEL)." >&2
          exit 2
        }
        gel=
        [ "''${1:-}" = --gel ] && { gel=1; shift; }
        [ $# = 2 ] || usage
        key="$1" out="$2"
        ${
          if stock then
            ""
          else
            ''[ -z "$gel" ] || { echo "sign-update: a GEL installs from the stock system: not for boot backend ${backend}" >&2; exit 1; }''
        }
        target="$out"
        [ -z "$gel" ] || [ ! -d "$out" ] || target="$out/${config.oos.board.gelStem}_Install.GEL"
        [ ! -d "$target" ] || { echo "sign-update: $target is a folder" >&2; exit 1; }
        if [ -e "$target" ] && [ "$target" -ef "$key" ]; then
          echo "sign-update: $target is the key itself: nothing written" >&2
          exit 1
        fi
        # everything is made beside OUT and put in its place only once checked: a refusal leaves OUT as it was
        stage=$(mktemp -d "$(dirname "$target")/.sign-update.XXXXXX")
        trap 'rm -rf "$stage"' EXIT
        pkg="$stage/${name}"
        oos-update pack --image ${image} --build ${lib.escapeShellArg config.oos.buildId} --backend ${backend} \
          --key "$key" --out "$pkg"
        if ! oos-update verify "$pkg" --backend ${backend}; then
          echo "sign-update: ${config.oos.name} does not trust this key (oos.update.trustedKeys): nothing written" >&2
          exit 1
        fi
        result="$pkg"
        ${lib.optionalString stock ''
          if [ -n "$gel" ]; then
            oos-build-gel --package "$pkg" --tool ${build.oos.fpgad}/bin/oos-update --out "$stage/gel"
            result="$stage/gel"
          fi
        ''}
        mv -f "$result" "$target"
        echo "sign-update: $target"
      '';
    };
  };
}
