# Card layouts and boot flows

Two ways onto a scope. Both run the same OOS system (kernel, initramfs, OOS programs); only the card and the boot
chain differ. A third, the x86_64 virtual machine, is at the end. Sectors are 512 bytes. No card of this build has been
written or started on a unit; the full card's boot chain and the side-install's OOS image have run from RAM on unit 2 (see
[bringup.md](bringup.md)).

## Side-install: the stock card (`stock-recovery`)

The stock card stays as it is: the stock loader, the stock partition table (`PARM` at LBA 8192, no GPT), stock
Android. OOS goes into `recovery`; nothing else of the stock system changes.

| LBA | Size | Region | OOS's use |
|---:|---:|---|---|
| 64 | | Rockchip loader (DDR init, miniloader) | untouched |
| 7168 | 256 KiB | Rockchip vendor storage (the unit's Ethernet and Bluetooth addresses) | untouched |
| 8192 | 4 MiB | `parameter` (`PARM`) | checked before anything is written |
| 16384 / 24576 | 4 MiB each | `uboot`, `trust` | untouched |
| 122880 | 32 MiB | `boot` | its first 4 bytes select: `KRNL` stock, `OOSK` OOS |
| 188416 | 64 MiB | `recovery` | the OOS boot image (Android boot image v0, DTB in an RSCE container) |
| 319488 | 32 MiB | start of `backup` | optional stock fallback copy (`card-install --fallback-stock`) |
| 385024 | 64 MiB | `backup` + 32 MiB | OOS's rollback slot (previous image) |
| 516096 | 16 MiB | end of `backup` | `/oos`, OOS's data (`blkdevparts=` on the command line) |
| 5047360 | 500 MiB | `rigol` | `/rigol`, read only: FPGA images, clock tables, calibration, `vendor.bin` |

Boot flow (stock loader, OOS's docs/boot.md): the loader starts `boot`; with `OOSK` there it rejects `boot` and
starts `recovery`, which is OOS. OOS's `oos-oneshot` puts `KRNL` back at every start (one-shot mode), so the next
power-on is stock again unless OOS is armed again (`oos-update mode persist`, or `nix run .#switch-card`).

The image: `kernel` = Linux `Image`, `ramdisk` = the initramfs (two gzip cpio archives, padded to 4 bytes),
`second` = RSCE with `rk-kernel.dtb`; the SHA-1 id the loader checks. Kernel command line in the DTB's
`/chosen/bootargs`; console UART2 at 115200 baud.

## Full card (`uboot`)

A card of our own, GPT. Generated from one definition (`nix/modules/images/sd-card.nix`; `layout.json` next to
the image):

| # | Name | Start LBA | Size | Contents |
|---:|---|---:|---:|---|
| 1 | `loader1` | 64 | 3.5 MiB | `idbloader.img`: the DRAM init (Rockchip's DDR init by default, or U-Boot's TPL with the open LPDDR4 init: `oos.uboot.dramInit`) + U-Boot SPL |
| – | (vendor storage) | 7168 | 256 KiB | no partition: the unit's Rockchip vendor storage (its Ethernet address), zero in the image, copied from the stock card by `flash-card --from-backup` |
| 2 | `oos-boot` | 8064 | 64 KiB | start counter: first sector `OOSB` + 32-bit count |
| 3 | `loader2` | 16384 | 4 MiB | `u-boot.itb`: U-Boot + TF-A BL31 + control DTB |
| 4 | `oos-image` | 188416 | 64 MiB | the OOS boot image (Android boot image v0, raw DTB) |
| 5 | `oos-rollback` | 385024 | 64 MiB | the previous image (as written: the same image as `oos-image`) |
| 6 | `oosdata` | 516096 | 256 MiB | `/oos`: an empty ext2 file system made with the image |
| 7 | `rigol` | 1040384 | 500 MiB | `/rigol`: a copy of the unit's stock `rigol` partition |

Why these positions: the loader positions are where the RK3399 BootROM and SPL look (LBA 64 and 0x4000).
`loader1` ends where Rockchip's vendor storage begins (LBA 7168, its place on every Rockchip SD card or eMMC, the
stock card included): four copies of 64 KiB with small records of the unit, of which the stock card holds two, the
Ethernet and Bluetooth addresses. It is the unit's data, so the image leaves it zero and no
partition covers it (`checks.images`); `flash-card --from-backup` copies the stock card's there, and U-Boot reads the
Ethernet address from it (U-Boot 0019–0021, read only; without it U-Boot derives an address from the CPU id) and
hands it to the kernel as the GMAC's `local-mac-address` ([mainline-gaps.md](mainline-gaps.md) G-NET-2); verified on
unit 2 by RAM boot, from the stock card in the slot.
`oos-image` and `oos-rollback` lie exactly on OOS's `recovery` and rollback slot, so OOS's update code (which keeps
those positions compiled in) works unchanged; that leaves unused space between the partitions (gap G-LAYOUT-1).

OOS finds its partitions by GPT name (`oos-part`, OOS patch 0005), but only on the boot card (`mmcblk0` on the board's
card controller), only when no other partition there has the name, and only where this layout puts it: the build
writes the layout into `/etc/oos-board` (`OOS_GPT_PARTS="name:start:sectors ..."`). Anything else is refused, and
`/oos`, `/rigol` or the start count reset are left out (`checks.qemu-oosdata`, OOS's `tools/tests/test_oos_part.py`).

`oosdata`'s file system is made in the image build, as OOS makes it on the stock card at the first start (ext2
without a journal, label `oosdata`; OOS runs `e2fsck -p` at every start), reproducibly (fixed UUID and hash seed,
timestamps 0). OOS never formats this card: an `oosdata` without a file system stays as it is and OOS runs without
`/oos` (`oos-update` then refuses, its state lives there); writing the card image again gives a fresh one. On the
stock card OOS formats its 16 MiB area when all of it is zero, as upstream.

Before the boot flow runs, the MHO900's U-Boot lights the built-in panel with its logo while it sets up its devices;
when `booti` starts the kernel it stops the display controller's scanout and switches the panel dark (`patches/u-boot`,
G-DISP-6 in [mainline-gaps.md](mainline-gaps.md)); a display error its drivers report does not stop the boot. The panel
in U-Boot and the kernel's picture after `booti` are verified on unit 2 by RAM boot (see [bringup.md](bringup.md)); from
a card this is not run on a unit.

