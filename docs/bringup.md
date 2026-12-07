# Hardware status

What of this build has run on an MHO900, what is open, and how to run the next tests. Everything verified on hardware
ran on **unit 2**, the owner's MHO984 (hardware code 3), by RAM boot over USB ([How to RAM boot](#how-to-ram-boot)):
the boot loader's stages uploaded into RAM from mask ROM, the kernel and OOS fetched over TFTP. **No card of this build
has been written or started**: H1, H2 and H3 have not run. Nothing else in this repository is a hardware claim.

Build identifiers below are local bench records, not links to published Git revisions.

Recording a result: the item, pass or fail and counts, the unit (by number) and its hardware code, the build commit or
the build id from `/etc/oos-build`; never serial numbers, MAC addresses, licence keys or other unit identifiers, and
none of the unit's words (efuse words, taps, ADC or calibration words, the unit's clock table): raw logs stay on the
owner's machine. Test-signal values and register or clock values that are not unit data may be recorded. Update the
gap's entry in [mainline-gaps.md](mainline-gaps.md) with the result.

Status words in the tables: **verified** (on hardware, on the unit and build named), **partly** (what is open is
said), **open** (not run, or run on code that differs from the current code where it matters), **not run**.

## What is verified without hardware

By `just check` (and `nix flake check`):

- builds: kernel config, U-Boot config (every requested option took, every symbol requested off exists), the modules OOS
  loads by name, DTBs, both images, update packages; the images rebuild bit for bit;
- `dtbs-check`: the board DTS passes the kernel's binding schemas with our binding patches, no messages of its own;
- `images`: package signatures and image ids (OOS's own tools), device tree form per backend, no eFuse magics; the
  assembled MHO card image: GPT against the layout, every placed part byte for byte, the start counter, no eFuse
  magics from sector 0 to the end of `loader2`;
- `dram-init`: Rockchip's DDR init v1.30 (the default) is in the card's `idbloader.img` byte for byte and U-Boot builds
  no TPL; the `open` mode builds U-Boot's TPL and carries no Rockchip DDR init;
- `compare-release`: the side-install image has OOS's `mho-dev-70` command line and every kernel module of it; each
  initramfs difference is explained;
- `pcie-gen2`: the opt-in 5.0 GT/s variant still applies;
- `dtb-vop-links`: the kernel's device trees link the panel's DSI0 to VOP-lit and HDMI to VOP-big only (G-DISP-6);
- `uboot-display`: the full card's `u-boot.itb` describes VOP-lit, DSI0 (linked to VOP-lit's MIPI endpoint; the board's
  unused VOP links absent, both ends), the panel and its backlight in U-Boot's control device tree and links their
  drivers;
- `uboot-usb-keyboard`: the full card's `u-boot.itb` describes the front ports' host controller (DWC3 #1 on its PHYs,
  the rear port left disabled), links the USB host and keyboard drivers, starts USB before the boot delay and has the
  keyboard in stdin; the U-Boot without the option and the RAM-only one have none of it;
- `uboot-pmic`: the `u-boot.itb` of the full card and of the three RAM-only modes describes the RK808 on I2C0 (400 kHz,
  `0x1b`) with exactly the rails the stock loader's U-Boot sets (LDO1–8, SWITCH1–2, LDO4 starting at 3.0 V; the LDO
  selectors those voltages give are the stock ones), no suspend state (U-Boot 0023; G-PMIC-2), no buck, no
  SYR827/SYR828, no IO domain, and links the I2C, PMIC and regulator drivers in U-Boot proper, none in SPL, with no
  `pmic`, `regulator` or `i2c` command (G-PMIC-1);
- `flash-card`: on image files, the card tool writes a new card image with the unit's rigol filesystem from a fake
  stock backup and refuses the backup itself, existing files, stock-card copies and unreadable partition tables without
  changing a byte; a backup that shrinks during the copy fails the run (the block-device checks are not exercised);
- `side-install-roundtrip`: install-recovery, switch-card oos and stock, restore-recovery on a fake stock card file: the
  card equals the original except the stock boot copy in `backup`;
- `gel-install`: the side-install bundle's `.GEL` run as a modelled stock updater runs it (busybox and the GEL's
  `oos-update` under qemu-user) on a fake stock card file, with an `oos-update` built to open a card image (the
  bundle's own refuses anything but the board's SD card): the refusals change nothing, the install leaves `OOSK`, the
  stock boot copy in `backup` and the image in `recovery` and nothing else changed (the real stock updater, and the
  bundle's `oos-update` writing a card, are not exercised);
- `qemu-boot-logic`: the full card's U-Boot boot flow (normal start, damaged image, start counting, damaged rollback
  images, both images bad, bad count sectors, a GPT off the layout, failing writes and read-backs) and the RAM boot's
  `oos_ramboot` on a raw and an RSCE image;
