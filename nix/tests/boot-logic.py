#!/usr/bin/env python3
"""boot-logic.py: disk helpers of the boot-logic test (nix/tests/boot-logic.nix).

boot-logic.py damage DISK LBA HOW    damage the Android boot image at sector LBA of DISK in place, in one way:
    magic      the magic "ANDROID!" overwritten
    oversize   the ramdisk size grown until the image is one page longer than a 64 MiB slot
    fdt        the device tree magic in `second` broken, the image id computed again (only the device tree is wrong)
    id         one byte in the middle of the kernel flipped, the id left (only the id is wrong)
    version    header_version 1, the id computed again
    placement  the arm64 Image flag "placement anywhere" (bit 3) cleared, the id computed again
    idpad      a non-zero byte in the id field after the 20 bytes of the SHA-1 (outside what the id covers)
    rsce-table the RSCE container's table offset (byte 9) set to block 255, beyond the section; the id computed again
boot-logic.py length DISK LBA        the image's length in sectors (page size + sections, each padded to a page)
boot-logic.py check BEFORE AFTER [--may-change LBA:COUNT]... [--same LBA:LBA:COUNT]...
    every sector of AFTER equals BEFORE except in the ranges that may change; each --same pair of ranges is equal
    in AFTER. Lists what differs and exits 1.
boot-logic.py sector DISK LBA        the sector as hex
boot-logic.py gpt DISK entries N     the primary GPT header claims N entries (both CRC32s computed again)
boot-logic.py gpt DISK corrupt       one byte of an unused primary entry changed, the CRC32s left
boot-logic.py gpt DISK add I FIRST LAST NAME
                                     primary entry I (from 1) set to a partition FIRST..LAST named NAME (CRC32s
                                     computed again; first > last is allowed; \\xNN in NAME is the UTF-16 unit NN)
boot-logic.py gpt DISK alt-high      bit 32 set in the backup header's sector number (header CRC32 computed again)
boot-logic.py mbr DISK plain|hybrid  sector 0 an ordinary MBR (one Linux partition), or the protective entry plus
                                     a second entry; the GPT sectors left as they are
"""

import hashlib
import struct
import sys
import zlib

SECTOR = 512
PAGE = 2048
ID_OFFSET = 576
HDR = struct.Struct("<8s10I")


def pad(n):
    return (n + PAGE - 1) // PAGE * PAGE


def read_image(f, lba):
    f.seek(lba * SECTOR)
    head = f.read(PAGE)
    magic, ks, _, rs, _, ss, _, _, page, _, _ = HDR.unpack_from(head)
    assert magic == b"ANDROID!" and page == PAGE, "not an Android boot image"
    length = PAGE + pad(ks) + pad(rs) + pad(ss)
    f.seek(lba * SECTOR)
    return bytearray(f.read(length)), ks, rs, ss


def image_id(img, ks, rs, ss):
    k0 = PAGE
    r0 = k0 + pad(ks)
    s0 = r0 + pad(rs)
    h = hashlib.sha1()
    for off, n in ((k0, ks), (r0, rs), (s0, ss)):
        h.update(img[off : off + n])
        h.update(struct.pack("<I", n))
    h.update(img[32:ID_OFFSET])
    return h.digest().ljust(32, b"\0")


