# OOS's build system and this flake, file by file

What this repository does with every build script and tool of OOS: **kept** (called directly from a Nix derivation,
or installed in a package for people to run), **replaced** (by which flake output, check, module or app), **not
applicable** (DHO800/DHO900 only, or out of scope for the MHO900, with the reason) or **untouched** (an OOS
development tool that is not part of building or checking an image). Paths on the right are in this repository.

Trees compared:

- OOS `main` at [bb4a165](https://github.com/dekajoule/oos/tree/bb4a165) (the `main` the base merges): the
  folders `kernel/`, `boot/`, `rootfs/`, `gpu/`, `tools/` and `.github/workflows/`, every file; and the other build
  scripts of the tree: `ui/build.sh`, `ui/tools/mkfont.py` and the Cargo build scripts (`build.rs`).
- The base of this build: OOS `oos-mho` at `481e2696` (the flake input `oos`, `flake.lock`; the commit of
  `mho-dev-70`), which merges `main` up to `bb4a165`, with the patches of `patches/oos/` ([patches.md](patches.md)).
  Only this tree is built and tested here.

The file lists of the two trees differ (`git ls-tree -r` of both, the six folders) only in the base's MHO900 files:
the MHO900 family (`kernel/dts/rk3399-rigol-mho900.dts`, `rootfs/board/mho/`, `tools/board/mho/plan-matrix.sh`,
`tools/mho-check.py`, `tools/mho-settings.py`, `tools/mho-setup.py` and their tests `tools/tests/test_mho_*.py`), the
RTL8821C firmware (`rootfs/initramfs/lib/firmware/rtw88/rtw8821c_fw.bin`, `rtl_bt/rtl8821c_fw.bin`,
`rtl_bt/rtl8821c_config.bin`), and `fpgad/build.rs`. No file is only on `main`.

The build approach: OOS's orchestration and environment layer (shell drivers, Docker, `deps.lock`,
`check.sh` as the runner, the Docker simulations, the CI scripts) is replaced; OOS's tools that define a format or that
people run are kept and called directly, one task per derivation. Nothing in this repository runs `tools/check.sh` or
a Docker simulation. Scope: the MHO900 only; OOS's DHO800/DHO900 images and its BSP kernel are not built (OOS's `dho`
family is still compiled and unit-tested where our patches touch shared code, as regression cover).

Flake outputs named below exist on `x86_64-linux` (`nix eval .#checks.x86_64-linux --apply builtins.attrNames`, the
same for `packages` and `apps`); the `vm-x86*` checks and the app `vm-x86` exist only there.

## Build entry points and environment