Boot flow (U-Boot environment, `boards/common/u-boot/oos-boot.env`; the checks of an image in memory and its start
are `oos-image.env`, shared with the RAM boot's command `oos-ramboot.env`, which `nix run .#ram-boot -- --boot`
runs on an image fetched by TFTP; tested in `checks.qemu-boot-logic`):

1. board steps: on the MHO900 the front-panel MCU gets the power-mode frame the stock U-Boot sends (`fa 05 05 0a af`
   on UART0 at 1.5 Mbaud);
2. checks before anything is written. The memory windows of the environment (kernel at a 2 MiB boundary, device
   tree, ramdisk, count sectors, three 64 MiB image buffers) must not overlap each other or U-Boot's control device
   tree. The card's partition table is read by the script itself, not through U-Boot's partition code (which
   searches only entries 1 to 128 and skips entries it cannot read). Sector 0 must hold the protective MBR as
   `sgdisk` writes it in the image build: signature 0x55aa, one entry of type 0xee starting at sector 1 and covering
   at least up to the backup GPT header (or 0xffffffff sectors, as `sgdisk -e` may write it on a larger card), the
   other three entries empty. Linux takes no GPT without a protective MBR, so a card repartitioned with an ordinary
   (or hybrid) MBR over old, still CRC-valid GPT sectors is refused. Then the primary GPT: the header (signature,
   size 0x5c, at sector 1, entries at sector 2, at most 128 entries of 128 bytes, as the image is built) and the
   whole entry array with valid CRC32s, the usable sectors before the backup header, the backup header's sector
   below 2^32 (`mmc read` in U-Boot v2026.10 takes a 32-bit sector number; every entry lies in the usable sectors,
   before the backup header, so below 2^32 too) and readable (the card is that large). Every used entry must lie
   within the usable sectors (start not after end) and have a plain ASCII name (no UTF-16 unit above 0x7f: U-Boot
   reads the low 8 bits of each unit, Linux the low 7, and only for ASCII do both read the same name; OOS's
   `oos-part` takes the name Linux reads). `oos-boot`, `oos-image` and `oos-rollback` must each be named by exactly
   one entry, at exactly the start and size of this layout (the image build writes them into U-Boot's
   environment, `include/oos-layout.env`), and no other entry may overlap them. Anything else: a message, nothing
   written, nothing started, U-Boot's prompt;
