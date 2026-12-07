#!/usr/bin/env python3
"""vendor-bin.py FILE [--cal-tmp PATH] [--dna DNA] [--json]: decode a Rigol MHO900 vendor.bin offline.

vendor.bin holds a unit's identity in three layers, all little endian:

1. the whole file: XXTEA under a key derived from the FPGA's 57-bit DNA, then crc32, the valid length, payload,
   padding to a word;
2. the payload: records of id length, id, value length, value;
3. each value: crc32, length, string length, then XXTEA under the firmware's fixed record key.

The DNA comes from cal_tmp_hex.log beside FILE (172 bytes, XXTEA under another fixed key, one bit in three characters)
or from --dna (hex or decimal, at most 57 bits). With the log's DNA, the three variants the stock loader tries when the
checksum does not match are tried too, in its order. Once a DNA opens the file, everything is checked as OOS checks
it: the file's length is the payload's rounded up to a word with ASCII '0' as padding, every record lies inside the
payload, IDs are unique, every value's CRC and lengths hold and its text is UTF-8. A fault is an error, never partial
output. --self-test builds a synthetic container and log, decodes them and checks that damage is refused.
"""

import argparse
import json
import struct
import tempfile
import zlib
from pathlib import Path

DELTA = 0x9E3779B9
MASK = 0xFFFFFFFF
DNA_BITS = 57
DNA_MASK = (1 << DNA_BITS) - 1

# The fixed key over each value (firmware globals 0xcb7218..24) and over cal_tmp_hex.log.
RECORD_KEY = (0x03920001, 0x08410841, 0x18C32104, 0x318639C7)
CAL_KEY = (0xE930BC12, 0x7EDC358A, 0xEF5476CA, 0x18DEFC56)
CAL_SIZE = 172

NAMES = {5: "model", 7: "serial", 9: "mac"}


def mx(total, y, z, p, e, key):
    """One XXTEA round's mixing term."""
    return ((((z >> 5) ^ (y << 2)) + ((y >> 3) ^ (z << 4))) ^ ((total ^ y) + (key[(p & 3) ^ e] ^ z))) & MASK


def xxtea(data, key, decrypt):
    """Standard XXTEA (btea) over `data`, a whole number of words of at least two; encrypt when `decrypt` is false."""
    if len(data) < 8 or len(data) % 4:
        raise ValueError(f"{len(data)} bytes is not whole XXTEA words of at least two")
    v = list(struct.unpack(f"<{len(data) // 4}I", data))
    n = len(v)
    rounds = 6 + 52 // n
    if decrypt:
        total, y = (rounds * DELTA) & MASK, v[0]
        for _ in range(rounds):
            e = (total >> 2) & 3
            for p in range(n - 1, -1, -1):
                v[p] = (v[p] - mx(total, y, v[p - 1], p, e, key)) & MASK
                y = v[p]
            total = (total - DELTA) & MASK
    else:
        total, z = 0, v[-1]
        for _ in range(rounds):
            total = (total + DELTA) & MASK
            e = (total >> 2) & 3
            for p in range(n):
                v[p] = (v[p] + mx(total, v[(p + 1) % n], z, p, e, key)) & MASK
                z = v[p]
    return struct.pack(f"<{n}I", *v)


def crc32(data):
    """CRC-32 as zlib and the firmware compute it."""
    return zlib.crc32(data) & MASK


def key_from_dna(dna):
    """The four words of the outer key from the 57-bit FPGA DNA, as the stock software derives them."""
    lo = dna & MASK
    return (lo, (dna ^ (dna >> 1)) & MASK, lo, (dna >> 32) & MASK)


def dna_from_cal_tmp(path):
    """The DNA in a cal_tmp_hex.log: the log's plaintext has bit i as '0' or '1' at byte 3*i."""
    try:
        with open(path, "rb") as f:
            data = f.read(CAL_SIZE + 1)
    except OSError as exc:
        raise ValueError(f"{path}: the DNA log cannot be read: {exc.strerror or exc}") from exc
    if len(data) != CAL_SIZE:
        raise ValueError(f"{path}: {len(data)} bytes, not the {CAL_SIZE} of a cal_tmp_hex.log")
    plain = xxtea(data, CAL_KEY, decrypt=True)
    dna = 0
    for i in range(DNA_BITS):
        c = plain[3 * i]
        if c == ord("1"):
            dna |= 1 << i
        elif c != ord("0"):
            raise ValueError(f"{path}: byte {3 * i} is {chr(c)!r}, not '0' or '1': not a cal_tmp_hex.log")
    return dna