| OOS | Class | Here | Evidence |
|---|---|---|---|
| `kernel/build-base.sh` (the kernel build in Docker: source, patches, device trees, firmware, config, out-of-tree modules) | replaced | the kernel derivation of the module system: packages `kernel`, `kernel-config`, `kernel-modules`; every requested config line is checked to take (check `check-kconfig` for the script); out-of-tree modules copied into the module tree (`oos.kernel.extraModules`) | `nix/modules/kernel/`, `nix/pkgs/linux/config.nix`, `nix/scripts/check-kconfig.sh` |
| `kernel/base.sha256`, `kernel/series`, `kernel/patches/`, `kernel/config`, `kernel/tools/git`, `kernel/tools/git-log-answers.txt`, `kernel/README.md` | not applicable | the inputs of OOS's BSP kernel (Linux 6.12 with Rockchip's BSP); mainline instead: nixpkgs' latest stable Linux, its config from options, a small series of our own (its 0014, the permanent MAC address at probe, is G-NET-2) | `boards/mho900/linux/kconfig.nix`, `nix/modules/kernel/oos-config.nix`, `patches/linux/`, [mainline-gaps.md](mainline-gaps.md) |
| `kernel/dts/rk3399-rigol-mho900.dts` (BSP device tree, base only) | not applicable | a BSP tree; taken as reference for a board device tree written for mainline: packages `dtb`, `card-dtb`; check `dtbs-check` (and `pcie-gen2` for the opt-in overlay) | `boards/mho900/linux/rk3399-rigol-mho900.dts`, `boards/mho900/linux/overlays/`, `nix/tests/dtbs-check.nix` |
| `kernel/dts/rk3399-rigol-dho900*.dts` | not applicable | DHO800/DHO900 boards | – |
| `kernel/modules/xdma/` (Xilinx XDMA) | replaced | Prandr's reworked XDMA driver (`xdma_chr`), built against the kernel, with OOS 0001 loading it by name | `nix/pkgs/linux/xdma.nix`, `patches/xdma/`, flake input `xdma` |
| `kernel/modules/xdma-timeout.patch` (Xilinx XDMA: a C2H stream read that timed out returns `ETIMEDOUT`, also after part of it arrived; a rate-limited warning) | replaced | `patches/xdma/0002` does the same for Prandr's driver | `patches/xdma/`, [patches.md](patches.md) |
| `kernel/modules/rtw89/`, `kernel/modules/rtw89-linux-6.12.patch` | replaced | mainline's own `rtw89` with the RTL8851BU on USB (OOS backports that driver from Linux 6.18 to its 6.12) | `nix/modules/features/default.nix` (`rtw89_8851bu`) |
| `kernel/modules/rtw88/`, `kernel/modules/rtw88-linux-6.12.patch` (rtw88 of Linux 6.18 backported to 6.12, for the RTL8821AU/RTL8811AU) | not applicable | OOS builds them for the DHO800/DHO900 only: the MHO900's module list (`OOS_MODULES` of `rootfs/board/mho/etc/oos-board`) has mainline's `rtw88_8821cu` and no `rtw88_8821au`, and so has this build (`# CONFIG_RTW88_8821AU is not set` in package `kernel-config`); `oos-wlan`'s branch for `rtw88_8821au` and `rtw8821a_fw.bin` come with `oos-rootfs-files` and stay unused, as in OOS's MHO900 image | `nix/modules/features/default.nix` |
| `kernel/firmware/regulatory.db`, `.p7s`, `LICENSE.wireless-regdb` | replaced | nixpkgs' `wireless-regdb`, in `/lib/firmware` with its licence text | `nix/modules/rootfs/default.nix` |
| `boot/build-dev-image.sh` | replaced | the module system: initramfs (`nix/modules/rootfs/`, `nix/scripts/rootfs-tree.sh`, `nix/scripts/rootfs-spec.sh`, `nix/pkgs/gen-init-cpio.nix`; `etc/oos-staged-keys` printed by the build host's `oos-update staged-keys` of the same tree, where OOS asks the image's own), boot image (`nix/modules/boot/android-image.nix`, which calls `oos-bootimg.py`), update package (`nix/modules/images/update.nix`, `oos-update pack`), GEL and bundle (`nix/modules/images/side-install.nix`). Packages `initramfs`, `side-install`, `update-package`, `gel`; for the full card `card`, `card-update-package` | `nix/modules/rootfs/` |
| cargo builds of `boot/build-dev-image.sh` (rustup, `aarch64-unknown-linux-musl`) | replaced | `buildRustPackage` with OOS's pinned toolchain (`rust-toolchain.toml` through rust-overlay) and each crate's `Cargo.lock`; packages `oos-ui`, `oos-fpgad` (with `oos-update`, `mho-poll`), `oos-ui-native`, `oos-update-tool` | `nix/pkgs/oos/rust.nix`, `nix/pkgs/oos/default.nix` |
| `ui/build.sh` (oos-ui for the scope and the host; `test` renders `ui/tests` to pictures; makes missing font atlases with `mkfont.py`) | replaced | packages `oos-ui` (scope) and `oos-ui-native` (host); the pictures of every `ui/tests` script: check `oos-gpu-host` (CPU and GPU) | `nix/pkgs/oos/rust.nix`, `nix/tests/oos-gpu-host.nix` |
| `hal/build.rs`, `ui/build.rs`, `fpgad/build.rs` (base only) (the board family `cfg` from `OOS_BOARD`) | kept | run by cargo inside every Rust build and check, with `OOS_BOARD` of the configuration or family | `nix/pkgs/oos/rust.nix`, `nix/pkgs/oos/checks/cargo.nix` |
| `ui/tools/mkfont.py` (font atlases from Roboto) | untouched | the atlases `ui/assets/font*.bin` are committed, so no build runs it | – |
| OOS source and patches | – | the flake input `oos` with `patches/oos/` applied: package `oos-src` | `nix/modules/oos/default.nix` |
| `boot/unit-hook.sh`, `boot/unit-hook-image.sh` (`OOS_UNIT` profiles) | replaced | typed options: `oos.unit.limits`, `oos.unit.extraConf.system`, `oos.features.ssh.*`; network settings only at flash time (`flash-card --system-conf`), never in an image; checks `unit-conf`, `flash-card-system-conf`; package `oos-system-conf-check` | `nix/modules/unit.nix`, `nix/modules/features/default.nix`, `nix/pkgs/oos/system-conf-check/`, [configuration](../README.md#configuring) |
| `rootfs/build-busybox.sh` | replaced | `nix/pkgs/userland/busybox.nix`: nixpkgs' busybox source, static musl | – |
| `rootfs/busybox.config`, `rootfs/busybox.applets` | kept | read by `busybox.nix`: every config line must take, the built applets must equal the list | `nix/pkgs/userland/busybox.nix` |
| `rootfs/build-dropbear.sh` | replaced | `nix/pkgs/userland/dropbear.nix` | – |
| `rootfs/build-sftp-server.sh` | replaced | `nix/pkgs/userland/sftp-server.nix` (OpenSSH 10.6p2, the hash of `deps.lock`) | – |
| `rootfs/build-fsck.sh` | replaced | `nix/pkgs/userland/e2fsprogs.nix` (`e2fsck.static`) | – |
| `rootfs/build-kexec.sh` | replaced | `nix/pkgs/userland/kexec-tools.nix` | – |
| `rootfs/build-nft.sh` | replaced | `nix/pkgs/userland/nftables.nix` | – |
| `rootfs/build-wlan-tools.sh` | replaced | `nix/pkgs/userland/wpa_supplicant.nix` (OOS's `.config`) | – |
| `rootfs/build-bluez.sh` | replaced | `nix/pkgs/userland/bluez.nix`, `nix/pkgs/userland/dbus.nix` | – |
| `rootfs/deps.lock`, `rootfs/deps.sh` | replaced | nixpkgs' sources and versions, pinned by `flake.lock` (OOS versions need not match); what each image holds: packages `inventory`, `sources` | `nix/pkgs/userland/`, `nix/modules/inventory.nix` |
| `tools/deps-check.sh` (newer upstream releases than `deps.lock`) | not applicable | versions move with `nix flake update` | `flake.lock` |
| `rootfs/initramfs/`, `rootfs/board/mho/` | kept | package `oos-rootfs-files`, the base of every image's tree; the board file gets generated settings appended (backend, image name, command line, full-card layout) | `nix/pkgs/oos/rootfs-files.nix`, `nix/modules/rootfs/default.nix` |
| `rootfs/board/dho/` | not applicable | no DHO image; the `dho` family is still built and tested by the `oos-*-dho` checks | `nix/pkgs/oos/checks/default.nix` |
| `gpu/build.sh` (Mesa and the helper in Docker) | replaced | Mesa with only Panfrost (package `mesa-panfrost`), the helper (package `oos-gpu`), their closure as a second initramfs archive (`makeInitrdNG`) | `nix/pkgs/mesa-panfrost.nix`, `nix/pkgs/oos/gpu.nix`, `nix/modules/rootfs/default.nix` |
| `gpu/oos-gpu.c` | kept | compiled by `nix/pkgs/oos/gpu.nix` (aarch64, glibc) and for the build host in check `oos-gpu-host` | `nix/tests/oos-gpu-host.nix` |
| `gpu/README.md` | untouched | documentation | – |
| `tools/hw/oos-hw.c`, `tools/hw/oos-usbmode.c` | kept | compiled static (musl): package `oos-hw` | `nix/pkgs/oos/hw.nix` |
| `tools/lib/docker.sh` (the container recipes: base images by digest, arm64 builds; OOS has no Dockerfile) | replaced | Nix derivations in the build sandbox; no container anywhere | – |
| `tools/lib/sim.sh` (the simulations' busybox and Alpine VM) | replaced | the QEMU checks run this build's own images (section "Simulations") | `nix/lib/qemu-machine.nix`, `nix/tests/qemu-driver.py` |
| development environment (rustup, Docker, Python on the host) | replaced | `devShells.oos` (OOS's pinned Rust, offline cargo), `devShells.default`, apps `demo`, `vm-x86`, `build` | `nix/flake/devshell.nix`, `nix/flake/apps.nix` |

## Packaging tools

| OOS | Class | Here | Evidence |
|---|---|---|---|
| `boot/oos-bootimg.py` | kept | packs every boot image; `info`/`unpack` in checks `images`, `compare-release`, `qemu-boot-logic`, in `vm-x86.sh`; package `oos-tools` (`oos-bootimg`) | `nix/modules/boot/android-image.nix`, `nix/flake/checks.nix`, `nix/scripts/compare-release.py`, `nix/tests/boot-logic.nix`, `nix/scripts/vm-x86.sh`, `nix/pkgs/oos/tools.nix` |
| `boot/boardconf.py` | kept | the library every `boot/` tool reads the board file with; installed next to them (both tool packages) | `nix/pkgs/oos/tools.nix`, `nix/pkgs/oos/bringup-tools.nix` |
| `boot/build-gel.py` | kept | builds the GEL (`gel`, `side-install`) and `sign-update --gel`; check `gel-install`; package `oos-tools` (`oos-build-gel`); OOS 0006 makes its paths arguments | `nix/modules/images/side-install.nix`, `nix/modules/images/update.nix`, `nix/tests/gel-install.nix` |
| `boot/gel/do_extract.sh` | kept | goes into the GEL through `build-gel.py`; run by check `gel-install` as the stock updater runs it | `nix/tests/gel-install.nix` |
| `oos-update` (`fpgad` crate: `pack`, `verify`, `keygen`) | kept | packs and signs every update package; `verify` in check `images`; package `oos-update-tool`; app `sign-update` | `nix/modules/images/update.nix`, `nix/flake/checks.nix`, `nix/tests/update-keys.nix` |
| `tools/image-manifest.py` | kept | check `image-manifest` (OOS 0014); package `oos-tools` (`oos-image-manifest`) | `nix/tests/image-manifest.nix` |
| `tools/ssh-keys.py` | kept | `validate` writes each configuration's `authorized_keys`; check `unit-conf`; package `oos-tools` (`oos-ssh-keys`) | `nix/modules/rootfs/default.nix`, `nix/tests/unit-conf.nix` |

## Card tools

| OOS | Class | Here | Evidence |
|---|---|---|---|
| `boot/card-install.py` | kept | apps `install-recovery`, `restore-recovery` (saved copy in `./backups` with its SHA-256); package `oos-tools` (`oos-card-install`); check `side-install-roundtrip`; OOS 0009, 0011 | `nix/flake/apps.nix`, `nix/tests/side-install-roundtrip.nix` |
| `boot/switch.py` | kept | app `switch-card`; package `oos-tools` (`oos-switch`); called by `card-install.py --arm`; check `side-install-roundtrip`; OOS 0009 | `nix/flake/apps.nix` |
| `boot/cardio.py` | kept | the card's identity check and the checked writes of `card-install.py`, `switch.py` and `bcb.py`; installed with them | `nix/pkgs/oos/tools.nix` |
| `boot/bcb.py` | kept | installed with the tools (no command of its own; `card-install.py --arm` selects OOS with `switch.py`) | `nix/pkgs/oos/tools.nix` |
| `tools/sdcard-layout.py` | kept | package `oos-tools` (`oos-sdcard-layout`) | `nix/pkgs/oos/bringup-tools.nix` |
| `tools/sdcard-clone.sh` (macOS) | not applicable | macOS is not a system of the flake; on Linux app `backup-card` reads a whole card, app `flash-card` writes the full card (not a stock clone) | `nix/flake/apps.nix`, `nix/scripts/flash-card.sh` |
| – (OOS has no full card) | – | GPT card image with TF-A, U-Boot and boot counting: package `card`, app `flash-card` (`--from-backup`, `--system-conf`); checks `images`, `flash-card`, `flash-card-system-conf`, `qemu-boot-logic` | `nix/modules/images/sd-card.nix`, `nix/scripts/mk-card.py`, `boards/common/u-boot/oos-boot.env`, [layout.md](layout.md) |

## Checks: `tools/check.sh`

`check.sh` as the runner is replaced by one derivation per layer, crate and board family, which call cargo and OOS's
checkers directly (`nix/pkgs/oos/checks/`, header comment of `default.nix`). A check that also fails on the
unpatched tree would be listed in `knownFailures` with its reason and must keep failing; the list is empty.

| `check.sh` layer | Class | Here |
|---|---|---|
| `fmt` | replaced | `oos-fmt-{hal,dsp,ui,fpgad}` |
| `clippy` | replaced | `oos-clippy-<crate>-<family>` (`dsp` has no family) |
| `text`: the inline checks (line ends, final newlines, SPDX lines, Rust tabs, licence copies) | replaced | `oos-text` (`nix/scripts/oos-text.sh`) |
| `text`: `tools/adr-index.py --check` | kept | `oos-text-adr-index` |
| `text`: `tools/changelog.py --check` | kept | `oos-text-changelog` |
| `text`: `tools/link-check.py` (with `tools/link-check-allow.txt`) | kept | `oos-text-link-check` |
| `text`: `tools/busybox-applets.py` | kept | `oos-text-busybox-applets` |
| `text`: `tools/duplicates.py`, `tools/one-way.py` (counts `check.sh` prints but does not enforce) | not run | – |
| `syntax` | replaced | `oos-syntax` (`nix/scripts/oos-syntax.sh`: Python, `sh -n`/`bash -n`, workflow YAML) |
| `test` (cargo) | replaced | `oos-test-<crate>-<family>`, a compiler warning fails it; OOS's hostile-input tests run inside at their default count |
| `test:tools` (`tools/tests/*.py`) | kept | `oos-test-tools-<family>`, all of `tools/tests` (`nix/scripts/oos-unittest.py`) less the four test methods that run `check.sh` itself, excluded by two selectors in `test_board_family`: `Tools.test_check_builds_for_the_families` and the class `CheckPerFamily` (`test_test`, `test_clippy`, `test_target`) |
| `target` | replaced | `oos-target-{ui,fpgad}-<family>` (`cargo check --target aarch64-unknown-linux-musl`), `oos-deps-<crate>` (`cargo tree`: `libc` and OOS's crates only) |
| `ratchet`: `tools/ratchet.sh` (`ratchet.txt`, and `unsafe-files.txt`: the files where `unsafe` may stand) | kept | `oos-ratchet` |
| `ratchet`: `tools/code-metrics.py --enforce` (`code-metrics.txt`, `ratchet_numbers.py`) | kept | `oos-code-metrics` |
| `ratchet`: `tools/scpi-coverage.py --enforce` (`scpi-coverage.txt`) | kept | `oos-scpi-coverage` |
| `ratchet`: `tools/http-coverage.py` (`docs/http.md`) | kept | `oos-http-coverage` |
| `ratchet`: `tools/layers.py --enforce` (`layers.txt`) | kept | `oos-layers` |
| `sim` | replaced | the next section |

Outside the layers (`check.sh` names them as needing a baseline, a quiet computer or a scope):

| OOS | Class | Here |
|---|---|---|
| `tools/compare-base.sh` (with `ui/tools/layout-check.sh` and `tools/plan-matrix.sh`, against a base commit); `ui/tools/layout-check.sh`'s runs and comparison | replaced | check `compare-base` (`nix/tests/compare-base.nix`, `nix/scripts/compare-base.py`): the patched tree against the unpatched base, both built by Nix for the build host (family `mho`), compared as `compare-base.sh` compares two trees (pictures, stored files, remote answers, register sequences); every difference must be listed with the patch that explains it (`nix/tests/compare-base.json`), and every listed difference must occur. Replaces the script's orchestration (git worktrees, cargo, cached sums) |
| `tools/perf-guard.sh` (layer `speed`) | replaced | app `perf-guard` (`nix/scripts/perf-guard.sh`): the same tests, filters and flags (hal's `alloc_batch` and `early_trigger_end`, its five equivalence tests, `perf_ratio --ignored --test-threads=1`; oos-ui's `perf_guard` tests), from release test executables Nix builds (`system.build.oos.test-binaries.<family>.perf`, `nix/pkgs/oos/checks/test-binaries.nix`), run on the build host, not in a build (timing; never cached; `nix/scripts/oos-host-tests.sh`), for `dho` (the script's default; the equivalence tests are dho code) and `mho`. On an idle AMD Ryzen 9 5900X every hal guard passes and three of oos-ui's ten timing guards fail for `dho` (`perf_guard_codes_per_frame` 1.32, `perf_guard_dots` 1.26 to 1.50, `perf_guard_fast_interpolation` 1.30), so the app stops there, as the script does; `mho` alone fails two of them. OOS's own command (`cargo test --release`) gives the same three on that computer, on the patched and on the unpatched tree: OOS's ratios on this CPU, not this build or the patches |
| `tools/stress-tests.sh` | replaced | app `stress-tests -- [ROUNDS]` (`nix/scripts/stress-tests.sh`): the test executables of all four crates (`test-binaries.<family>.all`, `cargo test --workspace --no-run`; the build fails if a crate gets doc tests, which it would not run) ROUNDS times next to two busy processes per processor, `dho` and `mho` (dsp once); every executable runs in every round (`--no-fail-fast`, where the script stops a crate at its first failing executable); every failed test named with its count, exit 1; the busy processes always ended. On a computer with a Bluetooth adapter (2 rounds, 48 busy processes) only `ui::bt::tests::without_a_stick_the_page_says_so` fails, in both rounds and families. It is not timing: it asks the computer's own `/sys/class/bluetooth/hci0` (`ui/src/ui/bt.rs`), and that computer has one; in the build sandbox there is none, so `oos-test-ui-*` pass it. OOS's script fails it the same way on such a computer (a test of OOS that depends on the host) |
| `tools/device-test.py` | kept | the next sections |

## Simulations

`check.sh` layer `sim` runs these in Docker (arm64 containers, an Alpine VM). None is run here; their assertions are
taken into checks that run this build's own images, kernel included.
The table identifies what the replacement checks do not cover.

| OOS | Replaced by | Not covered |
|---|---|---|
| `tools/ssh-sim.sh` | `vm-x86-network`: the image's Dropbear, sftp-server, `oos-ssh`, `oos-firewall` on the real kernel, an OpenSSH client from outside | the IPv6 listener of `net.ipv6`; password and host key kept over a restart; a session surviving `oos-ssh restart` and ended by `stop` |
| `tools/fw-sim.sh` | `vm-x86-network` (packets dropped or let in by `net.allow`; without a list this network only, the lease's prefix put in `onlink4` by the watcher); `vm-x86` (the IPv4/IPv6/`onlink6` ruleset checked and loaded) | everything comes from 10.0.2.2; the `onlink6` watcher and its reload, the typo list's kept entries, nft refusing a ruleset, `udhcpc.script`'s lease handling, `oos-net6`'s secret |
| `tools/usb-sim.sh` | `vm-x86-usb`: sticks hot-plugged into and pulled from QEMU's xHCI, oos-ui saving to them | the scope's own USB port (DWC3), real sticks |
| `gpu/test-host.sh` (with `gpu/compare.py`, `gpu/bench.txt`, both kept) | `oos-gpu-host`: the native oos-ui and helper on the build host's llvmpipe | the aarch64 build of both, Panfrost |
| `tools/gel-sim.sh` | `gel-install`, on its own terms: the GEL on a fake stock card under a modelled stock system (proot, qemu-user). OOS's identity check (#710) lets the image's aarch64 `oos-update` open nothing but the board's SD card, so the bundle's own GEL is only seen refusing the card file (gel-sim.sh, unchanged upstream, meets the same refusal); the runs take GELs packed by the same tool from the same packages with an `oos-update` built with OOS's `sim` feature | the real stock updater and Launcher, the model check with a real `vendor.bin`, Android's `mksh` (busybox `ash` here), the image's own `oos-update` writing a card |
| `tools/wlan-sim.sh` | `vm-x86-wlan`: wlan-sim's simulated radios and access points (hostapd, udhcpd; each in a network namespace and a subnet of its own) and its test `live_radio` (oos-ui's join code) against the image's own `oos-wlan`, wpa_supplicant, `udhcpc.script` and kernel, in a test variant of `qemu-x86`; the regulatory database's signature, ping over the air | the stick's drivers and firmware and `oos-wlan`'s choice among them, the USB port, radio conditions, the aarch64 build |

## Bench and development tools for a scope

| OOS | Class | Here |
|---|---|---|
| `tools/device-test.py` | kept | check `oos-device-test-sim` (`--sim` against the native oos-ui); package `oos-tools` (`oos-device-test`) |
| `tools/scpi_validate.py`, `tools/sim_validate.py` | kept | checks `oos-scpi-validate`, `oos-sim-validate`; package `oos-tools` |
| `tools/oosclient.py`, `tools/device_select.py` | kept | the libraries of the three above, installed with them |
| `tools/device-deploy.sh`, `tools/lib/board.sh`, `tools/board/mho/plan-matrix.sh` | kept | package `oos-tools` (`oos-device-deploy`, defaulting to the configuration's oos-ui and oos-fpgad; it uploads the family's matrix) |
| `tools/plan-matrix.sh` (the wrapper of the family's matrix) | kept | called directly by check `compare-base` with each side's oos-fpgad (`nix/scripts/compare-base.py`) |
| `tools/board/dho/plan-matrix.sh` | not applicable | DHO800/DHO900 |
| `tools/mho-check.py`, `tools/mho-settings.py`, `tools/mho-setup.py`, `tools/frontpanel.py` | kept | package `oos-tools` (`oos-mho-check`, `oos-mho-settings`, `oos-mho-setup`; `mho-poll` from `oos-fpgad`, adb from android-tools) |
| `tools/device-survey.sh`, `tools/platform-probe.sh`, `tools/platform-probe/probe.sh`, `tools/lib/adb.sh` | untouched | read-only surveys of a stock system over adb, for porting |
| `tools/scope-binaries.sh` (do a change's programs for the scope differ from its base's) | replaced | app `scope-binaries` (`nix/pkgs/scope-binaries.nix`, `nix/scripts/scope-binaries.sh`): `oos-ui`, `oos-fpgad` and `oos-update` of `mho98-side-install` built as for the image plus the script's flags (`-Zlocation-detail=none` with `RUSTC_BOOTSTRAP=1`, `-Cstrip=symbols`, `--remap-path-prefix=<tree>=/oos`; `rust.nix` `forComparison`, `system.build.oos.scope-binaries`), from the patched tree and from the unpatched one (`oos.source.patches = [ ]`), both in the same build path; SAME or DIFFERENT and both SHA-256 per program, exit 1 on a difference. No git checkout, no cached sums (`--base-sums`, `--sums-only`): Nix caches each side. The base is the unpatched input only, not any commit. Informational (the patches change all three); check `scope-binaries` proves the comparison on two builds of one tree with moved lines |
| `tools/bench-power.sh`, `tools/device-bench.py`, `tools/bench-builds.sh`, `tools/bench/` | untouched | OOS's bench unit and performance comparisons (`tools/tests/test_device_bench.py` runs in `oos-test-tools-<family>`) |
| `tools/frame-check.py`, `tools/adc-budget.py` | untouched | OOS development tools for a unit |

Package `oos-tools` is `nix/pkgs/oos/tools.nix` and `nix/pkgs/oos/bringup-tools.nix` together
(`nix/flake/packages.nix`); the behaviour checks `oos-device-test-sim`, `oos-scpi-validate` and `oos-sim-validate`
are defined in `nix/tests/oos-behaviour.nix`.

## CI and release

| OOS | Class | Here |
|---|---|---|
| `.github/workflows/ci.yml` | replaced | `nix flake check -L` or `just check` builds every check; no hosted CI runs it |
| `tools/ci-parts.sh` (which CI jobs a change reaches) | replaced | Nix rebuilds only derivations whose inputs changed; the checks are already split per layer, crate and family |
| `.github/workflows/image.yml` | replaced, in part | the image: packages `side-install`, `card`, built cross on `x86_64-linux` or natively on `aarch64-linux`. Its `both_hosts` manifest comparison of an arm64 and an x86-64 build and its draft release: not done (`check-reproducible` rebuilds on one host) |
| `tools/release-sources.sh` | replaced | package `sources` (every image package's source, its patches, this repository, every flake input), check `sources` |
| `tools/changelog.py --release` | not used | no releases are made here |
| `tools/privacy-scan.py` (`privacy-allow.txt`) | not run | it reads the commits of a pull request, not a tree |
| `.github/workflows/hostile.yml` | not replaced | the hostile-input tests run at their default count in `oos-test-*`; the weekly raised count does not |
| `.github/workflows/weekly.yml` | not replaced, but `stress` | `stress`: app `stress-tests` (run by hand, no schedule); not: `macos` (not a system of the flake), `coverage`, `canary` (newest Rust) |
| `.github/workflows/gate.yml`, `gate-review.yml`, `auto-merge.yml`, `scout.yml`, `wiki.yml`; `tools/pr-gate.sh`, `tools/pr-labels.sh`, `tools/as-agent.sh`, `tools/agent-target.py`, `tools/repo-settings.sh`, `tools/scout.py` | untouched | OOS's project process on GitHub, not part of the build |

## Other files in `tools/`

| OOS | Class | Why |
|---|---|---|
| `tools/adcmodel.py`, `tools/afesim.py`, `tools/hzmodel.py`, `tools/tpumodel.py`, `tools/tpu_fixture.py` | untouched | OOS development tools (register models); not part of the build. `tpu_fixture.py` writes `hal/testdata/tpu_expected.txt`, which `oos-test-hal-*` read as committed |
| `tools/code-size.py` | untouched | a pull-request statistic |
| `tools/README.md` | untouched | documentation; the behaviour checks call the tools as it describes |
| `tools/tests/` | kept | `oos-test-tools-<family>` (above), the base's tests |

## Where this build goes beyond OOS's

- **Boot logic in QEMU**: U-Boot with the full card's real boot environment on a GPT disk, 26 scenarios compared
  sector by sector (rollback, damaged images, bad GPTs, failing writes): `qemu-boot-logic` (`nix/tests/boot-logic.nix`).
- **Updates end to end**: build A to build B the MHO900's default way (a direct write: OOS starts an install by kexec
  only on a board with `oos-board kexec-quiesce`), B written, A kept as rollback, B confirmed after a restart:
  `qemu-userland` (aarch64, emulated) and `vm-x86` (x86_64, KVM); `oosdata` never formatted: `qemu-oosdata`. The whole
  system runs locally: app `vm-x86` (`nix/scripts/vm-x86.sh`).
- **The image's real kernel and programs** under the network, USB and WLAN tests (`vm-x86-network`, `vm-x86-usb`,
  `vm-x86-wlan`), not an Alpine VM with copied binaries; `vm-x86-wlan` checks that the kernel's own module requests
  reach a modprobe (G-MOD-2 in [mainline-gaps.md](mainline-gaps.md)).
- **Reproducibility per part**: app `check-reproducible` rebuilds each part of both MHO configurations
  (`system.build.reproducibleParts`) with `--rebuild` and compares bit for bit, with a diffoscope report for a
  difference (`nix/modules/reproducible.nix`, `nix/scripts/check-reproducible.sh`).
- **Inventory, sources, licences**: every package in the images with version, licence and source, how it got there
  (initramfs file, linker map, crate, embedded file); each image's `THIRD-PARTY-LICENSES.md` made from it; the source
  bundle; checks `licenses` and `sources` (`nix/modules/inventory.nix`, `nix/pkgs/sources.nix`).
- **Card-tool safety on image files**: refusals leave inputs byte-identical (`flash-card`, `flash-card-system-conf`,
  `side-install-roundtrip`, `gel-install`); the side-install round trip gives back the stock boot selection and the
  stock `recovery`, but leaves a copy of the stock boot image in the formerly empty `backup` partition.
- **Mainline boot chain**: TF-A v2.16.0 (one patch: the DMACs non-secure at cold boot, G-TFA-1), U-Boot v2026.10,
  latest stable Linux; on the full card one Rockchip
  binary, its DDR init (the default; U-Boot's open DRAM init selectable, `dram-init` checks both); the card image
  checked part by part with an eFuse-magic scan of the boot region (`images`); every kernel and U-Boot config line
  checked; `dtbs-check`.
- **Comparison with OOS's own release**: `compare-release` against `mho-dev-70` (built from the base itself): the image
  name and kernel command line equal, the device tree container, every kernel module of the release present (by name),
  and the initramfs structure (paths, types, modes) with every difference explained by a rule; `nix/` and `lib/modules/`
  are left out of the path comparison, and file contents are not compared (`nix/scripts/compare-release.py`).
- **Settings checked with OOS's own parsers** at build and flash time (`oos-system-conf-check`, `unit-conf`), own
  update keys end to end (`update-keys`), and known-failure lists that must keep failing (`oos-*`,
  `oos-device-test-sim`, `oos-scpi-validate`, `oos-sim-validate`).

## What is not done

- **CI hosting and a binary cache**: no hosted CI runs `nix flake check`; everything builds locally.
- **Release automation**: tags, the draft release, `changelog.py --release`, publishing `sources` next to the images.
- **DHO800/DHO900 images and OOS's BSP kernel**: out of scope (the MHO900 only; mainline).
- **Not replaced**: the weekly jobs (but `stress`: app `stress-tests`), the arm64/x86-64 manifest comparison.
- **Gaps of the replacing checks** (`nix/tests/oos-behaviour.nix`): the "Not covered" column
  above. Known failures, each also on the unpatched base: `device-test.py` has no MHO profile (`identity`,
  `depth_and_rate_matrix`); `scpi_validate.py` 4 (R1 not selected after the CSV upload, the trigger sweep reads AUTO
  after NORM, cursor A time, cursor delta); `sim_validate.py` 1 (centered SSC record length). Not exercised:
  device-test's `dho` profile gives the MHO954 no generator, so its tiers a1 and a2 are skipped; its tiers `la` and
  `rf` need hardware; its SSH shell. On a unit, the side-install's OOS image has run from RAM on unit 2 (see
  [bringup.md](bringup.md)); none of these behaviour checks has run against a unit.