- `qemu-userland`: U-Boot → kernel → rcS → `/oos` → oos-ui (web page, `*IDN?`) → OOS update to a distinguishable build
  B, written directly (no `kexec-quiesce` on the MHO900's board) → B in `oos-image`, A in `oos-rollback` → restart
  through U-Boot into B, which confirms its trial;
- `qemu-oosdata`: OOS leaves an `oosdata` without a file system as it is and refuses partitions whose name is
  duplicated or missing;
- `ram-boot-mock`, `uboot-ums`, `uboot-ramboot-trace`, `uboot-netconsole`: the RAM-boot tool against mocks, and what
  the RAM-only U-Boots build ([How to RAM boot](#how-to-ram-boot));
- OOS's host tests on the patched tree (hal for both families, dsp, fpgad, the card scripts).

None of this says anything about the panel, touch, PHY, DRAM, PCIe or the FPGA.

## Status on hardware

All rows: unit 2 (MHO984, hardware code 3), RAM boot. "Not recorded" in the build column: the run's build commit was
not noted; the result stands for the patches named.

### Boot chain and DRAM

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| Rockchip's DDR init v1.30 as the first stage, then SPL → TF-A v2.16.0 BL31 → U-Boot v2026.10 proper | verified | `5989f46` | DRAM trained, 4 GiB; `OS_REG2` `0x32c1f2c1` as under stock (two channels, 4096 MiB); DPLL **856 MHz** by `clk dump` (VCO 2568 MHz, refdiv 1, fbdiv 107, postdiv 3/1), as v1.26 runs it | G-DDR-1, G-DDR-2 |
| U-Boot's open TPL (`oos.uboot.dramInit = "open"`) as the first stage | verified | `5989f46` | DRAM trained, 4 GiB; DPLL **800 MHz** (VCO 2400 MHz, fbdiv 100); a light exercise under the kernel (three 1 GiB files in a tmpfs, each checksummed three times) passed; no memory test | G-DDR-1, G-DDR-2 |
| The DDR init's own log (UART2), memory stress | not run | – | needs UART2 (H2) | G-DDR-1, G-DDR-2 |
| Mask-ROM request consumed by a stage loaded over USB (U-Boot 0014/0015) | verified | not recorded | an SPL that links the BootROM helper and finds `0xEF08A53C` in `OS_REG0` (Rockchip's DDR init leaves it there) runs when loaded over USB; without 0014/0015 it returned to the ROM's download, which then ran nothing until a power cycle | G-BOOT-2 |
| SPL sets up the clocks with an external TPL (U-Boot 0018) | verified | not recorded | with 0018 the blob chain's panel picture is clean; without it CPLL stayed at its 768 MHz reset configuration and the picture tore | G-BOOT-3 |
| PLLs stop the boot when not locked (U-Boot 0025, 0028–0030) | partly | `5989f46` | the working path in both DRAM chains: every PLL a U-Boot stage set normal and locked, no "did not lock" or halt message; the failure paths are not exercised | G-BOOT-3, G-CLK-2 |
| The full card's boot chain from a card | not run | – | H2 | G-DDR-1, G-BOOT-1 |
| Entering mask ROM from a running OOS (`oos-update maskrom --execute`) | not run | – | built (Linux 0007, OOS 0016); on the default full card whether v1.30 takes the request is open | G-BOOT-4 |

### Display

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| U-Boot lights the panel (VOP-lit, DSI0) | verified | an open-mode build (hash not recorded); `5989f46` | U-Boot's logo at the top right, the right way up (open-mode build); its console readable on the panel (16x32 font) after U-Boot's open TPL at `5989f46`; the RAM-only U-Boot after Rockchip's DDR init with U-Boot 0018 showed a clean picture (build not recorded) | G-DISP-6, G-DISP-7, G-DISP-2 |
| VOP-lit `SYS_CTRL1` under U-Boot (U-Boot 0022) | verified | `5989f46` | `0x0003d000` in both chains, stock's value | G-DISP-9 |
| Kernel: the panel on VOP-lit after the VOP-link fix | verified | `f1e9fa3` | the four ports carry only the board's links; `vopl` on and `ff8f0000.vop` active, `vopb` off; `dclk_vop1` 68 MHz from `vpll`; the DSI connector on crtc-1 (VOP-lit); VOP-lit `SYS_CTRL1` `0x0003d000` (Linux 0011); OOS clean on the panel; no PLL lock message | G-DISP-6, G-DISP-9, G-CLK-2 |
| HDMI plugged with the panel running | not run | – | expected to move VPLL under the panel ([VOP links: HDMI](#vop-links-hdmi)) | G-DISP-5 |
| The panel after `booti` | verified | `5989f46` | U-Boot's picture gives way to the kernel's, and OOS's UI shows on the panel in both chains | G-DISP-6 |
| U-Boot's panel from a card, and its error paths | not run | – | H2 | G-DISP-2, G-DISP-3 |
| Touch | not run | – | H1 | G-TOUCH-1 |

### Network and USB

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| U-Boot's console over Ethernet (U-Boot 0016, 0017) | verified | not recorded; used again at `5989f46` | RMII, link and autonegotiation with the generic PHY driver, DHCP and the pre-console buffer's replay arrive by broadcast on UDP 6666 (the first datagrams from `0.0.0.0`, the rest from the lease); the PHY's ID, the negotiated speed and its behaviour without a link were not read | G-NET-3, G-NET-1 |
| U-Boot's Ethernet address from the card's vendor storage (U-Boot 0019–0021) | verified | not recorded | U-Boot used the unit's address and got the lease stock gets; the kernel's `local-mac-address` held it | G-NET-2 |
| Kernel network: OOS's DHCP, web page, SCPI, mDNS, SSH | verified | `5989f46` | up in every RAM boot of OOS; OOS puts its `eth.mac` address (default: from the card's CID) on the interface | G-NET-2 |
| Ethernet from a cold start, link speed | not run | – | H1 | G-NET-1 |
| USB keyboard at U-Boot's prompt (front port) | partly | not recorded | in a RAM boot of the card's U-Boot (a copy of the stock card in the slot, so its boot script refused the card): two USB devices found with a keyboard on a front port, `version` typed on it shown on the panel; a keyboard plugged in after `usb start` is not seen; stopping the countdown and the timing (G-USB-1's cost) not tried | G-USB-1 |
| The card in the scope as a USB disk (`--ums`) | not run | – | built and mock-tested only | – |

### PMIC

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| U-Boot probes the RK808 with its ten rails | verified | `5989f46` | `dm tree`: `pmic@1b` under `i2c@ff3c0000`, `LDO_REG1`..`8`, `SWITCH_REG1`..`2` probed (mainline prints no `PMIC:` line) | G-PMIC-1 |
| Active rail selectors under our kernel | verified | `5989f46` | raw reads (`i2cget`): LDO selectors `0x3b`..`0x49` (odd) `00 0c 0a 0c 0c 07 0a 0c`, stock's, LDO4 (`0x41`) at `0c`, 3.0 V; `0x23` `6f`, `0x24` `ff`; `0x90` (buck current limits) the PMIC's defaults: U-Boot leaves the bucks alone | G-PMIC-1 |
| Sleep registers left alone (U-Boot 0023, no `regulator-state-mem` in the kernel) | verified | `5989f46` | `0x25`, `0x26`, `0x30`, `0x34`, `0x39` and the even `0x3c`..`0x4a` equal the incoming state; values an older kernel had programmed survive warm resets (sysrq reset into mask ROM, U-Boot's `reset`, Android's reboot) and read `00` after a power cycle | G-PMIC-1, G-PMIC-2 |
| Rails after a cold start of the full card | not run | – | H2 (a RAM boot after a stock start shows the end state, not who wrote it) | G-PMIC-1 |

### Clocks

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| `clk dump` at U-Boot's prompt (U-Boot 0024, 0027) | verified | `5989f46` | every row of [the table](#the-clocks-at-u-boots-prompt) as expected in both chains; `npll` (no stage sets it) in slow mode | G-BOOT-3, G-CLK-3 |
| VOP-lit's bus clock from the PLL's real rate (U-Boot 0026) | partly | `5989f46` | `aclk_vop1` 384 MHz (`cpll / 1`), `hclk_vop1` 192 MHz, `dclk_vop1` 68 MHz in both chains; the refusal of a CPLL below 198 MHz is not exercised | G-DISP-8 |
| `ppll` and `pclk_perilp1` | verified | `5989f46` | `ppll` 672 MHz (not `PPLL_HZ`'s 676), `pclk_perilp1` 99 MHz (meant 49.5) | G-CLK-3 |
| VPLL handed over running to the kernel (Linux 0008–0010) | verified | not recorded; again `f1e9fa3` | VPLL locks at the kernel's first attempt, no lock timeout, both VOPs and the DSI host bound, the panel sharp; without 0008 a PLL that did not lock recursed into a kernel stack overflow | G-CLK-1, G-CLK-2 |
| Kernel's CPLL | verified | `5989f46` | 800 MHz: the kernel sets it (U-Boot leaves 384 MHz) | – |

### Kernel and OOS from RAM, identity, developer access

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| Kernel and full OOS from RAM (`--boot`, TFTP) | verified | `5989f46`, `f1e9fa3` | both DRAM chains; the side-install image (RSCE device tree) up with OOS's UI on the panel, 3809 MiB total; `dmesg` without anything beyond the known noise (the `dw-apb-uart` DMA message, the power domains' `sync_state`) | – |
| The unit's model (OOS 0019) | verified | `5989f46` | `*IDN?` on port 5555 `OOS,MHO984,…`; OOS decodes the unit's `vendor.bin` (keyed from the FPGA's DNA); `vendor.bin`'s address equals the kernel's `local-mac-address` (compared without printing either) | G-ID-1 |
| `eth.mac = vendor` | not run | – | needs a write to the card's oosdata area | G-ID-1 |
| Developer access (`oos.devAccess`) | partly | not recorded | SSH as root with the image's key, in every RAM boot of OOS; how the UI draws developer access (OOS 0018) has not been seen on a unit | – |
| `poweroff` from a shell under OOS | open | `0b99cf0`'s RAM-only U-Boot with the `123d1fb` image | restarted the scope into stock instead of switching it off (the restart switches the acquisition board's supplies off). The kernel requests the PMIC power-off bit stock and its U-Boot request (RK808 `0x4b` bit 3); a shell `poweroff` skips the board controller's off request on `ttyS0` that stock's application sends before Linux shuts down (OOS's power menu sends it). Not explained physically | G-PMIC-2, G-THERMAL-1 |
| OOS's own power-off (the power menu, `oos-panel power-off`) | not run | – | whether the unit stays off with the board controller's request sent ([L1b bench](#l1b-bench) item 9) | G-PMIC-2 |

### DMA controllers (TF-A)

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| Both PL330s bound under mainline BL31 with TF-A 0001 | verified | `0b99cf0` | `dma-pl330` binds `ff6d0000.dma-controller` and `ff6e0000.dma-controller`, both `id` `00241330` (6 and 8 channels), `devices_deferred` empty, `/dev/spidev5.0` present. Without 0001 Linux finds no valid PrimeCell ID on either (the AMBA `id` in sysfs `00000000`; the DMAC registers are not read directly) and SPI5 stays deferred; `CRU_SOFTRST_CON10` and `CRU_CLKGATE_CON25` read 0 at U-Boot's prompt then, so no DMAC is held in reset by the stage before BL31 | G-TFA-1 |
| The PL330s in the open chain | not run | – | – | G-TFA-1 |

### FPGA and PCIe

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| FPGA configuration over `/dev/spidev5.0` | verified | `0b99cf0`'s RAM-only U-Boot with the `123d1fb` image; again with `87eb481`'s `oos-fpgad` on a `24690d9` image | the image sent in about 3 s, `INIT_B 1 DONE 1` | G-SPI-1, G-FPGA-1 |
| PCIe link, `xdma_chr` | verified | `0b99cf0`'s RAM-only U-Boot with the `123d1fb` image; again with `87eb481`'s `oos-fpgad` | endpoint `10ee:7024` (BAR0 64 KiB, BAR1 16 MiB, one H2C and one C2H channel) at 2.5 GT/s x4; FPGA version `0x20260110` (as stock reads it), hardware version `0x101` | G-PCIE-1, G-MOD-1 |
| Read-out throughput at 2.5 GT/s | not run | – | H1, H3 | G-PCIE-1 |

### Thermal and fan

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| CPU and GPU zones, the fan before the board is powered | verified | `2431f51` | `cpu-thermal`, `gpu-thermal` `enabled`, hwmon `pwmfan`; no `fpga-thermal` | G-THERMAL-1 |
| FPGA zone from `0x1438` (XDMA 0003) | partly | `2431f51` | with `xdma_chr` bound hwmon `xdma` and `fpga-thermal` (`enabled`) appear, `first valid reading 0 ms after the sensor's registration`, a live conversion (40.9 °C at the bind, 48 °C after about 150 s idle); the fan follows the FPGA zone when it is the hottest; with acquisition and the generator's external source: open | G-THERMAL-1 |
| The stock-shaped ladder | partly | `564a890` | with the board up and idle the FPGA zone settles around 56 °C with the fan at 184 (72 %), one step each way at most in 10 s samples; under acquisition the FPGA zone read 54–57 °C (S5 runs); the baseline under long acquisition (H1 check 8) is open | G-THERMAL-1 |
| Board sensors (TMP421) on I2C4 | verified (absent) | `2431f51` | `i2cdetect -r -y 4` before power and with the board up: only `0x50` (the FRAM's address); none of `0x1d`, `0x1f`, `0x2a`, `0x4c`, `0x4f` answer | G-THERMAL-1 |
| H1 thermal checks 3–8 | not run | – | [Thermal checks](#thermal-checks) | G-THERMAL-1 |

### Acquisition

The acquisition is brought up in stages of OOS's own code, with no recording of the stock system: S0–S5 each a
`oos-fpgad bringup` step (`--until <step>`), run with `oos.features.autoAcquisition = false`; L1, L1b, L2 and L3 OOS's own
start at boot in an image with it on:

- **S0** the clock chip's start and PLL2 lock, the FPGA load, PCIe and the first FPGA and ADC register reads
  (OOS 0020–0024);
- **S1** the unit's calibration files and OOS's own clock table, with the FPGA's clock meter (OOS 0025–0027);
- **S2** the ADC and front-end supply cycle as stock's low-power mode switches it, and the census of the ADC registers
  (all but the OTP/fuse group `0x5f`–`0x65`, which is never read; OOS 0028, 0029);
- **S3** the four front ends set up from their efuse and OOS's own image (OOS 0030);
- **S4** the ADC start: bootstrap, mode-0 corrections, SYNC-delay scan, data-line training and line check, core
  alignment, QADC, processing bootstrap and DDR test, restarts (OOS 0031–0035, 0039, 0040);
- **S5** the first acquisition without a recording, CH4 at 50 mV/div, 200 µs/div, the probe compensation square
  (OOS 0036–0038);
- **L1** OOS's own start at boot and oos-ui acquiring from it (OOS 0041–0047; [L1 bench](#l1-bench));
- **L1b** CH4's offset and the trigger level from the screen, and for the start (OOS 0048–0050;
  [L1b bench](#l1b-bench));
- **L2** CH4's scale over the 1 MΩ grid, its coupling and the 20 MHz limit from the screen, the scale for the start
  (OOS 0051–0053; [L2 bench](#l2-bench));
- **L3** the time base, the memory depth and the horizontal position from the screen, the time base and depth for the
  start (OOS 0054–0056; [L3 bench](#l3-bench)).

| Item | Status | Build | Result | Gap |
|---|---|---|---|---|
| S0: the clock chip's ID, `sysref_reset`, PLL2 lock (OOS 0020) | verified | `123d1fb`; again `87eb481` | the five LMK04826 ID registers read TI's values (`0xd0`, `0x5b`, `0x25`, `0x51`, `0x04`) before and after the table; PLL2 locked, no loss of lock latched | G-ACQ-7 |
| S0: FPGA, PCIe, the first reads | verified | `0b99cf0` | DONE, PCIe as above, `0x1210 = 49999`, `32 of 32 reads valid` for the two ADCs' `0x00`–`0x0f` | – |
| S3: front ends' register 0 before and after the set-up | verified | `564a890` | CH1–CH4 read `0x0000` (bits 15:1) before and after the set-up, where stock reads `0x0440`; reported only. OOS 0023's report in `mho-start` (the replay) has not run | – |
| S0: generators' DAC link (OOS 0021), zoom words (OOS 0022) | not run | – | their proposed bench items required a replay of a stock recording; the own path keeps the generators off | G-ACQ-20 |
| S1: calibration files (OOS 0025) | verified | `e76434e` | `6 of 6 required files ... pass`, each `CRC ok`; CH4, 1 MΩ, 50 mV/div: bank 3, channel 3, record 430, the record's key the grid's | – |
| S1: OOS's own clock table (OOS 0026) | verified (warm) | `87eb481` | `135 registers: 113 equal, 13 differ, 0 written another number of times, 0 only in OOS's table, 9 only in the unit's; 0 beyond the documented differences`; PLL2 locked, `0x1210 = 49999` | G-ACQ-12 |
| S1: SDCLKout5 feeds the clock meter | verified | `e76434e` | bench bisection in one power-on (tables mixed register by register): SDCLKout5 on (DCLKout4's 100 MHz) is necessary and sufficient for `0x1210 = 49999`; SDCLKout7 does not affect it, its consumer is open | G-ACQ-12 |
| S1: the meter check fails a meter that did not latch (OOS 0027) | verified | not recorded | with SDCLKout5 off: `0x1210 = 0`, `clock meter FAILED: … never latched`, `adc FAILED`, exit 1; the refusal by `clock-table --compare` of such a table is not run | G-ACQ-12 |
| S2: supply cycle (OOS 0028) | verified | `279411f` | two cycles in stock's order, each with its entry checks, PLL2 locked again, `0x1210 = 49999` and `32 of 32 reads valid` after it | G-ACQ-8 |
| S2: census, `--census-twice` (OOS 0029) | open | `279411f` | census 0, 1, 2: `484 of 484 reads valid` each; 9–11 registers live per census, all within `0x69`–`0x7a`; census 2 against census 1 failed only on ADC 0 `0x37`, which holds within a census and settles to another value at each power-up. OOS labels it so (`ADC_ROLES`) and leaves it out between censuses; with the label that run's census 2 agrees with census 1 in all 227 registers compared, but the labelled version has not run a full `--census-twice` ([S2 repeat](#s2-census-repeat)) | G-ACQ-13 |
| S2: classification of the stock bootstrap against census 1 and 2 | done offline | censuses of `279411f`, classified on the owner's machine with `279411f` plus the label | [the counts below](#s2-classification) | G-ACQ-1 |
| S3: front ends (OOS 0030) | verified (warm) | `87eb481` | image line `5 fields named, 3 carried …, 19 at the stock image's value with their meaning unknown, 6 stock placeholders`; each of CH1–CH4 passed: efuse read twice, the six words the same both times, 170 of 170 reads of register 0 with bits 15:1 the same, 648 writes; `4 of 4 front ends set up`. "Sequence completed; feedback repeatable": it does not show that the words are right | G-ACQ-2, G-ACQ-14 |
| S3: no filter path with `0x2e` bits 5:0 at 0 | verified | `24690d9` (scratch override build) | with `0x2e` bits 5:0 at 0 no filter path is selected and the input does not reach the ADC (a constant level whatever the offset); bits 5:0 alone at 1, 2, 8 or 11 each pass the 1 kHz square; the other stock image bits without the triplet change nothing (13 warm runs, every check of their own passing) | G-ACQ-2 |
| S4: ADC start with `--repeat 10` (OOS 0031–0035) | verified (warm) | `87eb481` | the `S4 criteria` line: all automated criteria met over 11 starts (start completed, both core alignments agree, every line passes at its applied tap, census 3 valid, 10 restarts); QADC 18–20 ms; DDR ready; the S4 pass waits for the stock comparison ([census 4 against stock](#census-4-against-stock-ch4-alone)) and a cold start | G-ACQ-1, G-ACQ-15, G-ACQ-16 |
| S4: census 3 against the words written | verified | `3d93679` | 180 of 190 written, non-live registers read as written; `0x0e`, `0x50`, `0x66`, `0x67`, `0x6e` read otherwise on both ADCs (unexplained; `0x0e` and `0x50` are among the registers stock's OTP helpers treat as the fuse image) | G-ACQ-1 |
| S4: narrowest data lines (OOS 0039) | verified | widths `87eb481`; lines by index not recorded (with OOS 0038, 0039) | narrowest run at the applied taps ADC 0 11–12 taps, ADC 1 9 taps; ADC 1's narrowest are lines 7 and 12. 9 taps is OOS's margin, not a stock threshold: the stock training requires 9 taps of its reference window only and accepts every other line by its match of the reference's level at the reference's centre, left or right tap. Stock's own training data of another unit show ADC 1's lines 7 and 12 among its narrowest too (10 and 11 taps, their left edge not observed): likely a property of the board; the comparison on the same unit is open. OOS 0034's margin report ran in the L1 boot start (`86ebc56`): ADC 1 9 taps on lines 7 and 12 | G-ACQ-17 |
| S4: the line-check count (`--line-check-seconds`, OOS 0040) | not run | – | [Line-check count](#the-line-check-count) | G-ACQ-17 |
| S5: first acquisition, stock values (OOS 0036, with `0x4020` written 0) | verified (warm) | `87eb481` (its `oos-fpgad` run on the OOS of a `24690d9` image) | sweep NORMAL, offset −150 mV, level +150 mV, the 10:1 probe on the compensation output: Single **1000.00 Hz**, levels **0.0004 V / 0.3113 V** at CH4's input, duty 50.0 %; Run `10 of 10 frames consistent` (999.99–1000.01 Hz); `done up to first-frame`; negative control (tip on its ground clip): `no frame readable within 2 s of the arm`, exit 1 | G-ACQ-4, G-ACQ-5, G-ACQ-9 |
| S5: levels against stock's own measurement | verified | `87eb481` | the same probe and output under stock right after (CH4 1×, 50 mV/div, offset −150 mV, DC): 1000.0 Hz, top 0.3104 V, base 0.0015 V, duty 50.0 %, rise 1.0 µs; OOS's top +0.9 mV, base −1.1 mV, swing +0.65 %: within the 3 % criterion. The MSO5000 cross-check was not made | – |
| S5: cold start | open | – | every S1–S5 pass above is a warm start ([S5 cold start](#s5-cold-start)) | – |
| S5: census 4 (OOS 0038) | verified (warm) | not recorded (with OOS 0038, 0039) | `--until first-frame` reads all 121 registers of each ADC but `0x5f`–`0x65`, twice, after the channel-mode writes, before the arm | – |
| Census 4 against stock (`adc-stock-compare`) | partly | not recorded (with OOS 0038, 0039) | stock was in the CH1 + CH4 pair mode (its edge trigger on CH1), not mode 3; with each mode's bank rules applied to the unit's `cal_adc.hex` the 44 channel-mode registers predict OOS's census 4 exactly in mode 3 and stock's replies exactly in the pair mode. Per ADC (121 registers): equal 95 / 99, live 3 / 3, by channel mode 17 / 12, by training 0 / 1 (ADC 1 register 6, the SYNC-delay code), status bits 1 / 1 (register 7), live read-only `0x68`–`0x7f` 4 / 5, **unexplained 1 / 0: ADC 0 `0x5c` bit 13**. The repeat with stock in CH4-alone mode is open | G-ACQ-18, G-ACQ-19 |
| `--afe-words` (OOS 0037) | not run | – | the A/B above used a scratch build of the same idea | – |
| The first acquisition's named fields (OOS 0036) and the first acquisition as a sequence (OOS 0041) | partly | `86ebc56` | ran in AUTO as `mho-start --own`'s first target and oos-ui's capture cycle in the L1 run below (the acquisition worked; the bus sequence itself was not traced on the unit: on the test board it is byte-identical to the code S5 ran, but `0x4020`); NORMAL not run with this code | G-ACQ-9 |
| `0x4020` = stock's `0x6000` (OOS 0036; S5 ran with 0) | partly | `86ebc56` | ran in AUTO: written `0x6000` in the L1 boot start (the word itself was not read back); bits 7 and 11 observed after the self-test frame with the sweep AUTO: bit 7 = 1, bit 11 = 0 (never written: the board's status); NORMAL's read-back not recorded | G-ACQ-9 |
| The board lock (OOS 0042) | not run | – | L1 item 6 | G-ACQ-20 |
| L1: own start at boot (OOS 0044, 0046, 0047) | partly (one run) | `86ebc56` (side-install image, RAM boot, `autoAcquisition` on) | `oos-mho-live --boot` ran `mho-start --own`: all start criteria met, the margin report (ADC 1 9 taps on lines 7 and 12), the self-test frame readable 185 ms after the arm, `RESULT: acquiring CH4 at 1 MOhm, DC, 50 mV/div, 200 us/div, 10k points, edge trigger on CH4 (own start …)`, the hand-over in `/run/oos-mho/start.state`, oos-ui restarted with `--hw --mho-own`. Cold power cycles and the warm `reboot` are open | G-ACQ-20 |
| L1: oos-ui acquiring (OOS 0045) | partly (one run, AUTO) | `86ebc56` | live at the first target: AUTO, 38 wfm/s, 5.00 MSa/s, 10 kpts, CH4 50 mV/div, 200 µs/div, edge on CH4. The 10:1 probe on the 1 kHz probe-compensation output (0 to about 0.31 V at CH4's input): OOS's own measurements frequency **999.9994 Hz**, base **1.36 mV** (stock on the same unit and signal: 1000.0 Hz, 0.0015 V); the spectrum's fundamental at 1.006 kHz with odd harmonics; the time view the low half at 0 V with edges every 0.5 ms | G-ACQ-20 |
| L1: top, amplitude and the trigger point | verified (warm, one run, with L1b) | `e0d6df4` | with L1b's offset −150 mV and level 150 mV from the screen: OOS's measurements on the probe-compensation square 999.999 Hz, top 0.3123 V, base 0.0003 V, amplitude 0.3120 V, duty 50.0 % (stock on the same unit and probe: 1000.0 Hz, 0.3104 / 0.0015 / 0.3089 V, 50 %; within 1 % and ±9.3 mV); the rising 150 mV crossing at sample 5000–5001 of 10000 in 50 of 50 Single frames read from native memory, at 5001 in 10 of 10 at 80 mV and at 230 mV | G-ACQ-20 |
| L1: STOP/SINGLE/NORMAL | verified (warm, one run, with L1b) | `e0d6df4` | NORMAL triggers at 150 mV and waits at 350 mV (above the signal), then triggers again; SINGLE waits with the level above the signal and takes its frame once the level is back, then stops; STOP freezes, an offset changed in STOP reaches the board at RUN | G-ACQ-20 |
| L1: refusals (L1 item 6) | verified (warm, one run) | `e0d6df4` | `bringup` while oos-ui acquires refused (`oos-ui … holds /run/oos-mho/board.lock; nothing switched on or written`); `killall -9 oos-ui` with rcS's loop running: the restarted oos-ui refused the hand-over its predecessor had taken, stopped the acquisition and switched the ADC and front-end supplies off (the FPGA stays powered), the reason in System info; a start with `/rigol` unmounted refused before anything was switched on (`the model is only assumed … nothing switched on`), the screen on the demo. With rcS's loop stopped (`/tmp/oos-ui.off`) a killed oos-ui leaves the board powered and idle with no owner, and `oos-mho-live` then starts the board without a screen until the loop runs again (G-ACQ-20) | G-ACQ-20 |
| L1: soak (L1 item 7, 60 min) | verified (warm, one run) | `e0d6df4` | 60 min acquiring the probe-compensation square at offset −150 mV, level 150 mV, AUTO: trigger status TD in 60 of 60 minute samples, no SCPI error; OOS's measurements 999.9963–1000.0040 Hz, top 0.3118–0.3127 V, base 0.0001–0.0009 V; the FPGA zone 51.1–56.1 °C, CPU and GPU ≤ 47 °C, the fan following the FPGA zone at 51–72 % (72 % for most of the hour) | G-THERMAL-1 |
| L1: fresh frames with the signal switched off and on, a failure after power-on, cold power cycles (L1 items 3, 6, 7) | not run | – | [L1 bench](#l1-bench); item 3 needs the signal switched, the cold cycles the owner | G-ACQ-20 |
| L1: power-off from OOS's power menu with the board acquiring | not run | – | [L1b bench](#l1b-bench) item 9 | G-PMIC-2 |
| L1b: offset and trigger level from the screen and for the start (OOS 0048–0050) | verified (warm, one run) | `e0d6df4` (side-install image, RAM boot, `autoAcquisition` on) | items 1–8 of the [L1b bench](#l1b-bench) over SCPI: the boot start at 0 / 0 mV; offset −150 mV and level 150 mV taken from the screen; limits: the offset stops at −1 V / +1 V, at −150 mV the level at −75 / +375 mV, the acquisition keeps running; item 10: `oos-mho-live --level-mv 300` while acquiring refused (`outside -225 to 225 mV at the offset 0 mV; nothing switched on`), the screen kept acquiring; `--offset-mv -150 --level-mv 150` restarted the board and the screen came up there (top 0.3115 V, 1000.001 Hz). Not run: the toasts (seen only on the screen), item 6's grounded tip, item 9, item 10's settings file with a power cycle | G-ACQ-20, G-ACQ-21 |
| L2: CH4's scale, coupling and 20 MHz limit from the screen, the scale for the start (OOS 0051–0053) | partly (warm, one run) | `01a13b8` (side-install image, RAM boot, `autoAcquisition` on) | items 1–10 of the [L2 bench](#l2-bench) over SCPI and SSH. Pass: the start at 100 mV/div (gear `c`); 5 and 20 mV/div by the plateaus (top 0.3116 / 0.3117 V, base 0.0007 V), 50, 100 and 200 mV/div by the measurements, gear `c` at 100 and 200 mV/div and from 66 mV/div by the fine scale (low again at 65), low at 500 mV/div to 2 V/div, `a` at 5 V/div with frames coming; the offsets at 100 mV/div; the limits (±1 V at 50 mV/div, −2 V and ±10 V at 100 mV/div, −2 V clamped to −1 V by the turn to 50 mV/div, the level moved into its range); AC (top 0.1565 V, base −0.1547 V, mean 0.9 mV); GND (amplitude and mean 0); the 20 MHz limit's measurements; probe 10× (top 3.117 V, with the offset in the screen's units); 50 Ω and other limits set back; both `--check` refusals with the screen acquiring. Off: OOS's zero at input gains 1 and 2 against stock's on the same unit, both at 10k points and 5 MSa/s ([zero re-check](#l2-bench)): within ±3 mV or ±0.01 division at 50 and 100 mV/div and at 1 and 2 V/div, outside at 200 mV/div (base −3.2 mV) and 500 mV/div (base −6.4 mV at the offset −155 mV, −10.4 mV at −1 V; stock's base follows the offset by 4.7 mV more), OOS repeating within 2.1 mV (G-ACQ-23); OOS's own top and base at 500 mV/div and 1 V/div widen by the noise (amplitude 0.377–0.396 V against 0.312 V in native memory; the lowest base sample was 31 mV below its median in OOS and 36 mV below in stock). With GND and NORMAL the status reads AUTO: the board still triggers on the input (WAIT with the level above the signal, triggered at 155 mV) and OOS's software finds no crossing in the flat record. Not run: item 11 (owner), input gain 3 with a known signal | G-ACQ-20, G-ACQ-22, G-ACQ-23 |
| L3: time base, depth and horizontal position from the screen, time base and depth for the start (OOS 0054–0056) | partly (warm, one run) | `c7ce35d` (side-install image, RAM boot, `autoAcquisition` on) | items 1–6 of the [L3 bench](#l3-bench) over SCPI and SSH. Pass: the starts at 2 µs/div 10k, 200 ns/div 1k and 200 µs/div 1M (self-test frames of 20016, 2016 and 2,000,016 bytes, 500 MSa/s, the rising edge at samples 5001, 501, 500001); every time base at 10k from 2 µs/div to 20 ms/div and back, and 1k at 200 ns/div, 2 µs/div, 1 ms/div, 100k at 20 µs/div, 100 µs/div, 1 ms/div, 1M at 200 µs/div, 500 µs/div, 2 ms/div, 20 ms/div: the rate, points and x increment as the table gives them, the crossing at the expected sample + 1 in every frame (20 of 20, 5 of 5 at 1M), plateaus within ±9.3 mV of stock's wherever one is on the screen, frequency, period and duty within 1 % from 500 µs/div at 10k and 100k; the position at 2 µs/div (−4, 0, +4, 9.998 µs: samples 7001, 5001, 3001, 2), at 50 µs/div (−100, 0, +200 µs: 3501, 2501, 501) and at 1M, 200 µs/div (+500 µs: 250001) in NORMAL; held back: 1 µs/div to 2 µs/div, 50 ms/div to 20 ms/div, 5 µs/div at 10k to 10 µs/div coming from 2 µs/div and to 2 µs/div coming from above, depths 10M and Auto to 10k, the position 12 µs to 9.998 µs, the acquisition running; the start's refusals (1 µs/div at 10k, 5M points, 50 ms/div, 300 ns/div) with the screen acquiring; 10 minutes at 1M, 200 µs/div: 30.6–32.8 screen frames/s, about 17 records/s, oos-ui 30–40 % CPU, the FPGA 55.6–56.7 °C. Off: OOS's measurements on a 1M-point record read 9.9E37 while running (its background analysis of records above 262,144 points; after STOP they read 1000 Hz, 1 ms, 50 %, 0.3125 V, 0.7 mV within 2 s; corrected by OOS 0057–0058, see recheck below); at the position 9.998 µs in AUTO the status reads AUTO (OOS's software finds no crossing at the frame's second sample; NORMAL triggers 20 of 20). At 200 ns/div no top plateau is on the screen (278 mV 1 µs after the edge). Not run: item 7 (owner) | G-ACQ-20, G-ACQ-24 |
| Running-record measurements (OOS 0057–0058) | verified | `c7bde71` | At 1M points and 200 µs/div, 500 µs/div, 2 ms/div and 20 ms/div in RUN, frequency, period, duty, top and base first valid within 0.6 s; three repeats each valid. About 1000 Hz, 1 ms, 50 %, top 0.31175–0.31229 V, base 0.00013–0.00075 V | G-ACQ-24 |

#### S2 classification

`adc-census-compare` on census 1 and 2 of the `279411f` run, with ADC 0 `0x37` labelled, against the stock bootstrap
table: `table: 110 bootstrap writes to 102 registers`.

| ADC | | equal (powered re-entry state) | differs | live: not comparable | settles at each power-up | not read (OTP/fuse) | not readable |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | bootstrap entries | 29 | 69 | 1 | 1 | 10 | 0 |
| 1 | bootstrap entries | 26 | 73 | 1 | 0 | 10 | 0 |
| 0 | registers (last write of each) | 28 | 65 | 1 | 1 | 7 | 0 |
| 1 | registers (last write of each) | 25 | 69 | 1 | 0 | 7 | 0 |

The live entry of each ADC is the bootstrap's last, register `0x6e`; the settling one is ADC 0 `0x37`. Live pairs in
census 1 or 2: 14 of 242, 2 of them the table's registers. `equal` is against the powered re-entry state after the
supply cycle, not reset defaults, and only a candidate for omission (a necessity test decides, G-ACQ-1); `differs` says
the bootstrap changes the register from that state, not that the write is needed.

### H0–H3

| Stage | Status | What ran |
|---|---|---|
| [H0](#h0-no-writes): backup and reads under stock | partly | the hardware code (3) and the straps (`0 0 1 1`) read by `bringup`'s dry run; table `V00_03`; the rest not recorded here |
| [H1](#h1-side-install-on-a-copy-of-the-stock-card): side-install on a copy | not run | from RAM: fan and zones, FPGA bring-up, the FPGA zone, PCIe 2.5 GT/s x4 (above) |
| [H2](#h2-full-card-on-a-spare-card): full card on a spare card | not run | from RAM: the boot chain, panel, keyboard, PMIC (above) |
| [H3](#h3-optional-50-gts): 5.0 GT/s | not run | – |

## Open items and the next bench

### Rules for acquisition runs

- **The card in the slot:** a verified copy of the stock card, never the stock card. The RAM loader writes nothing,
  but the OOS it starts writes what it writes from that card ([What is written](#what-is-written)).

- **The image:** the side-install image with `oos.features.autoAcquisition = false` (nothing starts the board by
  itself) and developer access from the local flake (`nix flake init -t .#dev-access`), started with
  `nix run .#ram-boot -- --boot <image> <scope-ip>`. The own start always runs the image's `oos-fpgad`; a
  `/oos/bin/oos-fpgad` on the card is used only by `oos-mho-live --snapshot` (the replay, not used here).

- **Before the board is powered**, after every power cycle and RAM boot: the temperature log running and airflow at
  the vent ([Cooling](#cooling-and-the-temperature-log)).

- **The owner at the scope** for the whole run, ready to power off. Power the unit off at once after any failure, after
  a line saying so, after a partial supply cycle or an unknown state, and after each run that powered the board unless
  the next is a warm repeat of `--until first-frame` after a run that ended with that step's own verdict. A repeat after
  a failure needs the owner's go. A shell `poweroff` under OOS restarted unit 2 into stock (which switches the board's
  supplies off); power off at the scope.

- `<hw-code>` is the unit's hardware code from H0 (unit 2: 3), never a number from elsewhere. First every step without
  `--yes` (a dry run: the code, the clock table, the FPGA image, the straps, the steps; nothing switched on); a
  refusal there (exit 2) stops the item.

- **Logs:** on the owner's machine in Bash, the pipeline's status from SSH, not from `tee`:

  ```sh
  set -o pipefail
  ssh root@<scope-ip> oos-fpgad bringup --hw-code 3 --until <step> ... --yes 2>&1 | tee <name>.log
  echo "exit $?"
  ```

  Census lines, taps, codes, efuse and calibration-derived words are the unit's: never `--values` or `--bits` into a
  log that leaves the owner's machine; record pass or fail, counts, register addresses, line indices, SYNC codes and
  the test signal's values.

- **The OTP/fuse rules** hold in every run and every tool: the front ends' efuse read sends exactly stock's selection
  words (G-ACQ-14); the ADC OTP group `0x5f`–`0x65` gets exactly stock's words and is never read (G-ACQ-11).

### S2 census repeat

The census with OOS's label of ADC 0 `0x37` (OOS 0029) in full:

1. Dry run `oos-fpgad bringup --hw-code 3 --until census --census-twice`: the clock comparison line, `straps hd_code0..3
   = 0 0 1 1 (hardware code 3)`, the notice naming the supply cycle.
2. `--until census --census-twice --yes` into `s2-census.log`. Pass, all of: `exit 0`; up to `adc` as in S1
   (`0x1210 = 49999`, `32 of 32 reads valid`); `status bits by role ...`, `registers by role, not compared between
   censuses: ADC 0 0x37 (settles at each power-up)`; `census 0: 484 of 484 reads valid`, its live line (record the
   count and registers); each cycle: `acquisition stopped ...`, `afe_power = 0`, `adc_power = 0`, `adc_power = 1`,
   `afe_power = 1`, the clock step (ID before and after, PLL2 locked), `0x1210 = 49999`, `32 of 32 reads valid`, then
   evidence or inconclusive (record which); `census 1`, `census 2` likewise; `census 2 against census 1: <m> of <m>
   compared registers read the same (<l> live in either census not comparable; 1 by role not compared: ADC 0 0x37; ...)`
   (record m and l); `done up to census`.
3. Only after a full pass: `nix run .#adc-census-compare -- s2-census.log --table <the stock bootstrap table as CSV>
   --counts-only` (census 1 and 2 only; refuses a census read once; prints no word). Record the count lines as in
   [S2 classification](#s2-classification).

Fail: `power the whole unit off now` (a supply switched and the next did not: power off at once, no repeat before the
cause is known); `the supply cycle is refused`, `not every read came back valid before the cycle`, `... not stopped`
(nothing switched); after a cycle a clock failure, a meter other than 49999 or a read not valid;
`compared registers differ between the two censuses` (record the registers: G-ACQ-13); any other exit status. Nothing
of a failed run is classified.

### S5 cold start

S1 to S5 from a power-on, then the cross-checks; the image of the current build.

1. **Clock table** before power: `oos-fpgad clock-table --compare /rigol/resource/conf/init_all_clock_V00_03.txt` →
   `135 registers: 113 equal, 13 differ, 0 written another number of times, 0 only in OOS's table, 9 only in the
   unit's; 0 beyond the documented differences`, exit 0. Any line `differs beyond the documented fields`, `written …
   times` or `NOT documented` stops here. A later clock failure: power off, then the same steps with `--clock-table
   /rigol/resource/conf/init_all_clock_V00_03.txt` (the unit's table) to tell the table from the unit.
2. **S3/S4 with restarts:** dry run `--until adc-start --repeat 10`, then with `--yes` into `s4-pass.log`. Expect:
   up to `afe` as in S3 (the image line, each chip `passed` with 648 writes and 170 reads, `4 of 4 front ends set up`);
   `adc` (`0x1210 = 49999 ... f0/f_A = 2.5000`, `32 of 32 reads valid`); `---- adc-start`: the bootstrap line
   (`110 words ... 29 named, 43 at the stock value, 28 stock value 0, 10 the OTP control group ...`), `processing
   bootstrap: 10 writes ...`, `DDR ready (0x1008 bit 29) at read k of at most 201, t ms after the first` (record k
   and t), `clock delay read back ...`, `SYNC delay: ADC 0 code a, ADC 1 code b` (record), the data lines with no
   `(no window)`, `line check at the applied taps ...: ADC 0 28 of 28 lines pass, ADC 1 28 of 28 lines pass`, the
   narrowest run per ADC with its line(s), both core alignments agreeing, `QADC: 16 of 16 cores done in <t> ms`,
   `census 3: 484 of 484 reads valid` and `census 3 against the words written: e of n ...` (record e, n, the
   registers); then per restart `---- restart i of 10: cycle`, `afe`, `adc`, `adc-start`; the spread (distinct SYNC
   pairs, lines that took more than one tap, distinct selections, the narrowest runs, QADC's range: record the counts,
   not the taps) and `S4 criteria: ... the automated criteria met`. Record as "S4 automated criteria met, cold".
3. **S5:** the 10:1 probe on CH4 and the compensation terminal (Rigol's data sheet: 1 kHz, 0 to 3 V, so about 0 to
   0.3 V at CH4's input; at 50 mV/div the offset centres it). Dry run `--until first-frame --offset-mv -150 --level-mv
   150` (`the first acquisition's calibration: model MHO984, ... (CH4 50 mV/div: bank 3 record 430)`), then with
   `--yes` into `s5.log`, and after exit 0 copy that run's frames (`/tmp/oos-mho-frames-<seconds>-<pid>`, named in the
   log) with `scp -r`. Pass: everything up to `adc-start` as item 2; `---- first-frame`: the setting line, `26 writes to
   CH4's front end; hardware-version word ...` (record the word), `ADC channel mode 3: ...`, census 4 (`484 of 484
   reads valid`, its live line, `census 4 against the words written: ...`; record), `waveform gain applied ...`,
   `capture 1: 1 of 1 frame(s) readable t ms after the arm` (record t), `frames saved in ...: single.bin (1 frame),
   run.bin (10 frames), 20016 bytes a frame`; `Single: 10000 points, ...` within 1 % of 1 kHz, duty about 50 %, levels
   near 0 and 0.3 V (record min, max, mean, levels, frequency, duty); `Run: 10 of 10 frames consistent with the
   Single`, `done up to first-frame`, exit 0.
4. **Cross-check on the bench MSO5000** (reachable through the build session's MCP tools), right after item 3 with the
   MHO still powered (the compensation output exists only while the FPGA is loaded): the same probe and cable on the
   MSO5000, 10x, DC, 1 MΩ; record frequency, duty, top and base at the tip, then power the MHO off. Pass: the Single's
   frequency within 1 % of the MSO5000's and of 1 kHz, its two levels within 3 % of the swing of the MSO5000's levels
   divided by 10. With the MSO5000 out of reach: stock's own measurements on the same unit, probe and output, as in the
   S5 row above.
5. **Negative control** after a power cycle: item 3 with the probe tip on its ground clip: exit 1 with `no frame
   readable within 2 s of the arm`.

Record items 3–5 passing as "S5 passed, cold". Fail lines of S5: `the first acquisition is refused` (exit 2, nothing
switched on; a model only assumed: give `--model MHO984`); any S4 failure; `DDR not ready ...`; `line check at the
applied taps: k of 56 lines ...`; `ADC channel mode 3: ...`; `no frame readable within 2 s of the arm` (check the probe
and the level; a second run with `--auto-sweep` shows what CH4 sees: record both); `the read returned b bytes, not
...`; `the Single's frame holds no two-level signal with edges`; `k Run frame(s) disagree with the Single`. A flat line,
a clipped level or a wrong frequency: keep the frames and the log and power off; `--afe-words FILE` can put single
front-end fields back for an A/B, other words need a build.

### Census 4 against stock, CH4 alone

Stock's channel mode follows every channel in use: the channels shown, the edge trigger's source, the frequency
counter's, the DVM's and the mask test's. Expected in CH4-alone mode: the 44 channel-mode registers equal; the block
`0x67`–`0x7f` differs or is live as before; ADC 0 `0x5c` bit 13 (G-ACQ-19) to be seen again.

1. An `--until first-frame` run as in [S5 cold start](#s5-cold-start) item 3, into `s5b.log` (census 4 in it).

2. Power off, start the unit under stock, wait until it acquires. On the owner's machine:

   ```sh
   nix run .#adc-stock-compare -- s5b.log --mask <the owner's mask file> --host <scope-ip> --set-ch4-alone
   ```

   `--set-ch4-alone` reads the setting, sets CH1–CH3 off, CH4 on, the edge trigger's source CH4, counter, DVM and mask
   test off, waits, queries, and puts every part back as read (best effort: what does not read back as before is named
   for setting by hand, exit 1); it never changes the trigger mode and refuses without an edge trigger. Without it, set
   CH4 alone by hand. Before comparing the tool reads ADC 0's input mux (`0x54`, `0x55`) and refuses unless stock
   replies OOS's CH4-alone words (channel mode 3).

3. Record per ADC `e equal, d differ, l live, n not read, a ambiguous` and the addresses of each class.

The tool ([adc-stock-compare](#adc-stock-compare)) asks stock only the setting's queries and `:CALibration:ADC:REG?`
of the registers outside `0x5f`–`0x65`.

### The line-check count

`--line-check-seconds N` (OOS 0040) repeats the line check after one that passed and counts failed judgements of the
training pattern (not a bit-error rate of samples):

1. Cold: `--until adc-start --line-check-seconds 60 --yes` into `lines.log`. Expect `the line check is repeated for
   60 s ...` before the start, then per ADC `line check over 60 s (...): ADC n J judgements of 28 lines, F failed (rate
   r per line and judgement), lines with a failure: ...; high-halfword bits set H (lines: ...)`, then the start as in
   S4. Record J, F, r, the lines with a failure and H per ADC. Failures on ADC 1's lines 7 and 12 are the first thing
   to look at.
2. Warm, after about 30 minutes of first-frame runs (the FPGA temperature in the log): `--line-check-seconds 600`.
3. `--until adc-start --repeat 10 --line-check-seconds 60` for the spread (`narrowest line(s) at the applied taps, ADC
   n, start by start: ...`).

F = 0 means no mismatch in the J judgements read; it does not show that the pattern held between judgements (what a
judgement covers is not known, G-ACQ-17). The repeats do not stop the start; a run interrupted during the repeated
check leaves data mode 2 on: power off. Line numbering: line n of 0–27 per ADC; lines 0–13 are group 0 (`0x1018` bit
28), 14–27 group 1 (bit 29); the delay word's line mask is bit 12 + (n mod 14); a line's check is bit n mod 14 of the
low halfword of `0x1024` (group 0) or `0x1028` (group 1).

### L1 bench

What L1 runs: at boot, in an image that starts acquisition, `oos-mho-live` runs OOS's own start (`oos-fpgad mho-start
--own`: bringup's steps with sweep AUTO, the offset and level of `/oos/mho-start-settings` or 0, no census 4, the FPGA
zone checked after PCIe, one Single as a self-test), hands the board's state over in RAM and restarts oos-ui on the
board, which acquires at the first target (CH4, 1 MΩ, DC, 50 mV/div, 200 µs/div, 10k points, edge trigger on CH4) with
RUN, STOP, the sweep, CH4's offset and the trigger level from the screen (L1b) and holds every other setting there (a
toast names what it did not apply). A failure after power-on, a start
that died (`mho-start --own --power-off --yes` follows it), a failure of the screen's acquisition, the FPGA zone failing
its once-a-second check and an oos-ui started again after a crash (the hand-over is taken once) end with the ADC and
front-end supplies off and the reason in System info, where the margin warnings show too; a supply that does not switch
off is a failure named there (`--power-off --yes` then exits 1). The FPGA's own supply stays on in each case, and an
oos-ui that dies with rcS's loop stopped leaves the board powered and idle (G-ACQ-20). The images keep `autoAcquisition`
off until this bench passes.

Items 1, 2, 4 and 5 ran on unit 2 with the probe-compensation square instead of the MSO5000's generator, with L1b's
offset and level for the levels and the trigger point; what they showed is in the status table above. Items 3, 6, 7 and
the cold power cycles are open.

Set-up: the side-install image with `oos.features.autoAcquisition = true` and developer access from the owner's local
flake (`nix flake init -t .#dev-access`, then `oos.features.autoAcquisition = true;` beside `oos.devAccess`), by RAM
boot; the copy card; the temperature log running before the board is powered (it powers 8 s after rcS's first step);
the owner at the scope, who powers off after each failed item. Signal: the MSO5000's generator, 1 kHz square, 300 mVpp,
offset 0, high-Z, through a BNC tee into the MHO's CH4 and the MSO5000's CH1.

1. **The start at boot, cold.** `ssh root@<scope-ip> cat /tmp/oos-mho-live.log` (and `/oos/mho-start.txt`, the same
   report without ADC words, taps or codes): the straps (code 3), the calibration files and the clock comparison
   (`0 beyond the documented differences`) before `---- power`; the steps as in S5; `FPGA zone present: fpga-thermal T
   degC, enabled, step_wise, the fan bound, hot trip 75.0 degC`; `the start's criteria: ... met`; the margin line
   (`margin (OOS's report): narrowest run at the applied taps ADC 0 n taps on line(s) ..., ADC 1 m taps on line(s)
   ...`) and a `WARNING:` line per ADC with a line under 9 taps; `26 writes to CH4's front end`; `self-test frame: 1 of
   1 readable t ms after the arm, 20016 bytes, decoded`; `0x4020 with the sweep AUTO reads bit 7 b and bit 11 c`
   (record b and c); `RESULT: acquiring CH4 ... (own start ...)`. oos-ui restarts with `--hw --mho-own`; its status line
   `MHO900 (OOS's own start): CH4, 1 MOhm, DC, 50 mV/div, ...`; System info lists `fpga-thermal`, no failed start, the
   margin warnings in amber if any. Record the time from power-on to the first frame, the margin and the `0x4020` bits.
2. **The UI acquiring.** CH4 alone at 50 mV/div, 200 µs/div, 10k (switching CH1 on or turning the scale shows the toast
   `... not applied: ...` and is put back). The web remote's `/screen.png` shows the square. OOS's measurements over
   SCPI (`:MEASure:ITEM? <item>,CHANnel4` for frequency, top, base, amplitude, positive duty, rise time) against the
   MSO5000's on CH1: frequency within 1 %, top and base within 3 % of the swing, duty within 1 % absolute (without the
   MSO5000: stock's own measurements on the same unit and signal afterwards).
3. **Fresh frames.** Generator output off: AUTO shows a flat line near 0 V within a second and frames keep coming
   (`:SYSTem:STATe?`'s decoded count rises; record the frame rate); output on: the square again.
4. **STOP, SINGLE, RUN, NORMAL.** STOP freezes the screen and arms nothing (the decoded count stops); SINGLE takes one
   frame (sweep NORMAL; with the output off it waits, status `waiting for the trigger (NORMAL)`; with it on it takes
   the next edge); RUN goes on. NORMAL with the output off: no frames, the waiting status; on: frames.
5. **The trigger point.** The rising edge at the screen's centre (pixel 500) within a few samples, over 50 frames.
6. **A refused start.** (a) Before power: `oos-mho-live off`, `umount /rigol`, `oos-mho-live`: `RESULT: refused: ...;
   nothing switched on`, the screen stays on the demo, System info shows the reason under "Acquisition start"; mount
   `/rigol` back read-only (or reboot). With oos-ui acquiring, `oos-fpgad bringup --hw-code 3 --yes` is refused
   (`oos-ui (pid p) drives the acquisition board`: the board lock). (b) A failure after power-on, when one occurs: its
   RESULT line names the step, the log shows `afe_power = 0`, `adc_power = 0`, System info the reason; record, power
   off. (c) With the UI acquiring, `killall -9 oos-ui`: rcS starts it again, it finds the hand-over taken and switches
   the supplies off (`RESULT: the screen's acquisition stopped: the own start's state is not taken: ...` in System
   info); `oos-mho-live` starts the board anew.
7. **Soak.** 30 minutes, then 60 minutes of continuous acquisition (AUTO, the square on CH4): the temperature log,
   `:SYSTem:STATe?`'s decoded and dropped counts at the start and the end, the status line (no stop), item 2's
   measurements at the end (stable within the noise). Record the steady temperatures and fan level.

After items 1–7 pass, keep automatic acquisition opt-in and test on a separate image:
ten cold power cycles with the start at boot (starts that reach the screen, time
to the first frame, each failure's RESULT line), then one warm `reboot`.

### L1b bench

What L1b adds (OOS 0048–0050): CH4's offset and the trigger level follow the screen. With no capture armed (the stop
sequence first when a capture or its playback ran) an offset goes to CH4's offset DAC `0x28` in a bracket of `0x1000`
bit 8, its code from the calibration the start read, then the two level pairs; a level is the two pairs alone (the
words `bringup --until first-frame` writes for the same `--offset-mv`/`--level-mv`). The screen keeps the offset within
±1 V and the level within 4.5 divisions of the screen's centre (`-4.5 x 50 mV - offset` to `4.5 x 50 mV - offset`) and
toasts a value set back to its limit; the status line reads `MHO900 (OOS's own start): CH4, 1 MOhm, DC, 50 mV/div,
offset O mV, ..., edge trigger on CH4 at L mV; ...`. The start takes `--offset-mv`/`--level-mv` (`oos-mho-live
--offset-mv MV --level-mv MV` by hand, `/oos/mho-start-settings` at boot) and the screen starts from them. Values are at
CH4's input: the first target keeps the screen's probe ratio at 1×.

Set-up: as the L1 bench (the side-install image of a build with OOS 0048–0050, `autoAcquisition` on, developer access,
RAM boot, the temperature log first, the owner at the scope). Signal: the 10:1 probe on the scope's 1 kHz
probe-compensation output on CH4, 0 to about 0.31 V at CH4's input. Reference: stock's own measurement of that signal
on unit 2 (CH4 1×, 50 mV/div, offset −150 mV, DC): **1000.0 Hz, top 0.3104 V, base 0.0015 V, amplitude 0.3089 V, duty
50.0 %**. Measurements by SCPI on port 5555: `:MEASure:ITEM? <item>,CHANnel4` with the items of frequency, top,
base, amplitude and positive duty.

1. **The boot start**, as L1 item 1 with no `/oos/mho-start-settings`: the report's `mho-start: CH4's offset 0 mV, the
   trigger level 0 mV`, `RESULT: acquiring ...`; the status line `offset 0 mV ... at 0 mV`.
2. **Offset and level from the screen.** CH4's offset −150 mV and the trigger level +150 mV from the screen (knobs or
   menus; `:CHANnel4:OFFSet -0.15` and `:TRIGger:EDGE:LEVel 0.15` do the same): no toast, the status line `offset -150
   mV ... at 150 mV`, the whole square on the screen (it spans −50 mV to 350 mV), triggered on its rising edge, and no
   acquisition stop in the status line.
3. **Measurements.** Sweep AUTO: each item three times. Pass: frequency within 1 % of 1000.0 Hz; top, base and amplitude
   within 3 % of stock's swing (0.3089 V: ±9.3 mV) of stock's values; duty within 1 % absolute of 50 %. Record the
   values.
4. **The trigger point.** 50 frames, each by `:SINGle`, waiting until it has stopped (`:TRIGger:STATus?` `STOP`), then
   read in native memory: `:WAVeform:SOURce CHANnel4`, `:WAVeform:MODE RAW`, `:WAVeform:FORMat WORD`,
   `:WAVeform:PREamble?` (10,000 points, x increment 200 ns), `:WAVeform:DATA?` (the screen's record would be
   recentred on a crossing by the screen and does not show the board's trigger point; `/screen.png` only for the
   look). Pass: in every frame the rising crossing of 150 mV at the native sample index of the pre-trigger points (the
   record's point 5000, the screen's centre) within 5 samples (1 µs). Then the level at 80 mV and at 230 mV (about 25 %
   and 75 % of the swing), 10 frames each: the crossing of that level on the rising edge at the same index.
5. **The limits.** The offset turned beyond −1 V and beyond +1 V stops at the limit with the toast `... not applied: the
   offset beyond ±1 V`; at offset −150 mV the level turned beyond 375 mV or below −75 mV stops there with the toast
   `the trigger level beyond 4.5 divisions of the screen's centre`; an offset change that takes the level out of its
   range moves the level with it (offset −1 V: the level at most 1.225 V). Nothing stops the acquisition.
6. **NORMAL.** Offset −150 mV. Sweep NORMAL, level 150 mV: frames as in AUTO. Level 350 mV (above the signal's top): no
   new frames, the status `waiting for the trigger (NORMAL)`, `:SYSTem:STATe?`'s decoded count still; level back at 150
   mV: frames again. The tip on its ground clip at level 150 mV: waiting; off the clip: frames. Sweep AUTO with the level
   at 350 mV: frames keep coming (AUTO triggers by itself), not on an edge.
7. **SINGLE.** Level 150 mV: SINGLE takes one frame on a rising edge and the board stops (the decoded count rises by
   one); SINGLE again: another. Level 350 mV: SINGLE waits (`waiting for the trigger`); the level back at 150 mV takes
   the frame.
8. **STOP and RUN.** STOP: the screen freezes, the decoded count stops; an offset change in STOP moves the frozen trace
   on the screen, and the board takes it at RUN (the status line then names it); RUN goes on with the new offset.
9. **Power-off.** With the board acquiring, OOS's power menu → power off: record whether the unit goes off and stays off,
   and whether a restart follows (G-PMIC-2).
10. **The start's setting.** `ssh root@<scope-ip> oos-mho-live --level-mv 300` with the UI acquiring: refused by
    `mho-start --own --check` (`the trigger level is outside -225 to 225 mV ...` in System info), the screen still
    acquiring. `ssh root@<scope-ip> oos-mho-live --offset-mv -150 --level-mv 150`: the report's
    `mho-start: CH4's offset -150 mV, the trigger level 150 mV`, the screen starts at −150 mV and 150 mV (CH4's offset
    and the trigger level read so on the screen, no toast), item 3's measurements pass without touching the screen.
    Then `echo '--offset-mv -150 --level-mv 150' > /oos/mho-start-settings`, power off and on: the boot start at the
    same values. `echo '--offset-mv x' > /oos/mho-start-settings`, reboot: `RESULT: refused: /oos/mho-start-settings:
    --offset-mv takes whole millivolts; nothing switched on` in System info, the demo on the screen; `rm
    /oos/mho-start-settings`.

Pass of items 2–8 and 10: L1's items 2 and 5 pass with this signal. Record each item's values and the build.

### L2 bench

What L2 adds (OOS 0051–0053): CH4's scale follows the screen over the 1 MΩ grid (every key from 1 mV/div to 10 V/div at
CH4's input; the probe ratio is the screen's factor), with its coupling (DC, AC, GND) and the 20 MHz limit. With no
capture armed a change goes to the board as stock's vertical setters compose it from the calibration files the start
read: the scale's record (bank 3 at full bandwidth on unit 2, bank 0 with the 20 MHz limit), its front-end range, the
gear code of its input gain on CH4's select lines, its zero and bandwidth corrections, the offset DAC code, the waveform
gain and the level words; DC/AC as register 7 bit 15, GND as the waveform gain 0 (a flat 0 V line while 0 V is on the
screen), the 20 MHz limit as the triplet (0, 0, 5) and `0x1004`'s lane filter flags. The offset limit is the scale's
record's (the data sheet's ranges: ±1 V up to 65 mV/div, ±10 V up to 274 mV/div, ±20 V up to 2.79 V/div, ±100 V above),
the level within 4.5 divisions of the screen's centre (the offset also within the data sheet's range, the same on
stock's records). The status line reads `MHO900 (OOS's own start): CH4, 1 MOhm, <DC|AC|GND>, <scale>[, 20 MHz limit],
offset O mV, ...`. `oos-mho-live --scale-mv MV` (and `/oos/mho-start-settings`) starts at another scale. Not covered,
the screen sets them back with a toast: 50 Ω, other bandwidth limits, CH1–CH3 (the time base and depth: [L3](#l3-bench)).

Which input-gain path each scale takes on stock's records (the gear lines show it, as stock sets them): input gain 0 up
to 65 mV/div (VGA 0 up to about 8 mV/div, then VGA 1; gear 0), input gain 1 from 66 mV/div (gear 4: line `c` high),
input gain 2 from 275 mV/div (gear 0), input gain 3 from 2.8 V/div (gear 1: line `a` high). Remote, after each scale
change: OOS requests a select line, sets it and releases it, so `/sys/kernel/debug/gpio` lists the lines without a
level; read the GPIO3 bank's data register instead (RK3399 TRM, read only), `ssh root@<scope-ip> devmem 0xff788000 32`:
bits 26, 27 and 28 are `afe_sel_a_ch4`, `_b_` and `_c_` (the direction register at `0xff788004` has the three set).

Set-up: as the L1b bench (the side-install image of a build with OOS 0051–0053, `autoAcquisition` on, developer access,
RAM boot, the temperature log first; the owner at the scope for the items marked **owner**). Signal: the 10:1 probe on
the 1 kHz probe-compensation output on CH4, 0 to about 0.31 V at CH4's input; reference stock's measurement on unit 2:
**1000.0 Hz, top 0.3104 V, base 0.0015 V, amplitude 0.3089 V, duty 50.0 %**. Measurements over SCPI on port 5555
(`:MEASure:ITEM? <item>,CHANnel4`: frequency, top, base, amplitude, positive duty), settings by SCPI (`:CHANnel4:SCALe`,
`:CHANnel4:OFFSet`, `:CHANnel4:COUPling`, `:CHANnel4:BWLimit`, `:CHANnel4:PROBe`, `:TRIGger:EDGE:LEVel`) or the knobs.
Pass at a scale where the whole square is on the screen: frequency within 1 % of 1000.0 Hz, top, base and amplitude
within 3 % of stock's swing (±9.3 mV) of stock's values, duty within 1 % absolute. Where the square is larger than the
screen, the plateau on the screen instead: 20 frames by `:SINGle` read in native memory (`:WAVeform:MODE RAW`,
`:WAVeform:FORMat WORD`, `:WAVeform:PREamble?`, `:WAVeform:DATA?`), the mean of the samples whose voltage lies within
±1 division of the screen's centre (the plateau there; the edges and the clipped other half fall outside), within ±9.3
mV of stock's top (or base). Record each value, the gear lines and the status line.

1. **The start at another scale.** `ssh root@<scope-ip> oos-mho-live --scale-mv 100 --offset-mv -155 --level-mv 155`:
   the report's `mho-start: CH4 at 100 mV/div, its offset -155 mV, the trigger level 155 mV`, `the start's
   calibration: ... (CH4 100 mV/div: bank 3 record 480)`, `RESULT: acquiring CH4 at 1 MOhm, DC, 100 mV/div, ...`; the
   screen comes up at 100 mV/div with that offset and level (no toast), gear line `c` high; the measurements pass.

2. **The scales from the screen** (sweep AUTO; each scale with its offset and level, then the measurements):

   | Scale | Offset | Level | Check |
   | --- | --- | --- | --- |
   | 5 mV/div | −310 mV | 300 mV | the top plateau (native memory) |
   | 20 mV/div | −310 mV, then 0 | 250 mV, then 50 mV | the top plateau, then the base plateau |
   | 50 mV/div | −155 mV | 155 mV | the measurements |
   | 100 mV/div | −155 mV | 155 mV | the measurements; gear `c` high |
   | 200 mV/div | −155 mV | 155 mV | the measurements; gear `c` high |
   | 500 mV/div | −155 mV, then −1 V | 155 mV | the measurements at both offsets (−1 V is inside input gain 2's ±20 V); gear low |
   | 1 V/div, 2 V/div | 0 | 155 mV | the measurements (top and base within ±9.3 mV; the swing is a third of a division at 1 V/div) |
   | 5 V/div | 0 | 155 mV | gear `a` high; the trace near 0 V and 0.31 V (the swing is 0.06 div: amplitude not judged); frames keep coming |

   Then 50 → 66 → 65 mV/div by the fine knob: the status line follows each key, gear `c` goes high at 66 mV/div and low
   again at 65 mV/div.

3. **The offset at one scale.** 100 mV/div, level 155 mV: offsets −255, −155, −55 and +45 mV (the whole square stays
   on the screen): top and base unchanged within ±9.3 mV at every offset (the trace moves by the offset's divisions).
   At 500 mV/div the same with offsets −155 mV, −1 V and −1.5 V.

4. **The limits.** At 50 mV/div the offset stops at ±1 V with the toast `... not applied: the offset beyond the
   scale's range`; at 100 mV/div it goes past 1 V (to −2 V: no toast) and stops at ±10 V; at −2 V and 100 mV/div the
   scale turned to 50 mV/div: the offset set to −1 V with the toast, the level moved into its range. Nothing stops the
   acquisition.

5. **AC.** 50 mV/div, offset 0, level 0: AC coupling: the square centred near 0 V (top about +0.155 V, base about
   −0.155 V; mean within ±10 mV of 0), 1000 Hz; then DC with offset −155 mV and level 155 mV: 0 to 0.31 V, the
   measurements pass. Record top, base and the mean in each.

6. **GND.** 50 mV/div, offset −155 mV: GND: a flat line at 0 V (native memory: every sample the ground code; the
   measurements' amplitude 0); frames keep coming in AUTO; record whether NORMAL at level 155 mV still triggers (stock's
   trigger path is not known to follow GND; with OOS's own path the board still triggers on the input and the status
   reads AUTO, as OOS's software finds no crossing in the flat record: set the level to 350 mV, above the signal, and
   the status reads WAIT); DC again: the square.

7. **The 20 MHz limit.** 50 mV/div, offset −155 mV: `:CHANnel4:BWLimit 20M`: the status line names it, the
   measurements pass (the records of bank 0); `:CHANnel4:BWLimit OFF`: back. Its attenuation needs a fast signal (item
   11).

8. **The probe ratio.** `:CHANnel4:PROBe 10`: the screen's scale and the measurements ten times (top about 3.1 V; the
   offset and the level stay in the screen's units, so set them to −1.55 V and 1.55 V first), the status line's scale
   (at the input) unchanged, nothing written to the board but a new capture; `:CHANnel4:PROBe 1`.

9. **What L2 does not cover.** `:CHANnel4:COUPling DC50`: the toast `... not applied: 50 Ohm`, CH4 back at DC, 1 MΩ, the
   board unchanged; `:CHANnel4:BWLimit 200M` (or another limit the menu offers): the toast, back to Auto (the board at
   full bandwidth).

10. **The start's options.** `oos-mho-live --scale-mv 12345` and `oos-mho-live --scale-mv 65 --offset-mv 1001` with
    the UI acquiring: refused by `--check` (System info names the reason), the screen keeps acquiring.

11. **Owner.** (a) The 20 MHz limit's attenuation: the MSO5000's generator, a sine of 30.0011 MHz, 500 mVpp, high-Z,
    into CH4 instead of the probe (100 mV/div, offset 0, level 0): at 5 MSa/s it aliases to a 1.1 kHz sine, whose
    `:MEASure:ITEM? VPP,CHANnel4` without the limit is the generator's amplitude within 10 %; with
    `:CHANnel4:BWLimit 20M` record the value (pass: below 70 % of the one without; a 20 MHz single pole gives 55 %);
    the probe back on the compensation output. (b) A power cycle with `echo '--scale-mv 200 --offset-mv -155
    --level-mv 155' > /oos/mho-start-settings`: the boot start at 200 mV/div; `rm /oos/mho-start-settings`.

Pass of items 1–6 and 8–10 (with the measurements at every scale of item 2 whose square fits the screen), 7 with item
11 (owner). The input-gain path 3 with a known signal (the MSO5000's generator at several volts, **owner**) is the next
step.

**The zero re-check** (remote; G-ACQ-23). OOS writes for each input gain the words stock's setters compose; its zero
lies below stock's reference from 100 mV/div up, and a fit of about −6.9 mV per V/div of scale plus 1 % of the offset
describes the bases without a term of the input gain. The cause is open; stock at 200 µs/div acquires 10k points at
5 MSa/s by its own setting, as OOS does, and its plateaus repeat to the code. Set-up as above (CH4 alone, 1 MΩ,
DC, probe 1, full bandwidth, 200 µs/div, edge on CH4, level 155 mV, sweep AUTO; the probe stays on the
probe-compensation output). The settings, in this order: 50, 100 and 200 mV/div (offset −155 mV), 500 mV/div (−155 mV,
then −1 V), 1 and 2 V/div (offset 0); at each the scale, then the offset, then the level, all three read back.

The plateaus at a setting: 20 frames, each by `:SINGle` and a wait until `:TRIGger:STATus?` reads `STOP`;
`:WAVeform:SOURce CHANnel4`, `:WAVeform:MODE RAW`, `:WAVeform:FORMat WORD`, `:WAVeform:POINts 10000`,
`:WAVeform:PREamble?` and `:WAVeform:DATA?` (check the number of points; the frame's own preamble converts its codes);
in each frame the median of the samples above and of those below the midpoint of its range (top and base), then the
median over the frames; `:RUN` again before any acquisition setting changes.

1. **Stock** (the unit started under stock, acquiring; SCPI on port 5555). Save the settings to be changed. Before
   changing the depth record `:ACQuire:MDEPth?` (AUTO if so), `:ACQuire:TYPE?` and `:ACQuire:SRATe?` at 200 µs/div:
   this is stock's recorded depth for the re-check. The plateaus at every setting at that depth; then
   `:ACQuire:MDEPth 10k` (check 10,000 points and `:ACQuire:SRATe?` 5 MSa/s, else record the run as unmatched) and the
   plateaus at every setting again, the same acquisition type and order. Restore the saved settings.
2. **OOS** (the L2 image): the plateaus at every setting, each setting applied twice, from a given setting before it:
   once from 50 mV/div at −155 mV and once from 2 V/div at 0 (from 200 mV/div at −155 mV where that is the target's
   own scale).
3. **The offset excursion** (both systems, OOS's at its 5 MSa/s and stock's at 10k points): at 500 mV/div, −155 mV the
   plateaus twice; then −1 V and back to −155 mV without changing the scale, the plateaus again; the results before
   and after kept apart.

Pass: top and base each, at every setting, within ±3 mV or ±0.01 division, whichever is larger (0.01 division is 75
of the waveform's 7500 codes per division, about four and a half ADC steps), between OOS and stock at 5 MSa/s and
between a setting's two applications and the excursion's before and after; record the signed differences also on a
pass. Then compare, plateau by plateau, stock at 5 MSa/s minus stock at its recorded depth with OOS minus stock at
that depth: a stock depth difference in the same direction, with OOS agreeing at 5 MSa/s, points at the sample rate
(it names no stage of stock's path and does not establish the rate of the earlier reference); if both stock runs had
the same rate, the rate is untested. A failure at 5 MSa/s keeps a difference between the systems open, a failure
between applications a dependence on the settings before; then the grounded input at each input gain under both
systems (owner).

### L3 bench

What L3 adds (OOS 0054–0056): the time base, the memory depth and the horizontal position follow the screen, and
`oos-mho-live --timebase-ns NS --depth N` (and `/oos/mho-start-settings`) starts at another time base and depth (at
position 0). Each setting is composed by stock's timing formulas for CH4 alone: the rate `min(4 GSa/s,
trunc(trunc(D·10¹⁵/S)/10))` with stock's substitutions, the memory range of whole samples per pixel where the screen is
(the frame), the pre- and post-trigger points from the position, the delay codes, transfer counts and AUTO's timers;
with nothing armed it goes to the board as stock's configuration pass. Covered: the depths 1k, 10k, 100k, 1M, rates up
to 500 MSa/s with a whole number of samples per pixel, 20 ms/div at most, the position within 5 divisions less a sample
of the centre (the trigger point on the screen; the board takes it in whole sample periods). The screen keeps the rest
back with a toast: Auto and deeper depths to 10k, a time base not covered to the next covered one in the direction it
was turned (else the nearest), a position beyond the limit to the limit. The status line reads `MHO900 (OOS's own
start): CH4, ..., <time base>, <depth> points[, position P us], edge trigger ...`. The frame is the memory range, so
`:WAVeform:MODE RAW` returns the screen's samples (`1000·q` points, half the record where the substituted rate gives
five samples per pixel), the trigger point at its sample `(5·S − T)/dt`; `:ACQuire:SRATe?` and `:ACQuire:MDEPth?`
read the board's rate and the record's depth from the frames (expected values below).

The covered time bases with their rate, the frame's points and the trigger sample at position 0:

| Depth | Time base | Rate | Points (frame) | Trigger sample |
| --- | --- | --- | --- | --- |
| 1k | 200 ns/div | 500 MSa/s | 1000 | 500 |
| 1k | 2 us/div, 10 us/div to 20 ms/div (1-2-5) | 50 MSa/s at 2 us/div, 1000 points / (10·S) above | 1000 | 500 |
| 10k | 2 us/div | 500 MSa/s | 10000 | 5000 |
| 10k | 10 us/div | 50 MSa/s (100 substituted) | 5000 | 2500 |
| 10k | 20 us/div | 50 MSa/s | 10000 | 5000 |
| 10k | 50 us/div | 10 MSa/s (20 substituted) | 5000 | 2500 |
| 10k | 100 us/div to 20 ms/div | 10 MSa/s to 50 kSa/s (10000 / (10·S)) | 10000 | 5000 |
| 100k | 20 us/div | 500 MSa/s | 100000 | 50000 |
| 100k | 100 us/div | 50 MSa/s (100 substituted) | 50000 | 25000 |
| 100k | 200 us/div to 20 ms/div | 50 MSa/s to 500 kSa/s (except 500 us/div: 10 MSa/s, 50000 points) | 100000 | 50000 |
| 1M | 200 us/div | 500 MSa/s | 1000000 | 500000 |
| 1M | 500 us/div | 125 MSa/s (200 substituted) | 625000 | 312500 |
| 1M | 1 ms/div, 5 ms/div | 50 / 10 MSa/s (substituted) | 500000 | 250000 |
| 1M | 2 ms/div, 10 ms/div, 20 ms/div | 50, 10, 5 MSa/s | 1000000 | 500000 |

Set-up: as the L2 bench (the side-install image of a build with OOS 0054–0056, `autoAcquisition` on, developer access,
RAM boot, the temperature log first; the owner at the scope for the items marked **owner**). Signal: the 10:1 probe on
the 1 kHz probe-compensation output on CH4 (0 to about 0.31 V at CH4's input); stock's reference on unit 2: **1000.0 Hz,
top 0.3104 V, base 0.0015 V, amplitude 0.3089 V, duty 50.0 %**. CH4 at 50 mV/div, offset −155 mV, level 155 mV, DC.
Settings by SCPI on port 5555: `:TIMebase:HREF:MODE CENTer` first (so a scale change does not move the position),
`:TIMebase:MAIN:SCALe`, `:TIMebase:MAIN:OFFSet`, `:ACQuire:MDEPth`; read back `:ACQuire:SRATe?`, `:ACQuire:MDEPth?`. A
frame: `:SINGle`, wait until `:TRIGger:STATus?` reads `STOP`, `:WAVeform:SOURce CHANnel4`, `:WAVeform:MODE RAW`,
`:WAVeform:FORMat WORD`, `:WAVeform:PREamble?` (points and x increment), `:WAVeform:DATA?`; the trigger sample is the
first sample at or above 155 mV after one below it nearest the expected sample. Pass: the rate, points and x increment
as the table gives them; where the screen holds two periods or more (500 us/div and slower) frequency within 1 % of
1000.0 Hz, period within 1 %, duty within 1 % absolute (`:MEASure:ITEM? <item>,CHANnel4` for frequency, period and
positive duty, each ×3); top and base within ±9.3 mV of stock's at every setting where a plateau of the square is on the
screen; the rising crossing at the expected trigger sample ±5 samples in 20 of 20 frames. Record each value, the status
line, the temperatures and any toast.

1. **The start at another time base and depth.** `ssh root@<scope-ip> oos-mho-live --timebase-ns 2000 --depth 10000
   --offset-mv -155 --level-mv 155`: the report's `mho-start: CH4 at 50 mV/div, ... ; 2 us/div, 10k points (500000000
   Sa/s)`, the self-test frame of 20016 bytes, `RESULT: acquiring CH4 at 1 MOhm, DC, 50 mV/div, 2 us/div, 10k points,
   ...`; the screen comes up at 2 us/div and 10k (no toast), `:ACQuire:SRATe?` 5E8; the rising edge at sample 5000.
   Then `--timebase-ns 200 --depth 1000` (500 MSa/s, 1000 points, edge at 500) and `--timebase-ns 200000 --depth
   1000000` (500 MSa/s, 1M points, a 2,000,016-byte frame), each the same way.
2. **The time bases at 10k from the screen** (sweep AUTO, position 0): every row of the table at 10k, from 2 us/div up
   to 20 ms/div and back, each with the rate, points, x increment, trigger sample, plateaus and, from 500 us/div, the
   measurements. At 10 us/div and 50 us/div the frame is half the record (5000 points).
3. **The other depths** (`:ACQuire:MDEPth 1k|100k|1M`): 1k at 200 ns/div, 2 us/div, 1 ms/div; 100k at 20 us/div,
   100 us/div (50000 points), 1 ms/div; 1M at 200 us/div, 500 us/div (625000 points), 2 ms/div, 20 ms/div; the same
   checks; at 1M, running, each measurement query repeated every 0.5 s until it is not 9.9E37, at most 10 s (the first
   starts the analysis of the running record, OOS 0057; record the time), then ×3 2 s apart: a value each time, within
   the pass limits. At 1M and 200 us/div record the frames per
   second (two `:SYSTem:STATe?` decoded counts 10 s apart), oos-ui's CPU share (`top -b -n 1`) and the FPGA
   temperature over 10 minutes.
4. **The position** (sweep NORMAL, level 155 mV): at 2 us/div and 10k `:TIMebase:MAIN:OFFSet` −4E-6, 0, 4E-6 and
   9.998E-6: the crossing at samples 7000, 5000, 3000 and 1 (±5); at 50 us/div and 10k (dt 100 ns, 5000 points)
   −1E-4, 0 and 2E-4: samples 3500, 2500 and 500; at 200 us/div and 1M 5E-4: sample 250000. The status line names each
   position; the plateaus unchanged.
5. **What is held back.** At 10k `:TIMebase:MAIN:SCALe 1E-6`: the toast `... not applied: the time base ...`, the screen
   at 2 us/div; the knob from 2 us/div one step up: 10 us/div (5 us/div is not covered at 10k), one step down from
   10 us/div: 2 us/div; `:TIMebase:MAIN:SCALe 5E-2`: 20 ms/div; `:ACQuire:MDEPth 10M` and `:ACQuire:MDEPth AUTO`: the
   toast, 10k; at 2 us/div `:TIMebase:MAIN:OFFSet 1.2E-5`: the toast, the position 9.998 us. Nothing stops the
   acquisition.
6. **The start's options refused.** With the screen acquiring: `oos-mho-live --timebase-ns 1000` (1 GSa/s at 10k),
   `--depth 5000000`, `--timebase-ns 50000000` (50 ms/div), `--timebase-ns 300`: refused by `--check` with the reason in
   System info, the screen keeps acquiring.
7. **Owner.** (a) The MSO5000's generator into CH4 instead of the probe (high-Z, through a BNC tee into the MSO5000's
   CH1 too), CH4 at 100 mV/div, offset 0, level 0: a 100 kHz square of 300 mVpp at 10k and 2 us/div, 10 us/div,
   20 us/div, 1k and 2 us/div: OOS's frequency and duty against the MSO5000's on the same signal within 1 % and 1 %
   absolute; a 10 MHz sine of 300 mVpp at 1k and 200 ns/div: frequency within 1 %. (b) A power cycle with `echo
   '--timebase-ns 2000 --depth 1000' > /oos/mho-start-settings`: the boot start at 2 us/div and 1k; `rm
   /oos/mho-start-settings`.

Pass of items 1–6 and 7 (owner).

### VOP links: HDMI

Items 1–6 of the VOP-link read list are verified (Display, above). Item 7, only if the owner wants it, as it is
expected to garble the panel: plug HDMI, then read `vpll` in `/sys/kernel/debug/clk/clk_summary` again and look at the
panel (G-DISP-5: HDMI's mode moves VPLL under the panel). The list, for a repeat (read only, in order):

1. `ls /proc/device-tree/dsi@ff960000/ports/port@0 /proc/device-tree/hdmi@ff940000/ports/port@0
   /proc/device-tree/vop@ff900000/port /proc/device-tree/vop@ff8f0000/port`: DSI's input only `endpoint@1`, HDMI's only
   `endpoint@0`, no `endpoint@1` in VOP-big's port, no `endpoint@2` in VOP-lit's.
2. `cat /sys/kernel/debug/pm_genpd/pm_genpd_summary`: `vopl` on and `ff8f0000.vop` active; `vopb` off and
   `ff900000.vop` suspended (HDMI unplugged).
3. `grep -E 'vpll|dclk_vop|aclk_vop|hclk_vop' /sys/kernel/debug/clk/clk_summary`: `dclk_vop1` 68 MHz under
   `dclk_vop1_div` under `vpll` (408 MHz), enabled; `aclk_vop1` and `hclk_vop1` enabled; `dclk_vop0`, `aclk_vop0`
   disabled.
4. `cat /sys/kernel/debug/dri/*/state`: the DSI connector on crtc-1 (VOP-lit), crtc-1 enabled at 1024x600, crtc-0
   disabled. With `modetest` in the image, `modetest -M rockchip -e`: possible CRTCs DSI `0x2`, HDMI `0x1`.
5. Only once items 2 and 3 show `vopl` on, `ff8f0000.vop` active and `hclk_vop1` enabled: `devmem 0xff8f000c 32`,
   expected `0x0003d000` ([Register reads under the kernel](#register-reads-under-the-kernel)).
6. The panel shows OOS correctly.

Do not read the GRF's VOP select (`GRF_SOC_CON20`, `0xff776250`) with `devmem`: the DSI driver enables `pclk_vio_grf`
only around its own write. VOP-big is idle without HDMI: read its `SYS_CTRL1` (`0xff90000c`, expected `0x0003d000`)
only while HDMI scans out from it.

### Other open items

- S1: `clock-table --compare` of a table with SDCLKout5's format off (`oos-fpgad clock-table | sed
  's/0x011715/0x011705/' > /tmp/sdclk5-off.txt`) gives `R279 0x0117: differs beyond the documented fields (NOT
  documented)`, exit 1; then `--until adc --clock-table /tmp/sdclk5-off.txt` fails at the meter, and `--until adc`
  with OOS's table reads 49999 again; `rm` the file.
- S3: stock's corrected front-end words, only if `:CALibration:AFE:REG?` is qualified as a read-only query.
- S4 and later: the carry A/B of `0x1018` (G-ACQ-3), necessity tests of single bootstrap entries (G-ACQ-1), the
  A/Bs of the fields without a known meaning (G-ACQ-4, G-ACQ-9, G-ACQ-10); other settings (S6).
- SYSREF alignment and downstream timing: lock and the clock meter do not show them (G-ACQ-12).
- The generators (OOS 0021) and the zoom words (OOS 0022) on OOS's own path (G-ACQ-20).
- `eth.mac = vendor`; the UI's developer-access rows (OOS 0018); entering mask ROM from OOS (G-BOOT-4); `--ums`.
- The PL330s in the open chain; U-Boot 0026's refusal of a low CPLL; the failure paths of U-Boot 0025, 0028–0030.
- Thermal: [checks](#thermal-checks) 2 (acquisition, external source) to 8.
- OOS's own power-off (the power menu or `oos-panel power-off`, which send the board controller's off request): whether
  unit 2 stays off and the board unpowered (G-PMIC-2).

### H0: no writes

1. Whole-card backup of the stock card (`nix run .#backup-card`): the image, its checksum and the card's identity record
   (capacity, CID when read in an SD/MMC host), a second copy of all three.
2. Under stock, read and note: panel ID, touch register `0xa8`, PHY ID, the kernel log of the stock boot, and the CPU's
   voltage bin if the stock kernel's log or efuse shows it (G-CPU-1: bin 2 needs `rk3399-t.dtsi`; how to read it is
   open).
3. Find the UART2 pads if possible (the full card's first boot has no other output). Logic level not known.
4. Under stock, with network ADB on: `nix shell .#oos-tools -c oos-mho-check <scope-ip> --no-scpi` (read-only, no SCPI
   changes). Note the unit's hardware code (S1: `/sys/class/hdcode/hdcode_dev/hdcode_value`, the stock driver's value
   of the four strap inputs, 0–15) and check S2 (`/rigol/resource/conf/version.txt` maps each code to the FPGA image OOS
   assumes) and S3 (this unit's image is in `/rigol/FPGA`). S1 unreadable or S2/S3 `FAIL`: no FPGA bring-up in H1. OOS
   picks the clock table `init_all_clock_V00_0{1,2,3}.txt` for codes 1, 2 and 3–11 and refuses 0 and 12–15 (stock takes
   `_03` for every code but 1 and 2), so such a code also stops H1. The unit's own `vendor.bin` can be checked offline
   from the backup: `nix run .#vendor-bin -- <backup>/vendor.bin`, with its `cal_tmp_hex.log` beside it (OOS's checks,
   stricter than the stock loader's; the stock DNA log must exist).

### H1: side-install on a copy of the stock card

Stock loader, mainline kernel. The stock loader lights the panel, so a dark panel here points at the kernel. Build the
image with `oos.features.autoAcquisition = false`; start each acquisition step by hand after the one before passed.

| Step | Pass | Gap |
|---|---|---|
| kernel starts (UART2 115200, or `/sys/fs/pstore` on the next stock boot) | `oos: development initramfs` | – |
| panel picture after the logo | OOS screen | G-DISP-1/2/4 |
| touch | taps hit | G-TOUCH-1 |
| Ethernet, cold start | 100 Mbit/s, DHCP | G-NET-1 |
| fan and zones from the kernel's start | `pwm1` at the ladder's level for the hotter of the CPU and GPU zones, airflow at the vent, `cpu-thermal` and `gpu-thermal` `enabled` with policy `step_wise`, no `fpga-thermal` | G-THERMAL-1 |
| zones logged before anything powers the board | a sample every 10 s, CPU and GPU numeric, FPGA `absent` | G-THERMAL-1 |
| FPGA bring-up without `--yes` | code, table, image and straps as expected (below) | – |
| FPGA bring-up (`oos-fpgad bringup --hw-code <hw-code> --until adc --yes`) | DONE high, PCIe link, `xdma_chr` binds, `0x1210 = 49999` | G-SPI-1, G-FPGA-1, G-MOD-1 |
| FPGA zone after `xdma_chr` binds | `fpga-thermal` listed, `enabled` and numeric before any load, hwmon `xdma`, the kernel's `first valid reading` line, one `mho-poll` cross-check | G-THERMAL-1 |
| PCIe speed and width | `current_link_speed` 2.5 GT/s, x4 | G-PCIE-1 |
| read-out throughput and errors at 2.5 GT/s, short and attended | numbers recorded | G-PCIE-1 |
| first acquisition (`--until first-frame` as in [S5 cold start](#s5-cold-start)), short and attended, then power off | the compensation square | – |
| one-shot | next power-on starts stock | – |

FPGA bring-up: without `--yes` the tool prints the code, the clock table and FPGA image it selects, and the strap
inputs `hd_code0..3`. Go on only when the table is the one H0's code gives, the image the one S3 named, and the straps
read the code's four bits, most significant first (3: `0 0 1 1`, read under mainline on unit 2). A refused code,
another table or image, or other strap levels: stop and record what it printed.

H1 allows only a short, attended first acquisition and throughput measurement, with airflow confirmed at the vent; the
stop rules are under [Cooling](#cooling-and-the-temperature-log).

#### Thermal checks

G-THERMAL-1; record pass or fail and what was seen, no unit values beyond temperatures.

1. Board sensors (TMP421s), receive-only: `i2cdetect -r -y 4` before `power` and after `xdma_chr` binds (`-r` probes
   with a read, never a write); record which of `0x1d`, `0x1f`, `0x2a`, `0x4c`, `0x4f` answer, nothing more (a register
   read writes the register pointer, and that bus also carries the stock session FRAM). Done on unit 2: none answer.
2. Validity of `0x1438`: the kernel's lines after `xdma_chr` binds; `temp1_input` of hwmon `xdma` changes over minutes
   (done on unit 2); it stays numeric with acquisition running and with the generator's external source on and off
   (open).
3. Image target: the part the bring-up prints for the image (`for part …`); it does not identify the fitted part or its
   temperature grade.
4. Fan through a reboot: airflow at the vent during an orderly `reboot` (`fan-shutdown-percent`).
5. The zone's life over at least three FPGA reloads: `fpga-thermal` disappears with `rmmod xdma_chr` and appears with
   `modprobe`; `pwm1` holds across the reload unless the CPU or GPU zone changes its request; no oops or warning.
6. Cross-check: with the temperature loop running, one `mho-poll` run (`nix build .#oos-fpgad`, then `ssh
   root@<scope-ip> 'cat > /tmp/mho-poll && chmod +x /tmp/mho-poll' < result/bin/mho-poll`; on the scope `/tmp/mho-poll
   --seconds 10 --words 1438 /tmp/xadc.run`, only while `xdma_chr` is bound and no `oos-fpgad` step runs) converts to
   within 1 °C of `temp1_input`.
7. Critical action: whether OOS's orderly power-off (the power menu or `oos-panel power-off`, which send the board
   controller's off request) with the board up leaves the unit off and the board unpowered (a shell `poweroff`, which
   skips that request, restarted unit 2 into stock); by observation, never by heating. Only then may the FPGA zone get
   a critical trip (G-PMIC-2).
8. Baseline under acquisition, after item 2's short run stayed within the stop limits: the log over at least 30 minutes
   of acquisition after the FPGA's bind and as long again idle with the board up, attended. Record where each phase
   settles (the hottest zone and `pwm1`) and whether the fan alternates between two neighbouring levels. Pass: no
   `pwm1` that differs for a minute or more from the level of the highest trip the hottest zone holds; no stop limit
   reached.

### H2: full card on a spare card

The card's first stage is Rockchip's DDR init v1.30 (`oos.uboot.dramInit = "rockchip-blob"`, the default). It, U-Boot's
open TPL and U-Boot's panel output have run from RAM (above); from a card nothing has.

| Step | Pass | Gap |
|---|---|---|
| DRAM init (UART2 1.5 Mbaud; if the blob's lines do not read, try 115200) | Rockchip's banner `DDR Version 1.30 20230417`, its lines for both channels: LPDDR4 at 856 MHz, 4096 MB in total; then SPL, and U-Boot's `DRAM:` line 4 GiB (U-Boot may add an effective 3.9 GiB); the log noted beside the stock card's (v1.26) | G-DDR-1/2 |
| memory stress (stressapptest or memtester, 1 h) | no errors | G-DDR-2 |
| U-Boot prompt; front-panel MCU after the power-mode frame | the scope stays on | G-MCU-1 |
| USB keyboard at U-Boot's prompt (`oos.uboot.usbKeyboard`, default on) | with a keyboard on a front USB-A port before power-on: `starting USB...` and a device count before the boot delay (the root hub counts as one); a key during the 2 s delay stops autoboot and what is typed appears at the prompt on the panel. Without a keyboard the delay passes. Note the time from the banner to the delay with the ports empty, with a keyboard and with a hub; the rear port is not touched by U-Boot | G-USB-1 |
| U-Boot lights the panel before the boot script's first `OOS:` line | U-Boot's logo at the top right, backlight on, picture steady, U-Boot's console on the panel (`stdout=serial,vidconsole`) with the boot script's `OOS:` lines. On UART2 none of `Failed to probe video device`, `failed to get mipi dphy`, `failed to attach bridge`, `failed to enable bridge`, `failed to initialize mipi dsi host`, `no display controller drives the host`, `cannot drive the reset GPIO`, `failed to write register`, `failed to get available command FIFO`, `failed to write command FIFO`, `Can not find best_freq for DPHY`. At `booti` the screen goes dark (no `scanout did not stop`, `cannot switch the backlight off`, `cannot assert reset`) until the kernel lights it. Display errors do not stop the boot: note whether the backlight came on. UART2 stopping after the banner, before any `OOS:` line: suspect the display set-up (an unclocked or unpowered block hangs the bus); build without the display lines of `boards/mho900/u-boot/config.nix` to confirm | G-DISP-6, G-DISP-7, G-DISP-2, G-DISP-3 |
| kernel from `oos-image` | as in H1 | – |
| U-Boot's image check | `OOS: oos-image holds a valid image`; the time from `OOS: checking oos-image` noted (read and SHA-1 of about 40 MB) | G-BOOT-1 |
| PL330 DMA present | both controllers bound, `id` `00241330`, `/dev/spidev5.0` present | G-TFA-1 |
| rail voltages after a cold start | in the developer image over SSH, before anything else touches the PMIC: `i2cget -f -y 0 0x1b REG b` for `0x23`, `0x24`, `0x25`, `0x26`, `0x2f`, `0x30`, `0x33`, `0x34`, `0x38`, `0x39`, `0x90` and `0x3b`..`0x4a`; compare the selector fields (`0x0f` for LDO3, `0x1f` for the others). Expected: `0x24` `ff`, `0x23` with bits 5 and 6 set, `0x3b`, `0x3d`, ..., `0x49` `00 0c 0a 0c 0c 07 0a 0c`, `0x90` and the buck selectors as under stock; the sleep registers as the PMIC came up. Then `regmap/0-001b/registers`, `regulator_summary` and `dmesg \| grep Bringing` (no line for the eight fixed LDOs). Register readings show programming, not voltages | G-PMIC-1, G-PMIC-2 |
| `/oos` and `/rigol` on the SD card's partitions | `oos-part oosdata` and `oos-part rigol` print devices; `/proc/mounts` lists the first on `/oos` (`rw`) and, with unit data supplied, the second on `/rigol` `ro`; `/tmp/oos-data.log` shows no formatting | – |
| start count reset by rcS; three failed starts roll back | `oos-oneshot: start count reset (read back)` in the kernel log; otherwise as in `checks.qemu-boot-logic` | – |
| update into `oos-image`, previous image in `oos-rollback` | as in `checks.qemu-userland` | – |

If the DRAM init fails (no banner, training errors, less than 4 GiB, errors under stress), fall back in this order and
note each result in G-DDR-1/2:

1. **v1.26, the stock card's blob**: Rockchip's `rk3399_ddr_800MHz_v1.26.bin` from rkbin `a14a9fc504fb`
   (`https://raw.githubusercontent.com/rockchip-linux/rkbin/a14a9fc504fb/bin/rk33/rk3399_ddr_800MHz_v1.26.bin`,
   153,452 bytes, SHA-256 `ad7f3e9f9e0e13fb429e9a3a1abc5ef1985b945c6a333de27a2fc9ed7f1f9279`). It is not a value of
   `oos.uboot.dramInit`: nixpkgs' `rkbin` has only v1.30, and rkbin had no `LICENSE` file at that commit (Rockchip added
   one "for the repository" in `b4558da0860c`; whether it covers files published before it is open). For the test, pass
   it to U-Boot in place of v1.30 (`ROCKCHIP_TPL` in `nix/modules/boot/uboot.nix`, a `fetchurl` with the hash above),
   on the owner's machine only; expected banner `DDR Version 1.26 20210628`.
2. **`open`**: `oos.uboot.dramInit = "open"`, U-Boot's TPL: `LPDDR4, 800MHz` and 4 GiB (G-DDR-1 for the cost).

### H3 (optional): 5.0 GT/s

Only if H1 shows the read-out is limited by the link. Build with `oos.hardware.pcie.allowGen2 = true`, read the
warning, compare throughput and error counts. Background: [background/pcie-link-speed.md](background/pcie-link-speed.md).

## Procedures

### How to RAM boot

`nix run .#ram-boot -- <scope-ip>` (`nix/scripts/ram-boot.sh`; `--help` for the options, `--markers` for the trace's
markers; `checks.ram-boot-mock` runs it against a mock adb, a mock xrock and a fake sysfs). The tool writes nothing to
any card, nor does the boot loader it starts. `--boot IMAGE` goes on to start the whole OOS system from RAM, and that
OOS writes to the card in the slot what it writes when started from it ([What is written](#what-is-written)); `--ums`
makes the card in the scope a USB disk of this computer, which can then write it.

- **Needs:** the scope under stock Android with network ADB on (port 55555) and root through `su`, its rear USB device
  port on this computer, and USB access to the mask ROM device (a udev rule such as `SUBSYSTEM=="usb",
  ATTR{idVendor}=="2207", ATTR{idProduct}=="330c", TAG+="uaccess"`, else root); the scope's Ethernet on this computer's
  network with a DHCP server, the cable in **before** the run (without a link every console write waits 4 s for the PHY
  and is lost, and the PHY's auto sleep may stop the MAC's clock, G-NET-1); this computer's firewall letting in UDP 6666
  (the console) and, for `--boot`, the TFTP port (NixOS: `networking.firewall.allowedUDPPorts = [ 6666 6969 ];`):
  without it nothing arrives.
- **Target identification:** exactly one Rigol device (`1ab1:…`; `1ab1:0452` on an MHO984) on this computer's USB, its
  port noted; ADB at the address must report `ro.product.model` `rk3399_rigol` before any register is touched. After the
  reset the mask ROM device (`2207:330c`) must appear at that same port and be the only Rockchip device (xrock opens the
  first `2207:*`); anything else stops the run. `--already-in-maskrom` is the mode for a unit already in mask ROM.
- **Mask ROM entry from stock Android:** `su -c 'sync; io -4 -w 0xff320300 0xef08a53c'` (stock's `/system/xbin/io`),
  read back, then `echo s`, `echo u`, `echo b` `> /proc/sysrq-trigger`; never `reboot`, whose reboot notifier
  overwrites the register. The ADB connection dying at the reset is expected.
- **Transfers** with xrock (`nix/pkgs/xrock/`, with our patch so that a failed or short transfer fails the command):
  `xrock extra maskrom --rc4 on --sram <0x471> --delay 10`, then `--dram <0x472>`; a failed 0x471 stops before 0x472.
  xrock reports a transfer, not that the stage ran.
- **The default stages** are the RAM-only U-Boot (`oos.uboot.ramOnly = "print-and-reset"`, `nix build
  .#uboot-ram-boot`): the card's configuration (Rockchip's DDR init as the TPL, no BootROM helper in SPL), but SPL's boot
  order names no device (`boards/mho900/u-boot/ram-boot-u-boot.dtsi`: a missing or bad FIT hangs SPL rather than reading
  the card), its environment (`boards/mho900/u-boot/ram-boot.env`) has no card device and no boot flow from a card,
  and its boot command prints on the panel, UART2 and the network that U-Boot ran and which address DHCP gave it,
  waits 10 s and resets (`CONFIG_BOOTDELAY=-2`). No card image can be built from that configuration. The card's own
  U-Boot is never uploaded by default: its boot flow writes the start counter of an OOS card. `--uboot DIR` or
  `--usb471`/`--usb472` take other stages, which run whatever they were built to run.
- **U-Boot's console over the network** (`oos.uboot.netconsole`, on in the RAM-only U-Boot, off in the card's; U-Boot
  0016, 0017; G-NET-3): `stdin`, `stdout` and `stderr` also go over UDP port 6666 as broadcasts (no `ncip`), with the
  unit's Ethernet address ([below](#the-units-ethernet-address-in-a-ram-boot)); `preboot` runs `dhcp`
  (`autoload=no`). The banner and DRAM line, printed before the console devices exist, are replayed from the
  pre-console buffer; the first datagrams come from `0.0.0.0` until the lease. The tool's listener
  (`nix/scripts/ram-boot-listen.py`, UDP 6666 on every interface) prints each line with a time stamp;
  `--no-netconsole` leaves it out; a port already taken stops the run before the scope is touched. The network
  console is U-Boot's input too: anyone on the link who sends to UDP 6666 types at U-Boot, so a trusted LAN only.
- **Afterwards** the tool watches the port (mask ROM, nothing, the Rigol device back) and ADB, and once stock is back
  reads PMUGRF `OS_REG0..3`: `OS_REG1` holds the marker of a traced U-Boot, else what stock left (`0xa` after a normal
  stock boot); `OS_REG2`/`OS_REG3` are the DRAM init's geometry.
- **Recovery:** the mask ROM request in `OS_REG0` survives a software reset; if a stage stalls, only a power cycle
  recovers (the tool says so at every failure after the request was written), and stock then starts from its card.

#### The whole OOS system from RAM: `--boot IMAGE`

`nix run .#ram-boot -- --boot IMAGE <scope-ip>` uploads the RAM-only U-Boot in its **prompt mode** (`oos.uboot.ramOnly
= "prompt"`, `nix build .#uboot-ram-boot-prompt`: `CONFIG_BOOTDELAY=-1`, `preboot` `dhcp; run oos_ready`) and drives
it over the network console. After `dhcp` U-Boot prints `OOS RAM boot: ready for commands at ADDRESS (Ethernet ...,
netmask ..., gateway ...)` and the prompt; the tool sends one line at a time, each after the prompt, to the address
and port U-Boot's datagrams come from:

```text
setenv serverip THIS-COMPUTER; setenv tftpdstp PORT    THIS-COMPUTER: this computer's address on the route to U-Boot
tftpboot ${oos_buf} oos.img                            the image into oos_buf (0x20000000); "Bytes transferred = N"
run oos_ramboot                                        boards/common/u-boot/oos-ramboot.env: the checks, then booti
```

- `oos.img` is the fixed name the tool serves the image under. The tool refuses a file larger than `oos_bufsize`
  (64 MiB) before any transfer, and `oos_ramboot` refuses a larger `filesize`. `oos_ramboot` checks the image as the
  card's boot flow does (`oos_mem`, `oos_header`, `oos_kernel`, the SHA-1 id, `oos_fdt`), finds the device tree
  (`oos_rsce`, below), copies kernel, ramdisk and device tree to their load addresses and runs `booti`. A refusal is an
  `OOS: tftp: ...` line followed by `OOS: the image of tftp did not start`. Milestones: `OOS: starting the image of
  tftp`, `Starting kernel ...`; the tool declares the hand-over after 10 s without a datagram from U-Boot and then asks
  an address that answers for OOS's web page (`http://ADDRESS:8080/`, title `OOS remote`): that page, or the panel, is
  the evidence that OOS runs (a ping at stock's address cannot tell OOS from a stock system back after a reset).
- Time limits: the ready line within `--boot-timeout` seconds (default 180), the prompt within 20 s of a command, the
  fetch within 300 s, the start within 60 s; each failure is named with the recovery line. U-Boot's `bootargs` is unset:
  the kernel command line is the image's `/chosen/bootargs`.
- **The TFTP server** (`nix/scripts/ram-boot-tftp.py`): read requests only, the one file as `oos.img`, octet mode,
  `blksize` and `tsize` answered, one transfer at a time, retransmission after 1 s, five times; UDP 6969 by default
  (`--tftp-port`).
- **Which image for which card:** `nix build .#boot-image-card` (`result/mho98-card.img`) is the full card's: the device
  tree raw, no `blkdevparts`; OOS finds its partitions by GPT name, so it is for a card with this build's layout
  ([layout.md](layout.md)) (with the stock card in the slot it starts but finds none of them). `nix build
  .#boot-image-side-install` (`result/mho98-side-install.img`) is the side-install's: the device tree in a Rockchip RSCE
  container, which `oos_rsce` locates after the id check (one entry named exactly `rk-kernel.dtb`, within the section);
  its `blkdevparts` name the stock layout: for the stock card or a copy in the slot. All acquisition runs use it.
- **What appears:** U-Boot's log, the ready line, the typed lines, `tftpboot`'s lines and bar, the `OOS:` lines; at
  `booti` U-Boot's scanout stops and the panel goes dark, then the kernel's console (Terminus 16x32), then OOS.

#### What is written

By the boot loader nothing, in either mode. By OOS, once up, what it does when started from the card in the slot: the
unit's `/rigol` is mounted read-only with `noload` (no journal replay); oosdata: the full card's image takes the GPT
partition `oosdata` and refuses one without an ext2 superblock (no formatting); the side-install's takes
`/dev/mmcblk0p1` from `blkdevparts=mmcblk0:16M@252M(oosdata)`, checks its place, and formats it (ext2) only when all 16
MiB read zero. With the full card's image `oos-oneshot` resets U-Boot's start count in the first sector of `oos-boot`
(OOSB, count 0; with no such partition it writes nothing); with the side-install's image `oos-update disarm` writes
`KRNL` over an `OOSK` at the stock boot sector (LBA 122880), so that stock boots at the next power-on, leaves a `KRNL`
alone and refuses any other magic.

#### Developer access in a RAM boot

An image built with `oos.devAccess` (README, "Developer access": the key and networks in a flake of your own, never in
this tree) has SSH for that key from the start, whatever the card's settings: `ssh -o UserKnownHostsFile=/dev/null -o
StrictHostKeyChecking=no root@<oos-address>` (new host keys at every start, in `/run/oos-ssh`). It adds nothing to the
card: the card's `/oos/ssh` and settings are neither read nor written; the firewall opens port 22 to the image's list
alone. Built from the template: `nix build .#boot-image-side-install` (or `.#boot-image-card`) there, `--boot
result/mho98-side-install.img` here.

#### The unit's Ethernet address in a RAM boot

Every U-Boot of this build (U-Boot 0019–0021, G-NET-2) takes its Ethernet address from record 3 of the Rockchip vendor
storage on the card in the slot (LBA 7168; read only), which on the stock card is the unit's own address; without a
valid record it derives a locally administered one from the CPU id. `dhcp` so gets the lease stock gets from a server
that keys on the address. A RAM-booted OOS gets the address as the GMAC's `local-mac-address`; OOS's rcS then sets the
current address from `eth.mac` (default: one derived from the card's CID; `vendor` takes `vendor.bin`'s), so OOS leases
another address unless `eth.mac` is that one: look at the panel or ask the DHCP server.

#### The card in the scope as a USB disk: `--ums`

`nix run .#ram-boot -- --ums <scope-ip>` uploads the RAM-only U-Boot in its **ums mode** (`oos.uboot.ramOnly = "ums"`,
`nix build .#uboot-ram-boot-ums`: the prompt mode plus U-Boot's USB mass-storage gadget on the rear port) and types
`ums 0 mmc 1`: U-Boot exports the SD card in the slot, whole, over the rear USB port, and it appears here as a disk.
Purpose: rewrite or recover the card without taking it out. Not run on a unit (`checks.uboot-ums`, `checks.ram-boot-mock`).

- **In this mode this computer can write the card in the scope.** The tool initiates no write (it types `ums`, a
  ctrl-c and `reset`); what writes is what you run: `flash-card` with its guards ([flashing.md](flashing.md)); `dd` or
  anything else bypasses every one. Run the tool as root.
- **Before:** disable the desktop automounter (GNOME: `gsettings set org.gnome.desktop.media-handling automount false`,
  or stop udisks2): a mount can change the card.
- **The gadget:** DWC3 #0 as a high-speed peripheral on u2phy0's OTG port; USB identity `2207:0010`, manufacturer "OOS
  RAM boot" (not the mask ROM's `2207:330c`; OOS's own gadget is `1d6b:0104`). No other U-Boot of this build enables
  the rear port. `CMD_UMS_ABORT_KEYED` is off: only a ctrl-c from the console ends the export.
- **The lookup, fail closed:** within 60 s a block device under the scope's USB port is taken for the card only if the
  identity there is `2207:0010` and its sector count equals U-Boot's `count`; anything else ends the export and exits 1.
  Then the tool prints `/dev/sdX`, the size and the `flash-card` commands.
- **The end:** Enter, end of input, or `--ums-seconds N` asks for it; the tool runs `sync` and waits until nothing
  holds the disk (mounts, holders, open files of every process; what it cannot check counts as busy), then types
  ctrl-c and `reset`, and the scope starts whatever the card holds now. Nothing overrides the wait (ctrl-c the tool;
  power-cycle the scope: what was flushed is on the card). `--ums` and `--boot` exclude each other. USB 2.0: a
  whole-card write takes minutes.

#### Entering mask ROM from OOS

Built, not run on a unit: `ssh root@<scope> oos-update maskrom --execute` restarts a scope running OOS with the
kernel's reboot mode `maskrom` (Linux 0007, the board DTS, OOS 0016; without `--execute` a dry run; refused on a kernel
without that mode and while the start-up watcher judges the start). Then `nix run .#ram-boot -- --already-in-maskrom
<scope-ip>`. Whether the ROM's download comes depends on the card's first stage (G-BOOT-4): the stock chain on the
side-install and U-Boot's TPL of an open-mode card take the request; on the default full card it is open.

### Debugging a RAM boot

Without UART, PMUGRF `OS_REG1` is the one word that comes back from a RAM boot that resets into stock. `OS_REG0` is the
boot-mode register, `OS_REG2` and `OS_REG3` the DRAM init's.

- **The trace** (`boards/mho900/u-boot/ramboot-trace.patch`, `oos.uboot.ramBootTrace = true`, never in an image;
  `checks.uboot-ramboot-trace`): SPL writes markers `0x10..0x15` (`board_init_f`), `0x20/0x21` (boot order),
  `0x30..0x33` (the RAM load), `0x40..0x42` (the jump) into `OS_REG1`, and `hang()` clears `OS_REG0` and resets. `0x42`
  means SPL handed over, not that BL31 or U-Boot ran.

  ```sh
  nix build --no-link --print-out-paths --impure --expr '
    let f = builtins.getFlake (toString ./.);
        card = f.legacyPackages.${builtins.currentSystem}.oosConfigurations.mho98-card;
    in (card.extendModules { modules = [ { oos.uboot.ramOnly = "print-and-reset"; oos.uboot.ramBootTrace = true; } ]; })
         .config.system.build.uboot'
  nix run .#ram-boot -- --uboot /nix/store/...-uboot-... <scope-ip>
  nix run .#ram-boot -- --markers
  ```

- **The peek method**, one word per boot: under stock, before the mask ROM entry, write the address to read into
  `OS_REG1` (`su -c 'io -4 -w 0xff320304 <address>'`); the uploaded U-Boot's boot command reads it, writes the word
  back into `OS_REG1` and resets:

  ```text
  bootcmd=setexpr a *0xff320304; setexpr c *$a; mw.l 0xff320304 $c; reset
  ```

  U-Boot proper (EL2) can read CRU, GRF, PMUGRF, the DDR controller's CTL registers, CIC and MSCH; PMUSGRF and the SGRF
  (`0xff33xxxx`) are secure-only and a read resets U-Boot. A RAM-only variant with an environment of its own:

  ```sh
  nix build --no-link --print-out-paths --impure --expr '
    let f = builtins.getFlake (toString ./.);
        card = f.legacyPackages.${builtins.currentSystem}.oosConfigurations.mho98-card;
    in (card.extendModules { modules = [ ({ lib, ... }: { oos.uboot.ramOnly = "print-and-reset";
         oos.uboot.boardFiles."board/rockchip/evb_rk3399/ram-boot.env" = lib.mkForce ./peek.env; }) ]; })
         .config.system.build.uboot'
  ```

  Such a variant runs whatever its environment says: the default's guarantees hold only as far as it keeps them.

- **The prompt mode** (`nix build .#uboot-ram-boot-prompt`, uploaded with `--uboot`) is the easier channel: type at
  U-Boot over the network console (`md.l`, `clk dump`, `dm tree`). Do not read a DMAC's registers (`0xff6d…`,
  `0xff6e…`) at the prompt.

#### The clocks at U-Boot's prompt

`clk dump` (U-Boot 0027) prints each PLL (rate, mode, lock, power down, VCO and dividers) and the core, bus and VOP
clocks with source and divider, read from the CRU. Every row below was seen in both DRAM chains (build `5989f46`). The
PLLs a U-Boot stage sets (all but `dpll` and `npll`) read normal, locked, not powered down (U-Boot 0025 stops the boot
otherwise).

| Clock | Expected | From |
|---|---|---|
| `lpll`, `bpll` | 600 MHz, normal, locked; VCO 1200 MHz (refdiv 1, fbdiv 50, postdiv 2/1) | `rkclk_init()` |
| `dpll` | the DRAM clock: 856 MHz for Rockchip's v1.30 (VCO 2568 MHz, refdiv 1, fbdiv 107, postdiv 3/1; G-DDR-1); 800 MHz for the open TPL (VCO 2400 MHz, refdiv 1, fbdiv 100, postdiv 3/1) | the DRAM init |
| `cpll` | 384 MHz, normal, locked; VCO 1536 MHz (refdiv 1, fbdiv 64, postdiv 2/2) | `rkclk_init()` (G-BOOT-3: without U-Boot 0018 its 768 MHz reset configuration) |
| `gpll` | 594 MHz, normal, locked; VCO 1188 MHz (refdiv 2, fbdiv 99, postdiv 2/1) | `rkclk_init()` |
| `npll` | no U-Boot stage sets it: slow mode, 24 MHz (its parameters a 2000 MHz VCO: refdiv 3, fbdiv 250, postdiv 2/1) | – |
| `vpll` | 68 MHz, normal, locked; VCO 816 MHz (refdiv 1, fbdiv 34, postdiv 6/2), integer mode | the panel's pixel clock (U-Boot 0013, the VOP); handed to the kernel running (G-CLK-2) |
| `ppll` (PMU CRU) | 672 MHz, normal, locked; VCO 1344 MHz (refdiv 2, fbdiv 112, postdiv 2/1); `pclk_pmu` 48 MHz, `ppll / 14` | `pmuclk_init()`; not the 676 MHz of `PPLL_HZ` (G-CLK-3) |
| `clk_core_l`, `clk_core_b` | 600 MHz, `lpll / 1`, `bpll / 1` | `rkclk_init()` |
| `aclk_center` | 297 MHz, `gpll / 2` | `rkclk_init()` (`CLKSEL_CON12` `0x4101`) |
| `pclk_ddr` | 96 MHz, `cpll / 4` (`CLKSEL_CON6` at its reset value `0x0320`) | reset value |
| `aclk_perihp`, `hclk_perihp`, `pclk_perihp` | 148.5, 148.5, 37.125 MHz | `rkclk_init()` |
| `aclk_perilp0`, `hclk_perilp0`, `pclk_perilp0` | 99, 99, 49.5 MHz | `rkclk_init()` |
| `hclk_perilp1`, `pclk_perilp1` | 99, 99 MHz (`pclk_perilp1` meant to be 49.5 MHz, G-CLK-3) | `rkclk_init()` |
| `aclk_vop1`, `hclk_vop1`, `dclk_vop1` | 384 MHz, `cpll / 1`; 192 MHz; 68 MHz, `vpll / 1` | U-Boot 0026; the reset divider; the VOP |
| `aclk_vop0`, `hclk_vop0`, `dclk_vop0` | VOP-big's reset configuration, not set by U-Boot: 22.67 MHz (`vpll / 3`), 11.33 MHz, 34 MHz | – |

A `cpll` not at 384 MHz, a PLL U-Boot set that is not locked or is powered down, or a `dclk_vop1` not at 68 MHz is a
finding for G-BOOT-3, G-CLK-2 or G-DISP-8. Before `booti` this is the state the kernel inherits. `clk dump` does not
read the gates.

#### Register reads under the kernel

Read a block's register with `devmem` only after `/sys/kernel/debug/pm_genpd/pm_genpd_summary` shows its power domain
`on` and the device `active`, and `/sys/kernel/debug/clk/clk_summary` shows its `hclk` enabled (enable count above
0). A read of a block that is powered down or clock-gated stalls the bus and hangs the whole system (seen on unit 2: no
SSH, no ping, the panel frozen, a power cycle needed). `devmem` takes no power or clock reference, so read right after
the check, while the block is in use (for a VOP: while it scans out). The CRU can be read; no SGRF read (secure-only),
no DMAC register read.

### Cooling and the temperature log

G-THERMAL-1. The CPU, GPU and FPGA zones each map the fan with the same ladder, and the fan runs at the highest level
any zone asks for. The ladder is shaped like stock's control: `pwm1` 77 (30 %, the floor; never off) with no trip held,
then one level more at each trip, 46, 48, … 64 °C, to 95, 113, 131, 148, 166, 184, 202, 220, 238 and 255 (7 % a step,
full from 64 °C). A trip is taken when its zone reads its temperature and let go at a falling reading below its
temperature minus 1 °C (`step_wise`; zones polled every second, the CPU and GPU zones every 100 ms while a passive trip
is reached). So `pwm1` is the level of the highest trip any zone holds and settles at one level under a steady load,
at a temperature that rises with the load (no integral as in stock's controller). `pwm-fan` sets full duty at its probe
and requests 100 % at an orderly reboot or power-off (`fan-shutdown-percent`); from the SoC reset to the next probe
only the airflow at the vent shows that it turns.

The FPGA zone, `fpga-thermal`, exists only while `xdma_chr` is bound: its sensor is `0x1438` (XADC, bits 11:0,
`T = code·503.975/4096 − 273.15` °C), read by `xdma_chr` (XDMA 0003) once a second, also through `oos-fpgad`'s supply
cycle; while it is absent the fan follows the CPU and GPU zones. The CPU and GPU zones keep their passive (CPU 70 °C,
75 °C; GPU 75 °C) and critical (95 °C) trips, the TSADC's hardware shutdown at 120 °C stays, and the FPGA zone has a
`hot` trip at 75 °C (an event, no action) and no critical trip. Nothing on the scope may write `pwm1`, `pwm1_enable`
(0 switches the PWM off), the `pwm-fan` cooling device's `cur_state` or a zone's `mode`.

The log, in its own SSH session, before the board is powered:

```sh
grep . /sys/class/hwmon/hwmon*/name /sys/class/thermal/thermal_zone*/type /sys/class/thermal/thermal_zone*/mode \
  /sys/class/thermal/thermal_zone*/policy
fan=$(dirname "$(grep -lx pwmfan /sys/class/hwmon/hwmon*/name)")
zone() {
  z=$(grep -lx "$1" /sys/class/thermal/thermal_zone*/type 2>/dev/null | head -n 1)
  [ -n "$z" ] || { echo absent; return; }
  [ "$(cat "${z%/type}/mode")" = enabled ] || { echo disabled; return; }
  cat "${z%/type}/temp" 2>/dev/null || echo FAIL
}
while sleep 10; do
  echo "$(date +%s) cpu=$(zone cpu-thermal) gpu=$(zone gpu-thermal) fpga=$(zone fpga-thermal) pwm=$(cat "$fan/pwm1")"
done > /tmp/temps.log &
```

The loop looks the zones up at every sample (the FPGA zone's number changes with every `modprobe xdma_chr`) and only
reads sysfs, so it may run through FPGA reloads. Watch it (`tail -f /tmp/temps.log`) and `dmesg -w` in another
session: `xdma_chr` logs the first word it reads, `first valid reading … ms after the sensor's registration` and later
`invalid word`s; the thermal core logs a zone it gives up (`Unable to get temperature, disabling!`). `fpga=absent` is
expected while an `oos-fpgad` step has `xdma_chr` unloaded; `FAIL`, `disabled`, or `absent` while `xdma_chr` is bound
are not. A power-off ends the log.

Stop when a zone reaches 70 °C, the FPGA about 75 °C (its `hot` trip), either keeps rising, a zone reads `FAIL` or
`disabled`, `fpga=absent` while `xdma_chr` is bound, the kernel logs an invalid word or a disabled zone, or the log
stops growing; power off when done. Neither the zones nor the XADC measure the ADCs and front ends.

### The acquisition tools

#### adc-stock-compare

`nix run .#adc-stock-compare -- <log> --mask <mask file> --host <scope-ip> [--set-ch4-alone]` compares census 4 of an
`--until first-frame` log (`--pass 3`: census 3 of an `--until adc-start` log) with the stock system's own
`:CALibration:ADC:REG? <unit>,0x<reg>` (units 0 and 1, `--units`) on the same unit under stock. The mask file is the
owner's (one line `REG MASK` in hexadecimal for each of the 121 registers; never in the tree); for `0x68`–`0x7f` it
holds the words stock XORs into its reply there (stock defines masks for `0x00`–`0x67` only and applies the words that
follow them to the registers above), not 0. The tool asks stock nothing but `:CHANnel<n>:DISPlay?`, `:TRIGger:MODE?`,
`:TRIGger:EDGE:SOURce?`, `:COUNter:ENABle?`, `:DVM:ENABle?`, `:MASK:ENABle?` (and the matching settings with
`--set-ch4-alone`) and the register queries, never a register of `0x5f`–`0x65`, and refuses unless stock uses CH4
alone and ADC 0's mux replies OOS's mode-3 words. It prints per ADC `e equal, d differ, l live, n not read, a
ambiguous` and the addresses of each class (`ambiguous`: the reply equals the mask, the wire word 0, or a stock read
failed); `--bits` adds the differing bits (the owner's terminal only); `--save-stock FILE` keeps the replies on the
owner's machine, `--stock FILE` compares them again offline.

#### adc-census-compare

`nix run .#adc-census-compare -- <log> --table <the stock bootstrap table as CSV> --counts-only` classes the stock
bootstrap's writes against census 1 and 2 of an `--until census --census-twice` log (never census 0; a census read once
is refused; no word printed): per ADC the entries and registers as equal, differs, live, settles at each power-up, not
read (OTP/fuse), not readable.

#### Calibration files and the clock table

`oos-fpgad calfiles` (board unpowered) checks the unit's calibration files: the six required files `CRC ok` with their
counts (`cal_vertical.hex` 32040 vertical records, `cal_lsb.hex` 24 coefficients, `cal_adc.hex` 11 and 4 banks,
`cal_afe_zero.hex` and `cal_afe_bandwidth.hex` 4 channel blocks each, `cal_la.hex` 2 codes), the optional ones absent
or `CRC ok`, `model MHO984 (vendor.bin), full-bandwidth selector 17`, the CH4 record and whether its key is the grid's;
a failure names the file and the check. `--values` prints the record's values: not for a log that leaves the owner's
machine. `oos-fpgad clock-table [--compare FILE]` prints OOS's table or compares it with the unit's register by
register (no values); `bringup --clock-table FILE` writes another table for an A/B.