3. count the start in `oos-boot`: a fresh sector (`OOSB`, the count, zeros), written and read back; a sector without
   the magic or with a count over 0xff counts from 0 (never a reason for a rollback); the count stops at 0xff;
4. read `oos-image` and check it whole in memory: Android boot image v0 (magic, page size 2048, header version 0,
   every section non-empty, a multiple of 4 bytes and within its load window, the image within both slots); an
   arm64 Image that `booti` starts where it lies (the 64-byte header inside the kernel section, `text_offset` 0,
   `image_size` set and within the kernel window, flags 0xa: little endian, 4 KiB pages, placement anywhere, as our
   kernels are built; otherwise `booti` would move the kernel elsewhere before any check); a valid device tree in
   `second` no larger than the section; and the 32-byte id field: the SHA-1 over the sections and the header as
   OOS's `oos-bootimg` writes it, then 12 zero bytes (the check the stock loader makes);
5. if more than 3 starts never reached user space, or `oos-image` is not valid: read and check `oos-rollback` the
   same way, at most once per start. A valid rollback image that differs from `oos-image` is copied over it, only
   its own length (never the partition size), then read back and compared; the count is reset only after that.
   If the write or the read-back fails, nothing starts: `oos-image` may be damaged, and an OOS session started
   anyway would reset the count (so the next start takes the failed `oos-image` again) and could keep it as its
   rollback image at the next install. An invalid rollback image changes nothing: `oos-image` starts if it is
   valid (the count stays high and is shown at every start);
6. split the image (kernel, ramdisk, raw DTB in `second`) to the load addresses and `booti`. If `oos-image` does not
   start (`booti` returns), `oos-rollback` is tried as in 5, and started only if it was copied. If the image of
   `oos-rollback` does not start, nothing else is tried: after a copy the previous `oos-image` is no longer on the
   card, and an image is only ever started when the card's `oos-image` holds it. U-Boot then stops at its prompt
   and says what was written: `oos-image` now holds the rollback image (copied and read back), or could not be
   repaired, or both slots are as they were.

Why copy and not only start `oos-rollback` in place: OOS's update code treats `oos-image` (`recovery`) as the running
image. Started in place, the rollback image would find another build there: `oos-update boot` drops the trial and
takes `oos-image` for a hand-installed image, which the next install keeps as the rollback image, over the good one;
and every power-on would go through three failed starts again. After the copy the card is in the state of OOS's own
`oos-update rollback`.

In user space `oos-oneshot` resets the count (rcS, first step): the whole sector, synced, dropped from the page cache
and read back; it logs `start count reset (read back)` only then, `START COUNT NOT RESET (...)` and exit 1 otherwise.
An update (`oos-update install`) keeps the running image in `oos-rollback` and writes the new one to `oos-image`; its
trial logic (confirm after a good start, roll back after a second unconfirmed start) is OOS's own. The count covers
what OOS's trial cannot: a kernel or initramfs that never reaches rcS. Before it writes either image partition,
`oos-update` checks the primary GPT much as the boot script does (OOS patch 0005): header and entry array CRC32s,
the entry array before the usable sectors and those on the card (not a too small card or a truncated image), every
used entry within them, `oos-image` and `oos-rollback` named once each, at their start and at least 64 MiB, and no
other entry overlapping them. Anything else: a message, nothing written.

