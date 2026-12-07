#!/usr/bin/env python3
"""inventory.py OUT DATA.json...: inventory.json, inventory.md and each image's licence list
(licenses/<configuration>.md, its /etc/licenses/THIRD-PARTY-LICENSES.md) of the configurations whose data
nix/modules/inventory.nix wrote. What only the built files can tell is settled here: which build inputs and toolchain
libraries of a static program are linked into which of its executables (the archives and start files each
executable's link map names), which packages the GPU archive holds, the crates of the Rust programs' vendor
directories, the device trees' SPDX lines, the firmware files, and which licence texts in the image's /etc/licenses
are each package's own. The data names the tree without the licence list, which is made from it.

inventory.py check INVENTORY CONFIGURATION TREE: fails when a package or firmware file of the configuration has no
licence text of its own, when a file of its texts (each file its licence package installed) is not in TREE's
/etc/licenses, or when TREE does not hold the licence list made for it (checks.licenses)."""

import gzip
import hashlib
import json
import os
import re
import sys
import tomllib

STORE = "/nix/store/"

NIX32 = "0123456789abcdfghijklmnpqrsvwxyz"
SIZES = {"sha256": 32, "sha512": 64, "sha1": 20}


def sri(h, algo):
    """A Nix hash (SRI, base-32 or hex) as SRI."""
    import base64

    if not h:
        return None
    if re.match(r"^(sha1|sha256|sha512)-", h):
        return h
    algo = algo or "sha256"
    n = SIZES.get(algo)
    if n is None:
        return h
    if len(h) == 2 * n and re.fullmatch(r"[0-9a-f]+", h):
        raw = bytes.fromhex(h)
    elif len(h) == 4 * ((n + 2) // 3):
        return f"{algo}-{h}"
    elif not set(h) <= set(NIX32):
        return h
    else:
        raw = bytearray(n)
        for i, c in enumerate(reversed(h)):
            d = NIX32.index(c)
            b = i * 5
            j, k = divmod(b, 8)
            raw[j] |= (d << k) & 0xFF
            if k > 3 and j + 1 < n:
                raw[j + 1] |= d >> (8 - k)
        raw = bytes(raw)
    return f"{algo}-{base64.b64encode(raw).decode()}"


def cpio_names(path):
    """The names in a gzip-compressed newc archive (concatenated archives too)."""
    data = gzip.open(path).read()
    names, i = [], 0
    while True:
        i = data.find(b"070701", i)
        if i < 0:
            return names
        h = data[i : i + 110]
        size, namesize = int(h[54:62], 16), int(h[94:102], 16)
        name = data[i + 110 : i + 110 + namesize - 1].decode()
        i += (110 + namesize + 3) & ~3
        i += (size + 3) & ~3
        if name != "TRAILER!!!":
            names.append(name)


def is_elf(path):
    try:
        with open(path, "rb") as f:
            return f.read(4) == b"\x7fELF"
    except OSError:
        return False


def has_static_library(outputs):
    for o in outputs:
        for _, _, fs in os.walk(o):
            if any(f.startswith("lib") and f.endswith(".a") for f in fs):
                return True
    return False


def spdx_of(path):
    with open(path, errors="replace") as f:
        for line in f.read(2048).splitlines():
            m = re.search(r"SPDX-License-Identifier:\s*(.+?)\s*(\*/)?$", line)
            if m:
                return m.group(1)
    return None


def crates(c):
    """The crates of a vendor directory, linked into c['into']."""
    v = c["vendor"]
    sums = {}
    lock = os.path.join(v, "Cargo.lock")
    if os.path.exists(lock):
        for p in tomllib.load(open(lock, "rb")).get("package", []):
            sums[(p["name"], p["version"])] = p.get("checksum")
    out = []
    for d in sorted(os.listdir(v)):
        t = os.path.join(v, d, "Cargo.toml")
        if not os.path.isfile(t):
            continue
        pk = tomllib.load(open(t, "rb"))["package"]
        name, ver = pk["name"], pk["version"]
        lic = pk.get("license") or pk.get("license-file")
        out.append(
            {
                "key": f"crate:{name}-{ver}",
                "name": name,
                "version": ver,
                "platform": None,
                "license": [{"spdx": lic, "fullName": None}],
                "homepage": pk.get("homepage") or pk.get("repository"),
                "description": "Rust crate (vendored from crates.io)",
                "source": {
                    "kind": "download",
                    "urls": [f"https://crates.io/api/v1/crates/{name}/{ver}/download"],
                    "hash": ("sha256-" + __import__("base64").b64encode(bytes.fromhex(sums[(name, ver)])).decode())
                    if sums.get((name, ver))
                    else None,
                    "hashAlgo": None,
                },
                "patches": [],
                # the crate as unpacked in the vendor directory
                "sources": [{"role": "source", "path": os.path.join(v, d)}],
                "oos": False,
                "origin": {"kind": "linked", "into": c["into"], "files": c["files"], "via": "crate"},
            }
        )
    return out


def owner_of(path, files):
    """The packages of the initramfs entry a path of the tree comes from (the longest target above it)."""
    best = None
    for f in files:
        t = f["target"].rstrip("/") or "/"
        if path == t or path.startswith(t + "/") or t == "/":
            if best is None or len(t) > len(best["target"].rstrip("/") or "/"):
                best = f
    return best


def ttf_version(path):
    """The version string of a TrueType font (name ID 5)."""
    b = open(path, "rb").read()
    for t in range(int.from_bytes(b[4:6], "big")):
        r = b[12 + 16 * t : 28 + 16 * t]
        if r[:4] != b"name":
            continue
        o = int.from_bytes(r[8:12], "big")
        count, strings = int.from_bytes(b[o + 2 : o + 4], "big"), o + int.from_bytes(b[o + 4 : o + 6], "big")
        for i in range(count):
            platform, _, _, nid, ln, off = (
                int.from_bytes(b[o + 6 + 12 * i + 2 * k : o + 8 + 12 * i + 2 * k], "big") for k in range(6)
            )
            if nid == 5:
                raw = b[strings + off : strings + off + ln]
                return raw.decode("utf-16-be" if platform in (0, 3) else "latin-1")
    return None


def crate_dirs(tree, crate):
    """A crate of the OOS tree and its path dependencies (not the dev-dependencies)."""
    seen, todo = [], [os.path.join(tree, crate)]
    while todo:
        d = os.path.normpath(todo.pop())
        if d in seen:
            continue
        seen.append(d)
        for dep in tomllib.load(open(os.path.join(d, "Cargo.toml"), "rb")).get("dependencies", {}).values():
            if isinstance(dep, dict) and "path" in dep:
                todo.append(os.path.join(d, dep["path"]))
    return seen


def embedded(c, origins, tree):
    """The include_bytes! files of a Rust program that are in its installed binary byte for byte, as entries of the
    origins they come from; the ones of no known origin as notes."""
    binaries = [open(os.path.join(tree, f.lstrip("/")), "rb").read() for f in c["files"]]
    found = set()
    for d in crate_dirs(c["tree"], c["crate"]):
        for root, _, fs in os.walk(os.path.join(d, "src")):
            for f in fs:
                if not f.endswith(".rs"):
                    continue
                for inc in re.findall(r'include_bytes!\(\s*"([^"]+)"\s*\)', open(os.path.join(root, f)).read()):
                    a = os.path.normpath(os.path.join(root, inc))
                    if os.path.isfile(a):
                        data = open(a, "rb").read()
                        if data and any(data in b for b in binaries):
                            found.add(os.path.relpath(a, c["tree"]))
    entries, unknown = [], []
    for a in sorted(found):
        o = next((o for o in origins if a.startswith(o["assets"])), None)
        if o is None:
            unknown.append(f"{a} (in {c['into']})")
            continue
        src = os.path.join(c["tree"], o["from"])
        fonts = sorted(f for f in os.listdir(src) if f.lower().endswith((".ttf", ".otf")))
        e = next((e for e in entries if e["name"] == o["name"]), None)
        if e is None:
            e = {
                "key": f"embedded:{o['name']}",
                "name": o["name"],
                "version": ttf_version(os.path.join(src, fonts[0])) if fonts else None,
                "platform": None,
                "license": o["license"],
                "homepage": o["homepage"],
                "description": f"embedded in {c['into']}, made from {o['from']}/ of the OOS tree",
                "source": {
                    **{k: v for k, v in (c["source"] or {}).items() if k != "patches"},
                    "path": o["from"],
                    "licenseFile": o["licenseFile"],
                },
                "patches": [],
                "sources": [dict(x, subpath=o["from"]) for x in c["sources"]],
                "oos": False,
                "origin": {"kind": "embedded", "into": c["into"], "files": c["files"], "assets": []},
            }
            entries.append(e)
        e["origin"]["assets"].append(a)
    return entries, unknown


MAPS = {}


def map_inputs(path):
    """The files of other packages a GNU ld map says the linker took into its executable: the archives of the
    members it included, and the object files it loaded (start files); as real paths."""
    if path not in MAPS:
        found, section = set(), True
        for line in open(path, errors="replace"):
            if section and line.startswith(
                (
                    "Discarded input sections",
                    "Allocating common symbols",
                    "Memory Configuration",
                    "Linker script and memory map",
                    "As-needed library included",
                )
            ):
                section = False
            if section and line.startswith("/"):
                found.add(line.split("(")[0].strip())
            elif line.startswith("LOAD /") and line.rstrip().endswith(".o"):
                found.add(line[5:].strip())
        MAPS[path] = {os.path.realpath(os.path.normpath(f)) for f in found if f.startswith(STORE)}
    return MAPS[path]


def files_below(top, name):
    """The files of /etc/licenses entry NAME below TOP, as paths below TOP (a file: itself)."""
    p = os.path.join(top, name)
    if not os.path.isdir(p):
        return [name]
    return sorted(os.path.relpath(os.path.join(r, f), top) for r, _, fs in os.walk(p) for f in fs)


def stem(text):
    """The name in /etc/licenses of a licence text as the inventory names it ('gcc/ (same source)' -> 'gcc')."""
    return text.split(" ")[0].rstrip("/")


def main():
    if sys.argv[1] == "check":
        sys.exit(check(*sys.argv[2:]))
    out, paths = sys.argv[1], sys.argv[2:]
    configs, merged, excluded, unattributed, firmware = [], {}, [], [], {}
    contexts, unknown_assets, lists = {}, [], {}

    for p in paths:
        d = json.load(open(p))
        cfg = d["configuration"]
        configs.append(cfg)
        tree = d["tree"]
        lists[cfg] = d["listTarget"]
        # the licence directories each package's texts are in, with the files it installs there
        package_texts = {}
        for lp in d["licensePackages"]:
            top = os.path.join(lp["path"], "share/licenses")
            for k in lp["keys"]:
                package_texts.setdefault(k, {}).update({n: files_below(top, n) for n in os.listdir(top)})
        ld = os.path.join(tree, "etc/licenses")
        contexts[cfg] = {
            "dir": ld,
            "names": set(os.listdir(ld)) if os.path.isdir(ld) else set(),
            "packageTexts": package_texts,
            "shared": {t: set(names) for t, names in d["sharedNotices"].items()},
        }
        archived = set()
        for a in d["archives"]:
            for n in cpio_names(a):
                parts = n.split("/")
                if len(parts) >= 3 and parts[0] == "nix" and parts[1] == "store":
                    archived.add(parts[2])

        gpu_in, gpu_out = set(), []
        entries = list(d["entries"])
        for c in d["crates"]:
            entries += crates(c)
        for c in d["embedded"]:
            es, unknown = embedded(c, d["embeddedOrigins"], tree)
            entries += es
            unknown_assets += unknown
        for e in entries:
            o = e["origin"]
            if o["kind"] == "linked":
                programs = [f for f in o["files"] if is_elf(os.path.join(tree, f.lstrip("/")))]
                if not programs:
                    continue  # data, not a program: nothing is linked into it
                maps = d["linkMaps"].get(o["into"])
                if o["via"] in ("build input", "toolchain") and maps is not None:
                    # the executables whose link maps name a file of its outputs
                    outs = [os.path.realpath(x) + "/" for x in e.get("libraryOutputs") or []]
                    for f in programs:
                        if f not in maps:
                            sys.exit(f"inventory: no link map of {f} ({o['into']})")
                    into = [f for f in programs if any(i.startswith(tuple(outs)) for i in map_inputs(maps[f]))]
                    if not into:
                        excluded.append(
                            f"{e['name']} {e['version']}: {o['via']} of {o['into']}, "
                            "in none of its executables' link maps"
                        )
                        continue
                    o = e["origin"] = dict(o, files=into)
                elif o["via"] == "build input":
                    sys.exit(f"inventory: {o['into']} has build inputs but no link maps")
                elif (
                    o["via"] == "toolchain" and e.get("libraryOutputs") and not has_static_library(e["libraryOutputs"])
                ):
                    excluded.append(
                        f"{e['name']} {e['version']}: toolchain of {o['into']} without a static library (not linked)"
                    )
                    continue
            if o["kind"] == "GPU archive":
                if not any(os.path.basename(x) in archived for x in e["outputs"]):
                    gpu_out.append(e)
                    continue
                gpu_in.add((e["name"], e["version"]))
            if e.get("spdxFrom"):
                e["license"] = [{"spdx": spdx_of(e["spdxFrom"]), "fullName": None}]
            m = merged.setdefault(
                e["key"],
                {
                    k: e.get(k)
                    for k in (
                        "name",
                        "version",
                        "platform",
                        "license",
                        "licenseNote",
                        "homepage",
                        "description",
                        "source",
                        "patches",
                        "sources",
                        "oos",
                        "localFiles",
                        "textsOf",
                    )
                },
            )
            src = m.get("source")
            if src and src.get("hash") and not src.get("sri"):
                src["sri"] = sri(src["hash"], src.get("hashAlgo"))
            oo = dict(o, configuration=cfg)
            if oo not in m.setdefault("origins", []):
                m["origins"].append(oo)

        for e in gpu_out:
            again = " (another derivation of it is)" if (e["name"], e["version"]) in gpu_in else ""
            excluded.append(f"{e['name']} {e['version']}: build input of the GPU helper, not in its archive{again}")
        for f in d["files"]:
            if not f["packages"]:
                unattributed.append({"configuration": cfg, "target": f["target"], "from": f["from"]})
        fw = os.path.join(tree, "lib/firmware")
        for root, _, fs in os.walk(fw):
            for n in sorted(fs):
                if n.upper().startswith("LICEN"):
                    continue
                full = os.path.join(root, n)
                rel = "/" + os.path.relpath(full, tree)
                beside = sorted(x for x in os.listdir(root) if x.upper().startswith("LICEN"))
                own = owner_of(rel, d["files"])
                k = (rel, hashlib.sha256(open(full, "rb").read()).hexdigest())
                firmware.setdefault(
                    k,
                    {
                        "path": rel,
                        "sha256": k[1],
                        "size": os.path.getsize(full),
                        "from": (own or {}).get("packages", []),
                        "licenceBeside": beside,
                        "configurations": [],
                    },
                )["configurations"].append(cfg)

    def source_id(e):
        s = e.get("source") or {}
        return s.get("sri") or s.get("narHash") or (tuple(s["urls"]) if s.get("urls") else None)

    # texts of a package also cover the packages built from the same source (the same release, another platform)
    for ctx in contexts.values():
        ctx["bySource"] = {}
        for key, m in merged.items():
            if key in ctx["packageTexts"] and source_id(m):
                ctx["bySource"].setdefault(source_id(m), {}).update(ctx["packageTexts"][key])

    def texts(key, e, ctx):
        """A package's own licence texts (names in /etc/licenses, with how they are its own), the files they are
        (paths below /etc/licenses: what its licence packages installed, or what the tree has), and the generic
        texts of the licences it is under."""
        names, package_texts = ctx["names"], ctx["packageTexts"]
        lower = {n.lower(): n for n in names}
        own, files = [], []

        def add(dirs, how=""):
            for t in sorted(dirs):
                own.append(f"{t}/{how}")
                files.extend(dirs[t])

        def add_tree(n, how=""):
            own.append(n + how)
            files.extend(files_below(ctx["dir"], n))

        add(package_texts.get(key, {}))
        if not own and source_id(e) in ctx["bySource"]:
            add(ctx["bySource"][source_id(e)], " (same source)")
        # the texts of the package it is built with and passed on as part of
        for k in e.get("textsOf") or []:
            whose = merged[k]["name"] if k in merged else "?"
            add(package_texts.get(k, {}), f" (as part of {whose})")
        for n in {e["name"], e["name"].removesuffix("-oos")}:
            for cand in (n.lower(), n.lower() + ".txt"):
                if cand in lower and not any(x.startswith(lower[cand]) for x in own):
                    add_tree(lower[cand])
        for t, covered in sorted(ctx["shared"].items()):
            if t in names and e["name"] in covered:
                add_tree(t, " (OOS's shared notice)")
        if e.get("oos") and "GPL-2.0.txt" in names:
            add_tree("GPL-2.0.txt", " (OOS's licence)")
        generic = []
        for lc in e.get("license") or []:
            s = lc.get("spdx") or ""
            for part in re.split(r"\s+(?:OR|AND|WITH)\s+|[()]", s):
                base = re.sub(r"-(only|or-later)$|\+$", "", part.strip())
                if base and base + ".txt" in names and base + ".txt" not in generic:
                    generic.append(base + ".txt")
        return own, list(dict.fromkeys(files)), generic

    entries = []
    for key, m in merged.items():
        m["key"] = key
        by_cfg = {}
        for cfg in sorted({o["configuration"] for o in m["origins"]}, key=configs.index):
            own, files, generic = texts(key, m, contexts[cfg])
            by_cfg[cfg] = {"own": own, "files": files, "generic": generic}
        m["licenceTextByConfiguration"] = by_cfg
        m["licenceText"] = {
            k: list(dict.fromkeys(x for t in by_cfg.values() for x in t[k])) for k in ("own", "generic")
        }
        m["withoutLicenceText"] = [c for c, t in by_cfg.items() if not t["own"]]
        # the first licence nixpkgs (or the package) names is the program's; the others are its parts'
        ls = m.get("license") or []
        m["licensePrimary"] = ls[0] if ls else None
        m["licenseComponents"] = ls[1:]
        entries.append(m)
    entries.sort(key=lambda m: (m["name"].lower(), m["version"] or "", m["platform"] or ""))

    # a firmware file's licence: the file beside it, or the texts of the package it comes from (OOS's licence is
    # not the firmware's)
    for f in firmware.values():
        t = [f"beside it: {x}" for x in f["licenceBeside"]]
        for e in entries:
            if e["name"] in f["from"] and not e.get("oos") and any(o["kind"] == "image file" for o in e["origins"]):
                t += [f"/etc/licenses: {x}" for x in e["licenceText"]["own"]]
        f["licenceText"] = t

    # every text in /etc/licenses with the packages it covers: as their own text, or as the generic text of a
    # licence they are under
    covers = {}
    for n in sorted(set().union(*(c["names"] for c in contexts.values()))):
        covers[n] = {
            "own": sorted({e["name"] for e in entries if any(stem(x) == n for x in e["licenceText"]["own"])}),
            "generic": sorted({e["name"] for e in entries if n in e["licenceText"]["generic"]}),
        }

    result = {
        "configurations": configs,
        "entries": entries,
        "firmware": sorted(firmware.values(), key=lambda f: f["path"]),
        "filesWithoutPackage": unattributed,
        "excluded": sorted(set(excluded)),
        "licenceTexts": covers,
        "licenceLists": lists,
        "embeddedOfUnknownOrigin": sorted(set(unknown_assets)),
    }
    json.dump(result, open(os.path.join(out, "inventory.json"), "w"), indent=1, sort_keys=True)
    open(os.path.join(out, "inventory.md"), "w").write(markdown(result))
    os.makedirs(os.path.join(out, "licenses"))
    for cfg in configs:
        open(os.path.join(out, "licenses", f"{cfg}.md"), "w").write(licence_list(result, cfg))


def check(inventory, cfg, tree):
    """Every package of configuration CFG has a licence text of its own, every firmware file a licence; the texts
    are in TREE's /etc/licenses, and TREE holds the licence list made for it."""
    r = json.load(open(os.path.join(inventory, "inventory.json")))
    ld = os.path.join(tree, "etc/licenses")
    problems, count = [], 0
    for e in r["entries"]:
        t = e["licenceTextByConfiguration"].get(cfg)
        if t is None:
            continue
        count += 1
        name = f"{e['name']} {e['version'] or ''}".strip()
        if not t["own"] or not t["files"]:
            g = f" (only the generic text {', '.join(t['generic'])})" if t["generic"] else ""
            problems.append(f"{name}: no licence text of its own{g}")
        for x in t["files"]:
            if not os.path.isfile(os.path.join(ld, x)):
                problems.append(f"{name}: its licence text {x} is not in /etc/licenses")
    for f in r["firmware"]:
        if cfg not in f["configurations"]:
            continue
        count += 1
        if not f["licenceText"]:
            problems.append(f"{f['path']}: no licence beside it or of its package")
        for x in f["licenceBeside"]:
            if not os.path.exists(os.path.join(tree, os.path.dirname(f["path"]).lstrip("/"), x)):
                problems.append(f"{f['path']}: the licence beside it, {x}, is not in the tree")
    target = r["licenceLists"][cfg]
    made = open(os.path.join(inventory, "licenses", f"{cfg}.md")).read()
    path = os.path.join(tree, target)
    if not os.path.isfile(path) or open(path).read() != made:
        problems.append(f"/{target} is not the licence list made for {cfg}")
    if problems:
        print(f"{cfg}: licence texts missing or wrong:")
        print("\n".join(f"  {p}" for p in problems))
        return 1
    print(f"{cfg}: {count} packages and firmware files, each with its licence text in /etc/licenses; /{target} as made")
    return 0


def lic(e):
    def name(lc):
        return (lc.get("spdx") or lc.get("fullName") or "?") + (f" ({lc['part']})" if lc.get("part") else "")

    p = e.get("licensePrimary")
    t = name(p) if p else "unknown"
    if e.get("licenseComponents"):
        t += "; parts: " + ", ".join(name(lc) for lc in e["licenseComponents"])
    return t + (f" ({e['licenseNote']})" if e.get("licenseNote") else "")


def where(e, configs):
    parts = []
    for o in e["origins"]:
        k = o["kind"]
        if k == "image file":
            s = "image: " + ", ".join(f"`{f}`" for f in o["files"])
        elif k == "linked":
            s = f"linked into {', '.join(f'`{f}`' for f in o['files'])} ({o['into']}, {o['via']})"
        elif k == "embedded":
            s = f"embedded in {o['into']}: " + ", ".join(f"`{a}`" for a in o["assets"])
        elif k == "GPU archive":
            s = "GPU helper's archive"
        else:
            s = f"boot: {o['part']}"
        parts.append((s, o["configuration"]))
    out = []
    for s in dict.fromkeys(p[0] for p in parts):
        cs = sorted({c for x, c in parts if x == s})
        out.append(s if len(configs) == 1 or len(cs) == len(configs) else f"{s} ({', '.join(cs)} only)")
    return "; ".join(out)


def src(e, here="this repository"):
    s = e.get("source")
    if not s:
        return ""
    if s["kind"] == "download":
        t = s["urls"][0] if s["urls"] else "?"
    elif s["kind"] == "flake input":
        t = f"{s.get('url') or 'flake input'} @ {(s.get('rev') or '')[:12]}"
    else:
        t = f"{here}: `{s['path']}`"
    if s.get("path") and s["kind"] != "local":
        t += f", `{s['path']}/`"
    ps = (s.get("patches") or []) + (e.get("patches") or [])
    ours = sum(1 for p in ps if p.get("local"))
    if ps:
        t += f" (+{len(ps)} patches" + (f", {ours} of {here}" if ours else "") + ")"
    lf = e.get("localFiles") or []
    if lf:
        t += f"; {here}: " + ", ".join(
            f"`{f['path']}`" if f.get("path") else f"`{f['generated']}` (generated)" for f in lf
        )
    return t


def markdown(r):
    configs = r["configurations"]
    es = r["entries"]
    kinds = {}
    for e in es:
        for k in {o["kind"] if o.get("via") != "crate" else "crate" for o in e["origins"]}:
            kinds[k] = kinds.get(k, 0) + 1
    missing = [e for e in es if e["withoutLicenceText"]]
    L = [
        f"# Inventory of {', '.join(configs)}",
        "",
        "Generated by `system.build.inventory` (nix/modules/inventory.nix) from the configuration. Libraries linked "
        "into a static program: those whose files the link map of the executable names. Licence: the first one the "
        "package names (its own code), then its parts' licences. Each image's licence list "
        "(`/etc/licenses/THIRD-PARTY-LICENSES.md`) is `licenses/<configuration>.md`.",
        "",
        f"{len(es)} packages: "
        + ", ".join(f"{n} {k}" for k, n in sorted(kinds.items()))
        + f" (a package can be in several places); {len(r['firmware'])} firmware files; "
        f"{len(missing)} packages without a licence text of their own in /etc/licenses.",
        "",
        "## Packages",
        "",
        "| Package | Version | Licence | Where | Licence text in /etc/licenses | Source |",
        "|---|---|---|---|---|---|",
    ]
    seen = {}
    for e in es:
        seen[e["name"]] = seen.get(e["name"], 0) + 1
    for e in es:
        if seen[e["name"]] > 1 and e.get("platform"):
            e = dict(e, version=f"{e['version']} ({e['platform']})")
        t = e["licenceText"]
        txt = ", ".join(t["own"]) or ("generic only: " + ", ".join(t["generic"]) if t["generic"] else "**none**")
        L.append(f"| {e['name']} | {e['version'] or ''} | {lic(e)} | {where(e, configs)} | {txt} | {src(e)} |")
    L += ["", "## Firmware files", "", "| File | From | Licence text | SHA-256 |", "|---|---|---|---|"]
    for f in r["firmware"]:
        L.append(
            f"| `{f['path']}` | {', '.join(f['from']) or '?'} | {', '.join(f['licenceText']) or '**none**'} "
            f"| {f['sha256'][:16]} |"
        )
    L += [
        "",
        "## Without a licence text of their own (checks.licenses fails on any)",
        "",
    ]
    for e in missing:
        g = e["licenceText"]["generic"]
        L.append(
            f"- {e['name']} {e['version'] or ''} ({lic(e)}; {where(e, configs)}; "
            f"in {', '.join(e['withoutLicenceText'])}): "
            + (f"generic text {', '.join(g)} present" if g else "no text at all")
        )
    if not missing:
        L.append("- none")
    lists = {os.path.basename(t) for t in r["licenceLists"].values()}
    L += ["", "## Licence texts in /etc/licenses and what they cover", ""]
    for n, c in r["licenceTexts"].items():
        parts = []
        if c["own"]:
            parts.append("own text of " + ", ".join(c["own"]))
        if c["generic"]:
            parts.append("licence text for " + ", ".join(c["generic"]))
        if n in lists:
            parts.append("the licence list, made from this inventory (licenses/)")
        L.append(f"- `{n}`: " + ("; ".join(parts) or "no inventoried package"))
    L += ["", "## Embedded files of no known origin", ""]
    L += [f"- `{x}`" for x in r["embeddedOfUnknownOrigin"]] or ["- none"]
    L += ["", "## Initramfs files without a package", ""]
    for f in r["filesWithoutPackage"]:
        L.append(f"- `{f['target']}` ({f['configuration']}): generated, from {', '.join(f['from']) or 'a path'}")
    L += ["", "## Build inputs left out", ""]
    L += [f"- {x}" for x in r["excluded"]] or ["- none"]
    return "\n".join(L) + "\n"


BOOT_PARTS = {
    "kernel": "the kernel of the boot image",
    "device tree": "the device tree of the boot image",
    "U-Boot": "U-Boot, on the card (loader1, loader2)",
    "TF-A BL31": "TF-A's BL31, in U-Boot's u-boot.itb on the card",
    "DDR init": "Rockchip's DDR init, the TPL in U-Boot's idbloader.img on the card (loader1)",
}


def in_image(e, cfg):
    """Where a package is in the image of CFG, for its licence list."""
    out = []
    for o in e["origins"]:
        if o["configuration"] != cfg:
            continue
        k = o["kind"]
        if k == "image file":
            s = ", ".join(f"`{f}`" for f in o["files"])
        elif k == "linked":
            s = "linked into " + ", ".join(f"`{f}`" for f in o["files"])
        elif k == "embedded":
            s = "drawn into " + ", ".join(f"`{f}`" for f in o["files"])
        elif k == "GPU archive":
            s = "the GPU helper's libraries (second archive, under `/nix/store`)"
        else:
            s = BOOT_PARTS.get(o["part"], o["part"])
        out.append(s)
    # a library linked into several programs: one list of them
    linked = [s for s in out if s.startswith("linked into ")]
    if len(linked) > 1:
        files = sorted({f for s in linked for f in s.removeprefix("linked into ").split(", ")})
        out = [s for s in out if not s.startswith("linked into ")] + ["linked into " + ", ".join(files)]
    return "; ".join(dict.fromkeys(out))


def names(own):
    """The names in /etc/licenses of a package's own texts, a directory with a slash."""
    return list(dict.fromkeys(x.split(" ")[0] for x in own))


def licence_list(r, cfg):
    """The image's THIRD-PARTY-LICENSES.md: every package of configuration CFG with its licence text there."""
    es = [e for e in r["entries"] if cfg in e["licenceTextByConfiguration"]]
    seen = {}
    for e in es:
        seen[e["name"]] = seen.get(e["name"], 0) + 1

    def row(e):
        v = e["version"] or ""
        if seen[e["name"]] > 1 and e.get("platform"):
            v = f"{v} ({e['platform']})"
        txt = ", ".join(f"`{x}`" for x in names(e["licenceTextByConfiguration"][cfg]["own"])) or "**none**"
        return f"| {e['name']} | {v} | {lic(e)} | {in_image(e, cfg)} | {txt} | {src(e, 'rigol_mho900_build')} |"

    def kernel_or_boot(e):
        return any(
            o["kind"] == "boot"
            or (o["kind"] == "image file" and all(f.startswith("/lib/modules/") for f in o["files"]))
            for o in e["origins"]
            if o["configuration"] == cfg
        )

    head = ["| Part | Version | Licence | In the image | Licence text | Source |", "|---|---|---|---|---|---|"]
    L = [
        "# Third-party software in this image",
        "",
        f"Made by the build (rigol_mho900_build, configuration `{cfg}`) from the packages this image is made of. It "
        "takes the place of OOS's own list of that name, which describes OOS's release images.",
        "",
        "OOS itself is free software under the GNU General Public License, version 2 or (at your option) any later "
        "version (`GPL-2.0.txt`). This image also holds the parts listed here; each keeps its own licence. Their "
        'licence texts are in this directory, `/etc/licenses`, under the names in the column "Licence text" (a name '
        "ending in `/` is a directory with the package's own files). Libraries are listed with the programs they "
        "are linked into.",
        "",
        "The corresponding source of everything here is the source bundle of the build (`nix build .#sources` of "
        "rigol_mho900_build at the revision this image was built from): every package's source as fetched, its "
        "patches, and the build's own files. If you pass this image on, pass that source and this file on with it.",
        "",
        "## OOS",
        "",
    ]
    L += head + [row(e) for e in es if e.get("oos")]
    L += ["", "## Kernel and boot", ""]
    L += head + [row(e) for e in es if not e.get("oos") and kernel_or_boot(e)]
    L += ["", "## Programs and libraries", ""]
    L += head + [row(e) for e in es if not e.get("oos") and not kernel_or_boot(e)]
    fw = [f for f in r["firmware"] if cfg in f["configurations"]]
    L += ["", "## Firmware files", "", "| File | From | Licence text |", "|---|---|---|"]
    for f in fw:
        t = [f"`{x}` beside it" for x in f["licenceBeside"]]
        for e in es:
            if e["name"] in f["from"] and not e.get("oos") and any(o["kind"] == "image file" for o in e["origins"]):
                t += [f"`{x}`" for x in names(e["licenceTextByConfiguration"][cfg]["own"])]
        L.append(f"| `{f['path']}` | {', '.join(f['from'])} | {', '.join(dict.fromkeys(t)) or '**none**'} |")
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    main()
