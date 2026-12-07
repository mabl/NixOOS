# Common tasks. Every build runs through nix-output-monitor (nom); plain `nix build .#<output>` works the same.

default:
    @just --list

# side-install bundle: boot image, signed update package, install file for the stock updater
side-install:
    nom build .#side-install -o result-side-install

# full card image (zstd), its layout and checksum
card:
    nom build .#card -o result-card

# kernel, device tree and modules of the MHO900
kernel:
    nom build .#kernel .#dtb .#kernel-modules

# U-Boot and TF-A of the full card
uboot:
    nom build .#uboot

# one flake output by name, linked as result-<output>
build output:
    nom build .#{{output}} -o result-{{output}}
    @echo "built: result-{{output}} -> $(readlink result-{{output}})"
    @if [ -d result-{{output}} ]; then ls result-{{output}}; fi

# every check of this system (device tree schema and QEMU tests included; they take several minutes; vm-x86 needs KVM)
check:
    #!/usr/bin/env bash
    set -euo pipefail
    system=$(nix eval --raw --impure --expr builtins.currentSystem)
    list=$(nix eval --raw ".#checks.$system" --apply 'cs: toString (builtins.attrNames cs)')
    read -ra names <<< "$list"
    [ "${#names[@]}" -gt 0 ] || { echo "no checks found for $system" >&2; exit 1; }
    nom build --no-link "${names[@]/#/.#checks.$system.}"

# the whole flake check
flake-check:
    nix flake check -L

# build every part of the images a second time (kernel, programs, Mesa, U-Boot, ... images) and compare bit for bit
[positional-arguments]
reproducible *args:
    nix run .#check-reproducible -- "$@"

# format the Nix files
fmt:
    nix fmt

# shell with nom, dtc, U-Boot tools, rkdeveloptool, QEMU
shell:
    nom develop

# shell for working on OOS: OOS's pinned Rust, python3, OOS_BOARD=mho (run it in an OOS checkout)
[no-cd]
oos-shell:
    nom develop {{justfile_directory()}}#oos

# OOS on this computer with demo signals: http://localhost:8080/, SCPI 5555, HiSLIP 4880 (options: --web-port, --store-dir, --offline, ...)
[positional-arguments]
demo *args:
    nom build .#demo-run -o result-demo-run
    ./result-demo-run/bin/oos-demo "$@"

# oos-ui built for this computer (what `demo` runs; `oos-ui` is the scope's static aarch64 build)
oos-ui-native:
    nom build .#oos-ui-native -o result-oos-ui-native
    @echo "built: result-oos-ui-native/bin/oos-ui"
    @echo "run:   result-oos-ui-native/bin/oos-ui --serve [--web-port 8080] [--store-dir DIR], then open http://localhost:8080/"
    @echo "       (just demo does the same with a store folder of its own)"

# the whole OOS system natively on x86_64 in QEMU with KVM: http://127.0.0.1:18080/, SCPI 15555 (options: --headless, --reset, --state-dir, ...)
[positional-arguments]
vm *args:
    nom build .#vm-x86-run -o result-vm-x86-run
    ./result-vm-x86-run/bin/vm-x86 "$@"
