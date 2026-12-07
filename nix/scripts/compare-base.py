#!/usr/bin/env python3
"""compare-base.py --base SRC UI FPGAD --new SRC UI FPGAD --board FAMILY --allowlist ALLOW.json --patches DIR --out OUT
                   [--work DIR]

What the OOS patches do to OOS's behaviour, against the unpatched tree: the comparisons of OOS's
tools/compare-base.sh, without its orchestration (the two trees and their programs are built by Nix, natively for the
build host). For each side (SRC: the OOS tree, UI: its oos-ui, FPGAD: its oos-fpgad, all of the board family FAMILY):

  pictures, stored files and remote answers   every script of the tree's ui/tests/ at the three text sizes, run as
                                               ui/tools/layout-check.sh runs it (`oos-ui --script` in a work folder
                                               of its own, an empty storage folder by its short name, the fixed clock
                                               OOS_FIXED_TIME): its screenshots, what it stored, the answers to the
                                               remote commands it asked (tests/scpi.txt)
  register sequences                          tools/plan-matrix.sh (the family's matrix) with the tree's oos-fpgad,
                                               and `oos-ui --fpga-dry`
  live run of the acquisition loop            `board::<family>::hw::liverun`, where the family has one

and compares them item by item, as layout-check.sh does: a picture by its pixels (the box of the change), another
file by its first differing line. Every difference must be in ALLOW.json, which names the patch that explains it:

  { "<item>": { "patch": "NNNN", "why": TEXT }, ... }

The patch must be in DIR (patches/oos), and its Behaviour: line is printed with the difference. A difference not in
the list fails, and so does an entry that matches no difference: the list stays exact. The report (summary.md, the
sums of both sides, registers.diff and the first differing items in both versions) goes to OUT.
"""

import argparse
import difflib
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

TEXT_SIZES = ("normal", "large", "larger")
FIXED_TIME = "1762862400"
KEEP = 12


def stop(msg):
    sys.exit(f"compare-base: {msg}")


def sha1(path):
    with open(path, "rb") as f:
        return hashlib.sha1(f.read()).hexdigest()


def files_under(root):
    out = []
    for d, _, names in os.walk(root):
        out += [os.path.relpath(os.path.join(d, n), root) for n in names]
    return sorted(out)


def render(side, script, ts, work):
    """Runs one script of a tree at one text size; returns {item: path} of the pictures, answers and stored files."""
    shots = os.path.join(work, "shots")
    store = os.path.join(work, "store")
    os.makedirs(shots)
    os.makedirs(store)
    with open(script) as f:
        body = f.read().replace("$S", shots)
    with open(os.path.join(work, "script.txt"), "w") as f:
        f.write(f"textsize {ts}\n{body}")
    with open(os.path.join(work, "err.txt"), "w") as err:
        r = subprocess.run(
            [side["ui"], "--script", "script.txt", "--store-dir", "store"],
            cwd=work,
            env={**os.environ, "OOS_FIXED_TIME": FIXED_TIME},
            stdout=subprocess.DEVNULL,
            stderr=err,
        )
    name = os.path.basename(script)[: -len(".txt")]
    if r.returncode != 0:
        with open(os.path.join(work, "err.txt")) as f:
            tail = f.read().splitlines()[-3:]
        stop(f"{side['name']}: {ts} {name}: oos-ui failed ({r.returncode}): {' / '.join(tail)}")
    items = {f"./{ts}/{p}": os.path.join(shots, p) for p in files_under(shots)}
    items.update({f"./{ts}/stored-{name}/{p}": os.path.join(store, p) for p in files_under(store)})
    return items


def ppm(path):
    with open(path, "rb") as f:
        head = f.read().split(b"\n", 3)
    w, h = map(int, head[1].split())
    return w, h, head[3]