The two kinds of card take different images (raw DTB here, RSCE container on the stock card), so their update packages
carry different signed targets (OOS patch 0008): `mho900-recovery` for the side-install image (the target of OOS's
releases), `mho900-uboot` for this card's. The running image takes only its own kind (`OOS_BOOT_BACKEND` in
`/etc/oos-board`) and also checks the image's `second`; the other kind is refused by the web page, `oos-update install`
(before a direct write, and before a kexec start where the board has one) and the first install from the stock system
(stock packages only), before anything is written. Images already on the card get the same check: one of the other kind
is not kept as the rollback image, not written back by a rollback, not selected, and the stick's install treats it as
damaged.

Memory (MHO900, `boards/mho900/u-boot/mho900.env`): kernel 0x02000000, device tree 0x12000000, ramdisk 0x12180000, count
sectors 0x1f000000, image buffers 0x20000000, 0x24000000, 0x28000000 (to 0x2c001000); U-Boot moves itself to the top of
the 4 GiB; TF-A's BL31 keeps its DRAM segments under 0x200000 (0x40000 to 0xe2000 in the v2.16.0 build; its other
segments are in the SoC's SRAM at 0xff3b0000 and 0xff8c0000). The image checks of `oos-image.env` are verified on
unit 2 by RAM boot (`--boot`, an image fetched by TFTP; see [bringup.md](bringup.md)); the card's boot flow
(`oos-boot.env`: the GPT checks, the start count, the rollback) is not run on a unit, and how long reading and hashing
two images from the card takes there is open.

Console: UART2 at 1.5 Mbaud from SPL onward (SPL, TF-A, U-Boot, Linux) and in the open TPL, the upstream default; the
rate of Rockchip's DDR init (the default first stage) is not confirmed.

## The OOS boot image

Built by OOS's `oos-bootimg` from the kernel, the initramfs and the board DTB (with build-time overlays):

| | Side-install | Full card |
|---|---|---|
| `second` | RSCE container with `rk-kernel.dtb` | raw DTB |
| DT overlays | `stock-loader.dtso` (stock OP-TEE region, loader logo buffer reserved) | none |
| command line | `... blkdevparts=mmcblk0:16M@252M(oosdata)` | GPT partitions by name |
| `/etc/oos-board` | `OOS_BOOT_BACKEND=stock-recovery` | `OOS_BOOT_BACKEND=uboot`, `OOS_GPT_PARTS` (the layout) |
| size | about 37 MB (limit 64 MiB) | about 37 MB |

## The x86_64 virtual machine (`qemu-x86`)

The VM's card (`nix run .#vm-x86`, a writable copy in `$XDG_STATE_HOME/oos-vm-x86/card.img`) has the full card's
GPT layout, padded to the next power of two for QEMU's SD card (the backup GPT moved to its end), on QEMU's PCI SD
host (`mmcblk0`, `OOS_CARD_CONTROLLER=pci`). `loader1` and `loader2` stay empty: there is no U-Boot, and nothing
counts starts in `oos-boot` (OOS still resets the count). Before every start the run script reads the boot image in
`oos-image` (`oos-rollback` when that holds no image with a valid id) and starts its kernel, initramfs and command line
with QEMU's direct kernel boot; a reboot of the guest restarts QEMU the same way, so an installed update starts next.
The image is the full card's kind: an x86_64 `bzImage` as the kernel (`OOS_KERNEL_ARCH=x86_64` in `/etc/oos-board`,
OOS patch 0012), a device tree in `second` holding only `/chosen/bootargs` (x86_64 starts without one; OOS checks
that `second` is a raw tree), the target `mho900-uboot`. A scope image refuses such an image by its kernel, and the
VM refuses the scope's. The console is `ttyS2` (the third serial port), as on the scope.
