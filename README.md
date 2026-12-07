# NixOOS: OOS for the Rigol MHO900, built with Nix

NixOOS builds two images for the [OOS](https://github.com/dekajoule/oos) oscilloscope userland on the Rigol MHO900
(MHO934, MHO954, MHO984, MHO98) using Nix and flake-parts. The operating system and applications are built from
source; the full card defaults to Rockchip’s prebuilt DDR firmware, and acquisition requires files from the instrument.

- **Side-install**: an OOS boot image for the `recovery` partition of the stock SD card, started by the stock loader,
  plus OOS's signed update package and the install file for the stock updater.
- **Full card**: a complete SD card image with a mainline boot chain (TF-A v2.16.0, U-Boot v2026.10) after
  Rockchip's own DDR init (the one vendor binary: the stock card runs an older version of it; U-Boot's open DRAM init
  is selectable; U-Boot is built to initialise the built-in panel itself and to take a USB keyboard on a front port at
  its prompt), a GPT, the OOS image with a rollback copy and boot counting.

Both run the latest stable Linux from nixpkgs (7.3.x) with a small patch set, OOS's initramfs and OOS's programs.
NixOOS is a **technology demonstration**, not a replacement for the stock firmware or a validated measurement
instrument. Automatic acquisition is off by default on the MHO900.

Hardware testing is limited to one MHO984, booted from RAM over USB. Both DRAM initialization chains, the panel,
Linux, PCIe and the FPGA have run. OOS's own acquisition start and live UI have run on CH4 without a stock recording,
including trigger and vertical controls, selected time bases and depths up to 1M points, and a 60-minute acquisition
soak. Measurement accuracy across all ranges, cold starts, other channels and hardware variants remain unverified.
Neither installation method has been tested from a physical card. See [hardware status](docs/bringup.md) for the
individual results and limitations.

## Roadmap

- Resolve CH4's calibration discrepancies, test cold starts, power-off and remaining acquisition controls before
  enabling automatic acquisition by default.
- Verify side-install on a stock-card copy, then the full boot chain, memory stability, updates and rollback on a
  spare card. Measure PCIe throughput before considering the optional Gen2 mode.
- Extend acquisition coverage beyond CH4 and the supported timing and vertical settings; investigate remaining
  hardware gaps and submit suitable patches upstream.

Detailed tests and open questions live in [hardware status](docs/bringup.md) and [mainline gaps](docs/mainline-gaps.md).

## Prerequisites

- Nix with flakes (`experimental-features = nix-command flakes`), on `x86_64-linux` or `aarch64-linux`; the scope's
  aarch64 programs are cross-built on x86_64.
- Time and disk: there is no binary cache for this repository's outputs. The kernel, U-Boot, TF-A, Mesa, the Rust
  programs and everything else defined here build locally on first use (nixpkgs' compilers and libraries come from
  cache.nixos.org where it has them). The first build is long; the build inputs of `card`, `side-install` and
  `oos-ui-native` take about 10 GiB of Nix store (measured on x86_64-linux), plus room for the builds themselves.
- `/dev/kvm`: required for the checks `vm-x86*` (the `kvm` system feature); `nix run .#vm-x86` uses it when it can and
  runs emulated, much slower, without it.
- `just` and nix-output-monitor (nom) come from `nix develop`; without them, `nix build .#<output>` or
  `nix run .#build -- <output>` (nom included).

## Quick start

```sh
nix develop                 # nom, just, jq, dtc, U-Boot tools, rkdeveloptool, QEMU, the formatter
just side-install           # result-side-install/: .img, info.txt, .oosupd, MHO900_OOS_Install.GEL, SHA256SUMS
just card                   # result-card/: mho98-card.img.zst, its .img.sha256, layout.json, partitions.txt
just check                  # every check of this system: images, card tools, OOS's tests, QEMU tests (see Checks)
```

