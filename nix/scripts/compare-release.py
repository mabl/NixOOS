#!/usr/bin/env python3
"""compare-release.py RELEASE.img OURS.img RULES.json OUT

Structural comparison of our side-install image with OOS's own release image of the same tree (README.md, Checks):
the kernel command line and the image name (both must be equal), the device tree container, and the
initramfs (file list, types, modes; kernel modules by name, since the kernel versions differ). Every difference in
the initramfs must match a rule of RULES.json, which says why it is expected:

  { "rules": [ { "where": "release" | "ours" | "mode", "path": REGEX, "why": TEXT }, ... ],
    "modules": { "RELEASE_NAME": "OUR_NAME", ... } }

A rule that matches nothing fails too: the list stays exact. The report goes to OUT.
"""

import json
import os
import re
import subprocess
import sys
import zlib


def cpio_entries(blob):
    """(path, type, mode) of every entry of the concatenated gzip newc archives."""
    out = {}
    while blob:
        d = zlib.decompressobj(31)
        raw = d.decompress(blob)
        blob = d.unused_data.lstrip(b"\0")
        p = 0
        while p + 110 <= len(raw) and raw[p : p + 6] == b"070701":
            f = [int(raw[p + 6 + 8 * i : p + 14 + 8 * i], 16) for i in range(13)]
            mode, size, nlen = f[1], f[6], f[11]
            name = raw[p + 110 : p + 110 + nlen - 1].decode()
            p = (p + 110 + nlen + 3) & ~3
            if name != "TRAILER!!!":
                kind = {0o040000: "d", 0o100000: "f", 0o120000: "l", 0o020000: "c"}.get(mode & 0o170000, "?")
                out[name.lstrip("./") or "."] = (kind, oct(mode & 0o7777))
            p = (p + size + 3) & ~3
    return out


def unpack(img, work):
    subprocess.run(["oos-bootimg", "unpack", img, work], check=True, stdout=subprocess.DEVNULL)
    head = open(img, "rb").read(576)
    return {
        "name": head[48:64].split(b"\0")[0].decode(),
        "cmdline": open(os.path.join(work, "cmdline.txt")).read().strip(),
        "rsce": os.path.exists(os.path.join(work, "rk-kernel.dtb")),
        "files": cpio_entries(open(os.path.join(work, "ramdisk"), "rb").read()),
    }


def modules(files):
    return {
        os.path.basename(p)[:-3].replace("-", "_") for p in files if p.startswith("lib/modules/") and p.endswith(".ko")
    }


def main():
    rel_img, our_img, rules_file, out = sys.argv[1:5]
    rules = json.load(open(rules_file))
    rel = unpack(rel_img, "release")
    ours = unpack(our_img, "ours")
    problems, report = [], []

    if rel["name"] != ours["name"]:
        problems.append(f"image name differs: release {rel['name']!r}, ours {ours['name']!r}")
    report.append(f"image name: {ours['name']!r}, as the release's")
    if rel["cmdline"] != ours["cmdline"]:
        problems.append(f"command line differs:\n  release {rel['cmdline']!r}\n  ours    {ours['cmdline']!r}")
    if rel["rsce"] != ours["rsce"]:
        problems.append("device tree container differs (RSCE in one image only)")

    # kernel modules by name (release name -> our name where they were renamed)
    rename = rules.get("modules", {})
    rel_mods = {rename.get(m, m) for m in modules(rel["files"])}
    missing = sorted(rel_mods - modules(ours["files"]))
    if missing:
        problems.append("kernel modules of the release missing: " + " ".join(missing))
    report.append(f"kernel modules: all {len(rel_mods)} of the release present ({len(rename)} renamed)")

    # every path outside lib/modules and the Nix store closure
    def plain(files):
        return {p: v for p, v in files.items() if not p.startswith(("lib/modules", "nix"))}

    rf, of = plain(rel["files"]), plain(ours["files"])
    diffs = [("release", p, rf[p]) for p in sorted(rf.keys() - of.keys())]
    diffs += [("ours", p, of[p]) for p in sorted(of.keys() - rf.keys())]
    diffs += [("mode", p, (rf[p], of[p])) for p in sorted(rf.keys() & of.keys()) if rf[p] != of[p]]
    used = set()
    for where, path, what in diffs:
        rule = next(
            (i for i, r in enumerate(rules["rules"]) if r["where"] == where and re.fullmatch(r["path"], path)), None
        )
        if rule is None:
            problems.append(f"unexpected difference ({where}): {path} {what}")
        else:
            used.add(rule)
    for i, r in enumerate(rules["rules"]):
        if i not in used:
            problems.append(f"rule matches nothing (remove it): {r['where']} {r['path']}")
        else:
            report.append(f"expected ({r['where']}): {r['path']}: {r['why']}")
    report.append(
        f"initramfs: {len(rf)} paths in the release, {len(of)} in ours, {len(diffs)} differences, all expected"
        if not problems
        else ""
    )

    with open(out, "w") as f:
        f.write("\n".join(line for line in report if line) + "\n")
    if problems:
        sys.exit("compare-release:\n" + "\n".join(problems))
    print(open(out).read(), end="")


if __name__ == "__main__":
    main()
