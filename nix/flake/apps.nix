# `nix run .#<app>`: building with nix-output-monitor, the card tools, and OOS's development tools.
{ lib, inputs, ... }:
{
  perSystem =
    {
      pkgs,
      config,
      system,
      ...
    }:
    let
      systems = config.legacyPackages.oosConfigurations;
      side = systems.mho98-side-install.config;
      card = systems.mho98-card.config;
      vm = systems.qemu-x86.config;

      app = drv: description: {
        type = "app";
        program = lib.getExe drv;
        meta = { inherit description; };
      };

      build = pkgs.writeShellApplication {
        name = "oos-build";
        runtimeInputs = [ pkgs.nix-output-monitor ];
        text = ''
          target="''${1:?usage: nix run .#build -- <output> [nom build options]}"
          shift
          exec nom build ".#$target" "$@"
        '';
      };

      # the whole-card backup with its SHA-256 and the card's identity record (nix/scripts/backup-card.sh), which
      # flash-card --replace-stock-copy needs
      backup-card = pkgs.writeShellApplication {
        name = "backup-card";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.util-linux
        ];
        text = ''
          ${builtins.readFile ../scripts/backup-card.sh}
          main "$@"
        '';
      };

      # OOS's card-install.py with the copy of `recovery` it saves before every write in ./backups (not next to the
      # script in the store), and that copy's SHA-256 written beside it (FILE.sha256)
      cardInstall = ''
        card_install() {
          mkdir -p backups
          log=$(mktemp)
          if oos-card-install "$@" --backup-dir "$PWD/backups" 2>&1 | tee "$log"; then rc=0; else rc=$?; fi
          saved=$(sed -n 's/^saved current recovery to //p' "$log")
          rm -f "$log"
          if [ -n "$saved" ]; then
            (cd "$(dirname "$saved")" && sha256sum "$(basename "$saved")" | tee "$(basename "$saved").sha256")
          fi
          return "$rc"
        }
      '';

      install-recovery = pkgs.writeShellApplication {
        name = "install-recovery";
        runtimeInputs = [
          side.system.build.oos.tools
          pkgs.coreutils
          pkgs.gnused
        ];
        text = ''
          if [ $# -lt 1 ] || [ "$1" = -h ] || [ "$1" = --help ]; then
            echo "usage: install-recovery TARGET [--fallback-stock] [--arm] [--execute]"
            echo "TARGET: the stock card (/dev/sdX) or a copy of it. Dry run without --execute;"
            echo "--fallback-stock copies the stock boot image into the empty backup partition (switch-card oos needs it);"
            echo "--arm selects OOS for the next power-on (once). The old recovery goes to ./backups/, with its SHA-256."
            exit 2
          fi
          target="$1"
          shift
          ${cardInstall}
          card_install install "$target" --image ${side.system.build.bootImage}/${side.oos.name}.img "$@"
        '';
      };

      restore-recovery = pkgs.writeShellApplication {
        name = "restore-recovery";
        runtimeInputs = [
          side.system.build.oos.tools
          pkgs.coreutils
          pkgs.gnused
          pkgs.gnugrep
        ];
        text = ''
          if [ $# -lt 2 ] || [ "$1" = -h ] || [ "$1" = --help ]; then
            echo "usage: restore-recovery TARGET BACKUP [--execute]"
            echo "Puts a copy of recovery that install-recovery saved (backups/recovery-*.bin) back. Dry run without"
            echo "--execute. What recovery holds before the write is saved to ./backups/ too."
            exit 2
          fi
          target="$1"
          backup="$2"
          shift 2
          [ -f "$backup" ] || { echo "restore-recovery: no file $backup" >&2; exit 1; }
          # a copy install-recovery saved holds the whole of recovery
          sectors=$(sed -n 's/^OOS_IMAGE_SECTORS=//p' ${side.system.build.oos.tools}/share/oos/rootfs/board/${side.oos.board.family}/etc/oos-board)
          size=$(stat -c %s "$backup")
          [ "$size" = $((sectors * 512)) ] ||
            { echo "restore-recovery: $backup is $size bytes, a saved recovery $((sectors * 512)): refused" >&2; exit 1; }
          if [ -e "$backup.sha256" ]; then
            # the digest recorded for this file, against this file (not the file the line names)
            want=$(head -n 1 "$backup.sha256" | cut -d ' ' -f 1)
            got=$(sha256sum < "$backup" | cut -d ' ' -f 1)
            [ -n "$want" ] && [ "$want" = "$got" ] ||
              { echo "restore-recovery: $backup does not match $backup.sha256: refused" >&2; exit 1; }
            echo "restore-recovery: $backup matches its SHA-256"
          else
            echo "restore-recovery: warning: no $backup.sha256, the copy is not checked"
          fi
          case "$(head -c 4 "$backup")" in
            KRNL) echo "restore-recovery: $backup holds a stock recovery (KRNL)" ;;
            *) echo "restore-recovery: warning: $backup is not a stock recovery (no KRNL at its start): an OOS image?" ;;
          esac
          # with OOS selected the loader would start what is put back: stock first
          oos-switch show "$target" | grep -q '^boot: stock' ||
            { echo "restore-recovery: the card does not start stock: run switch-card stock $target --execute first" >&2; exit 1; }
          ${cardInstall}
          card_install restore "$target" --backup "$backup" "$@"
        '';
      };

      switch-card = pkgs.writeShellApplication {
        name = "switch-card";
        runtimeInputs = [ side.system.build.oos.tools ];
        text = ''
          exec oos-switch "$@"
        '';
      };

      flash-card = pkgs.writeShellApplication {
        name = "flash-card";
        runtimeInputs = [
          pkgs.zstd
          pkgs.jq
          pkgs.gptfdisk
          pkgs.util-linux
          pkgs.coreutils
          pkgs.gnused
          pkgs.python3Minimal
          pkgs.e2fsprogs
        ];
        text = ''
          IMAGE=${card.system.build.sdImage}/${card.oos.name}.img.zst
          LAYOUT=${card.system.build.sdImage}/layout.json
          SYSTEM_CONF_CHECK=${lib.getExe card.system.build.oos.system-conf-check}
          ${builtins.readFile ../scripts/flash-card.sh}
          main "$@"
        '';
      };

      # the full card's boot chain started from RAM over USB (nix/scripts/ram-boot.sh): nothing written to any card by
      # the tool. It uploads a RAM-only U-Boot of the card configuration (oos.uboot.ramOnly: no boot order for SPL, no
      # card access in its environment, its console also over Ethernet), never the card's own, whose boot flow writes
      # the start counter: the print-and-reset one by default, the prompt one with --boot IMAGE, which the tool drives
      # over the network console (nix/scripts/ram-boot-listen.py, the listener and the driver) to fetch the OOS image
      # from this computer's TFTP server (nix/scripts/ram-boot-tftp.py, one file, an unprivileged port) and start it,
      # and the ums one with --ums, driven the same way to export the card in the slot as a USB disk of this computer
      ramBootUboot =
        mode:
        (systems.mho98-card.extendModules { modules = [ { oos.uboot.ramOnly = mode; } ]; })
        .config.system.build.uboot;
      ram-boot = pkgs.writeShellApplication {
        name = "ram-boot";
        runtimeInputs = [
          (pkgs.callPackage ../pkgs/xrock { })
          pkgs.android-tools
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.gnused
          pkgs.gawk
          pkgs.findutils
          pkgs.python3Minimal
          pkgs.iputils
          pkgs.curl
        ];
        text = ''
          UBOOT=${ramBootUboot "print-and-reset"}
          UBOOT_PROMPT=${ramBootUboot "prompt"}
          UBOOT_UMS=${ramBootUboot "ums"}
          LISTENER=${../scripts/ram-boot-listen.py}
          TFTPD=${../scripts/ram-boot-tftp.py}
          ${builtins.readFile ../scripts/ram-boot.sh}
          main "$@"
        '';
      };

      # OOS on the build host: demo signal behind the web remote, SCPI and HiSLIP (no display, no hardware)
      demo = pkgs.writeShellApplication {
        name = "oos-demo";
        runtimeInputs = [
          side.system.build.oos.ui-native
          pkgs.coreutils
        ];
        text = ''
          store="''${XDG_STATE_HOME:-$HOME/.local/state}/oos-demo"
          web=8080 scpi=5555 hislip=4880
          args=()
          while [ $# -gt 0 ]; do
            case "$1" in
              -h | --help)
                echo "usage: nix run .#demo -- [--store-dir DIR] [--web-port N] [--scpi-port N] [--hislip-port N] [--offline]"
                echo "Starts oos-ui --serve: demo signals, the web remote (default port 8080), SCPI (5555), HiSLIP (4880)."
                echo "Setups, CSV and screenshots go to --store-dir (default \$XDG_STATE_HOME/oos-demo, or"
                echo "\$HOME/.local/state/oos-demo). The listeners take every interface and are announced over mDNS."
                exit 0
                ;;
              --store-dir)
                store="''${2:?--store-dir needs a folder}"
                shift 2
                continue
                ;;
              --web-port) web="''${2:-}" ;;
              --scpi-port) scpi="''${2:-}" ;;
              --hislip-port) hislip="''${2:-}" ;;
            esac
            args+=("$1")
            shift
          done
          mkdir -p "$store"
          echo "oos-demo: web remote http://localhost:$web/  SCPI localhost:$scpi  HiSLIP localhost:$hislip"
          echo "oos-demo: setups, CSV and screenshots in $store (Ctrl-C ends the demo)"
          exec oos-ui --serve --store-dir "$store" "''${args[@]}"
        '';
      };

      # decodes a copy of a unit's vendor.bin (nix/scripts/vendor-bin.py): model, serial and MAC, offline, with every
      # length and CRC checked
      vendor-bin = pkgs.writeShellApplication {
        name = "vendor-bin";
        text = ''
          exec ${pkgs.python3}/bin/python3 ${../scripts/vendor-bin.py} "$@"
        '';
      };

      # classes the stock ADC bootstrap's writes against a census of the ADC registers (OOS 0029) on the owner's machine
      # (nix/scripts/adc-census-compare.py): per entry equal / differs / live / not read / not readable and the counts,
      # never a word of either input
      adc-census-compare = pkgs.writeShellApplication {
        name = "adc-census-compare";
        text = ''
          exec ${pkgs.python3}/bin/python3 ${../scripts/adc-census-compare.py} "$@"
        '';
      };

      # compares a census of the ADC registers (OOS 0038's census 4, or census 3) with the stock system's own reads over
      # its raw SCPI port, through the owner's mask file (nix/scripts/adc-stock-compare.py): counts and addresses only
      adc-stock-compare = pkgs.writeShellApplication {
        name = "adc-stock-compare";
        text = ''
          exec ${pkgs.python3}/bin/python3 ${../scripts/adc-stock-compare.py} "$@"
        '';
      };

      # the x86_64 system in QEMU with KVM, started from a writable copy of its card (nix/pkgs/vm-x86.nix)
      vm-x86 = pkgs.callPackage ../pkgs/vm-x86.nix { system = vm; };

      # every part of the configurations built a second time and compared (nix/scripts/check-reproducible.sh)
      check-reproducible = pkgs.writeShellApplication {
        name = "check-reproducible";
        runtimeInputs = [
          pkgs.jq
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.gnused
        ];
        text = ''
          SYSTEM=${system}
          ${builtins.readFile ../scripts/check-reproducible.sh}
          main "$@"
        '';
      };

      # oos-ui, oos-fpgad and oos-update of the side-install configuration from the patched tree against the same
      # configuration from the unpatched tree (`oos.source.patches = [ ]`, as checks.compare-base), both without panic
      # places and symbol table (in place of OOS's tools/scope-binaries.sh)
      scope-binaries =
        let
          base = systems.mho98-side-install.extendModules {
            modules = [ { oos.source.patches = lib.mkForce [ ]; } ];
          };
          rev = inputs.oos.rev or inputs.oos.narHash;
        in
        pkgs.callPackage ../pkgs/scope-binaries.nix {
          base = base.config.system.build.oos.scope-binaries;
          this = side.system.build.oos.scope-binaries;
          baseName = "OOS ${rev}, unpatched";
          thisName = "OOS ${rev} with the ${toString (lib.length side.oos.source.patches)} patches of patches/oos";
        };

      # OOS's test executables (dho and the side-install configuration's family), built by Nix, run on this computer
      # (nix/scripts/oos-host-tests.sh); `select` picks each family's executables, as the associative array `var`
      inherit (side.system.build.oos) test-binaries;
      oosHostTests =
        name: var: select: script:
        pkgs.writeShellApplication {
          inherit name;
          runtimeInputs = [
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.gnused
          ];
          text = ''
            SRC=${side.system.build.oos.src}
            FAMILIES=${lib.escapeShellArg (toString (lib.unique ([ "dho" ] ++ lib.attrNames test-binaries)))}
            BWRAP=${lib.getExe pkgs.bubblewrap}
            TEST_PATH=${lib.makeBinPath pkgs.stdenv.initialPath}
            declare -A ${var}=(${
              lib.concatStrings (
                lib.concatLists (
                  lib.mapAttrsToList (f: bs: lib.mapAttrsToList (c: b: "[${f}/${c}]=${b} ") (select bs)) test-binaries
                )
              )
            })
            ${builtins.readFile ../scripts/oos-host-tests.sh}
            ${builtins.readFile script}
            main "$@"
          '';
        };
      perf-guard = oosHostTests "perf-guard" "PERF" (bs: bs.perf) ../scripts/perf-guard.sh;
      stress-tests = oosHostTests "stress-tests" "TESTS" (bs: bs.all) ../scripts/stress-tests.sh;

      # a configuration's system.build.signUpdate (nix/modules/images/update.nix), built on demand from the flake in
      # the current directory or --flake REF: only the chosen configuration is built, from the same evaluation (and so
      # the same build id) as `nix build .#...` there; the private key never enters the store
      sign-update = pkgs.writeShellApplication {
        name = "sign-update";
        text = ''
          usage() {
            echo "usage: sign-update [--flake REF] [--gel] CONFIG KEY OUT" >&2
            echo "Signs the boot image of oosConfigurations.CONFIG with KEY (a private key from oos-update keygen) into" >&2
            echo "the update package OUT; --gel: into the stock updater's install file OUT (stock-loader configurations)." >&2
            echo "REF: the flake whose configuration is signed (default: . , the checkout it is run in)." >&2
            exit 2
          }
          flake=.
          args=()
          while [ $# -gt 0 ]; do
            case "$1" in
              --flake) flake="''${2:?--flake needs a flake reference}"; shift 2 ;;
              --gel) args+=(--gel); shift ;;
              -h | --help) usage ;;
              *) break ;;
            esac
          done
          [ $# = 3 ] || usage
          config="$1"
          shift
          configs="$flake#legacyPackages.${system}.oosConfigurations"
          names=$(nix eval --raw "$configs" --apply 'c: builtins.concatStringsSep " " (builtins.attrNames c)')
          case " $names " in
            *" $config "*) ;;
            *) echo "sign-update: no configuration $config (there are: $names)" >&2; exit 2 ;;
          esac
          exec nix run "$configs.$config.config.system.build.signUpdate" -- "''${args[@]}" "$@"
        '';
      };
    in
    {
      apps = {
        build = app build "Build a flake output with nix-output-monitor: nix run .#build -- <output>";
        backup-card = app backup-card "Copy a whole card to an image file, with its SHA-256 and identity record (do this first); --identity-only records the card alone";
        install-recovery = app install-recovery "Side-install: OOS into the recovery partition of the stock card";
        restore-recovery = app restore-recovery "Side-install: put the saved recovery back (TARGET BACKUP [--execute])";
        switch-card = app switch-card "Side-install: choose what the stock loader boots (show | oos | stock TARGET [--execute])";
        flash-card = app flash-card "Full card: write the image and the unit's /rigol data from a stock backup";
        ram-boot = app ram-boot "Full card: start its boot chain, or with --boot IMAGE the whole OOS system, on the scope from RAM over USB, no card written; --ums makes the card in the scope a USB disk of this computer (HOST[:PORT])";
        demo = app demo "OOS on this computer with demo signals: web remote on http://localhost:8080/, SCPI on 5555";
        vendor-bin = app vendor-bin "Decode a unit's vendor.bin offline: model, serial and MAC from its DNA or the cal_tmp_hex.log beside it";
        adc-census-compare = app adc-census-compare "Class the stock ADC bootstrap's writes against a census of the ADC registers (OOS 0029): counts, never a word";
        adc-stock-compare = app adc-stock-compare "Compare a census of the ADC registers (OOS 0038) with the stock system's :CALibration:ADC:REG? through the owner's mask file: counts and addresses";
        check-reproducible = app check-reproducible "Build every part of the images a second time and compare them bit for bit";
        sign-update = app sign-update "Sign an update package with a private key, outside the Nix store";
        scope-binaries = app scope-binaries "Whether the OOS patches change the scope's programs: oos-ui, oos-fpgad, oos-update against the base";
        perf-guard = app perf-guard "OOS's performance guards (tools/perf-guard.sh) on this computer";
        stress-tests = app stress-tests "OOS's tests of all four crates ROUNDS times next to busy processes (tools/stress-tests.sh)";
      }
      # x86_64 hosts only: QEMU for the host's CPU (qemu_kvm), with KVM
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
        vm-x86 = app vm-x86 "The whole OOS system natively on x86_64 in QEMU with KVM: web remote on http://127.0.0.1:18080/";
      };

      # the run scripts as packages too, so `just demo` and `just vm` can build them (and everything they start)
      # with nix-output-monitor before running them: nom has no `run`
      packages = {
        demo-run = demo;
        # the RAM-only U-Boots nix run .#ram-boot uploads (u-boot-rockchip-usb471.bin, u-boot-rockchip-usb472.bin): the
        # print-and-reset one by default, the prompt one with --boot, the ums one with --ums
        uboot-ram-boot = ramBootUboot "print-and-reset";
        uboot-ram-boot-prompt = ramBootUboot "prompt";
        uboot-ram-boot-ums = ramBootUboot "ums";
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 { vm-x86-run = vm-x86; };
    };
}
