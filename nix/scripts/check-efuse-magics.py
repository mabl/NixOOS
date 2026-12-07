#!/usr/bin/env python3
"""check-efuse-magics.py IMAGE [SECTORS]: fail if the first SECTORS sectors (default: the whole file) of IMAGE hold
the magic "RSAK" or the key-record magic 0xb86d753c in either byte order.

The stock Rockchip miniloader can reach an irreversible eFuse key-programming routine from such records in the boot
area. A card of this build has no stock miniloader, but nothing it
writes may carry these magics either.
"""

import struct
import sys

MAGICS = {
    b"RSAK": "RSAK",
    struct.pack("<I", 0xB86D753C): "0xb86d753c (little endian)",
    struct.pack(">I", 0xB86D753C): "0xb86d753c (big endian)",
}


def main():
    path = sys.argv[1]
    limit = int(sys.argv[2]) * 512 if len(sys.argv) > 2 else None
    with open(path, "rb") as f:
        data = f.read(limit) if limit else f.read()
    found = []
    for magic, name in MAGICS.items():
        at = data.find(magic)
        while at >= 0:
            found.append(f"{name} at byte {at:#x} (sector {at // 512})")
            at = data.find(magic, at + 1)
    if found:
        print(f"{path}: forbidden magics in the boot region:", *found, sep="\n  ")
        sys.exit(1)
    print(f"{path}: no RSAK or 0xb86d753c magic in the first {len(data)} bytes")


if __name__ == "__main__":
    main()
