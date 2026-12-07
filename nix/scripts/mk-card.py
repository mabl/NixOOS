#!/usr/bin/env python3
"""mk-card.py LAYOUT OUT [--put PARTITION=FILE]... [--counter PARTITION] [--check-magics-to PARTITION]

Write a card image OUT from LAYOUT (layout.json: sector size, total sectors, partitions with name, start, size,
type): a GPT with fixed, reproducible GUIDs (sgdisk), then each FILE into its partition (refused when it does not
fit), the start counter ("OOSB" + 32-bit 0) into the counter partition, and finally a scan for the eFuse key-record
magics up to the end of the named partition.
"""

import argparse
import json
import os
import subprocess
import sys

DISK_GUID = "6f6f732d-6d68-6f39-3030-636172640000"
SECTOR = 512


def part_guid(i):
    return f"6f6f732d-6d68-6f39-3030-0000000000{i:02d}"


def run(*cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"mk-card: {' '.join(cmd[:2])} failed:\n{r.stdout}{r.stderr}")
    return r.stdout


def put(image, path, start, size, name):
    length = os.path.getsize(path)
    if length > size * SECTOR:
        sys.exit(f"mk-card: {path} ({length} bytes) does not fit partition {name} ({size * SECTOR} bytes)")
    with open(path, "rb") as src, open(image, "r+b") as dst:
        dst.seek(start * SECTOR)
        while chunk := src.read(1 << 20):
            dst.write(chunk)
    print(f"mk-card: {name}: {os.path.basename(path)}, {length} bytes at sector {start}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("layout")
    ap.add_argument("out")
    ap.add_argument("--put", action="append", default=[], metavar="PARTITION=FILE")
    ap.add_argument("--counter", help="partition holding the start counter")
    ap.add_argument("--check-magics-to", help="scan the image up to the end of this partition")
    a = ap.parse_args()

    layout = json.load(open(a.layout))
    parts = {p["name"]: p for p in layout["partitions"]}

    with open(a.out, "wb") as f:
        f.truncate(layout["totalSectors"] * SECTOR)
    run("sgdisk", "--zap-all", a.out)
    args = ["sgdisk", "-a", "1", "-U", DISK_GUID]
    for i, p in enumerate(layout["partitions"], 1):
        args += [
            "-n",
            f"{i}:{p['start']}:{p['start'] + p['size'] - 1}",
            "-c",
            f"{i}:{p['name']}",
            "-t",
            f"{i}:{p['type']}",
            "-u",
            f"{i}:{part_guid(i)}",
        ]
    run(*args, a.out)
    print(run("sgdisk", "-v", a.out).strip().splitlines()[-1])

    for spec in a.put:
        name, _, path = spec.partition("=")
        if name not in parts:
            sys.exit(f"mk-card: no partition {name}")
        put(a.out, path, parts[name]["start"], parts[name]["size"], name)

    if a.counter:
        with open(a.out, "r+b") as f:
            f.seek(parts[a.counter]["start"] * SECTOR)
            f.write(b"OOSB" + bytes(4))

    if a.check_magics_to:
        p = parts[a.check_magics_to]
        end = p["start"] + p["size"]
        checker = os.path.join(os.path.dirname(os.path.abspath(__file__)), "check-efuse-magics.py")
        r = subprocess.run([sys.executable, checker, a.out, str(end)])
        if r.returncode != 0:
            sys.exit(r.returncode)


if __name__ == "__main__":
    main()