Builds go through [nix-output-monitor](https://github.com/maralorn/nix-output-monitor); `nix build .#side-install`
or `nix run .#build -- card` do the same without `just`.

Cards (in a reader, unmounted, as a user who may write the device; check the device name with `lsblk` before every
write). First, always, a whole backup of the stock card (`/dev/sdX`), kept in two places:

```sh
nix run .#backup-card -- /dev/sdX stock-card.img       # the image, its SHA-256 and the card's identity record
```

Side-install, on the stock card or a clone of it (the tools ask nothing: each is a dry run until `--execute`):

```sh
nix run .#install-recovery -- /dev/sdX --fallback-stock --execute   # OOS into recovery; saves backups/recovery-<date>.bin
nix run .#switch-card -- oos /dev/sdX --execute                     # start OOS instead of stock
nix run .#switch-card -- stock /dev/sdX --execute                   # back: stock starts again
nix run .#restore-recovery -- /dev/sdX backups/recovery-<date>.bin --execute   # and the stock recovery back
```

Full card, on a spare card (`/dev/sdY`; the stock card is put aside and never written):

```sh
nix run .#flash-card -- --from-backup stock-card.img /dev/sdY      # asks before writing
nix run .#flash-card -- --from-backup stock-card.img --system-conf my-system.conf /dev/sdY   # with network settings
```

Details: [docs/flashing.md](docs/flashing.md).

Before any card: the full card's boot chain started from RAM on the scope, over its rear USB port, with nothing
written to any card (stock Android with network ADB on; [docs/bringup.md](docs/bringup.md), "How to RAM boot"):

```sh
nix run .#ram-boot -- <scope-ip>                                    # asks before resetting the scope into mask ROM
nix build .#boot-image-card -o result-boot-image                    # the boot image (not .#card, the compressed disk image)
nix run .#ram-boot -- --boot result-boot-image/mho98-card.img <scope-ip>   # the whole OOS system from RAM: U-Boot fetches
                                                                           # the image by TFTP from this computer, booti
nix run .#ram-boot -- --ums <scope-ip>                              # the card in the scope as a USB disk of this computer:
                                                                    # then flash-card on the /dev/sdX it names (as root)
```

The boot loader writes nothing in the first two modes; what OOS itself writes once up (oosdata, the boot selector of
the side-install) is in [docs/bringup.md](docs/bringup.md), "How to RAM boot". With `--ums` this computer can write
the card in the scope: the tool does not initiate card writes; U-Boot's gadget writes the sectors the host sends
(`ums_write_sector` → `blk_dwrite`), so what writes is what you run on the disk: `flash-card` with its guards (a copy
of the stock card only with `--replace-stock-copy`, the stock card's identity record and a typed phrase:
[docs/flashing.md](docs/flashing.md)); `dd` bypasses every guard.

### Updating a scope

Once OOS runs, it updates itself: upload the package on OOS's web page (`http://<scope>:8080/update`) or run
`oos-update install FILE.oosupd` on the scope. `nix build .#update-package` is the side-install's package,
`nix build .#card-update-package` the full card's. A package is bound to its boot backend (signed targets
`mho900-recovery` and `mho900-uboot`): each card refuses the other's before anything is written, and
`oos-update verify FILE.oosupd` says which kind a file is. Builds sign with OOS's public community key and trust OOS's
keys. With a key of your own (`oos-update keygen`), a configuration trusts it through `oos.update.trustedKeys`, and
`nix run .#sign-update -- [--gel] CONFIG KEY OUT` signs that configuration's image with it, the private key staying
outside the Nix store (`--gel`: the stock updater's install file). Details: [docs/flashing.md](docs/flashing.md).

### OOS on this computer, without a scope

```sh
nix run .#demo              # or: just demo; open http://localhost:8080/ (SCPI on 5555, HiSLIP on 4880)
nix run .#demo -- --web-port 18080 --scpi-port 15555 --hislip-port 14880 --offline --store-dir ./oos-demo
```

The patched OOS user interface (`oos-ui --serve`, package `oos-ui-native`, `OOS_BOARD=mho`) built for this computer
(`x86_64-linux` or `aarch64-linux`; macOS is not a system of this flake, OOS's own `cargo run` works there): demo
signals behind OOS's web remote, SCPI and HiSLIP. Setups, CSV and screenshots go to `--store-dir`, by default
`$XDG_STATE_HOME/oos-demo` (`~/.local/state/oos-demo`), made if missing. Nothing needs root or writes to the Nix
store; changed System settings and a web upload of an update go to fixed files `/tmp/oos-*` (as on a scope without its
data partition). The listeners take every network interface and are announced over mDNS: anyone on the LAN can
reach the demo. `just oos-ui-native` builds only the program (`result-oos-ui-native/bin/oos-ui`).

### The whole OOS system in a virtual machine

```sh
nix run .#vm-x86            # or: just vm; web remote http://127.0.0.1:18080/, SCPI 127.0.0.1:15555
nix run .#vm-x86 -- --headless --reset -- -m 4096       # serial console only, a fresh card, extra QEMU arguments
```

The MHO900's whole OOS system (configuration `qemu-x86`: kernel, initramfs, rcS, `/oos`, oos-ui, web remote, SCPI,
updates) built natively for x86_64 and started in QEMU with KVM; oos-ui listens a few seconds after the run script
starts, most of that spent making the card copy. The card is a writable copy of the card image in
`$XDG_STATE_HOME/oos-vm-x86` (`--state-dir`), kept between starts; the run script loads the image in its `oos-image`
into QEMU, so an update installed through the web page or `oos-update install` is what starts after a reboot. OOS's
screen is in a window when there is a display (`--window`, `--headless`), scaled to the window's size; Ctrl-Alt-G
releases the pointer the window has grabbed. The serial console is the terminal (Ctrl-A x ends the machine). The ports
listen on 127.0.0.1 only (`--web-port`, `--scpi-port`, `--hislip-port`, `--ssh-port`). No acquisition hardware: OOS
runs as on a scope whose FPGA is not brought up. The app (and its check) exists on `x86_64-linux` hosts only; without
access to `/dev/kvm` it runs emulated there, many times slower.

### Working on OOS

`nix develop .#oos` is a shell with the Rust that OOS pins (`rust-toolchain.toml` of the `oos` input: rustfmt,
clippy, rust-analyzer, the scope's `aarch64-unknown-linux-musl` target), python3, git, jq and `OOS_BOARD=mho`. Cargo
runs offline: its `CARGO_HOME` is the shell's own (`$XDG_CACHE_HOME/oos-devshell/cargo`), whose config takes OOS's
only crates.io dependency (`libc`) from the pinned lock files; `unset CARGO_HOME` for crates those do not have. In a
checkout with this repository's patches (`jq` is in both dev shells):

```sh
git clone -b oos-mho https://github.com/dekajoule/oos && cd oos
git checkout "$(nix flake metadata --json /path/to/this/repo | jq -r .locks.nodes.oos.locked.rev)"
git am /path/to/this/repo/patches/oos/0*.patch          # the series, in order
nix develop /path/to/this/repo#oos                      # or: just -f /path/to/this/repo/justfile oos-shell
(cd ui && cargo run --release -- --serve)               # as nix run .#demo
(cd hal && cargo test)                                  # OOS's host tests; the flake's oos-* checks run every layer
```

Three of OOS's development tools are apps here, built from the patched tree (OOS's scripts are not run):

```sh
nix run .#scope-binaries        # SAME/DIFFERENT per program, both SHA-256; exit 1 when one differs
nix run .#perf-guard            # on a computer that does nothing else; stops at the first guard that fails
nix run .#stress-tests -- 2     # ROUNDS (default 5); names every test that failed, with its count; minutes
```

- `scope-binaries` (OOS's `tools/scope-binaries.sh`, its ADRs 0041 and 0068): `oos-ui`, `oos-fpgad` and `oos-update`
  of `mho98-side-install`, built for the scope as for the image but without the places of their panics and their
  symbol table (`-Zlocation-detail=none`, `-Cstrip=symbols`, the tree's path replaced by `/oos`;
  `system.build.oos.scope-binaries`), against the same configuration from the unpatched `oos` input, byte for byte.
  The patches change all three, as expected. Another OOS revision as base is not offered (it would need a second
  flake input).
- `perf-guard` (OOS's `tools/perf-guard.sh`, layer `speed`) and `stress-tests` (`tools/stress-tests.sh`) run test
  executables Nix built with the checks' toolchain and vendored crates (`cargo test --no-run`,
  `system.build.oos.test-binaries`; `perf-guard`'s in release) on this computer, not in a build: timing means
  something only there, and the result is never cached. Each runs in its package's folder of a writable copy of the
  patched tree, mounted with bubblewrap (a user namespace) at the path it was built in, with the environment of the
  `oos-test-*` checks. Both run family `dho` (as OOS's scripts, without `OOS_BOARD`; hal's equivalence guards exist
  only there) and `mho`. `stress-tests` runs every test executable of a crate in every round, also after one failed.

`nix build .#oos-src` is the patched tree itself (read-only, no git history). OOS's `ui/.cargo/config.toml` and
`fpgad/.cargo/config.toml` only configure the scope's target: host builds take no notice of them, and
`cargo build --target aarch64-unknown-linux-musl` builds for the scope with the toolchain's `rust-lld`. The images'
Nix-built packages keep these files too (each crate's target CPU, the static C runtime), linked with the Nix cross
compiler instead of `rust-lld`.

## What there is to build and run

`just` recipes (`just --list`):

| Recipe | What |
|---|---|
| `side-install`, `card` | the two products, linked as `result-side-install`, `result-card` |
| `kernel`, `uboot` | the MHO900's kernel, device tree and modules; U-Boot with TF-A for the full card |
| `oos-ui-native` | oos-ui for this computer, linked as `result-oos-ui-native`; prints how to start it |
| `build OUTPUT` | any flake output by name, linked as `result-OUTPUT`; prints the link and lists it |
| `check`, `flake-check` | the checks (below); `nix flake check -L` |
| `reproducible` | `nix run .#check-reproducible`: every part of both MHO configurations (kernel, DTB, modules, both initramfs archives, the OOS programs, the userland programs, Mesa, U-Boot, TF-A, boot images, update packages, GEL, card image) built a second time (`--rebuild`) and compared bit for bit; a difference keeps both outputs and gets a diffoscope report |
| `demo`, `vm` | build the run script with nom (packages `demo-run`, `vm-x86-run`), then start it, arguments passed on |
| `default` (plain `just`) | lists the recipes |
| `shell`, `oos-shell`, `fmt` | `nom develop`; `nom develop .#oos` in the current directory; `nix fmt` |

Packages (`nix build .#<name>`; built from the configurations `mho98-side-install` and `mho98-card`):

| Group | Package | What |
|---|---|---|
| images | `side-install` | boot image for `recovery` with its `info.txt`, update package, `.GEL`, `SHA256SUMS` |
| | `card` (= `default`) | full card: `mho98-card.img.zst`, `.img.sha256`, `layout.json`, `partitions.txt` |
| | `boot-image-card`, `boot-image-side-install` | the boot images alone (`mho98-card.img`, `mho98-side-install.img`, with `info.txt`): what `nix run .#ram-boot -- --boot` takes; `card` is the compressed disk image, not this |
| | `update-package`, `card-update-package` | the signed `.oosupd` of the side-install and of the full card |
| | `gel` | `MHO900_OOS_Install.GEL` for the stock updater |
| parts | `kernel`, `kernel-config`, `kernel-modules` | the kernel, its checked `.config`, its modules |
| | `dtb`, `card-dtb` | the device tree of the side-install and of the full card |
| | `initramfs` | the side-install's initramfs |
| | `uboot`, `tf-a` | `idbloader.img` and `u-boot.itb` (with TF-A), and the mask ROM stages `u-boot-rockchip-usb47[12].bin` binman packs beside them; TF-A's BL31 alone |
| | `uboot-ram-boot`, `uboot-ram-boot-prompt`, `uboot-ram-boot-ums` | the RAM-only U-Boots `nix run .#ram-boot` uploads (`oos.uboot.ramOnly`): no boot order for SPL, no card access in their environment, no USB host, the console also over Ethernet (`oos.uboot.netconsole`, UDP 6666); `print-and-reset` prints and resets, `prompt` (for `--boot`) stops at its prompt for the tool, which has it fetch an OOS image by TFTP and `booti` it, `ums` (for `--ums`) is the prompt with U-Boot's mass storage gadget on the rear port, so that the card in the slot becomes a USB disk of the computer; never on a card |
| | `mesa-panfrost` | Mesa with only Panfrost, for the GPU helper |
| OOS | `oos-ui`, `oos-fpgad` | static aarch64 (musl), for the scope: oos-ui; `oos-fpgad`, `oos-update`, `mho-poll` |
| | `oos-hw`, `oos-gpu` | the small C helpers (`oos-hw`, `oos-usbmode`, static); the GPU helper (glibc, Mesa) |
| | `oos-rootfs-files` | OOS's initramfs tree and the board's files, as they go into the image |
| | `oos-tools` | host tools: `oos-bootimg`, `oos-card-install`, `oos-build-gel`, `oos-switch`; OOS's bring-up and test tools for a scope: `oos-device-test`, `oos-scpi-validate`, `oos-sim-validate`, `oos-mho-check`, `oos-mho-settings`, `oos-mho-setup`, `oos-sdcard-layout`, `oos-image-manifest`, `oos-ssh-keys`, `oos-device-deploy` (OOS's `tools/<name>.py` and `device-deploy.sh`, with ssh, adb and pyserial; `nix shell .#oos-tools`) |
| | `oos-system-conf-check` | checks a `system.conf` with OOS's own parsers (`nix run .#oos-system-conf-check -- FILE`) |
| | `oos-update-tool` | host `oos-update`: pack, sign, verify update packages |
| | `oos-ui-native` | oos-ui built for this computer (glibc, `OOS_BOARD=mho`): what `nix run .#demo` runs |
| | `oos-src` | the patched OOS tree |
| inventory | `inventory` | `inventory.json`, `inventory.md`: every package in both images (initramfs files, linked libraries, crates, GPU archive, kernel, U-Boot, TF-A) with version, licence, homepage, source, and its licence text in `/etc/licenses`; `licenses/<configuration>.md`: each image's `/etc/licenses/THIRD-PARTY-LICENSES.md` |
| | `sources` | the corresponding source of both images, to pass on with them: every inventory package's source archive and patches, this repository at its revision, every flake input, `flake.lock`; `SOURCES.md` and `sources.json` map each package to its files, `SHA256SUMS` (about 680 MiB) |
| run scripts | `demo-run`, `vm-x86-run` | the scripts of the apps `demo` and `vm-x86` (`x86_64-linux` only), as packages |

`oos-ui` is the program that goes into the image; `oos-ui-native` is the same source built for the build host, to run
with `--serve` here.

Apps (`nix run .#<name> -- ...`):

| App | What |
|---|---|
| `build` | `nom build .#<output>`, without a dev shell |
| `backup-card` | copy a whole card to an image file, with its SHA-256 and the card's identity record (first, always); `--identity-only` records a card alone |
| `install-recovery` | side-install: put OOS into `recovery` (dry run without `--execute`) |
| `switch-card` | side-install: choose what the stock loader boots (`show`, `oos`, `stock`) |
| `restore-recovery` | side-install: put the saved recovery back |
| `flash-card` | full card: write the image and the unit's `/rigol` data from a stock backup; a copy of the stock card only with `--replace-stock-copy`, the stock card's identity record and a typed phrase ([docs/flashing.md](docs/flashing.md)) |
| `ram-boot` | full card: start its boot chain on the scope from RAM over USB, nothing written to any card by the tool; `--boot IMAGE` starts the whole OOS system of a boot image, fetched by U-Boot over TFTP from this computer; `--ums` makes the card in the scope a USB disk of this computer, for `flash-card` or `dd` ([docs/bringup.md](docs/bringup.md), "How to RAM boot") |
| `vendor-bin` | decode a copy of the unit's `vendor.bin` offline, with the adjacent DNA log or an explicit DNA; `--self-test` uses synthetic data only |
| `adc-census-compare` | class each write of the stock ADC bootstrap (its table as CSV) against a census of the unit's ADC registers (OOS 0029) as equal, differs, live: not comparable (its two back-to-back reads differ), settles at each power-up: not comparable (ADC 0's `0x37`), not read or not readable, with counts; never prints a word of either; `--self-test` uses synthetic data only |
| `adc-stock-compare` | compare a census of the unit's ADC registers (OOS 0038's census 4 with CH4 alone, or census 3) with the stock system's own `:CALibration:ADC:REG?` over its raw SCPI port (or saved replies), through the owner's per-register mask file: equal, differ, live, ambiguous (reply equals the mask), not read, counts and addresses only; queries only, CH4 alone checked (`--set-ch4-alone` sets it and puts the display states back, best effort, exit 1 when they do not read back); never the OTP/fuse group; `--self-test` against a fake stock system |
| `sign-update` | sign a configuration's image with your own key: update package or (`--gel`) install file |
| `check-reproducible` | every part of the images built a second time and compared bit for bit (`just reproducible`) |
| `scope-binaries` | whether the OOS patches change the programs that run on the scope at all (below) |
| `perf-guard` | OOS's performance guards on this computer (below) |
| `stress-tests` | OOS's tests of all four crates `ROUNDS` times next to busy processes (below) |
| `demo` | oos-ui on this computer with demo signals |
| `vm-x86` | the whole OOS system in QEMU with KVM (`x86_64-linux` only) |

Dev shells: `default` (`nix develop`) and `oos` (`nix develop .#oos`), above.

## Checks

Everything that can be verified without hardware. `just check` builds every check of the host's system with
nix-output-monitor; `nix flake check -L` (`just flake-check`) builds the same and also evaluates every other output
(`--all-systems` evaluates the other system too).

- `sources`: every package of the inventory has its source in `packages.sources` (named if not), and the check
  names such a package; without fetching or copying any source.
- `licenses`: in the image of every configuration each package and firmware file has a licence text of its own
  in `/etc/licenses` (named if not), every file of it there, and `/etc/licenses/THIRD-PARTY-LICENSES.md` is the list
  made for it; a tree without one file of a package's texts fails.
- `images`: both update packages (signature, a target per backend) and boot images; the assembled MHO card image
  (GPT, every placed part, start counter, no eFuse magics in the boot region).
- `dram-init`: the full card's DRAM init in both modes: Rockchip's DDR init in `idbloader.img` byte for byte and no
  TPL of U-Boot's own (the default), none of it with `open` and U-Boot's TPL built; the configurations differ only in
  the TPL; no eFuse magics in either `idbloader.img`.
- `flash-card`, `side-install-roundtrip`: the card tools on image files (`flash-card` also its `--replace-stock-copy`
  guards: the phrase, a target as large as the backup refused). Refusals leave their inputs unchanged;
  install, switch and restore give back the stock card, but for the stock boot copy left in `backup`.
- `flash-card-system-conf`: `flash-card --system-conf` puts the file into the card's `oosdata` filesystem as
  `/system.conf` and changes nothing else; a file with a line OOS's own parsers reject or ignore is refused before
  anything is written.
- `unit-conf`: a configuration with `oos.unit.*` and an SSH key carries exactly the expected `/etc/oos/limits.conf`,
  `/etc/oos/system.conf` and `authorized_keys`; a network key in the image stops the evaluation; values OOS would
  not take and keys that are not bare Ed25519 are refused.
- `gel-install`: the side-install bundle's `.GEL` run as the stock updater runs it, on a fake stock card file (a
  modelled stock system under proot and qemu-user). OOS's shipped `oos-update` refuses a card file, so the shipped
  GEL is checked to refuse it unchanged, and the writing runs use the same packages repacked with an `oos-update`
  built with OOS's `sim` feature (which only lets it accept a file): refusals (no model, the full card's package, a
  foreign card) change nothing; the dry run saves the rescue set; the install, a later build and a reinstall leave
  exactly the expected card.
