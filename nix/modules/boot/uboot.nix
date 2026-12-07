# The boot chain of the full card: TF-A BL31 (latest release) and U-Boot (SPL, U-Boot proper), after a first stage
# that initialises DRAM: Rockchip's DDR init from nixpkgs' rkbin, which U-Boot packs as an external TPL, or U-Boot's
# own TPL with its open DRAM init (dramInit). The board module supplies U-Boot's board files and configuration.
{
  lib,
  config,
  inputs,
  hostPkgs,
  pkgsTarget,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.oos.uboot;
  series = import ../../../patches/series.nix { inherit lib; };

  # the parts of BL31 under licences of their own (docs/license.rst, "Other Projects"; their functions are in
  # bl31.elf): libfdt, used under its BSD-2-Clause, and the string functions TF-A's libc takes from FreeBSD
  libfdt = [
    "fdt.c"
    "fdt_ro.c"
    "fdt_wip.c"
    "fdt_sw.c"
    "fdt_rw.c"
    "fdt_strerror.c"
    "fdt_empty_tree.c"
    "fdt_addresses.c"
    "fdt_overlay.c"
    "fdt_check.c"
  ];
  freebsdLibc = [
    "strchr.c"
    "strcmp.c"
    "strncmp.c"
    "strrchr.c"
  ];
  bl31 =
    (pkgsTarget.armTrustedFirmwareRK3399.override { platformCanUseHDCPBlob = false; }).overrideAttrs
      (old: {
        version = "2.16.0";
        src = inputs.tf-a;
        # after nixpkgs' removal of the HDCP blob
        patches = old.patches or [ ] ++ series "tf-a";
        # system.build.inventory
        passthru = old.passthru or { } // {
          licenseParts = [
            {
              spdx = "BSD-2-Clause";
              part = "libfdt";
            }
            {
              spdx = "BSD-3-Clause";
              part = "FreeBSD's ${lib.concatMapStringsSep ", " (lib.removeSuffix ".c") freebsdLibc}";
            }
          ];
        };
      });

  # Rockchip's DDR init (unfree, redistributable: the one unfree package the flake allows, nix/flake/nixpkgs.nix); a
  # file independent of the CPU, so the build host's package
  inherit (hostPkgs) rkbin;
  blob = cfg.dramInit == "rockchip-blob";

  uboot = pkgsTarget.callPackage ../../pkgs/u-boot.nix {
    bl31 = if cfg.bl31 then bl31 else null;
    rockchipTpl = if blob then "${rkbin}/${cfg.rkbinTpl}" else null;
    inherit (cfg)
      defconfig
      patches
      config
      boardFiles
      dtbs
      filesToInstall
      ;
  };
  # The loaders have no file system of their own; their licence texts go into the image's /etc/licenses, which is on
  # the same card (oos-image, oos-rollback) as the loaders it is written with.
  license = hostPkgs.callPackage ../../pkgs/license-files.nix { };
  ubootLicense = license {
    name = "u-boot";
    package = uboot;
    # COPYING is a link to Licenses/gpl-2.0.txt; the README says which other licences single files are under. What
    # of those is in the binaries of the MHO900's configuration: libfdt and LZ4 (GPL-2.0+ OR BSD), used under the
    # GPL-2.0+ like the rest; zlib (Zlib), the LZMA decoder (public domain) and SLRE (beerware), whose licences ask
    # nothing of a binary
    files = [
      "COPYING"
      "Licenses/README"
    ];
  };
  bl31License = license {
    name = "trusted-firmware-a";
    package = bl31;
    # license.rst at the top only includes docs/license.rst; libfdt's BSD-2-Clause text is dtc's, its copyright
    # lines and the FreeBSD functions' licences are in their files
    files = [
      "docs/license.rst"
      "contrib/dtc/BSD-2-Clause"
    ];
    notices = map (f: "contrib/dtc/libfdt/${f}") libfdt ++ map (f: "lib/libc/${f}") freebsdLibc;
  };
  # the notice Rockchip's licence asks to keep with the blob
  rkbinLicense = license {
    name = "rkbin";
    package = rkbin;
    files = [ "LICENSE" ];
  };
  enabled = config.oos.boot.backend == "uboot" && cfg.enable;
