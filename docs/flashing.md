# Putting OOS on a scope, and going back

Read the whole page first. Opening the scope voids its warranty; the internal SD card holds the unit's calibration
and option licences, which cannot be replaced. No card of this build has been written or started on a unit, and none
of the card tools below has written a real card (see [bringup.md](bringup.md)); the full card's boot chain and the
side-install's OOS image have run from RAM on unit 2.

## 0. Back up the stock card (always)

Take the card out, put it in a reader (here `/dev/sdX`; check with `lsblk`), then:

```sh
nix run .#backup-card -- /dev/sdX stock-card.img
```

It writes the image, its SHA-256 (`stock-card.img.sha256`) and the card's **identity record** (`stock-card.img.identity`:
the card's capacity in bytes and sectors and, when the card sits in an SD/MMC host of this computer rather than a USB
reader, its CID), the record only once the copy is complete and read whole, with the backup's digest in it. Keep all
three in two places. Put the original card aside and work on copies. The record is what later lets `flash-card
--replace-stock-copy` tell a copy of the stock card from the stock card itself; for a stock card whose backup has no
record, put it in a reader once and record it alone, nothing copied:

```sh
nix run .#backup-card -- --identity-only /dev/sdX stock-card.img.identity
```

(The record is not derived from the backup file's length: a short read would record a wrong capacity, and that is the
mix-up the record guards against.)

## Side-install (stock card, stock loader)

On a copy of the stock card (or the card itself, which keeps stock Android working), one run that writes OOS into
`recovery` and copies the stock boot image into the empty `backup` partition, then the switch:

```sh
nix run .#install-recovery -- /dev/sdX --fallback-stock                # checks and plan, writes nothing
nix run .#install-recovery -- /dev/sdX --fallback-stock --execute      # stock recovery saved to ./backups/
nix run .#switch-card -- oos /dev/sdX --execute
```

Before it writes, `install-recovery` saves what `recovery` holds to `./backups/recovery-<date>.bin` and writes its
SHA-256 beside it (`.sha256`). After the first run that file is the unit's stock recovery: note its name and keep it
with `stock-card.img`. Every later run (a reinstall, a restore) saves what `recovery` holds then, an OOS image, under a
new name; it never overwrites an earlier copy (OOS patch 0011). Run the install once with `--fallback-stock`, as
above: `switch-card oos` (OOS's `switch.py`) needs the copy in `backup`, so that a refused image falls back to Android
instead of Rockusb, and refuses unless it is the whole stock boot image.

Without opening the scope: copy `MHO900_OOS_Install.GEL` from `nix build .#side-install` to a FAT32 USB stick
and run the stock firmware update (OOS's docs/install-usb.md; whether the stock MHO900 updater accepts the file
name is not known). Or, with ADB, OOS's `oos-update gel-install`. `checks.gel-install` runs the file as a modelled
stock updater would, on a fake stock card file; the real stock updater has not been tried.

Updates later: OOS's web page or `oos-update install FILE.oosupd` with `nix build .#update-package`.

Network settings (`net.allow`, `remote.ssh`, `net.name`, `eth.mac`, ...) are never built into an image; they live in
`/oos/system.conf` on OOS's data partition, which on the stock card OOS creates at its first start (16 MiB at LBA
516096, see [layout.md](layout.md)). Set them on the scope (System > Network, System > Date and time), or put the file there
with the card in a computer after that first start (`sudo mount -o loop,offset=$((516096 * 512)),sizelimit=$((32768 *
512)) /dev/sdX /mnt`), or with `scp` once SSH is on. Check a file first with `nix run .#oos-system-conf-check --
FILE`: OOS's own parsers on every line, as `flash-card --system-conf` checks it.