- `update-keys`: a variant of `mho98-side-install` that trusts only a TEST key (`nix/tests/update-keys/`, public on
  purpose): its sign-update signs with that key and refuses the community key (an existing OUT unchanged) and the key
  itself as OUT; its `oos-update` (build host, and the scope's under qemu-user) takes the test-signed package and
  refuses the community-signed one, the default build's the other way round; its oos-ui carries the key; the GEL from
  `sign-update --gel` verifies with its bundled updater.
- `image-manifest`: OOS's `image-manifest.py` lists the files of both initramfs archives (the GPU helper's too).
- `check-kconfig`: the Kconfig check script on fixtures. `treefmt`: formatting and linting (`nix/flake/formatter.nix`).
- `vendor-bin`, `adc-census-compare`, `adc-stock-compare`: the offline tools' self-tests on synthetic data (the stock
  comparison against a fake stock system on a local port).
- `dtbs-check`: the device tree against the kernel's binding schemas. `pcie-gen2`: the opt-in Gen2 variant applies.
  `dtb-vop-links`: both kernel device trees link VOP-lit to DSI0 and VOP-big to HDMI and have no other VOP link to
  either (G-DISP-6: Linux does not honour status on graph endpoints).
- `uboot-display`: the full card's `u-boot.itb` carries what is meant to light the panel: its control device tree
  describes VOP-lit, DSI0 (and only VOP-lit's link to it: the unused VOP links absent, both ends, as in the kernel's
  trees), the panel and its PWM backlight (no dtc warning on them), U-Boot proper has their
  drivers, and its console goes to the panel too (console multiplexing, `stdout=serial,vidconsole`, 16x32 font).
