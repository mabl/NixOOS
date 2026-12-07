#!/usr/bin/env python3
"""check-card.py LAYOUT IMAGE [--put PARTITION=FILE]... [--counter PARTITION]

Check a card image that mk-card.py wrote from LAYOUT (layout.json), with the same arguments: its size, the primary
GPT (CRCs, one entry per partition of LAYOUT at its start and end with its name and type, no other entry), each FILE
byte for byte at the start of its partition with zeros after it up to the partition's end, the start counter
("OOSB" + 32-bit 0, the rest zeros) in the counter partition, and zeros in the vendor storage (the layout's
vendorStorage: the unit's data, written only at flash time). Streams the regions; keeps no copy.
"""

import argparse
import json
import os
import struct
import sys
import uuid
import zlib

SECTOR = 512
CHUNK = 1 << 20
# sgdisk's type codes in the layout
TYPES = {
    "8300": uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4"),
    "8301": uuid.UUID("8da63339-0007-60c0-c436-083ac8230908"),
}

problems = []


def problem(msg):
    problems.append(msg)
    print(f"check-card: {msg}")


def read(f, off, n):
    f.seek(off)
    b = f.read(n)
    if len(b) != n:
        raise SystemExit(f"check-card: image ends before byte {off + n}")
    return b


def check_gpt(f, layout):
    hdr = read(f, SECTOR, SECTOR)
    if hdr[:8] != b"EFI PART":
        return problem("no primary GPT header at LBA 1")
    hsize, hcrc = struct.unpack_from("<II", hdr, 12)
    if zlib.crc32(hdr[:16] + b"\0" * 4 + hdr[20:hsize]) != hcrc:
        problem("GPT header CRC mismatch")
    entries_lba, n, size, acrc = struct.unpack_from("<QIII", hdr, 72)
    table = read(f, entries_lba * SECTOR, n * size)
    if zlib.crc32(table) != acrc:
        problem("GPT entry array CRC mismatch")
    used = []
    for i in range(n):
        e = table[i * size : (i + 1) * size]
        if e[:16] == bytes(16):
            continue
        start, end = struct.unpack_from("<QQ", e, 32)
        name = e[56:128].decode("utf-16-le").split("\0")[0]
        used.append((name, start, end, uuid.UUID(bytes_le=e[:16])))
    want = [(p["name"], p["start"], p["start"] + p["size"] - 1, TYPES[p["type"]]) for p in layout["partitions"]]
    if used != want:
        problem(
            "GPT entries differ from the layout:\n  card:   "
            + "\n          ".join(map(str, used))
            + "\n  layout: "
            + "\n          ".join(map(str, want))
        )
    else:
        print(f"check-card: GPT: {len(used)} partitions as in the layout, CRCs good")


def check_region(f, name, start, sectors, src):
    """FILE (or bytes) at the start of the partition, zeros after it."""
    off, end = start * SECTOR, (start + sectors) * SECTOR
    if isinstance(src, bytes):
        data, length = [src], len(src)
    else:
        length = os.path.getsize(src)
        s = open(src, "rb")
        data = iter(lambda: s.read(CHUNK), b"")
    if length > end - off:
        return problem(f"{name}: {length} bytes do not fit {end - off}")

    def first_diff(a, b):
        return off - start * SECTOR + next(i for i, (x, y) in enumerate(zip(a, b, strict=True)) if x != y)

    for chunk in data:
        got = read(f, off, len(chunk))
        if got != chunk:
            return problem(f"{name}: differs from its source at byte {first_diff(got, chunk)}")
        off += len(chunk)
    while off < end:
        n = min(CHUNK, end - off)
        got = read(f, off, n)
        if got.count(0) != n:
            return problem(f"{name}: not zero after its {length} bytes (byte {first_diff(got, bytes(n))})")
        off += n
    if length:
        print(f"check-card: {name}: {length} bytes as their source, zeros up to the partition's end")
    else:
        print(f"check-card: {name}: zeros throughout")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("layout")
    ap.add_argument("image")
    ap.add_argument("--put", action="append", default=[], metavar="PARTITION=FILE")
    ap.add_argument("--counter")
    a = ap.parse_args()
    layout = json.load(open(a.layout))
    parts = {p["name"]: p for p in layout["partitions"]}

    if os.path.getsize(a.image) != layout["totalSectors"] * SECTOR:
        problem(f"image is {os.path.getsize(a.image)} bytes, the layout says {layout['totalSectors'] * SECTOR}")
    with open(a.image, "rb") as f:
        check_gpt(f, layout)
        for spec in a.put:
            name, _, path = spec.partition("=")
            check_region(f, name, parts[name]["start"], parts[name]["size"], path)
        if a.counter:
            p = parts[a.counter]
            check_region(f, a.counter, p["start"], p["size"], b"OOSB" + bytes(4))
        if "vendorStorage" in layout:
            v = layout["vendorStorage"]
            check_region(f, "vendor storage", v["start"], v["size"], b"")
    if problems:
        sys.exit(f"check-card: {len(problems)} problem(s)")


if __name__ == "__main__":
    main()