class NotThisDna(ValueError):
    """The outer CRC does not match under this DNA: another DNA may open the file."""


def dna_variants(dna):
    """The DNA values the stock loader tries in order: the stored one, bit 56 cleared, shifted right by one, and
    rotated left by one through bit 56."""
    dna &= DNA_MASK
    no56 = dna & ~(1 << 56)
    return [dna, no56, dna >> 1, (no56 << 1) | (dna >> 56 & 1)]


def decode(vendor, dna):
    """The decoded vendor.bin: DNA, outer CRC and length, and every record; NotThisDna when the outer CRC does not
    match, ValueError on any other fault."""
    plain = xxtea(vendor, key_from_dna(dna), decrypt=True)
    crc, valid_len = struct.unpack_from("<II", plain)
    if valid_len > len(plain) - 8:
        raise NotThisDna(
            f"valid length {valid_len} exceeds the {len(plain) - 8} bytes after the header (wrong DNA or damaged file)"
        )
    end = 8 + valid_len
    payload = plain[8:end]
    if crc32(payload) != crc:
        raise NotThisDna("the outer CRC does not match (wrong DNA or damaged file)")
    want = -(-end // 4) * 4
    if len(plain) != want:
        raise ValueError(
            f"{len(plain) - end} bytes after a payload of {valid_len} bytes, "
            f"where the stock software writes {want - end}"
        )
    if any(c != ord("0") for c in plain[end:]):
        raise ValueError(f"the {len(plain) - end} padding bytes after the payload are not ASCII '0'")

    result = {
        "dna": f"0x{dna & DNA_MASK:014x}",
        "stored_crc32": f"0x{crc:08x}",
        "crc32_ok": True,
        "valid_len": valid_len,
        "file_size": len(vendor),
        "padding": len(plain) - end,
        "padding_ok": True,
        "records": [],
    }

    pos, seen = 0, set()
    while pos < valid_len:
        if valid_len - pos < 4:
            raise ValueError(f"payload offset {pos}: a record header is cut")
        id_len = struct.unpack_from("<I", payload, pos)[0]
        pos += 4
        if id_len < 4 or id_len > valid_len - pos:
            raise ValueError(f"payload offset {pos - 4}: ID length {id_len} does not fit the payload")
        record_id = struct.unpack_from("<I", payload, pos)[0]
        if record_id in seen:
            raise ValueError(f"duplicate record ID {record_id}")
        seen.add(record_id)
        pos += id_len
        if valid_len - pos < 4:
            raise ValueError(f"record {record_id}: its value length is cut")
        value_len = struct.unpack_from("<I", payload, pos)[0]
        pos += 4
        if value_len > valid_len - pos:
            raise ValueError(f"record {record_id}: {value_len} bytes exceed the payload")
        result["records"].append(decode_value(record_id, payload[pos : pos + value_len]))
        pos += value_len
    return result


def decode_value(record_id, value):
    """One record's value: its CRC and lengths, then XXTEA with the fixed record key."""
    if len(value) < 12:
        raise ValueError(f"record {record_id}: {len(value)} bytes, shorter than the 12 of a value header")
    crc, length, str_len = struct.unpack_from("<III", value)
    if length < 8 or length % 4 or 12 + length > len(value):
        raise ValueError(
            f"record {record_id}: length {length} is not whole XXTEA words of at least two, or exceeds the value"
        )
    if crc32(value[8 : 12 + length]) != crc:
        raise ValueError(f"record {record_id}: value CRC mismatch")
    if str_len > length:
        raise ValueError(f"record {record_id}: string length {str_len} exceeds the {length} bytes of its value")
    plain = xxtea(value[12 : 12 + length], RECORD_KEY, decrypt=True)
    return {
        "id": record_id,
        "name": NAMES.get(record_id, "unknown"),
        "value_crc32_ok": True,
        "value_len": length,
        "string_len": str_len,
        "value": text(record_id, plain[:str_len]),
    }


def text(record_id, raw):
    """A record's string, which must be UTF-8."""
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ValueError(f"record {record_id}: its text is not UTF-8") from exc


def decode_with_variants(vendor, dna):
    """decode() with the stored DNA, then the stock loader's three variants; the first whose CRC matches decides."""
    for i, v in enumerate(dna_variants(dna)):
        try:
            result = decode(vendor, v)
        except NotThisDna:
            continue
        result["dna_variant"] = i
        return result
    raise ValueError(
        "the outer CRC matches neither the stored DNA nor the three variants the stock loader tries "
        "(another unit's file, or another firmware)"
    )


def encode(records, dna, record_key=RECORD_KEY, pad=None, extra=b""):
    """A vendor.bin of `records` ((id, text or bytes), ...) under `dna` (the self-test's builder); `extra` is appended
    to the payload, `pad` replaces the ASCII '0' padding."""
    payload = bytearray()
    for record_id, value in records:
        raw = value if isinstance(value, bytes) else value.encode()
        padded = raw + bytes(-len(raw) % 4)
        padded += bytes(8 - len(padded)) if len(padded) < 8 else b""
        body = bytearray(struct.pack("<III", 0, len(padded), len(raw)))
        body += xxtea(padded, record_key, decrypt=False)
        body[0:4] = struct.pack("<I", crc32(body[8:]))
        payload += struct.pack("<II", 4, record_id)
        payload += struct.pack("<I", len(body)) + body
    payload += extra
    plain = struct.pack("<II", crc32(payload), len(payload)) + payload
    plain += b"0" * (-len(plain) % 4) if pad is None else pad
    return xxtea(bytes(plain), key_from_dna(dna), decrypt=False)


def encode_cal_tmp(dna):
    """A cal_tmp_hex.log of `dna` (the self-test's builder)."""
    plain = bytearray(b"A" * CAL_SIZE)
    for i in range(DNA_BITS):
        plain[3 * i] = ord("1") if dna >> i & 1 else ord("0")
    return xxtea(bytes(plain), CAL_KEY, decrypt=False)


def self_test():
    """Builds a synthetic container and log, decodes them, and checks that damage and a wrong DNA are refused."""
    dna = 0x0123456789ABCDEF & DNA_MASK
    records = [(5, "MHO984"), (7, "MHO9A000000000"), (9, "02:00:00:00:00:01"), (42, "other")]
    container = encode(records, dna)

    def refused(fault, fn):
        try:
            fn()
        except (ValueError, argparse.ArgumentTypeError) as exc:
            assert fault in str(exc), (fault, str(exc))
        else:
            raise AssertionError(f"not refused: {fault}")

    got = decode(container, dna)
    want = [(5, "model", "MHO984"), (7, "serial", "MHO9A000000000"), (9, "mac", "02:00:00:00:00:01")]
    want += [(42, "unknown", "other")]
    assert [(r["id"], r["name"], r["value"]) for r in got["records"]] == want
    assert got["crc32_ok"] and got["valid_len"] > 0
    print("self-test: a synthetic container decodes to model, serial, MAC and an unknown record")

    with tempfile.TemporaryDirectory() as tmp:
        cal = Path(tmp) / "cal_tmp_hex.log"
        cal.write_bytes(encode_cal_tmp(dna))
        assert dna_from_cal_tmp(cal) == dna
        print("self-test: a synthetic cal_tmp_hex.log gives the same DNA")

        short = Path(tmp) / "short.log"
        short.write_bytes(cal.read_bytes()[: CAL_SIZE - 1])
        refused("not the 172", lambda: dna_from_cal_tmp(short))
        big = Path(tmp) / "big.log"
        big.write_bytes(cal.read_bytes() + bytes(1 << 20))
        refused("173 bytes, not the 172", lambda: dna_from_cal_tmp(big))

        plain = bytearray(xxtea(cal.read_bytes(), CAL_KEY, decrypt=True))
        plain[3] = ord("x")
        bad = Path(tmp) / "bad.log"
        bad.write_bytes(xxtea(bytes(plain), CAL_KEY, decrypt=False))
        refused("not '0' or '1'", lambda: dna_from_cal_tmp(bad))

    refused("wrong DNA or damaged file", lambda: decode(container, dna ^ 1))
    refused("whole XXTEA words", lambda: decode(container + b"\0", dna))
    refused("valid length", lambda: decode(container[:-4], dna))

    # a record's ciphertext damaged under a whole, re-sealed outer layer
    plain = bytearray(xxtea(container, key_from_dna(dna), decrypt=True))
    payload = bytearray(plain[8 : 8 + got["valid_len"]])
    payload[-1] ^= 1
    plain[0:4] = struct.pack("<I", crc32(payload))
    plain[8 : 8 + got["valid_len"]] = payload
    damaged = xxtea(bytes(plain), key_from_dna(dna), decrypt=False)
    refused("value CRC mismatch", lambda: decode(damaged, dna))
    print("self-test: a wrong DNA, a truncated file and a damaged record are refused, each naming its fault")

    ids = records[:3]
    refused(
        "padding bytes after the payload are not ASCII '0'",
        lambda: decode(encode(ids, dna, extra=b"\0", pad=b"111"), dna),
    )
    refused("4 bytes after a payload", lambda: decode(encode(ids, dna, pad=b"0000"), dna))
    refused("record 11: its text is not UTF-8", lambda: decode(encode([*ids, (11, b"\xff\xfe")], dna), dna))
    refused("duplicate record ID 5", lambda: decode(encode([*ids, records[0]], dna), dna))
    print("self-test: wrong padding, a word too many, text that is not UTF-8 and a repeated ID are refused")

    variants = dna_variants(dna)
    assert variants == [dna, dna & ~(1 << 56), dna >> 1, ((dna & ~(1 << 56)) << 1) | (dna >> 56 & 1)]
    for i, v in enumerate(variants):
        got = decode_with_variants(encode(ids, v), dna)
        assert got["records"][0]["value"] == "MHO984" and got["dna_variant"] in (0, i), (i, got["dna_variant"])
    refused("neither the stored DNA nor the three variants", lambda: decode_with_variants(container, dna ^ 0x10))
    print("self-test: each of the stock loader's DNA variants opens its file")

    refused("57 bits", lambda: dna_arg(f"0x{DNA_MASK + 1:x}"))
    print("self-test passed")


def dna_arg(text):
    """--dna: the FPGA DNA in hex (0x...) or decimal, at most its 57 bits."""
    try:
        dna = int(text, 16) if text.lower().startswith("0x") else int(text, 10)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"{text!r} is not a DNA in hex (0x...) or decimal") from exc
    if not 0 <= dna <= DNA_MASK:
        raise argparse.ArgumentTypeError(f"{text} is not in the 57 bits of the FPGA DNA (at most 0x{DNA_MASK:014x})")
    return dna


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vendor_bin", type=Path, nargs="?", help="the unit's vendor.bin (or its copy)")
    parser.add_argument("--cal-tmp", type=Path, help="its cal_tmp_hex.log (default: beside vendor.bin)")
    parser.add_argument("--dna", type=dna_arg, help="the FPGA DNA in hex or decimal instead of the log")
    parser.add_argument("--json", action="store_true", help="print the decoded fields as JSON")
    parser.add_argument("--self-test", action="store_true", help="build a synthetic container and decode it")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    if args.vendor_bin is None:
        parser.error("supply a vendor.bin, or --self-test")
    if args.dna is not None and args.cal_tmp is not None:
        parser.error("use either --dna or --cal-tmp")
    try:
        try:
            vendor = args.vendor_bin.read_bytes()
        except OSError as exc:
            raise ValueError(f"{args.vendor_bin}: the vendor file cannot be read: {exc.strerror or exc}") from exc
        if len(vendor) < 8 or len(vendor) % 4:
            raise ValueError(f"{args.vendor_bin}: {len(vendor)} bytes, not whole words of a vendor file")
        if args.dna is not None:
            result = decode(vendor, args.dna)
            result["dna_variant"] = 0
        else:
            dna = dna_from_cal_tmp(args.cal_tmp or args.vendor_bin.with_name("cal_tmp_hex.log"))
            result = decode_with_variants(vendor, dna)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"vendor-bin: {exc}\n")
    if args.json:
        print(json.dumps(result, indent=2))
        return
    variant = ["stored", "bit 56 cleared", "shifted right", "rotated left"][result["dna_variant"]]
    print(
        f"DNA {result['dna']} ({variant})  valid length {result['valid_len']}  outer CRC ok  "
        f"padding {result['padding']} x '0' ok  {result['file_size']} bytes  every record's CRC and text ok"
    )
    for record in result["records"]:
        print(f"  {record['id']:3d} {record['name']:6s} {record['value']}")


if __name__ == "__main__":
    main()