- `uboot-usb-keyboard`: the full card's `u-boot.itb` carries the USB keyboard at U-Boot's prompt
  (`oos.uboot.usbKeyboard`, on by default): its control device tree enables the front ports' host controller (DWC3 #1
  on u2phy1's OTG port and tcphy1, supplied by `vcc5v0_host`) and leaves the rear port (DWC3 #0) and the EHCI/OHCI
  pairs disabled, with nothing of USB in SPL; U-Boot proper links the xHCI/DWC3, PHY, hub and keyboard drivers, runs
  `usb start` as `preboot` before a 2 s boot delay, and names `usbkbd` in stdin; the U-Boot without the option and
  the RAM-only one have none of it, and differ from the card's in the keyboard's symbols and the boot delay only.
- `uboot-pmic`: the `u-boot.itb` of the full card and of the RAM-only modes sets the RK808's rails as the stock
  loader does (G-PMIC-1): its control device tree has the RK808 on I2C0 with exactly LDO1–8 and SWITCH1–2 (the
  kernel's nodes, LDO4 starting at 3.0 V: the stock LDO selectors), no suspend state (U-Boot 0023: the sleep registers
  are left alone; nor on the kernel's RK808 rails, G-PMIC-2), no buck, no SYR827/SYR828, no IO domain; U-Boot proper
  links the I2C, PMIC and regulator drivers and no command that writes the PMIC, SPL none of it.
- `uboot-netconsole`: the RAM-only U-Boot's `u-boot.itb` carries the console over Ethernet (`oos.uboot.netconsole`,
  on for it, off for the card's; U-Boot 0016/0017, G-NET-3): its control device tree enables the GMAC in RMII on the PHY's
  50 MHz clock with the kernel's reset, supply, pins and PHY address and nothing of it in SPL; U-Boot proper links the
  MAC, generic PHY, clock and regulator drivers and netconsole, with DHCP and ping and no random Ethernet address;
  its environment names `nc` in stdin, stdout and stderr, carries `autoload=no`, `preboot=dhcp`, no `ncip` and no
  `ethaddr` (U-Boot 0019–0021 take the unit's from the card's vendor storage, else the CPU-id one, G-NET-2; the kernel's
  tree has the `ethernet0` alias for it). The card's U-Boot has the GMAC disabled and no network code; a card
  variant with the option differs from the card's in the network's symbols only; `ncip` and `ethaddr` reach the
  environment, a bad address is refused.
- `uboot-ramboot-trace`: the U-Boots built for RAM boots (`oos.uboot.ramOnly` in its three modes, what `nix run .#ram-boot`
  uploads; `oos.uboot.ramBootTrace`, the test-only trace) build, cannot produce a card image, and differ from the
  card's only as meant (the keyboard, the network console, environment file and boot delay; SPL's boot order empty;
  the trace in code only); their environment has no card flow, no card device and no card access, the card's has no
  RAM boot command; the trace patch is absent from the default series. `ram-boot-mock`: the tool against a mock adb
  (dying at the reset), a mock xrock and a fake sysfs: the full run, a failed 0x471 transfer, a wrong model, two
  scopes, a stray Rockchip device, the mask ROM at another port, `--already-in-maskrom`, the arguments, the listener
  for U-Boot's console over Ethernet (the mock xrock's datagrams printed as time-stamped lines; `--no-netconsole`; a
  build without netconsole; the port taken), and `--boot` against a fake of the prompt mode on the network console
  that fetches the image from the tool's TFTP server with tftpy's client (the typed lines, the file byte for byte, the
  image's kind told, the hand-over; U-Boot refusing the image, booti returning, no ready line, no lease, the TFTP port
  taken, images that are none), and `--ums` against the same fake exporting a fake disk onto the fake sysfs (the
  device named with the commands to write it, the session timed or ended by Enter, ctrl-c and reset typed; the
  command refused, no disk appearing, the export ending early). `uboot-ums`: the ums mode's U-Boot has the gadget on
  the rear port as a peripheral, the identity 2207:0010, no USB host, and is otherwise the prompt mode's (its
  environment, SPL, DRAM init); the card's U-Boot has no gadget. The `--ums` scenarios of `ram-boot-mock` also take
  the disk only with the gadget's identity and U-Boot's size at the scope's port, and defer the end while a fake
  mount, holder or process holds it. `qemu-boot-logic` runs the RAM boot's U-Boot command
  itself (raw and RSCE images).