def difference(key, a, b):
    """The difference of one item, in layout-check.sh's words: the box of a picture, the first line of a file."""
    if a is None or b is None:
        return "only new" if a is None else "missing"
    if not key.endswith(".ppm"):
        with open(a, "rb") as fa, open(b, "rb") as fb:
            la, lb = fa.read().split(b"\n"), fb.read().split(b"\n")
        i = next((i for i, (x, y) in enumerate(zip(la, lb, strict=False)) if x != y), min(len(la), len(lb)))

        def show(lines):
            return lines[i][:60].decode("utf-8", "replace") if i < len(lines) else "(end)"

        return f"line {i + 1}: {show(la)} -> {show(lb)}"
    wa, ha, pa = ppm(a)
    wb, hb, pb = ppm(b)
    if (wa, ha) != (wb, hb):
        return f"size {wa}x{ha} -> {wb}x{hb}"
    xs, ys = [], []
    for i in range(0, min(len(pa), len(pb)), 3):
        if pa[i : i + 3] != pb[i : i + 3]:
            p = i // 3
            xs.append(p % wa)
            ys.append(p // wa)
    if not xs:
        return "pixel data of another length"
    return f"{len(xs)} px  x {min(xs)}..{max(xs)}  y {min(ys)}..{max(ys)}"


def pictures(sides, work, out, report):
    """Renders both trees script by script and compares; keeps the sums and the first differing items."""
    scripts = {s["name"]: s["tests"] for s in sides}
    names = sorted({n[:-4] for t in scripts.values() for n in os.listdir(t) if n.endswith(".txt")})
    sums = {s["name"]: [] for s in sides}
    count = {"pictures": 0, "files": 0}
    kept = 0
    for ts in TEXT_SIZES:
        for name in names:
            got = {}
            for s in sides:
                script = os.path.join(s["tests"], name + ".txt")
                got[s["name"]] = (
                    render(s, script, ts, os.path.join(work, s["name"], f"{ts}-{name}"))
                    if os.path.exists(script)
                    else {}
                )
            base, new = got["base"], got["new"]
            for key in sorted(set(base) | set(new)):
                for side, items in got.items():
                    if key in items:
                        sums[side].append(f"{sha1(items[key])}  {key}")
                count["pictures" if key.endswith(".ppm") else "files"] += 1
                a, b = base.get(key), new.get(key)
                if a and b and sha1(a) == sha1(b):
                    continue
                report[key] = difference(key, a, b)
                if kept < KEEP:
                    kept += 1
                    for side, p in (("base", a), ("new", b)):
                        if p:
                            dst = os.path.join(out, "differing", side, key)
                            os.makedirs(os.path.dirname(dst), exist_ok=True)
                            shutil.copy(p, dst)
            for s in sides:
                shutil.rmtree(os.path.join(work, s["name"], f"{ts}-{name}"), ignore_errors=True)
    for side, lines in sums.items():
        with open(os.path.join(out, f"{side}.sums"), "w") as f:
            f.write("".join(line + "\n" for line in sorted(lines, key=lambda line: line.split("  ", 1)[1])))
    if count["pictures"] == 0:
        stop("no script made a picture")
    if not any("scpi-answers" in line for line in sums["new"]):
        stop("no answers to remote commands were written (tests/scpi.txt)")
    return count


def registers(sides, board, work, out, report):
    """The register sequences of both sides: the family's plan matrix with its oos-fpgad, and oos-ui --fpga-dry."""
    text = {}
    for s in sides:
        # the program by the same name on both sides: what a tool prints of its own path is the same
        bindir = os.path.join(work, f"bin-{s['name']}")
        os.makedirs(bindir, exist_ok=True)
        for prog in ("fpgad", "ui"):
            shutil.copy(s[prog], os.path.join(bindir, f"oos-{prog}"))
        matrix = subprocess.run(
            ["sh", os.path.join(s["src"], "tools", "plan-matrix.sh"), "./oos-fpgad"],
            cwd=bindir,
            env={**os.environ, "OOS_BOARD": board},
            capture_output=True,
            text=True,
        )
        if matrix.returncode != 0 or not matrix.stdout.strip():
            stop(f"{s['name']}: tools/plan-matrix.sh failed ({matrix.returncode}): {matrix.stderr.strip()}")
        dry = subprocess.run(["./oos-ui", "--fpga-dry"], cwd=bindir, capture_output=True, text=True)
        if dry.returncode != 0 or not dry.stdout.strip():
            stop(f"{s['name']}: oos-ui --fpga-dry failed ({dry.returncode}): {dry.stderr.strip()}")
        text[s["name"]] = {"plan-matrix": matrix.stdout, "fpga-dry": dry.stdout}
    lines = 0
    diffs = []
    for item in ("plan-matrix", "fpga-dry"):
        a, b = text["base"][item].splitlines(True), text["new"][item].splitlines(True)
        lines += len(b)
        for side in ("base", "new"):
            with open(os.path.join(out, f"registers-{item}-{side}.txt"), "w") as f:
                f.write(text[side][item])
        if a != b:
            d = list(difflib.unified_diff(a, b, f"base/{item}", f"new/{item}"))
            diffs += d
            changed = sum(1 for line in d[2:] if line[:1] in "+-")
            report[f"registers/{item}"] = f"{changed} lines differ, see registers.diff"
    with open(os.path.join(out, "registers.diff"), "w") as f:
        f.writelines(diffs)
    return lines


def judge(report, allow, patches):
    """Every difference explained by a patch of the series, every explanation used."""
    behaviour = {}
    for p in sorted(os.listdir(patches)):
        m = re.match(r"(\d{4})-.*\.patch$", p)
        if m:
            # the Behaviour: paragraph of the commit message
            b = []
            with open(os.path.join(patches, p)) as f:
                for line in f:
                    if line.startswith("Behaviour:") or (b and line.strip() and line.strip() != "---"):
                        b.append(line.strip())
                    elif b:
                        break
            behaviour[m.group(1)] = f"{p}: {' '.join(b) or '(no Behaviour: line)'}"
    lines, bad = [], []
    for key, entry in allow.items():
        if entry.get("patch") not in behaviour:
            bad.append(f"{key}: the allowlist names patch {entry.get('patch')!r}, not in {patches}")
        if not entry.get("why"):
            bad.append(f"{key}: the allowlist entry says not why")
    for key, what in sorted(report.items()):
        if key in allow:
            e = allow[key]
            lines.append(f"- `{key}` {what}: expected, patch {e['patch']}: {e['why']}")
            if e.get("patch") in behaviour:
                lines.append(f"  ({behaviour[e['patch']]})")
        else:
            lines.append(f"- `{key}` {what}: NOT EXPLAINED by any patch")
            bad.append(f"{key}: differs ({what}), and no patch explains it")
    for key in sorted(set(allow) - set(report)):
        bad.append(f"{key}: in the allowlist (patch {allow[key].get('patch')}), but it does not differ")
    return lines, bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", nargs=3, required=True, metavar=("SRC", "UI", "FPGAD"))
    ap.add_argument("--new", nargs=3, required=True, metavar=("SRC", "UI", "FPGAD"))
    ap.add_argument("--board", required=True)
    ap.add_argument("--allowlist", required=True)
    ap.add_argument("--patches", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--work", default="work", help="a folder for the runs (default: work)")
    a = ap.parse_args()
    sides = [
        {"name": n, "src": v[0], "ui": v[1], "fpgad": v[2], "tests": os.path.join(v[0], "ui", "tests")}
        for n, v in (("base", a.base), ("new", a.new))
    ]
    with open(a.allowlist) as f:
        allow = json.load(f)
    os.makedirs(a.out)
    work = os.path.abspath(a.work)

    for s in sides:
        if not os.path.isfile(os.path.join(s["src"], "rootfs", "board", a.board, "etc", "oos-board")):
            stop(f"{s['name']}: the tree has no board family {a.board}")
    report = {}
    count = pictures(sides, work, a.out, report)
    reg_lines = registers(sides, a.board, work, a.out, report)
    # the live run: compare-base.sh compares it where the tree has one; no family but dho has it yet. Once the family
    # gets one, this check must compare it (a cargo test of oos-ui): until then it fails instead of leaving it out.
    live = [s["name"] for s in sides if os.path.exists(os.path.join(s["src"], f"ui/src/board/{a.board}/hw/liverun.rs"))]
    if live:
        stop(f"the {a.board} family has a live run now ({', '.join(live)}): compare it here")

    lines, bad = judge(report, allow, a.patches)
    summary = [
        f"### OOS with the patches against the unpatched tree, board family {a.board}",
        "",
        f"- Pictures, stored files, remote answers: {count['pictures']} pictures and {count['files']} other files "
        f"({len(TEXT_SIZES)} text sizes)",
        f"- Register sequences: plan matrix and oos-ui --fpga-dry, {reg_lines} lines",
        f"- Live run of the acquisition loop: not run, the {a.board} family has none (board::dho::hw::liverun only)",
        f"- {count['pictures'] + count['files'] + 2} items compared, {len(report)} differ, "
        f"{len(report) - sum(1 for k in report if k not in allow)} of them explained by a patch",
    ]
    if lines:
        summary += ["", *lines]
    if bad:
        summary += ["", "Failures:", *(f"- {b}" for b in bad)]
    text = "\n".join(summary) + "\n"
    with open(os.path.join(a.out, "summary.md"), "w") as f:
        f.write(text)
    print(text, end="")
    if report.get("registers/plan-matrix") or report.get("registers/fpga-dry"):
        with open(os.path.join(a.out, "registers.diff")) as f:
            print(f.read()[:4000])
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