in
{
  options.oos.uboot = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether the card of boot backend `uboot` carries U-Boot. Off for a machine that starts the card's image
        another way (the x86_64 virtual machine: its run script loads oos-image into QEMU); OOS behaves as on any
        card of our own.
      '';
    };
    defconfig = mkOption {
      type = types.str;
      description = "U-Boot defconfig the board starts from.";
    };
    patches = mkOption {
      type = types.listOf types.path;
      description = "Patches applied to U-Boot, in order; `patches/u-boot/series` first.";
    };
    config = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Kconfig lines over the defconfig; each must take.";
    };
    boardFiles = mkOption {
      type = types.attrsOf types.path;
      default = { };
      description = "Files added to the U-Boot tree (path in the tree -> source).";
    };
    dtbs = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Control device trees to add to arch/arm/dts/Makefile.";
    };
    filesToInstall = mkOption {
      type = types.listOf types.str;
      description = "Build results to keep.";
    };
    cardFiles = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = "Card partition -> U-Boot build result written into it.";
    };
    bl31 = mkOption {
      type = types.bool;
      default = true;
      description = "Whether U-Boot carries TF-A's BL31 (RK3399) or runs without (QEMU).";
    };
    dramInit = mkOption {
      type = types.nullOr (
        types.enum [
          "rockchip-blob"
          "open"
        ]
      );
      default = null;
      description = ''
        What initialises DRAM before U-Boot's SPL on a Rockchip board: `rockchip-blob`, Rockchip's DDR init from
        nixpkgs' rkbin (`rkbinTpl`), packed by U-Boot's binman as an external TPL (`ROCKCHIP_EXTERNAL_TPL`); `open`,
        U-Boot's own TPL with its open DRAM init. SPL, U-Boot proper and BL31 are configured the same in both. The
        board supplies each mode's Kconfig lines. Null for a board without such a stage (QEMU).
      '';
    };
    rkbinTpl = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "bin/rk33/rk3399_ddr_800MHz_v1.30.bin";
      description = "The DDR init that `dramInit = \"rockchip-blob\"` packs: a path below nixpkgs' rkbin package.";
    };
    usbKeyboard = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether U-Boot proper reads a USB keyboard as console input (`CONFIG_USB_KEYBOARD`, `stdin=serial,usbkbd`,
        `usb start` before the boot delay as `preboot`), so that a keyboard on the board's host port interrupts
        autoboot and types at the prompt on the panel without UART2. The board supplies the host controller's
        configuration and control tree nodes. Costs `usb start` at every boot. Off for a U-Boot that runs from RAM
        only (`ramOnly`), which starts no USB.
      '';
    };
    netconsole = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Whether U-Boot proper's console also goes over Ethernet (`CONFIG_NETCONSOLE`: the `nc` console device in
          `stdin`, `stdout` and `stderr`, UDP port 6666, `doc/usage/netconsole.rst`), for a board whose UART is not
          reachable: the output arrives at a listener on the network (`nix run .#ram-boot` runs one), and what the
          listener sends back is read as input. `dhcp` runs as `preboot` for the address (`autoload=no`: no TFTP
          afterwards); until it has one, the output goes out as broadcasts from 0.0.0.0, and so does everything when
          `ncip` is unset. The board supplies the MAC's configuration, its control tree node and the environment.
          Costs the PHY's autonegotiation at every start, and every console write while the link is down waits for
          it again (`CONFIG_PHY_ANEG_TIMEOUT`, 4 s): meant for the U-Boot that runs from RAM only (`ramOnly`), off
          for a card's U-Boot.
        '';
      };
      ncip = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "192.168.1.10";
        description = ''
          The listener's address (`ncip`). Unset, U-Boot's netconsole broadcasts to the whole link
          (255.255.255.255), which any listener bound to port 6666 receives; set, U-Boot sends to that host alone and
          takes input from it alone, after an ARP for it.
        '';
      };
      ethaddr = mkOption {
        type = types.nullOr (types.strMatching "([0-9a-f]{2}:){5}[0-9a-f]{2}");
        default = null;
        example = "02:4f:4f:53:00:01";
        description = ''
          A fixed Ethernet address for this U-Boot (`ethaddr` in its default environment), which U-Boot then takes
          as given. Null (the default): no `ethaddr` in the environment, so U-Boot sets it at start as the board
          provides (on the MHO900 the unit's own address from Rockchip's vendor storage on the card, else one derived
          from the CPU ID; boards/mho900/u-boot/config.nix), and a DHCP server leases the address it leases that
          unit. Set, it pre-empts both; a locally administered value (bit 1 of the first octet set) is this U-Boot's
          own: one value for every unit built with it, so one such U-Boot per network at a time. Never a unit's
          address: that lives in the unit's data and never in an image.
        '';
      };
    };
    ramOnly = mkOption {
      type = types.nullOr (
        types.enum [
          "print-and-reset"
          "prompt"
          "ums"
        ]
      );
      default = null;
      description = ''
        Set, a U-Boot that runs from RAM only, loaded over USB by the mask ROM (`nix run .#ram-boot`), never from a
        card: SPL's boot order names no device, so only the stages the ROM took over USB run and a missing or bad FIT
        hangs SPL rather than reading the card; its environment has no boot flow from a card and no card access, its
        console also goes over Ethernet (`netconsole`, which the board turns on for this mode), it starts no USB host
        (no `usbKeyboard`), and nothing it does by itself writes. The value says what it does once up:
        `print-and-reset`: the boot command tells on the panel, UART2 and the network console that U-Boot ran, waits
        and resets (no prompt: `CONFIG_BOOTDELAY=-2`); `prompt`: no autoboot (`CONFIG_BOOTDELAY=-1`), a ready line
        after `dhcp` and U-Boot's prompt, for `nix run .#ram-boot -- --boot IMAGE`, which types over the network
        console: fetch an OOS image by TFTP from the computer, check it as the card's flow does, `booti` it; `ums`:
        the prompt mode with U-Boot's USB mass storage gadget on the board's rear USB device port (the board supplies
        its configuration and control tree nodes), for `nix run .#ram-boot -- --ums`, which types `ums 0 mmc 1`: the
        card in the slot becomes a USB disk of the computer, which may then write it (the tool itself writes
        nothing). The board supplies the environment and control tree of each mode. No card image can be built from
        a configuration with it.
      '';
    };
    ramBootTrace = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Test only, for a RAM boot over USB without a UART (`nix run .#ram-boot -- --uboot`): SPL writes a progress
        marker into PMUGRF `OS_REG1` (used by nothing else in the chain; `OS_REG2`/`OS_REG3` hold the DRAM init's
        geometry) and `hang()` clears the mask ROM request in `OS_REG0` and resets, so a stage that fails comes back
        by itself. The board appends its trace patch (`boards/mho900/u-boot/ramboot-trace.patch`, RK3399 only) after
        `patches/u-boot/series`. Never in an image that goes on a card: a stage that fails would reset again and
        again instead of stopping; no card image can be built from a configuration with it.
      '';
    };
  };

  config = lib.mkIf enabled {
    oos.uboot.patches = series "u-boot";

    assertions = [
      {
        assertion = blob -> cfg.rkbinTpl != null;
        message = "oos.uboot.dramInit = \"rockchip-blob\" needs oos.uboot.rkbinTpl";
      }
      {
        assertion = cfg.ramOnly != null -> !cfg.usbKeyboard;
        message = "oos.uboot.ramOnly starts no USB host: oos.uboot.usbKeyboard must be off";
      }
      {
        assertion = (cfg.ramOnly == "prompt" || cfg.ramOnly == "ums") -> cfg.netconsole.enable;
        message = "oos.uboot.ramOnly = \"${toString cfg.ramOnly}\" is driven over the network console: oos.uboot.netconsole.enable must be on";
      }
    ];
    system.build = {
      inherit uboot;
    }
    // lib.optionalAttrs cfg.bl31 { inherit bl31; }
    // lib.optionalAttrs blob { inherit rkbin; };
    oos.rootfs.licensePackages = [
      ubootLicense
    ]
    ++ lib.optional cfg.bl31 bl31License
    ++ lib.optional blob rkbinLicense;
  };
}