- `compare-release`: the side-install image against OOS's own release image (fetched by its hash).
- `oos-*`: OOS's host checks on the patched tree, the layers of its `tools/check.sh` as one derivation per layer,
  crate and board family (`dho` as regression cover for shared code; `dsp` has no family). check.sh itself is not
  run: cargo and OOS's checker scripts are called directly (`nix/pkgs/oos/checks`). These 39 take about 2.5 minutes
  with `--cores 8`.
  - layer `fmt`: `oos-fmt-<crate>`, `cargo fmt --check` for `hal`, `dsp`, `ui`, `fpgad`.
  - layer `clippy`: `oos-clippy-<crate>-<family>`, `cargo clippy --locked --workspace --all-targets -- -D warnings`.
  - layer `test`: `oos-test-<crate>-<family>`, `cargo test --locked --workspace`; as in check.sh a compiler warning
    fails it too. `oos-test-tools-<family>`: every test of OOS's `tools/tests` (`unittest discover`), among them
    the card scripts, the side-install card tools and the MHO900's acquisition start; less the tests of check.sh
    itself, which run it (`test_board_family`: `Tools.test_check_builds_for_the_families`, `CheckPerFamily`).
  - layer `target`: `oos-target-<ui|fpgad>-<family>`, `cargo check --target aarch64-unknown-linux-musl`, warnings
    fail; `oos-deps-<crate>`: `cargo tree` finds nothing but `libc` and OOS's own crates (OOS's ADR 0021).
  - layer `text`: `oos-text` (no spaces at line ends, final newlines, SPDX lines, no tabs in Rust, the image's
    licence texts equal their sources; `nix/scripts/oos-text.sh`), and OOS's checkers each on its own:
    `oos-text-adr-index`, `oos-text-changelog`, `oos-text-link-check`, `oos-text-busybox-applets`.
  - layer `syntax`: `oos-syntax`, every Python file parses, every shell script passes `sh -n` (dash) or `bash -n`,
    every workflow file is YAML (`nix/scripts/oos-syntax.sh`).
  - layer `ratchet`, the numbers that may only go down (OOS's ADR 0037), each tool on its own: `oos-ratchet`
    (`tools/ratchet.sh`: long Rust files, lint allows and `unsafe` per crate), `oos-code-metrics`,
    `oos-scpi-coverage` (both `--enforce`), `oos-http-coverage`, `oos-layers` (`--enforce`).
  - Not run: the layer `sim` (Docker; its assertions are in the behaviour checks below), and check.sh's counts it
    does not enforce (`duplicates.py`, `one-way.py`). A check that also fails on the unpatched tree would be listed in `knownFailures`
    (`nix/pkgs/oos/checks/default.nix`) with its reason and then has to keep failing; the list is empty.
- `demo-serve`: `nix run .#demo` in the sandbox, its web page and `*IDN?`.
- `oos-device-test-sim`, `oos-scpi-validate`, `oos-sim-validate`: OOS's behaviour tools, called directly as
  `tools/README.md` runs them, against the native `oos-ui --serve` (family `mho`) on loopback:
  `device-test.py --sim` (about 8 minutes), `scpi_validate.py` and `sim_validate.py` (`nix/tests/oos-behaviour.nix`).
  Exactly the failures the unpatched tree has too must fail (listed there with their reasons, e.g. `device-test.py`
  has no MHO profile).
- `compare-base`: what the OOS patches change in OOS's behaviour, against the unpatched tree, both built natively
  for the build host (family `mho`; in place of OOS's `tools/compare-base.sh` and its git worktrees and cargo
  builds): every `ui/tests` script at three text sizes (pictures, stored files, SCPI answers) and the register
  sequences (`tools/plan-matrix.sh`, `oos-ui --fpga-dry`), 290 items. Every difference must be explained by a patch
  in `nix/tests/compare-base.json`; there are none.
- `scope-binaries`: the comparison of the app `scope-binaries` on the patched tree and on the same tree with a line
  added at the top of six files of the three programs (`nix/tests/scope-binaries/moved-lines.patch`): all three the
  same, so the builds are deterministic and the moved panic places are left out (built the image's way, all three
  differ). About 1.5 minutes.
- `oos-gpu-host`: OOS's GPU helper built for the build host draws every `ui/tests` script on Mesa's llvmpipe, the
  same pictures as the CPU (OOS's `gpu/compare.py`), and a monitor frame costs no more per pixel than a panel frame.
- `qemu-boot-logic`, `qemu-userland`, `qemu-oosdata`: configuration `qemu-virt` in QEMU, emulated. The U-Boot boot
  flow with start counting and rollback; the whole chain up to oos-ui and an update from build A to B (about
  10 minutes on x86_64); OOS never formats a partition or takes the wrong one.
- `vm-x86`: `nix run .#vm-x86` on a fresh card, an update from A to B and its trial start (about 1.5 minutes). Needs
  KVM; `x86_64-linux` only.
- `vm-x86-network`, `vm-x86-usb` (KVM, `x86_64-linux` only; about a minute each): the same app, seen from the
  computer. SSH (password made by the scope, `ssh-copy-id` of a key made in the check, key login, sftp and scp,
  keys only, off) and the firewall (`net.allow` with and without the computer, a list that parses to nothing, no
  list) through QEMU's port forwards; USB sticks plugged into and pulled from QEMU's xHCI port (FAT32, exFAT,
  empty), oos-ui saving to the stick. Together with `oos-*` above they replace OOS's Docker simulations (table in
  [OOS build mapping](docs/oos-build-mapping.md)).
- `vm-x86-dev-access` (KVM, `x86_64-linux` only; under a minute): a `qemu-x86` variant with `oos.devAccess`, a key
  made by the check and `allow = [ "10.0.2.2" ]`, on a fresh card: SSH listens at the start without any setting,
  `ssh ... dmesg` with the key works, the password and another key are refused as authentication failures. With a card
  SSH folder of its own and settings that say otherwise (`remote.ssh = off`, `ssh.password = on`, a `net.allow`
  without the computer): SSH with the image's key and the host key from RAM, the web remote and SCPI dropped, a key
  written into the folder in RAM refused, `oos-ssh stop` leaves SSH on, the card folder byte for byte unchanged. The
  image's list without the computer and the settings' with it: web and SCPI answer, SSH does not; a list of which
  nothing is usable: SSH off. The variant's full-card and side-install trees carry the file and the key, the default
  configurations neither; the evaluation warns; enabled without a key, without `allow` or with `onlink6` it does not
  evaluate, and a prefix the firewall would leave out fails the build.
- `vm-x86-wlan` (KVM, `x86_64-linux` only; about a minute): the same run script on a test variant of `qemu-x86`
  (hostapd, iw and oos-ui's unit tests added; never in a scope image) with simulated radios (`mac80211_hwsim`):
  OOS's `oos-wlan` and wpa_supplicant against WPA2, open and hidden access points, oos-ui's join code (its test
  `live_radio`, as OOS's `tools/wlan-sim.sh` runs it), DHCP, ping over the air, the stick pulled, and the signed
  regulatory database.

## Configuring

Nothing in a configuration names one unit: no serial number, MAC address or network. OOS's unit profiles
(`OOS_UNIT`) become options that describe the hardware (`oos.unit.limits`) and image defaults that are no network
settings (`oos.unit.extraConf.system`); network settings go onto the card's data partition at flash time
(`flash-card --system-conf FILE`) or are set on the scope ([flashing](docs/flashing.md)).

A configuration is a list of modules, as in NixOS:

```nix
# configurations/my-scope.nix
{
  imports = [ ../nix/modules/board/mho900.nix ];
  oos.name = "my-scope";
  oos.boot.backend = "uboot";                       # or "stock-recovery"
  oos.features.ssh.authorizedKeys = [ "ssh-ed25519 AAAA... me@host" ];  # bare Ed25519 only, checked by OOS's ssh-keys.py
  oos.unit.limits = { afg = false; la = false; };   # the unit's hardware (/etc/oos/limits.conf)
  oos.unit.extraConf.system = { graphics = "cpu"; }; # image defaults of system settings, no network keys
  oos.features.bluetooth.enable = false;
  oos.kernel.config.DYNAMIC_DEBUG = "y";            # every kernel symbol is checked to take
  oos.hardware.pcie.allowGen2 = false;              # see docs/background/pcie-link-speed.md
  oos.uboot.dramInit = "rockchip-blob";             # full card: Rockchip's DDR init, or "open" (docs/mainline-gaps.md G-DDR-1)
  oos.uboot.netconsole.enable = false;              # U-Boot's console over Ethernet too: on for RAM boots only (G-NET-3)
  oos.update.trustedKeys = [ "<64 hex digits>  # id ..., my key" ];  # in place of OOS's keys (docs/flashing.md)
}
```

Register it in `nix/flake/configurations.nix` (`my-scope.module = ../../configurations/my-scope.nix;`, with
`platform = "x86_64";` for a system that runs on x86_64; the default is `"aarch64"`), `git add` the file, and build
its outputs (on an aarch64 host, `aarch64-linux` in the path):

```sh
nix build .#legacyPackages.x86_64-linux.oosConfigurations.my-scope.config.system.build.sdImage
```

`system.build` holds `bootImage`, `updatePackage`, `signUpdate` (what `nix run .#sign-update` runs), `kernel`, `dtb`,
`initramfs` and `oos` (the OOS package set) for every configuration; `sideInstall` and `gel` with backend
`stock-recovery`; `sdImage` and `cardLayout` with `uboot`, `uboot` where the configuration builds U-Boot
(`oos.uboot.enable`), `bl31` where it also builds TF-A (the MHO900), and `rkbin` where Rockchip's DDR init is the DRAM
init (`oos.uboot.dramInit`). The options are declared with their
descriptions in `nix/modules/` (`core.nix`, `board/`, `boot/`, `kernel/`, `features/`, `images/`, `rootfs/`, ...); one
can be read so:

```sh
c=.#legacyPackages.x86_64-linux.oosConfigurations
nix eval --raw $c.mho98-card.options.oos.features.ssh.authorizedKeys.description
```

### Developer access

For bring-up, where the panel may show nothing and nothing can be tapped (a RAM boot with `nix run .#ram-boot --
--boot IMAGE`, [docs/bringup.md](docs/bringup.md)), `oos.devAccess` builds an image that lets in SSH as root with
your key, from your networks, at every start and whatever the scope's settings say (OOS patches 0017 and 0018,
[docs/patches.md](docs/patches.md)). Off by default. Your key and networks are personal data, so they never go into
this repository: set them in a flake of your own outside it (a directory that is no git repository, or a private
one), made from the template:

```sh
mkdir ~/mho900-dev && cd ~/mho900-dev
nix flake init -t ~/development/rigol_mho900_build#dev-access
cp ~/.ssh/id_ed25519.pub .           # the key that may log in (bare Ed25519)
$EDITOR flake.nix                    # the input's path, allow = [ "192.168.1.0/24" ] (who may connect)
nix build .#boot-image-card          # or boot-image-side-install, card, side-install
nix run ~/development/rigol_mho900_build#ram-boot -- --boot result/mho98-card.img <scope-ip>
ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no root@<oos-address> dmesg
```

| Option | What |
|---|---|
| `oos.devAccess.enable` | off by default |
| `oos.devAccess.authorizedKeys`, `oos.devAccess.authorizedKeysFile` | the keys that may log in (at least one; bare Ed25519, checked by OOS's `ssh-keys.py`); no password login |
| `oos.devAccess.allow` | who may connect over SSH: address prefixes in `net.allow` syntax (not `onlink6`), no default |

Each prefix is checked at build time as the image's firewall takes it; the warning names an explicit `/0` as any IPv4
or IPv6 source. The image carries `/etc/oos-ssh/dev-access` (`net.allow = ...`) and the keys in
`/etc/oos-ssh/authorized_keys`. At every start, whatever `remote.ssh`, `ssh.password` and `net.allow` say:

- the firewall opens TCP port 22 to that list and to nobody else (loopback aside), ahead of the rear USB port and the
  scope's own list; every other port (web remote, SCPI, ...) keeps the scope's `net.allow` as without the option;
- `oos-ssh` listens for the keys of the image's own `/etc/oos-ssh/authorized_keys` (Dropbear reads that file: a key
  added on the running scope does nothing), no password login; `oos-ssh stop`, and so the scope's SSH switch, leaves
  it on;
- System > Network > Remote services shows the line `Developer SSH — image keys only` in place of the SSH switch (the
  mark of such an image) and Firewall `...; SSH: developer list`; the SSH settings show the listener's state, Password
  login `off: image keys only` and the image's keys, read-only, and Show password says there is none; System > Network
  names `SSH 22 (image keys only)`, the banner on the panel and the serial console developer access.

Host keys and password are made in `/run/oos-ssh` in RAM, so new host keys at every start (hence the client options
above); the card's `/oos/ssh` is neither read nor written and no setting is written for it. The rest of OOS writes
to the card what any start of that image writes ([docs/bringup.md](docs/bringup.md), "What is written"). Evaluating
such an image prints a warning: it holds your public key and opens a root shell to its private half from `allow`, so
keep the image and its store paths local (never publish, push or substitute them). Disable remote builders for
both developer access and embedded unit data (`--builders ''`). Never commit unit or personal data, including in
patches and commit messages. Written to a card
or installed by an update, the image keeps that access until another image replaces it.
`checks.vm-x86-dev-access` builds such a variant
with a key made by the check.

## Layout of the repository

| Path | What |
|---|---|
| `flake.nix`, `nix/flake/` | flake-parts modules: configurations, packages, apps, checks, dev shells, formatter, nixpkgs (the one unfree package allowed), templates |
| `nix/lib/` | `mkOosSystem` (evaluates a configuration for a platform), the source date, the QEMU machines |
| `nix/modules/` | the module system of an OOS system: board, kernel, device tree, OOS, userland, rootfs, boot, images, unit settings, developer access, inventory |
| `nix/pkgs/` | the OOS package set (`nix/pkgs/oos`), kernel config and XDMA, U-Boot, Mesa (Panfrost only), userland, xrock, inventory and sources, the VM's run script |
| `nix/scripts/` | build steps: `check-kconfig.sh`, `compile-dtb.sh`, `rootfs-tree.sh`, `rootfs-spec.sh`, `mk-card.py`, `inventory.py`, `sources.py` |
| | checks: `check-card.py`, `check-dram-init.py`, `check-efuse-magics.py`, `compare-release.py`, `compare-base.py`, `dtbs-check.sh`, `oos-text.sh`, `oos-syntax.sh`, `oos-behaviour-judge.py` |
| | apps: `backup-card.sh`, `flash-card.sh`, `ram-boot.sh` (with `ram-boot-listen.py`, `ram-boot-tftp.py`), `vendor-bin.py`, `adc-census-compare.py`, `adc-stock-compare.py`, `check-reproducible.sh`, `vm-x86.sh`, `scope-binaries.sh`, `perf-guard.sh`, `stress-tests.sh` (with `oos-host-tests.sh`) |
| `nix/tests/` | checks: QEMU tests and their driver, card tools, device tree schema, OOS's release and behaviour, Gen2 variant, U-Boot's parts, the RAM boot tool |
| `nix/templates/dev-access/` | the local flake for developer access (`nix flake init -t .#dev-access`) |
| `boards/` | per board: kernel DTS, overlays and Kconfig, U-Boot board files and boot environment |
| `configurations/` | `mho98-side-install`, `mho98-card`, `qemu-virt` (aarch64), `qemu-x86` (x86_64, `vm-x86`) |
| `patches/` | `linux/`, `oos/`, `tf-a/`, `u-boot/`, `xdma/`: each a `series` of patches ([docs/patches.md](docs/patches.md)) |
| `docs/` | card layout, flashing, hardware status, mainline gaps, OOS build mapping, background notes |

## Documentation

- [docs/layout.md](docs/layout.md): card layouts and boot flows
- [docs/flashing.md](docs/flashing.md): backing up, installing, updating, going back to stock, signing
- [docs/bringup.md](docs/bringup.md): hardware status: what has run on a unit, the open tests and how to run them
- [docs/patches.md](docs/patches.md): every patch and why it exists
- [docs/mainline-gaps.md](docs/mainline-gaps.md): what using upstream costs
- [docs/oos-build-mapping.md](docs/oos-build-mapping.md): every OOS build script and tool, kept or replaced by what

## What using mainline costs

Every place where upstream Linux, U-Boot or TF-A does less than the stock or BSP software is listed, with its
impact and status, in [docs/mainline-gaps.md](docs/mainline-gaps.md). The largest: PCIe to the FPGA at 2.5 GT/s
instead of 5.0, DRAM at 800 MHz on the full card with U-Boot's open DRAM init, no logo handover. The stock card's DDR
init, Rockchip's v1.26 (identified byte for byte), runs LPDDR4 at 856 MHz; the default, v1.30 of the same build, is
expected to match; bring-up H2 verifies the rate and the stability.

## Licence

The original Nix code, Python and shell tools, and documentation of this repository: [MIT](LICENSE).
Patches carry the licence of what they patch (Linux: GPL-2.0; OOS: GPL-2.0-or-later; XDMA: GPL-2.0).
Images built from it contain GPL and LGPL software; pass on the
corresponding source with them: `nix build .#sources` gives a directory with the source of every package in the
images (as fetched, with the patches applied to it), this repository at its revision, every flake input and
`flake.lock`, indexed in `SOURCES.md`, `sources.json` and `SHA256SUMS` (`system.build.sources` of a configuration
holds its own). It replaces OOS's `tools/release-sources.sh`. Publish it next to the images, e.g.
`tar -C result -cf mho900-sources.tar .`.

Each image carries the licence texts of everything in it under `/etc/licenses`, with the list of its parts,
`/etc/licenses/THIRD-PARTY-LICENSES.md`: made by the build from the inventory (version, licence, where it is, its
licence text and source of every package), in place of OOS's own list, which describes OOS's release images. The
full card's U-Boot, TF-A and Rockchip's DDR init (the notice of rkbin's licence, which allows using, copying and
passing it on, forbids reverse-engineering it, and asks to keep its notices) have their texts in the image on the same
card. `checks.licenses` fails when a package lacks its text. The card carries one file of rkbin, the DDR init; the
pinned `rkbin` package and the source bundle hold the whole of rkbin as nixpkgs fetches it, Rockchip's other binaries
included (kept intact, not trimmed): the DDR init has no source, what is there is Rockchip's binary release.
