# `nix flake check`: everything that can be verified without hardware (README.md, Checks).
{ lib, ... }:
{
  perSystem =
    { config, pkgs, ... }:
    let
      systems = config.legacyPackages.oosConfigurations;
      side = systems.mho98-side-install.config;
      card = systems.mho98-card.config;
      # build B of a configuration: the same sources a year later by its build id, so only what carries the id
      # (rootfs, initramfs, boot image, update package) differs; the kernel and U-Boot are the same derivations
      laterBuild =
        system:
        let
          d = system.config.oos.buildDate;
        in
        system.extendModules {
          modules = [
            {
              oos.buildDate = "${
                toString (lib.toInt (builtins.substring 0 4 d) + 1)
              }${builtins.substring 4 11 d}";
            }
          ];
        };

      cardImage = "${card.oos.name}.img";
      loader2 = lib.findFirst (
        p: p.name == "loader2"
      ) (throw "card layout without loader2") card.oos.card.layout;

      # the update packages and boot images, checked with OOS's own tools: signature, image id, layout limits; and the
      # assembled MHO card image: its GPT, every placed part against its source, the start counter, no eFuse magics
      images =
        pkgs.runCommand "check-images"
          {
            nativeBuildInputs = [
              side.system.build.oos.tools
              pkgs.python3
              pkgs.gptfdisk
              pkgs.zstd
            ];
          }
          ''
            set -euo pipefail
            # each package is for its own boot backend only (signed target and image kind)
            upd=${side.system.build.oos.update-tool}/bin/oos-update
            side_pkg=${side.system.build.updatePackage}/${side.oos.name}.oosupd
            card_pkg=${card.system.build.updatePackage}/${card.oos.name}.oosupd
            $upd verify "$side_pkg" --backend stock-recovery
            $upd verify "$card_pkg" --backend uboot
            head -2 "$side_pkg" | grep -qx 'target mho900-recovery' || { echo "side-install package without target mho900-recovery"; exit 1; }
            head -2 "$card_pkg" | grep -qx 'target mho900-uboot' || { echo "card package without target mho900-uboot"; exit 1; }
            ! $upd verify "$side_pkg" --backend uboot || { echo "side-install package taken for U-Boot"; exit 1; }
            ! $upd verify "$card_pkg" --backend stock-recovery || { echo "card package taken for the stock loader"; exit 1; }
            oos-bootimg info ${side.system.build.bootImage}/${side.oos.name}.img | tee side.txt
            oos-bootimg info ${card.system.build.bootImage}/${card.oos.name}.img | tee card.txt
            grep -q "RSCE rk-kernel.dtb" side.txt || { echo "side-install image without RSCE container"; exit 1; }
            grep -q "raw DTB" card.txt || { echo "card image without raw device tree"; exit 1; }
            grep -q "blkdevparts=" side.txt || { echo "side-install command line without blkdevparts"; exit 1; }
            ! grep -q "blkdevparts=" card.txt || { echo "card command line with blkdevparts"; exit 1; }
            python3 ${../scripts/check-efuse-magics.py} ${card.system.build.uboot}/idbloader.img
            python3 ${../scripts/check-efuse-magics.py} ${card.system.build.uboot}/u-boot.itb

            # the card image, decompressed sparse into the build directory
            zstd -dq --sparse ${card.system.build.sdImage}/${cardImage}.zst -o ${cardImage}
            (cd ${card.system.build.sdImage} && cat ${cardImage}.sha256) | sha256sum -c -
            sgdisk -v ${cardImage} | tee sgdisk.txt
            grep -q "No problems found" sgdisk.txt || { echo "sgdisk finds problems in the card image's GPT"; exit 1; }
            python3 ${../scripts/check-card.py} ${card.system.build.cardLayout} ${cardImage} \
              --put loader1=${card.system.build.uboot}/idbloader.img \
              --put loader2=${card.system.build.uboot}/u-boot.itb \
              --put oos-image=${card.system.build.bootImage}/${card.oos.name}.img \
              --put oos-rollback=${card.system.build.bootImage}/${card.oos.name}.img \
              --put oosdata=${card.system.build.oosdataFs} \
              --counter oos-boot | tee card-image.txt
            # the whole boot region: from sector 0 to the end of loader2
            python3 ${../scripts/check-efuse-magics.py} ${cardImage} ${
              toString (loader2.start + loader2.size)
            } | tee -a card-image.txt
            # the vendor storage is the unit's (flash-card copies it): the check fails on an image that has a tag there
            chmod u+w ${cardImage}
            printf DVKR | dd of=${cardImage} bs=512 seek=${toString card.oos.card.vendorStorage.start} conv=notrunc status=none
            if python3 ${../scripts/check-card.py} ${card.system.build.cardLayout} ${cardImage} > vendor.txt; then
              cat vendor.txt; echo "check-card passed an image with data in the vendor storage"; exit 1
            fi
            grep -q "vendor storage: not zero" vendor.txt || { cat vendor.txt; echo "check-card did not name the vendor storage"; exit 1; }
            echo "an image with data in the vendor storage fails check-card" | tee -a card-image.txt
            rm ${cardImage}
            mkdir $out; cp side.txt card.txt sgdisk.txt card-image.txt $out/
          '';
      # every configuration: each package and firmware file has its licence texts in the image's /etc/licenses, file
      # by file, and the image holds the licence list made for it (system.build.licenseCheck); and the check fails on
      # a tree that lacks one file of a package's texts while the others are there
      licenses =
        pkgs.runCommand "check-licenses"
          {
            nativeBuildInputs = [ pkgs.python3 ];
          }
          ''
            set -euo pipefail
            ${lib.concatMapStrings (s: "cat ${s.config.system.build.licenseCheck}\n") (lib.attrValues systems)}
            mkdir -p without/etc
            cp -r ${card.oos.rootfs.tree}/etc/licenses without/etc/
            ln -s ${card.oos.rootfs.tree}/lib without/lib
            chmod -R u+w without/etc
            rm without/etc/licenses/linux/GPL-2.0
            [ -f without/etc/licenses/linux/COPYING ] && [ -f without/etc/licenses/linux/Linux-syscall-note ]
            if python3 ${../scripts/inventory.py} check ${card.system.build.inventory} ${card.oos.name} without > out.txt; then
              cat out.txt; echo "the check passed a tree without linux/GPL-2.0"; exit 1
            fi
            grep -q "^  linux .*: its licence text linux/GPL-2.0 is not in /etc/licenses" out.txt \
              || { cat out.txt; echo "the check did not name linux/GPL-2.0"; exit 1; }
            echo "a tree without linux/GPL-2.0 (linux/COPYING and linux/Linux-syscall-note there) fails the check, naming it"
            touch $out
          '';
    in
    {
      checks = {
        inherit images licenses;

        dram-init = import ../tests/dram-init.nix {
          hostPkgs = pkgs;
          system = systems.mho98-card;
        };

        # every package of the inventory has its source in the bundle (packages.sources), without fetching it
        sources = config.packages.sources.check;

        flash-card = import ../tests/flash-card.nix {
          hostPkgs = pkgs;
          flashCard = config.apps.flash-card.program;
          backupCard = config.apps.backup-card.program;
          sdImage = card.system.build.sdImage;
          inherit (card.oos) name;
        };

        flash-card-system-conf = import ../tests/flash-card-system-conf.nix {
          hostPkgs = pkgs;
          flashCard = config.apps.flash-card.program;
          sdImage = card.system.build.sdImage;
        };

        unit-conf =
          let
            testKey = "  ssh-ed25519   AAAAC3NzaC1lZDI1NTE5AAAAIK9wkc7hZNx4YGFiFCwb6R2JQ6h5rEWatFd4hoWQxibF   TEST key of the unit-conf check";
          in
          import ../tests/unit-conf.nix {
            inherit lib testKey;
            hostPkgs = pkgs;
            default = card;
            # a network key in the image's settings stops the evaluation of the rootfs tree, before any derivation
            # the same with a key that is no network setting evaluates
            otherEvaluates =
              (builtins.tryEval
                (systems.mho98-card.extendModules {
                  modules = [ { oos.unit.extraConf.system.graphics = "cpu"; } ];
                }).config.oos.rootfs.tree.drvPath
              ).success;
            networkRefused =
              lib.genAttrs [ "net.allow" "eth.mac" "remote.ssh" "ssh.password" "usb.net" "ntp" ]
                (
                  k:
                  !(builtins.tryEval
                    (systems.mho98-card.extendModules {
                      modules = [ { oos.unit.extraConf.system.${k} = "on"; } ];
                    }).config.oos.rootfs.tree.drvPath
                  ).success
                );
            variant =
              (systems.mho98-card.extendModules {
                modules = [
                  {
                    oos.unit.limits = {
                      channels = 2;
                      la = false;
                      afg = false;
                    };
                    oos.unit.extraConf.system = {
                      graphics = "cpu";
                      backlight = 80;
                      "acq.compress" = true;
                    };
                    oos.features.ssh.authorizedKeys = [ testKey ];
                  }
                ];
              }).config;
          };

        demo-serve = import ../tests/demo-serve.nix {
          hostPkgs = pkgs;
          demo = config.apps.demo.program;
        };

        # OOS's GPU helper against the CPU picture on Mesa's llvmpipe (in place of OOS's gpu/test-host.sh)
        oos-gpu-host = import ../tests/oos-gpu-host.nix {
          hostPkgs = pkgs;
          inherit (side.system.build.oos) src;
          ui = side.system.build.oos.ui-native;
        };

        check-kconfig = import ../tests/check-kconfig.nix { hostPkgs = pkgs; };

        side-install-roundtrip = import ../tests/side-install-roundtrip.nix {
          hostPkgs = pkgs;
          installRecovery = config.apps.install-recovery.program;
          restoreRecovery = config.apps.restore-recovery.program;
          switchCard = config.apps.switch-card.program;
        };

        gel-install = import ../tests/gel-install.nix {
          hostPkgs = pkgs;
          inherit side card;
          later = (laterBuild systems.mho98-side-install).config;
          inherit (systems.mho98-side-install._module.specialArgs.pkgsStatic) busybox;
        };

        update-keys = import ../tests/update-keys.nix {
          hostPkgs = pkgs;
          default = side;
          variant =
            (systems.mho98-side-install.extendModules {
              modules = [
                {
                  oos.update.trustedKeys = lib.filter (l: l != "" && !lib.hasPrefix "#" l) (
                    lib.splitString "\n" (builtins.readFile ../tests/update-keys/TEST-ONLY-update.pub)
                  );
                }
              ];
            }).config;
        };

        image-manifest = import ../tests/image-manifest.nix {
          hostPkgs = pkgs;
          tools = side.system.build.oos.bringup-tools;
          system = side;
        };

        # the offline vendor.bin decoder on a synthetic container it builds itself (nix/scripts/vendor-bin.py)
        vendor-bin = pkgs.runCommand "check-vendor-bin" { } ''
          ${config.apps.vendor-bin.program} --self-test > $out
        '';

        # the census classifier on a synthetic table and census it builds itself (nix/scripts/adc-census-compare.py)
        adc-census-compare = pkgs.runCommand "check-adc-census-compare" { } ''
          ${config.apps.adc-census-compare.program} --self-test > $out
        '';

        # the stock comparison against a fake stock system on a local port (nix/scripts/adc-stock-compare.py)
        adc-stock-compare = pkgs.runCommand "check-adc-stock-compare" { } ''
          ${config.apps.adc-stock-compare.program} --self-test > $out
        '';

        dtbs-check = import ../tests/dtbs-check.nix {
          inherit lib;
          hostPkgs = pkgs;
          system = systems.mho98-card;
        };

        dtb-vop-links = import ../tests/dtb-vop-links.nix {
          inherit lib;
          hostPkgs = pkgs;
          dtbs = [
            side.system.build.dtb
            card.system.build.dtb
          ];
        };

        compare-release = import ../tests/compare-release.nix {
          hostPkgs = pkgs;
          system = systems.mho98-side-install;
        };

        # OOS's behaviour with our patches against the unpatched tree (in place of OOS's tools/compare-base.sh)
        compare-base = import ../tests/compare-base.nix {
          hostPkgs = pkgs;
          new = side.system.build.oos;
          base =
            (systems.mho98-side-install.extendModules {
              modules = [ { oos.source.patches = lib.mkForce [ ]; } ];
            }).config.system.build.oos;
          board = side.oos.board.family;
        };

        # the comparison of the app scope-binaries on two builds of the patched tree, the second with a line added at
        # the top of six files of the three programs (nix/tests/scope-binaries/moved-lines.patch): every program the
        # same, so the builds are deterministic and the panic places moved by the line are left out (OOS's ADR 0068)
        scope-binaries =
          let
            moved =
              (systems.mho98-side-install.extendModules {
                modules = [
                  { oos.source.patches = lib.mkAfter [ ../tests/scope-binaries/moved-lines.patch ]; }
                ];
              }).config;
            compare = pkgs.callPackage ../pkgs/scope-binaries.nix {
              base = side.system.build.oos.scope-binaries;
              this = moved.system.build.oos.scope-binaries;
              baseName = "the patched tree";
              thisName = "the patched tree with nix/tests/scope-binaries/moved-lines.patch";
            };
          in
          pkgs.runCommand "check-scope-binaries" { } ''
            ${lib.getExe compare} | tee $out
            [ "$(grep -c '^SAME ' $out)" = 3 ]
          '';

        uboot-display = import ../tests/uboot-display.nix {
          hostPkgs = pkgs;
          inherit (card.system.build) uboot;
        };

        uboot-pmic = import ../tests/uboot-pmic.nix {
          inherit lib;
          hostPkgs = pkgs;
          system = systems.mho98-card;
        };

        uboot-usb-keyboard = import ../tests/uboot-usb-keyboard.nix {
          inherit lib;
          hostPkgs = pkgs;
          system = systems.mho98-card;
        };

        uboot-netconsole = import ../tests/uboot-netconsole.nix {
          inherit lib;
          hostPkgs = pkgs;
          system = systems.mho98-card;
        };

        uboot-ramboot-trace = import ../tests/uboot-ramboot-trace.nix {
          inherit lib;
          hostPkgs = pkgs;
          system = systems.mho98-card;
        };

        uboot-ums = import ../tests/uboot-ums.nix {
          inherit lib;
          hostPkgs = pkgs;
          system = systems.mho98-card;
        };

        ram-boot-mock = import ../tests/ram-boot-mock.nix { hostPkgs = pkgs; };

        # the tools `nix run .#ram-boot` runs, built: xrock with its patch, whose context lines keep the CRLF of
        # upstream's rock.h (a patch rewritten with LF line ends no longer applies)
        xrock = pkgs.callPackage ../pkgs/xrock { };

        pcie-gen2 = import ../tests/pcie-gen2.nix {
          hostPkgs = pkgs;
          system = systems.mho98-card;
        };

        qemu-boot-logic = import ../tests/boot-logic.nix {
          hostPkgs = pkgs;
          system = systems.qemu-virt;
        };
        qemu-userland = import ../tests/userland.nix {
          hostPkgs = pkgs;
          inherit lib;
          system = systems.qemu-virt;
          update = laterBuild systems.qemu-virt;
          stockPackage = "${side.system.build.updatePackage}/${side.oos.name}.oosupd";
        };
        qemu-oosdata = import ../tests/oosdata.nix {
          hostPkgs = pkgs;
          system = systems.qemu-virt;
        };
      }
      # KVM for x86_64 needs an x86_64 host
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
        vm-x86 = import ../tests/vm-x86.nix {
          hostPkgs = pkgs;
          inherit lib;
          system = systems.qemu-x86;
          update = laterBuild systems.qemu-x86;
          vm = config.apps.vm-x86.program;
        };
        vm-x86-network = import ../tests/vm-x86-network.nix {
          hostPkgs = pkgs;
          vm = config.apps.vm-x86.program;
        };
        vm-x86-usb = import ../tests/vm-x86-usb.nix {
          hostPkgs = pkgs;
          vm = config.apps.vm-x86.program;
        };
        vm-x86-dev-access =
          let
            # a key pair made for this check alone: a test key that opens nothing but its VM
            testKey = pkgs.runCommand "dev-access-test-key" { nativeBuildInputs = [ pkgs.openssh ]; } ''
              mkdir $out
              ssh-keygen -q -t ed25519 -N "" -C test@vm-x86-dev-access -f $out/id
            '';
            withDevAccess =
              devAccess: name: systems.${name}.extendModules { modules = [ { oos.devAccess = devAccess; } ]; };
            variant = withDevAccess {
              enable = true;
              authorizedKeysFile = "${testKey}/id.pub";
              allow = [ "10.0.2.2" ];
            };
            names = [
              "qemu-x86"
              "mho98-card"
              "mho98-side-install"
            ];
            warns = c: lib.any (lib.hasPrefix "oos.devAccess:") c.warnings;
            # the check's own key: its warning is asserted (variantWarns), not printed at every evaluation
            quiet =
              name: ((variant name).extendModules { modules = [ { warnings = lib.mkForce [ ]; } ]; }).config;
            evaluates = c: (builtins.tryEval c.config.system.build.initramfs.drvPath).success;
          in
          import ../tests/vm-x86-dev-access.nix {
            inherit lib testKey;
            hostPkgs = pkgs;
            vm = lib.getExe (pkgs.callPackage ../pkgs/vm-x86.nix { system = quiet "qemu-x86"; });
            variantTrees = lib.genAttrs names (n: (quiet n).oos.rootfs.tree);
            defaultTrees = lib.genAttrs names (n: systems.${n}.config.oos.rootfs.tree);
            variantWarns = warns (variant "qemu-x86").config;
            defaultWarns = warns systems.qemu-x86.config;
            zeroWarns =
              let
                w =
                  lib.concatStrings
                    (withDevAccess {
                      enable = true;
                      authorizedKeysFile = "${testKey}/id.pub";
                      allow = [
                        "0.0.0.0/0"
                        "::/0"
                      ];
                    } "qemu-x86").config.warnings;
              in
              lib.hasInfix "any IPv4 source (0.0.0.0/0)" w && lib.hasInfix "any IPv6 source (::/0)" w;
            # a prefix the firewall would leave out stops the build of the file
            badAllow =
              pkgs.testers.testBuildFailure
                (withDevAccess {
                  enable = true;
                  authorizedKeysFile = "${testKey}/id.pub";
                  allow = [
                    "10.0.2.2"
                    "192.0.2.0/"
                  ];
                } "qemu-x86").config.oos.rootfs.files."/etc/oos-ssh/dev-access".source;
            refused = {
              "without a key" =
                !evaluates (
                  withDevAccess {
                    enable = true;
                    allow = [ "10.0.2.2" ];
                  } "qemu-x86"
                );
              "without allow" =
                !evaluates (
                  withDevAccess {
                    enable = true;
                    authorizedKeysFile = "${testKey}/id.pub";
                  } "qemu-x86"
                );
              "with an empty allow" =
                !evaluates (
                  withDevAccess {
                    enable = true;
                    authorizedKeysFile = "${testKey}/id.pub";
                    allow = [ ];
                  } "qemu-x86"
                );
              "with onlink6" =
                !evaluates (
                  withDevAccess {
                    enable = true;
                    authorizedKeysFile = "${testKey}/id.pub";
                    allow = [ "onlink6" ];
                  } "qemu-x86"
                );
            };
          };
        # the run script of qemu-x86's test variant (hostapd, iw, oos-ui's unit tests in its image)
        vm-x86-wlan = import ../tests/vm-x86-wlan.nix {
          hostPkgs = pkgs;
          vm = lib.getExe (
            pkgs.callPackage ../pkgs/vm-x86.nix {
              system =
                (systems.qemu-x86.extendModules {
                  modules = [ ../tests/vm-x86-wlan-guest.nix ];
                }).config;
            }
          );
        };
      }
      // side.system.build.oos.checks
      // import ../tests/oos-behaviour.nix {
        hostPkgs = pkgs;
        inherit (side.system.build.oos) src;
        ui = side.system.build.oos.ui-native;
      };
    };
}
