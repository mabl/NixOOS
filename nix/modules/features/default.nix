# Optional parts of the image. Each feature adds its kernel options and its programs; the rootfs module picks the
# programs up from here.
{
  lib,
  config,
  pkgsTarget,
  ...
}:
let
  inherit (lib) mkOption mkEnableOption types;
  cfg = config.oos.features;
in
{
  options.oos.features = {
    gpu.enable = mkOption {
      type = types.bool;
      default = true;
      description = "System > Graphics = GPU: OOS's GPU helper with a slim Mesa (Panfrost).";
    };
    wlan.enable = mkOption {
      type = types.bool;
      default = true;
      description = "WLAN through a USB stick (rtw89 RTL8851BU, rtw88 RTL8821CU, rtl8xxxu), wpa_supplicant.";
    };
    bluetooth.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Bluetooth through a USB stick: btusb, dbus-daemon, bluetoothd, btmon.";
    };
    ssh.enable = mkOption {
      type = types.bool;
      default = true;
      description = "The SSH server (Dropbear) with sftp-server; still off until switched on in OOS's settings.";
    };
    ssh.authorizedKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Public keys built into the image (/etc/oos-ssh/authorized_keys).";
    };
    ssh.authorizedKeyFiles = mkOption {
      type = types.listOf types.path;
      default = [ ];
      internal = true;
      description = "Files of such keys, read at build time (`oos.devAccess.authorizedKeysFile`).";
    };
    autoAcquisition = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Start the acquisition at boot (/etc/oos-autoacq), as OOS's image does: on the MHO900 OOS's own start of the
        acquisition board (`oos-mho-live`, OOS 0046; unless /oos/mho-manual, never in a kernel started to install an
        update), on the DHO800/DHO900 the cold boot. Off: nothing starts the acquisition by itself; `oos-mho-live` by
        hand still does (OOS patch 0010). The MHO900 board sets it off by default until its bench pass.
      '';
    };
    debug = mkEnableOption "kernel debugging aids (more kernel log, no panic reboot)";
  };

  config = lib.mkMerge [
    {
      oos.kernel.config = {
        # the firewall, used whatever is enabled
        NF_TABLES = "y";
      };
    }

    (lib.mkIf cfg.gpu.enable {
      system.build.mesa = pkgsTarget.callPackage ../../pkgs/mesa-panfrost.nix { };
      oos.kernel.config.DRM_PANFROST = "y";
    })

    (lib.mkIf cfg.wlan.enable {
      oos.kernel.config = {
        RFKILL = "y";
        CFG80211 = "m";
        MAC80211 = "m";
        WLAN = "y";
        WLAN_VENDOR_REALTEK = "y";
        NEW_LEDS = "y";
        LEDS_CLASS = "y";
        RTL8XXXU = "m";
        RTW88 = "m";
        RTW88_8821CU = "m";
        RTW89 = "m";
        RTW89_8851BU = "m";
        FW_LOADER = "y";
      };
      # oos-wlan's choice of driver
      oos.kernel.requiredModules = [
        "rtw89_8851bu"
        "rtw88_8821cu"
        "rtl8xxxu"
      ];
    })

    (lib.mkIf cfg.bluetooth.enable {
      oos.kernel.config = {
        RFKILL = "y";
        BT = "m";
        BT_BREDR = "y";
        BT_LE = "y";
        BT_HIDP = "m";
        BT_HCIBTUSB = "m";
        BT_HCIBTUSB_RTL = "y";
        BT_HCIBTUSB_BCM = "y";
      };
      # oos-bt
      oos.kernel.requiredModules = [
        "btusb"
        "hidp"
      ];
    })

    (lib.mkIf cfg.debug {
      oos.kernel.config = {
        PANIC_TIMEOUT = lib.mkForce "0";
        DYNAMIC_DEBUG = "y";
      };
    })
  ];
}
