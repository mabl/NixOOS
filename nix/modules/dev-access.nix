# Developer access (OOS patch 0018, OOS's docs/ssh.md): an image that lets in SSH logins as root with the given keys,
# from the given networks, at every start and whatever the scope's settings say, its host keys in RAM: for bring-up,
# when the panel shows nothing and nothing can be tapped (`nix run .#ram-boot -- --boot IMAGE`). Off by default. The
# keys and networks are the owner's (personal data): they are set in a local flake outside this repository
# (`nix flake init -t .#dev-access`, README "Developer access"), never in a configuration, default or check here.
{
  lib,
  config,
  hostPkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.oos.devAccess;
  file = source: mode: { inherit source mode; };

  # one `net.allow` line; every prefix as the image's firewall takes it (`oos-firewall --dev-prefixes` names what it
  # leaves out), so none is dropped at run time
  devAccessFile =
    hostPkgs.runCommand "dev-access"
      {
        text = "net.allow = ${lib.concatStringsSep " " cfg.allow}\n";
        passAsFile = [ "text" ];
      }
      ''
        fw() { OOS_DEV_ACCESS="$textPath" OOS_CONF_FILES=/dev/null sh ${config.oos.source.src}/rootfs/initramfs/bin/oos-firewall --dev-prefixes; }
        left=$(fw 2>&1 > /dev/null)
        [ -z "$left" ] || { echo "oos.devAccess.allow: $left" >&2; exit 1; }
        [ -n "$(fw 2> /dev/null)" ]
        cp "$textPath" $out
      '';

  # who the warning says may connect: an explicit /0 by name
  allowText = lib.concatMapStringsSep ", " (
    a:
    if lib.hasSuffix "/0" a then
      "${if lib.hasInfix ":" a then "any IPv6 source" else "any IPv4 source"} (${a})"
    else
      a
  ) cfg.allow;
in
{
  options.oos.devAccess = {
    enable = lib.mkEnableOption ''
      developer access: SSH as root at every start for the image's keys only (no password login), from `allow` only,
      whatever the scope's settings say; host keys in RAM, nothing of the card's SSH folder read or written, no
      setting written. Shown on the scope as "Developer SSH — image keys only". The image then holds the owner's
      public key: a development image, never passed on'';

    authorizedKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "ssh-ed25519 AAAA... me@host" ];
      description = ''
        Public keys that may log in (bare Ed25519, checked by OOS's `ssh-keys.py`), added to the image's trusted keys
        (`oos.features.ssh.authorizedKeys`, /etc/oos-ssh/authorized_keys).
      '';
    };

    authorizedKeysFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      example = lib.literalExpression "./id_ed25519.pub";
      description = "A file of such keys, one per line, read at build time; with `authorizedKeys` or in its place.";
    };

    allow = mkOption {
      type = types.nonEmptyListOf (types.strMatching "[^[:space:],#]+");
      example = [ "192.0.2.0/24" ];
      description = ''
        Who may connect over SSH: address prefixes in OOS's `net.allow` syntax (`192.0.2.0/24`, `2001:db8::/48`; not
        `onlink6`), each checked at build time as the image's firewall takes it. The firewall opens TCP port 22 to this
        list alone; every other port keeps the scope's own `net.allow`. An explicit `/0` is named in the warning. No
        default: required when enabled. The computer the scope reaches over QEMU's user network is `10.0.2.2`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.oos.features.ssh.enable;
        message = "oos.devAccess needs the SSH server (oos.features.ssh.enable).";
      }
      {
        assertion = cfg.authorizedKeys != [ ] || cfg.authorizedKeysFile != null;
        message = "oos.devAccess needs a key: oos.devAccess.authorizedKeys or oos.devAccess.authorizedKeysFile.";
      }
      {
        assertion = !lib.elem "onlink6" cfg.allow;
        message = "oos.devAccess.allow takes address prefixes only, not onlink6 (that set follows the scope's own net.allow).";
      }
    ];

    warnings = [
      "oos.devAccess: this image lets in SSH logins as root with its built-in key(s) from ${allowText} at every start, whatever the scope's settings, and holds the owner's public key: a development image; keep it and its store paths local (never publish, push or substitute them)."
    ];

    oos.features.ssh = {
      inherit (cfg) authorizedKeys;
      authorizedKeyFiles = lib.optional (cfg.authorizedKeysFile != null) cfg.authorizedKeysFile;
    };

    oos.rootfs.files."/etc/oos-ssh/dev-access" = file devAccessFile "0600";
    oos.rootfs.modes."/etc/oos-ssh/dev-access" = "600";
  };
}