def damage(path, lba, how):
    with open(path, "r+b") as f:
        img, ks, rs, ss = read_image(f, lba)
        s0 = PAGE + pad(ks) + pad(rs)
        if how == "magic":
            img[0:8] = b"BROKEN!!"
        elif how == "oversize":
            struct.pack_into("<I", img, 16, (64 << 20) - pad(ks) - pad(ss))
        elif how == "fdt":
            assert img[s0 : s0 + 4] == b"\xd0\x0d\xfe\xed"
            img[s0 : s0 + 4] = b"\x00\x0d\xfe\xed"
        elif how == "id":
            img[PAGE + ks // 2] ^= 0xFF
        elif how == "version":
            struct.pack_into("<I", img, 40, 1)
        elif how == "placement":
            flags = struct.unpack_from("<Q", img, PAGE + 24)[0]
            assert flags & 8
            struct.pack_into("<Q", img, PAGE + 24, flags & ~8)
        elif how == "idpad":
            img[ID_OFFSET + 20] = 1
        elif how == "rsce-table":
            assert img[s0 : s0 + 4] == b"RSCE"
            img[s0 + 9] = 0xFF
        else:
            raise SystemExit(f"unknown damage {how}")
        if how in ("fdt", "version", "placement", "rsce-table"):
            img[ID_OFFSET : ID_OFFSET + 32] = image_id(img, ks, rs, ss)
        f.seek(lba * SECTOR)
        f.write(img)


def gpt(path, what, args):
    with open(path, "r+b") as f:
        f.seek(SECTOR)
        hdr = bytearray(f.read(92))
        assert hdr[:8] == b"EFI PART"
        n, size = struct.unpack_from("<II", hdr, 80)
        f.seek(2 * SECTOR)
        ents = bytearray(f.read(32 * SECTOR))
        if what == "corrupt":
            i = n - 1
            assert ents[i * size : i * size + 16] == bytes(16), "the last entry is in use"
            ents[i * size + 100] ^= 0x55
        else:
            if what == "entries":
                n = int(args[0])
                struct.pack_into("<I", hdr, 80, n)
            elif what == "alt-high":
                struct.pack_into("<Q", hdr, 32, struct.unpack_from("<Q", hdr, 32)[0] | 1 << 32)
            elif what == "add":
                i, first, last, name = int(args[0]) - 1, int(args[1]), int(args[2]), args[3]
                e = bytearray(size)
                e[0:16] = bytes.fromhex("af3dc60f838472478e793d69d8477de4")  # Linux filesystem data
                e[16:32] = hashlib.sha1(name.encode()).digest()[:16]
                struct.pack_into("<QQ", e, 32, first, last)
                name = name.encode().decode("unicode_escape")
                e[56 : 56 + 72] = name.encode("utf-16-le").ljust(72, b"\0")
                ents[i * size : (i + 1) * size] = e
            else:
                raise SystemExit(f"unknown gpt edit {what}")
            f.seek(2 * SECTOR + len(ents))
            more = f.read(max(0, n * size - len(ents)))
            struct.pack_into("<I", hdr, 88, zlib.crc32(bytes(ents + more)[: n * size]))
            struct.pack_into("<I", hdr, 16, 0)
            struct.pack_into("<I", hdr, 16, zlib.crc32(bytes(hdr)))
        f.seek(SECTOR)
        f.write(hdr)
        f.seek(2 * SECTOR)
        f.write(ents)


def mbr(path, what):
    with open(path, "r+b") as f:
        f.seek(0)
        m = bytearray(f.read(SECTOR))
        assert m[510:512] == b"\x55\xaa" and m[446 + 4] == 0xEE
        if what == "plain":
            m[446:510] = bytes(64)
            m[446:462] = bytes.fromhex("0020210083fefeff") + struct.pack("<II", 2048, 1 << 20)
        elif what == "hybrid":
            m[462:478] = bytes.fromhex("002021000cfefeff") + struct.pack("<II", 516096, 1 << 19)
        else:
            raise SystemExit(f"unknown mbr {what}")
        f.seek(0)
        f.write(m)


def ranges(args, flag, n):
    out = []
    for i, a in enumerate(args):
        if a == flag:
            out.append(tuple(int(x) for x in args[i + 1].split(":")))
            assert len(out[-1]) == n, args[i + 1]
    return out


def check(before, after, args):
    may = ranges(args, "--may-change", 2)
    same = ranges(args, "--same", 3)
    bad = []
    chunk = 2048 * SECTOR
    with open(before, "rb") as a, open(after, "rb") as b:
        pos = 0
        while True:
            x, y = a.read(chunk), b.read(chunk)
            if not x and not y:
                break
            if x != y:
                for i in range(0, max(len(x), len(y)), SECTOR):
                    if x[i : i + SECTOR] != y[i : i + SECTOR]:
                        s = (pos + i) // SECTOR
                        if not any(lo <= s < lo + n for lo, n in may):
                            bad.append(s)
            pos += chunk
        for p, q, n in same:
            b.seek(p * SECTOR)
            x = b.read(n * SECTOR)
            b.seek(q * SECTOR)
            if x != b.read(n * SECTOR):
                bad.append(f"sectors {p} and {q} (+{n}) differ")
    if bad:
        print(f"check: {after}: changed outside the allowed ranges: {bad[:20]}{' ...' if len(bad) > 20 else ''}")
        sys.exit(1)
    print(f"check: {after}: as expected")


def main():
    cmd = sys.argv[1]
    if cmd == "damage":
        damage(sys.argv[2], int(sys.argv[3]), sys.argv[4])
    elif cmd == "length":
        with open(sys.argv[2], "rb") as f:
            print(len(read_image(f, int(sys.argv[3]))[0]) // SECTOR)
    elif cmd == "check":
        check(sys.argv[2], sys.argv[3], sys.argv[4:])
    elif cmd == "gpt":
        gpt(sys.argv[2], sys.argv[3], sys.argv[4:])
    elif cmd == "mbr":
        mbr(sys.argv[2], sys.argv[3])
    elif cmd == "sector":
        with open(sys.argv[2], "rb") as f:
            f.seek(int(sys.argv[3]) * SECTOR)
            print(f.read(SECTOR).hex())
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
