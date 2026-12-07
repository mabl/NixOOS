#!/usr/bin/env python3
"""check-dram-init.py IDBLOADER BLOB (--packed | --absent): the DRAM init in U-Boot's idbloader.img.

--packed  Rockchip's DDR init BLOB is in IDBLOADER byte for byte, once, as the first stage: at byte 0x800, where the
          RK3399's boot ROM takes it (mkimage -T rksd: the IDB header is 4 sectors, RK_INIT_OFFSET in tools/rkcommon.c)
          (oos.uboot.dramInit = "rockchip-blob")
--absent  neither BLOB nor any Rockchip DDR init banner ("DDR Version") is in IDBLOADER (dramInit = "open")
"""

import sys

BANNER = b"DDR Version"
FIRST_STAGE = 0x800


def main():
    if len(sys.argv) != 4 or sys.argv[3] not in ("--packed", "--absent"):
        sys.exit(__doc__)
    path, blob_path, mode = sys.argv[1:]
    with open(path, "rb") as f:
        data = f.read()
    with open(blob_path, "rb") as f:
        blob = f.read()
    if BANNER not in blob:
        sys.exit(f"{blob_path}: no {BANNER.decode()!r} banner: not a Rockchip DDR init")
    at = data.find(blob)
    if mode == "--packed":
        if data[FIRST_STAGE : FIRST_STAGE + len(blob)] != blob:
            where = f"at byte {at:#x}" if at >= 0 else "nowhere"
            sys.exit(f"{path}: {blob_path} is not the first stage at byte {FIRST_STAGE:#x} (it is {where})")
        if data.find(blob, FIRST_STAGE + 1) >= 0:
            sys.exit(f"{path}: {blob_path} is in it more than once")
        b = blob.find(BANNER)
        banner = blob[b : blob.index(b"\0", b)].decode(errors="replace").strip()
        print(f"{path}: {blob_path} ({len(blob)} bytes, {banner!r}) at byte {at:#x}")
    else:
        if at >= 0:
            sys.exit(f"{path}: {blob_path} is in it, at byte {at:#x}")
        if BANNER in data:
            sys.exit(f"{path}: a Rockchip DDR init banner ({BANNER.decode()!r}) at byte {data.find(BANNER):#x}")
        print(f"{path}: no Rockchip DDR init ({blob_path} not in it, no {BANNER.decode()!r} banner)")


if __name__ == "__main__":
    main()
