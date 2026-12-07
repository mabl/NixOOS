# What OOS's unit profile (`OOS_UNIT`, boot/unit-hook*.sh, docs/models.md 4.2) put into an image, as options: the
# capabilities of the unit's hardware (/etc/oos/limits.conf) and image defaults of system settings that are no network
# or identity settings (/etc/oos/system.conf). Nothing here names one unit: no serial number, MAC address or network.
# Network settings belong on the card's data partition (`flash-card --system-conf`, or the scope's own settings);
# a configuration overview is in README.md (Configuring).
{
  lib,
  config,
  hostPkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.oos.unit;
  file = source: mode: { inherit source mode; };
  yesNo = b: if b then "yes" else "no";

  limitLines = lib.filter (l: l != null) [
    (if cfg.limits.channels == null then null else "channels = ${toString cfg.limits.channels}")
    (if cfg.limits.la == null then null else "la = ${yesNo cfg.limits.la}")
    (if cfg.limits.afg == null then null else "afg = ${yesNo cfg.limits.afg}")
    (if cfg.limits.ext_trig == null then null else "ext_trig = ${yesNo cfg.limits.ext_trig}")
  ];
  limitsConf = hostPkgs.writeText "limits.conf" ''
    # Capabilities of this unit's hardware (oos.unit.limits; OOS docs/models.md 4.2)
    ${lib.concatLines limitLines}'';

  confValue = v: if builtins.isBool v then (if v then "on" else "off") else toString v;
  # network and identity settings: on the card's data partition only, never in an image (refused when the option is
  # read, before any derivation holds them)
  isNetworkKey =
    k:
    lib.elem k [
      "ntp"
      "ntp.server"
    ]
    || lib.any (p: lib.hasPrefix p k) [
      "net."
      "eth."
      "remote."
      "ssh."
      "usb."
    ];
  noNetworkKeys =
    v:
    let
      bad = lib.filter isNetworkKey (lib.attrNames v);
    in
    if bad == [ ] then
      v
    else
      throw "oos.unit.extraConf.system: ${lib.concatStringsSep ", " bad}: network settings never go into an image; put them on the card's data partition (flash-card --system-conf FILE) or set them on the scope";

  # every line checked with OOS's own parsers (oos-system-conf-check): known keys, values OOS takes
  systemConf =
    hostPkgs.runCommand "system.conf"
      {
        text = ''
          # Image defaults of OOS's system settings (oos.unit.extraConf.system); /oos/system.conf wins over them
          ${lib.concatLines (lib.mapAttrsToList (k: v: "${k} = ${confValue v}") cfg.extraConf.system)}'';
        passAsFile = [ "text" ];
      }
      ''
        ${config.system.build.oos.system-conf-check}/bin/oos-system-conf-check "$textPath" --name /etc/oos/system.conf
        cp "$textPath" $out
      '';

  capability =
    description:
    mkOption {
      type = types.nullOr types.bool;
      default = null;
      inherit description;
    };
in
{
  options.oos.unit = {
    limits = {
      channels = mkOption {
        type = types.nullOr (
          types.enum [
            2
            4
          ]
        );
        default = null;
        description = "Number of analogue inputs of the unit (`channels`); null: as its vendor.bin says.";
      };
      la = capability "The unit has the logic analyser connector (`la`); null: as its vendor.bin says.";
      afg = capability "The unit has the generator board (`afg`); null: as its vendor.bin says.";
      ext_trig = capability "The unit has the external trigger input (`ext_trig`); null: as its vendor.bin says.";
    };

    extraConf.system = mkOption {
      type = types.attrsOf (
        types.oneOf [
          types.str
          types.int
          types.bool
        ]
      );
      default = { };
      apply = noNetworkKeys;
      example = {
        graphics = "cpu";
        backlight = 80;
      };
      description = ''
        Image defaults of OOS's system settings (/etc/oos/system.conf, read before /oos/system.conf): keys OOS reads
        that are no network or identity settings (time zone, display, features, the fork's opt-in switches); a bool
        is written as on/off. The build checks every line with OOS's own parsers (`oos-system-conf-check`), and the
        evaluation refuses network keys (`net.*`, `eth.*`, `remote.*`, `ssh.*`, `usb.*`, `ntp*`): those go onto the card's data
        partition (`flash-card --system-conf`) or are set on the scope. Empty: no file, OOS's defaults.
      '';
    };
  };

  config.oos.rootfs.files =
    lib.optionalAttrs (limitLines != [ ]) { "/etc/oos/limits.conf" = file limitsConf "0644"; }
    // lib.optionalAttrs (cfg.extraConf.system != { }) {
      "/etc/oos/system.conf" = file systemConf "0644";
    };
}
