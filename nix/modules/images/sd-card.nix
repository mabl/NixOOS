# Full SD card image (boot backend uboot): GPT, the boot chain, the OOS image twice (oos-image and oos-rollback),
# the start counter, OOS's data partition (with an empty file system) and the partition for the unit's own /rigol data.
#
# oos-image and oos-rollback lie exactly where OOS's update code keeps `recovery` and the rollback slot on the stock
# card (hal Layout: recovery_lba 188416, slot_lba 385024, image_sectors 0x20000), so OOS updates work unchanged.
# The loader positions are Rockchip's documented ones (idbloader at LBA 64, u-boot.itb at LBA 16384), and so is the
# place of Rockchip's vendor storage between them (LBA 7168, 256 KiB), which no partition covers: the unit's data
# (its Ethernet address), never in the image, copied there from the stock card by flash-card --from-backup.
{
  lib,
  config,
  hostPkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.oos.card;
  build = config.system.build;
  n = config.oos.name;

  mib = 2048; # sectors
  # Rockchip's vendor storage: four copies of 64 KiB at 3.5 MiB, where U-Boot reads the unit's Ethernet address
  # (U-Boot 0019-0021, which fix this position, as Rockchip's software does)
  vendorStorage = {
    start = 7168;
    size = 512;
  };
  layout = [
    {
      name = "loader1";
      start = 64;
      size = vendorStorage.start - 64;
      type = "8301";
    }
    {
      name = "oos-boot";
      start = 8064;
      size = 128;
      type = "8301";
    }
    {
      name = "loader2";
      start = 16384;
      size = 8192;
      type = "8301";
    }
    {
      name = "oos-image";
      start = 188416;
      size = 131072;
      type = "8301";
    }
    {
      name = "oos-rollback";
      start = 385024;
      size = 131072;
      type = "8301";
    }
    {
      name = "oosdata";
      start = 516096;
      size = cfg.oosdataMiB * mib;
      type = "8300";
    }
    {
      name = "rigol";
      start = 516096 + cfg.oosdataMiB * mib;
      size = cfg.rigolMiB * mib;
      type = "8300";
    }
  ];
  last = lib.last layout;
  # 1 MiB after the last partition, then the backup GPT
  totalSectors = last.start + last.size + mib + 34;

  # OOS's data partition with its file system, as OOS's oos-mount-data makes it on the stock card at the first start
  # (ext2 without a journal, label "oosdata"; OOS checks it with e2fsck at every start). Made here because OOS never
  # formats a card of our own (OOS patch 0005). Reproducible: fixed UUID and hash seed, every time 0.
  oosdataFs =
    hostPkgs.runCommand "oosdata.ext2"
      {
        nativeBuildInputs = [ hostPkgs.e2fsprogs ];
        SOURCE_DATE_EPOCH = 0;
      }
      ''
        truncate -s ${toString (cfg.oosdataMiB * mib * 512)} $out
        mke2fs -q -F -t ext2 -L oosdata -U 6f6f732d-6d68-6f39-3030-6f6f73646174 \
          -E hash_seed=6f6f732d-6d68-6f39-3030-686173680000,root_owner=0:0 $out
      '';

  # Partitions in ascending order, none overlapping the next: U-Boot's boot script relies on it for the regions it
  # writes (it checks the card's GPT against these values, not the layout itself).
  ordered = lib.all (
    i: (lib.elemAt layout i).start + (lib.elemAt layout i).size <= (lib.elemAt layout (i + 1)).start
  ) (lib.range 0 (lib.length layout - 2));
  # no partition over the vendor storage: it is the unit's, never the image's
  vendorFree = lib.all (
    p: p.start + p.size <= vendorStorage.start || p.start >= vendorStorage.start + vendorStorage.size
  ) layout;
  part = name: lib.findFirst (p: p.name == name) (throw "card layout without ${name}") layout;
  hex = v: "0x${lib.toHexString v}";
  region = var: name: ''
    oos_${var}_lba=${hex (part name).start}
    oos_${var}_size=${hex (part name).size}
  '';
  # the regions U-Boot's boot script (boards/common/u-boot/oos-boot.env) reads and writes, from this layout
  ubootLayout =
    assert lib.assertMsg ordered "the card layout's partitions overlap or are out of order";
    assert lib.assertMsg vendorFree "a partition of the card layout covers the vendor storage";
    hostPkgs.writeText "oos-layout.env" ''
      /* generated from the card layout (nix/modules/images/sd-card.nix): start and size in sectors of 512 bytes */
      ${region "cnt" "oos-boot"}${region "img" "oos-image"}${region "rb" "oos-rollback"}'';

  layoutFile = hostPkgs.writeText "layout.json" (
    builtins.toJSON {
      sector = 512;
      inherit totalSectors vendorStorage;
      partitions = layout;
    }
  );

  puts =
    lib.mapAttrsToList (p: f: "${p}=${build.uboot}/${f}") config.oos.uboot.cardFiles
    ++ [
      "oos-image=${build.bootImage}/${n}.img"
      "oos-rollback=${build.bootImage}/${n}.img"
      "oosdata=${oosdataFs}"
    ]
    ++ lib.optional (cfg.unitData.rigolImage != null) "rigol=${cfg.unitData.rigolImage}";

  # the card builder and the magic scan it runs, not the whole script folder: another script changes no card image
  mkCard = lib.fileset.toSource {
    root = ../../scripts;
    fileset = lib.fileset.unions [
      ../../scripts/mk-card.py
      ../../scripts/check-efuse-magics.py
    ];
  };

  image =
    hostPkgs.runCommand "${n}-sd-image"
      {
        nativeBuildInputs = [
          hostPkgs.gptfdisk
          hostPkgs.zstd
          hostPkgs.python3
        ];
      }
      ''
        python3 ${mkCard}/mk-card.py ${layoutFile} $TMPDIR/${n}.img \
          ${lib.concatMapStringsSep " " (x: "--put ${x}") puts} \
          --counter oos-boot --check-magics-to loader2
        mkdir -p $out
        cp ${layoutFile} $out/layout.json
        sgdisk -p $TMPDIR/${n}.img > $out/partitions.txt
        zstd -q -T0 -19 $TMPDIR/${n}.img -o $out/${n}.img.zst
        (cd $TMPDIR && sha256sum ${n}.img) > $out/${n}.img.sha256
      '';
in
{
  options.oos.card = {
    oosdataMiB = mkOption {
      type = types.ints.positive;
      default = 256;
      description = "Size of OOS's data partition (/oos) in MiB; its empty file system is made with the image.";
    };
    rigolMiB = mkOption {
      type = types.ints.positive;
      default = 500;
      description = "Size of the partition for the unit's /rigol data (the stock partition is 500 MiB).";
    };
    unitData.rigolImage = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = ''
        A copy of the unit's stock `rigol` partition to put into the image: a local-only opt-in that embeds unit data. Evaluating the card image copies the file into the local Nix store, and the
        image holds it too: never copy, push or substitute either, and build without remote builders. Leave null
        (the default) to copy the data at flash time instead (`nix run .#flash-card -- --from-backup`).
      '';
    };
    layout = mkOption {
      type = types.raw;
      readOnly = true;
      default = layout;
      description = "The partitions of the card.";
    };
    vendorStorage = mkOption {
      type = types.raw;
      readOnly = true;
      default = vendorStorage;
      description = "Start and size (sectors) of Rockchip's vendor storage on the card: no partition, never in the image.";
    };
  };

  config = lib.mkIf (config.oos.boot.backend == "uboot") {
    warnings =
      lib.optional (cfg.unitData.rigolImage != null)
        "oos.card.unitData.rigolImage: the unit's own data (calibration, licences) is now in the Nix store and the card image; keep both local (never copy, push or substitute them, no remote builders).";

    # OOS's oos-part only hands out a partition that lies where this layout puts it
    oos.rootfs.boardSettings.OOS_GPT_PARTS = lib.concatMapStringsSep " " (
      p: "${p.name}:${toString p.start}:${toString p.size}"
    ) layout;

    oos.uboot.boardFiles."include/oos-layout.env" = ubootLayout;

    # a U-Boot built for a RAM boot never goes on a card: the RAM-only one would hang SPL (no boot order) and reset
    # instead of booting, the traced one resets at every failure instead of stopping
    system.build.sdImage =
      if config.oos.uboot.ramOnly != null || config.oos.uboot.ramBootTrace then
        throw "oos.uboot.ramOnly and oos.uboot.ramBootTrace build a U-Boot for RAM boots only: no card image (${n})"
      else
        image;
    system.build.cardLayout = layoutFile;
    system.build.oosdataFs = oosdataFs;
  };
}