This package (target `mho900-recovery`, as OOS's own releases) installs only on the stock card; a full card's
package is refused there before anything is written (OOS patch 0008), also by the first install from the stock
system. `oos-update verify FILE.oosupd` says which kind a file is.

### Back to stock

`nix run .#switch-card -- stock /dev/sdX --execute` (or nothing at all: in one-shot mode every power-on after an
OOS start is stock). To remove OOS completely, switch to stock first, then put the saved stock recovery back:

```sh
nix run .#switch-card -- stock /dev/sdX --execute
nix run .#restore-recovery -- /dev/sdX backups/recovery-<date>.bin              # checks and plan, writes nothing
nix run .#restore-recovery -- /dev/sdX backups/recovery-<date>.bin --execute
```

`restore-recovery` refuses a copy that is not a whole saved `recovery` (64 MiB) or does not match its `.sha256`, and a
card that does not start stock; it says whether the copy is a stock recovery (`KRNL`) or an OOS image, and saves what
`recovery` holds before the write to `./backups/` too.

Afterwards the stock system starts and `recovery` holds the stock recovery again. That is not the card as it was:
the stock boot copy stays at the start of `backup` (the loader's last fallback, never used while `boot` is valid),
and once OOS has started, the rest of `backup` holds what OOS wrote there: its data partition `/oos` (the last 16 MiB)
and, after an update, the previous OOS image in the rollback slot. `restore-recovery` undoes none of these; they do
not change what stock starts. Only writing `stock-card.img` back gives the card exactly as it was.
`checks.side-install-roundtrip` runs install, switch and restore on a fake stock card file without starting OOS and
finds it byte-identical except the stock boot copy.

## Full card (mainline boot chain)

On a **spare** card of at least 2 GB (the stock card stays untouched):

```sh
nix build .#card                                          # result/mho98-card.img.zst
nix run .#flash-card -- --from-backup stock-card.img /dev/sdY
```

`flash-card` writes the image, moves the backup GPT to the end of the card and copies the unit's own `rigol`
partition (FPGA images, clock tables, calibration, `vendor.bin`) from the backup into the card's `rigol` partition,
and the stock card's Rockchip vendor storage, 256 KiB at byte `0x380000` (LBA 7168), to the same place on the new card,
where no partition lies and the image has zeros ([layout.md](layout.md)): the unit's Ethernet address (and the
Bluetooth stack's), which the card's U-Boot reads and hands to the kernel ([mainline-gaps.md](mainline-gaps.md)
G-NET-2). It copies the area only when at least one of its four copies starts with the vendor storage tag, and not
when it holds one of the eFuse magics that never go into a card's boot region; it says so and goes on without it,
and U-Boot then derives the Ethernet address from the CPU id (stable per unit, locally administered).
`--no-unit-data` leaves the `rigol` partition as built: empty in the default image (OOS then runs on its demo
signal), the unit data if it was built in (`oos.card.unitData.rigolImage`, below), and the vendor storage empty (the
CPU-id address; built-in unit data covers `/rigol` only). A target that is not a block device must be a new file
name: `flash-card` then writes a card image file (sparse) and never overwrites an existing file.
`checks.flash-card` copies a synthetic vendor storage (one tagged copy, a locally administered address) and checks
the card byte for byte; a backup without the tag or with a magic in the area gives the card without it.

Network settings go onto the card at the same time, never into the image: `--system-conf FILE` writes FILE as
`/oos/system.conf` (OOS's system settings: `net.allow`, `remote.ssh`, `ssh.password`, `net.name`, `eth.mac`, `ntp`,
`tz`, ...) into the `oosdata` filesystem of the new card, owned by root, and reads it back:

```sh
cat > my-system.conf <<'EOF'
net.allow = 192.0.2.0/24
remote.ssh = on
ssh.password = off
EOF
nix run .#flash-card -- --from-backup stock-card.img --system-conf my-system.conf /dev/sdY
```

The file is checked first with OOS's own parsers (`oos-system-conf-check`, [configuration](../README.md#configuring)):
every line must be
one OOS takes, a key OOS reads given once with a value every program that reads it takes the same way (`remote.ssh =
true` is fine, `tz = Europe/Amsterdam` is not: OOS wants a POSIX zone such as `CET-1CEST,M3.5.0,M10.5.0/3`);
otherwise nothing is written. A fixed `eth.mac` here is set by OOS's `oos-mac` at start (the current address); the
address the Ethernet driver has at probe, the device tree's `local-mac-address`, comes from U-Boot: the unit's from
the vendor storage copied above, else the CPU-id one (G-NET-2). With the card claimed exclusively, `debugfs` reopens the
device for this write, as `sgdisk` does for the backup GPT: not exercised on a real card.

`flash-card` opens the backup and the target once, before any check, and checks and writes only through those
descriptors, so a name that changes in between cannot redirect the writes. It always opens the target itself
(nothing from the environment or the caller counts as an open target). `--internal-worker` is an internal
interface between that public entry and the part that checks and writes: it checks the descriptor it gets (a block
device must be the device `TARGET` names, a new file must be empty and unnamed) but trusts that its caller, the
public entry holding the exclusive descriptor for the whole run, owns the claim; calling it by hand bypasses that.
The two kinds of target:

- a new image file starts as an unnamed file (`O_TMPFILE`) in the target's directory and gets the target name only
  after everything is written, by a hard link that fails if the name exists by then: nothing is ever replaced, and
  a run that is refused, not confirmed, fails or is interrupted leaves no file and removes none. If something takes
  the name while `flash-card` works, that stays and the new image is discarded. The directory must be on a
  filesystem with `O_TMPFILE` (ext4, xfs, btrfs, tmpfs; not, for example, FAT or most network filesystems): there
  is no fallback with a named temporary file, write the image elsewhere then;
- a block device is opened exclusively (`O_EXCL`), which the kernel refuses while the card or one of its partitions
  is mounted, used as swap or held by another device, and which keeps mounts and other exclusive users off until
  the data is written. Run it as root for a device. Limits: the exclusive open does not stop other programs that
  open the card without it, and the claim is dropped just before the kernel is asked to re-read the new partition
  table.

A copy that moves fewer bytes than the image or the `rigol` partition (a backup that shrinks or cannot be read)
fails the run.

Before it asks (and before anything is written, `--yes` or not) `flash-card` refuses:

- the stock card or a copy of it: a `PARM` table at LBA 8192, a stock boot magic (`KRNL`/`OOSK`) at LBA 122880 or
  an ext4 labelled `rigol` at LBA 5047360. The one override is `--replace-stock-copy` (below), for a card that is a
  copy; a file with those marks is refused with it too (an existing file is never overwritten anyway);
- a target that already holds the unit's `rigol` filesystem (a full card flashed before, found at the layout's
  `rigol` partition or any partition in its table, MBR, GPT, Sun, SGI or BSD), unless `--overwrite-unit-data` is
  given; the data then comes again from the backup (or is lost with `--no-unit-data`);
- the backup as its own target, under any name (same device and inode, symbolic or hard link), the backup's block
  device, or the disk the backup file lies on;
- a loop device (it can show any file, the backup too, at any offset) and every other virtual block device (device
  mapper, RAID, nbd, zram): the target must be a physical disk;
- a card whose partition table is there (an MBR signature, a primary or backup GPT header, or any table `blkid`
  finds) but cannot be read by `sfdisk`, or is of a type `sfdisk` does not list (Atari, Mac, AIX...): a table that
  does not read is never taken for a blank card; erase such a card first;
- an existing file or other existing object (directory, FIFO, device node), a dangling symbolic link, a partition
  (`/dev/sdY1` instead of `/dev/sdY`), a card that is mounted, has a mounted partition, is held by another device or
  used as swap, a card the exclusive open fails on, a read-only card, a card with logical sectors other than 512 bytes,
  and a card smaller than the image.

The block-device checks (exclusive open, whole physical disk, mounts, holders, swap, sector size, capacity, GPT
relocation through the descriptor) need a real card and have not been exercised; the rest is `checks.flash-card` on
image files.

### Writing onto a copy of the stock card: `--replace-stock-copy`

A card made with `backup-card` or `dd` from the stock card carries the stock card's marks and is refused like the
original: by its content the two cannot be told apart. `--replace-stock-copy` lifts that refusal for a **card** (a block
device; never for a file) only with independent evidence that the target is not the stock card, because **this is how
the stock card itself would be destroyed if it is confused with its copy**:

- the stock card's **identity record** is required: `STOCK.img.identity` beside `--from-backup`'s backup, or
  `--stock-identity FILE` (with `--no-unit-data` the latter is the only way). Without a usable record the override is
  refused. A record written with a backup names the backup's digest; with the backup's own `.sha256` at hand the two
  must agree, else the record is not that backup's and is refused;
- a target with the **recorded capacity** is refused as possibly the stock card itself, whatever `--from-backup`'s file
  is or how long it is now (a truncated backup changes nothing: the capacity comes from the record, taken from the
  card). A copy on a card of another capacity can be replaced; one on a card of the same capacity must be erased by
  hand, and only if it is not your only copy;
- a target whose host shows a **CID** (an SD/MMC host; a USB reader or the scope's gadget shows none) equal to the
  recorded one is refused: it is the stock card;
- then the marks are shown with both capacities (and CIDs), and a phrase naming the target **and its capacity**,
  `replace the stock copy of N bytes on /dev/sdX`, must be typed; `--yes` does not stand in for it (it still skips the
  usual confirmation that follows). Check the card's label as well: for two cards of the same capacity the record
  cannot help, and only a CID (in an SD/MMC host) or the label can.

For the clone in a reader, with the stock backup and its record beside it:

```sh
nix run .#flash-card -- --from-backup stock-card.img --replace-stock-copy /dev/sdY
```

What the write leaves behind: the full card image is about 1 GB (`loader1` … `rigol` at LBA 1040384, 1024000 sectors),
so the clone's stock `rigol` filesystem at LBA 5047360 lies beyond it and **stays on the card**: a later `flash-card` on
that card sees a stock mark again and needs the override again, and the unit data stays recoverable there until the
card is erased by hand. The erase is not widened silently.

`checks.flash-card` exercises the override on image files: refused for a file with stock marks and for the backup
itself, no effect without stock marks, `--stock-identity` without the override refused; `backup-card`'s records
(alone and with a whole backup, carrying its digest, never over an existing file); and the combined guard as the
script's own path (no block device can be made there): no record (no backup, none beside the backup, a missing file)
refused; a truncated backup with the stock card's record beside it still refuses a target of the stock card's
capacity; the recorded capacity refused with either record source; the recorded CID refused where the target's host
shows it, another CID not; a record of another backup (digest mismatch) and a file that is no record refused; the
exact phrase proceeds, `yes`, the phrase without the capacity, another size, another target and no answer do not.

### The card in the scope, without taking it out: `nix run .#ram-boot -- --ums`

The card can be rewritten in the slot: `nix run .#ram-boot -- --ums <scope-ip>` RAM-boots a U-Boot with a USB mass
storage gadget on the rear port and exports the card to this computer as a disk, `/dev/sdX`, as a card in a reader
([bringup.md](bringup.md), the RAM boot's `--ums`: what it needs, the gadget, the automounter to disable first, the
identity and size check of the disk, the busy check before the export ends). The tool prints the device and waits;
`flash-card` is then run on it as above (the clone with `--replace-stock-copy` and the stock card's identity record, a
spare without), with the same guards as for a reader: the stock card is refused, a copy of it only with the record, the
capacity check and the phrase. `dd` writes the disk too, and bypasses every guard (identity, stock marks, boot-region
magics). `ram-boot` initiates no write (U-Boot's gadget writes the sectors this computer sends); it ends the export only
once nothing on this computer holds the disk. Nothing on the card is needed for this, so a card with a broken loader is
recovered the same way. Not run on a unit.

Alternatively bake the unit data into the image, an explicit opt-in and the one exception to keeping unit data
out of the Nix store:

```nix
oos.card.unitData.rigolImage = /path/to/rigol-partition.img;  # 1024000 sectors from LBA 5047360 of the backup
```

Evaluating the card image then copies that file into your local Nix store, and the image holds it too; every
evaluation prints a warning saying so. Keep both on this machine: never copy, push or substitute them (no binary
cache, no `nix copy`), and build without remote builders. Prefer `--from-backup` above, which never puts the data in
the store.

Updates: `nix build .#card-update-package`, installed by OOS like on the stock card; the previous image moves to
`oos-rollback`. Its target is `mho900-uboot`: a full card takes only such packages and refuses the side-install's (and
OOS's releases, which are for the stock card) before anything is written, and the stock card refuses this one.

### Back to stock

Put the original card back in. The full card never writes the stock card, and the SoC has no other boot medium,
so there is nothing to undo on the scope. If the full card does not start at all, the SoC ends in Maskrom; the
stock card brings it back.

## Signing with your own key

Builds sign with OOS's public community key and trust OOS's keys (its `keys/update.pub`: the maintainer key and the
community key). The community key's secret half is public on purpose, so its signature says nothing about who built a
package. OOS compiles the keys it trusts into its programs; a configuration replaces them with its own:

1. Make a key pair with OOS's own tool (the build host's `oos-update`, `nix build .#oos-update-tool`):

   ```sh
   nix shell .#oos-update-tool -c oos-update keygen     # ~/.config/oos/update-signing.key, mode 0600
   ```

   It writes the secret key (an Ed25519 seed, hex) to `~/.config/oos/update-signing.key` (`--out FILE` for another
   place; an existing file is never overwritten) and prints the public key line. Keep the secret key backed up and out
   of every repository: a lost key means every scope trusting only it needs an image installed by hand.

2. Let the configuration trust it, with the printed line as it is:

   ```nix
   oos.update.trustedKeys = [ "0123...cdef  # id 89ab..., my key" ];
   ```

   The list replaces OOS's keys (add the community key's line from OOS's `keys/update.pub` to keep it). Every OOS
   program of the configuration is built with it: `oos-update` on the scope and in the GEL, oos-ui's web upload and
   the build host's `oos-update`. Without the option nothing changes (the images stay the same derivations).

3. Sign the configuration's image, with the key outside the Nix store:

   ```sh
   nix run .#sign-update -- my-scope ~/.config/oos/update-signing.key my-scope.oosupd
   nix run .#sign-update -- --gel my-scope ~/.config/oos/update-signing.key ./      # MHO900_OOS_Install.GEL
   ```

   `CONFIG` is any name of `oosConfigurations` (`mho98-side-install`, `mho98-card`, ...); only that configuration is
   built (`system.build.signUpdate`), from the flake in the current directory (run it in the checkout: the same
   evaluation and build id as `nix build .#...` there) or `--flake REF`. The package's target follows the
   configuration's boot backend. `--gel` writes the stock updater's install file (backend `stock-recovery` only; a
   folder takes the standard name) with the configuration's own aarch64 `oos-update`. A key the configuration does not
   trust is refused and nothing is written, as every scope running that build would refuse the package.

The package and GEL built in the store (`updatePackage`, `gel`) are signed with `oos.update.signingKey`, the community
key by default. With keys of your own the scope's new build refuses such packages, and the store-built GEL is of no use
at all: its bundled updater is the new build's and refuses its own package. The store-built `.oosupd` serves once, to
move a scope running a build with OOS's keys to one with yours: the running build checks the package with its keys and,
on the MHO900, writes it directly (OOS starts an install by kexec only on a board with `oos-board kexec-quiesce`, which
the MHO900's has not; where it does, the running build hands the verified public key to the trial start in the kexec
initramfs as `/oos-kexec.key`, and the new build's `kexec_finish` adds it to its own keys for that one install: OOS's
`hal/src/update/kexec.rs`, `oos-update`; read in the source, not run on a unit). The new build then starts with
your keys only. From then on, sign with your key.
