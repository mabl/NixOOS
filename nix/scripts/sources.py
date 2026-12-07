#!/usr/bin/env python3
"""sources.py: the source bundle of the inventory (nix/pkgs/sources.nix).

  sources.py check INVENTORY.json MANIFEST.json   every entry has its source among the bundle's inputs
  sources.py bundle OUT INVENTORY_DIR MANIFEST.json
  sources.py selftest TMPDIR                     pack's archives on a small tree

The manifest names the store paths the bundle is built from (inputs), the flake inputs and this repository. Each
inventory entry names the files of its source (sources: role source, patch or repository; a store path or a path in
this repository). The bundle holds each file once: a source archive as it was fetched, a directory (unpacked
download, flake input, crate) as a .tar.xz, the patches per package in the order they apply, and this repository and
every flake input; sources.json and SOURCES.md map each component to its files, SHA256SUMS sums them all."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

STORE = "/nix/store/"


def store_root(path):
    """/nix/store/<hash>-<name> of a path in the store, or None."""
    if not path.startswith(STORE):
        return None
    return STORE + path[len(STORE) :].split("/")[0]


def problems(inv, manifest):
    """The entries whose source is not in the bundle: without a source at all, or with a file the bundle is not
    built from."""
    roots = {store_root(p) for p in manifest["inputs"]}
    roots |= {store_root(i["path"]) for i in manifest["flakeInputs"]}
    out = []
    for e in inv["entries"]:
        label = f"{e['name']} {e.get('version') or ''}".strip()
        ss = e.get("sources") or []
        if not any(s["role"] in ("source", "repository") for s in ss):
            out.append(f"{label}: no source")
        for s in ss:
            if "path" in s and store_root(s["path"]) not in roots:
                out.append(f"{label}: {s['path']} is not among the bundle's inputs")
            if "path" not in s and "local" not in s:
                out.append(f"{label}: a {s['role']} without a file")
    return out


def check(inv_path, manifest_path):
    inv, manifest = json.load(open(inv_path)), json.load(open(manifest_path))
    bad = problems(inv, manifest)
    for b in bad:
        print(b)
    if bad:
        print(f"sources: {len(bad)} entries without their source in the bundle", file=sys.stderr)
        sys.exit(1)
    print(f"sources: all {len(inv['entries'])} entries have their source in the bundle")


def plain_name(path):
    """A store path's name without its hash."""
    b = os.path.basename(path)
    return b[33:] if path.startswith(STORE) and os.path.dirname(path) == STORE.rstrip("/") else b


def safe(s):
    return re.sub(r"[^A-Za-z0-9._+-]+", "_", s)


def pack(src, dest, top):
    """A directory as a reproducible .tar.xz whose top directory is `top`. The archive's bytes depend only on the
    tree: hard links stored as files (the store's deduplication links files), xz single-threaded (its stream
    depends on the thread count)."""
    tar = subprocess.Popen(
        [
            "tar",
            "--sort=name",
            "--mtime=@1",
            "--owner=0",
            "--group=0",
            "--numeric-owner",
            # writable when unpacked; Nix hashes only the executable bit
            "--mode=u+w",
            "--hard-dereference",
            "--format=gnu",
            # member names only (S: not symlink targets, which are relative to the link)
            "--transform",
            f"s,^\\.,{top},S",
            "-C",
            src,
            "-c",
            ".",
        ],
        stdout=subprocess.PIPE,
    )
    with open(dest, "wb") as f:
        subprocess.run(["xz", "-T1", "-c"], stdin=tar.stdout, stdout=f, check=True)
    tar.stdout.close()
    if tar.wait() != 0:
        sys.exit(f"sources: tar of {src} failed")


def selftest(tmp):
    """pack on a small tree: names under the top directory, a relative symlink's target unchanged, hard links
    stored as files, the same bytes twice."""
    tree = os.path.join(tmp, "tree")
    os.makedirs(os.path.join(tree, "a/b"))
    os.makedirs(os.path.join(tree, "include/dt"))
    open(os.path.join(tree, "include/dt/x.h"), "w").write("x\n")
    os.symlink("../../include/dt", os.path.join(tree, "a/b/dt"))
    os.symlink("./x.h", os.path.join(tree, "include/dt/y.h"))
    os.link(os.path.join(tree, "include/dt/x.h"), os.path.join(tree, "a/x.h"))
    one, two = os.path.join(tmp, "one.tar.xz"), os.path.join(tmp, "two.tar.xz")
    pack(tree, one, "top-1.0")
    pack(tree, two, "top-1.0")
    assert open(one, "rb").read() == open(two, "rb").read(), "pack: not the same bytes twice"
    out = os.path.join(tmp, "out")
    os.makedirs(out)
    subprocess.run(["tar", "-xJf", one, "-C", out], check=True)
    top = os.path.join(out, "top-1.0")
    for link in ("a/b/dt", "include/dt/y.h"):
        want, got = os.readlink(os.path.join(tree, link)), os.readlink(os.path.join(top, link))
        assert want == got, f"pack: symlink {link} -> {got}, not {want}"
    assert open(os.path.join(top, "a/b/dt/x.h")).read() == "x\n", "pack: a relative symlink does not resolve"
    listing = subprocess.run(["tar", "-tvJf", one], check=True, capture_output=True, text=True).stdout
    assert " link to " not in listing, "pack: a hard link in the archive"
    assert all(line.split()[-1].startswith("top-1.0") or "->" in line for line in listing.splitlines()), listing
    print("sources: pack keeps symlink targets, stores hard links as files, gives the same bytes twice")


class Bundle:
    def __init__(self, out):
        self.out = out
        self.by_path, self.files = {}, {}

    def add(self, path, rel, top=None, **info):
        """A store path in the bundle under rel (a directory gets .tar.xz), once; its file name."""
        real = os.path.realpath(path)
        if real in self.by_path:
            return self.by_path[real]
        is_dir = os.path.isdir(real)
        if is_dir:
            rel += ".tar.xz"
        base, n = rel, 1
        while rel in self.files:
            n += 1
            d, f = os.path.split(base)
            rel = os.path.join(d, f"{n}-{f}")
        dest = os.path.join(self.out, rel)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        if is_dir:
            pack(real, dest, top or os.path.basename(rel).removesuffix(".tar.xz"))
        else:
            shutil.copyfile(real, dest)
        self.by_path[real] = rel
        self.files[rel] = dict(info, storePath=path, kind="directory" if is_dir else "file")
        return rel


def bundle(out, inv_dir, manifest_path):
    inv = json.load(open(os.path.join(inv_dir, "inventory.json")))
    manifest = json.load(open(manifest_path))
    bad = problems(inv, manifest)
    if bad:
        print("\n".join(bad))
        sys.exit(f"sources: {len(bad)} entries without their source in the bundle")
    os.makedirs(out)
    b = Bundle(out)

    repo = manifest["repository"]
    rev = repo["rev"] or "unknown"
    tag = rev[:12] + ("-dirty" if rev.endswith("-dirty") else "")
    repo_file = b.add(repo["path"], f"repository/mho900-build-{tag}", top=f"mho900-build-{tag}")
    b.files[repo_file]["rev"] = repo["rev"]
    shutil.copyfile(os.path.join(repo["path"], "flake.lock"), os.path.join(out, "flake.lock"))
    for n in ("inventory.json", "inventory.md"):
        shutil.copyfile(os.path.join(inv_dir, n), os.path.join(out, n))

    inputs = []
    for i in sorted(manifest["flakeInputs"], key=lambda i: i["name"]):
        tag = (i["rev"] or i["narHash"] or "")[:12]
        f = b.add(i["path"], f"inputs/{i['name']}-{tag}", top=f"{i['name']}-{tag}")
        b.files[f].update(flakeInput=i["name"], rev=i["rev"], narHash=i["narHash"])
        inputs.append(dict(i, file=f, path=None))

    components = []
    for e in inv["entries"]:
        label = safe(f"{e['name']}-{e['version']}" if e.get("version") else e["name"])
        # the patches by the source they apply to: the flake input, or the archive's name (packages of one source
        # share them)
        first = next((s for s in e["sources"] if s["role"] == "source"), None)
        patch_dir = label
        if first and first.get("input"):
            patch_dir = first["input"]
        elif first:
            stem = re.sub(r"\.(tar(\.\w+)?|tgz|zip)$", "", plain_name(os.path.realpath(first["path"])))
            patch_dir = label if stem == "source" else safe(stem)
        files, patch_no = [], 0
        for s in e["sources"]:
            ref = {"role": s["role"]}
            if s["role"] == "patch":
                patch_no += 1
                f = os.path.join(repo["path"], s["local"]) if "local" in s else s["path"]
                name = os.path.basename(s["local"]) if "local" in s else plain_name(s["path"])
                ref["file"] = b.add(f, f"patches/{patch_dir}/{patch_no:02d}-{safe(name)}")
                if "local" in s:
                    ref["repository"] = s["local"]
            elif s["role"] == "repository":
                ref.update(file=repo_file, repository=s["local"])
            else:
                name = plain_name(os.path.realpath(s["path"]))
                if name == "source" or not re.search(r"\.(tar(\.\w+)?|tgz|zip|crate)$", name):
                    name = label if name == "source" else safe(name)
                ref["file"] = b.add(s["path"], f"archives/{name}", top=name)
                if s.get("input"):
                    ref["flakeInput"] = s["input"]
            if s.get("subpath"):
                ref["subpath"] = s["subpath"]
            src = e.get("source") or {}
            if s["role"] == "source" and src.get("sri"):
                b.files[ref["file"]].setdefault("sri", src["sri"])
            if s["role"] == "source" and src.get("urls"):
                b.files[ref["file"]].setdefault("urls", src["urls"])
            files.append(ref)
        for lf in e.get("localFiles") or []:
            files.append(
                {"role": "repository", "file": repo_file, "repository": lf["path"]}
                if lf.get("path")
                else {"role": "generated", "generated": lf["generated"], "file": repo_file}
            )
        components.append(
            {
                "key": e["key"],
                "name": e["name"],
                "version": e.get("version"),
                "platform": e.get("platform"),
                "license": [lc.get("spdx") or lc.get("fullName") for lc in e.get("license") or []],
                "where": sorted({o["kind"] if o.get("via") is None else f"linked ({o['via']})" for o in e["origins"]}),
                "configurations": sorted({o["configuration"] for o in e["origins"]}),
                "files": files,
            }
        )

    for rel, info in b.files.items():
        p = os.path.join(out, rel)
        info["size"] = os.path.getsize(p)
        info["sha256"] = sha256(p)
    index = {
        "configurations": inv["configurations"],
        "repository": {"rev": repo["rev"], "file": repo_file},
        "flakeLock": "flake.lock",
        "inputs": [{k: v for k, v in i.items() if k != "path"} for i in inputs],
        "components": components,
        "files": dict(sorted(b.files.items())),
    }
    json.dump(index, open(os.path.join(out, "sources.json"), "w"), indent=1, sort_keys=True)
    open(os.path.join(out, "SOURCES.md"), "w").write(markdown(index))
    sums = []
    for root, _, fs in os.walk(out):
        for f in fs:
            rel = os.path.relpath(os.path.join(root, f), out)
            if rel != "SHA256SUMS":
                sums.append(f"{sha256(os.path.join(out, rel))}  {rel}")
    open(os.path.join(out, "SHA256SUMS"), "w").write("\n".join(sorted(sums, key=lambda line: line[66:])) + "\n")


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def size(n):
    return f"{n / 2**20:.1f} MiB"


def markdown(ix):
    files = ix["files"]
    total = sum(f["size"] for f in files.values())
    L = [
        f"# Sources of {', '.join(ix['configurations'])}",
        "",
        "The corresponding source of everything in the images, made by `nix build .#sources` of the repository "
        "`repository/` (revision " + f"`{ix['repository']['rev']}`). {len(ix['components'])} components, "
        f"{len(files)} files, {size(total)}.",
        "",
        "- `repository/`: the build repository at that revision (Nix code, board files, patches, configurations), "
        "with its `flake.lock` (also here). Unpacked, `nix build .#side-install .#card` rebuilds the images: Nix "
        "fetches the flake inputs by `flake.lock` and every other source as a fixed-output derivation of the pinned "
        "nixpkgs, by its hash; the files here are those sources.",
        "- `inputs/`: every flake input at its locked revision, the tree whose NAR hash `flake.lock` names (nixpkgs "
        "holds the build scripts of the packages, OOS the userland, xdma the FPGA driver, tf-a the card's BL31).",
        "- `archives/`: the source of each package as fetched (an unpacked download or a crate as `.tar.xz`).",
        "- `patches/<source>/`: the patches applied to a source (named by its archive or flake input), numbered in "
        "the order they apply; the table below names each package's.",
        "- `inventory.json`, `inventory.md`: what is in the images and how it gets there; `sources.json`: this index "
        "as data; `SHA256SUMS`: every file.",
        "",
        "Toolchains: the GCC sources are here because libgcc and libstdc++ (and glibc in the GPU helper, musl in the "
        "static programs) end up in the images; compilers, binutils and other build tools do not and are left out "
        "(the pinned nixpkgs names each by its hash).",
        "",
        "## Flake inputs",
        "",
        "| Input | Revision | Origin | File |",
        "|---|---|---|---|",
    ]
    for i in ix["inputs"]:
        L.append(f"| {i['name']} | `{i['rev'] or i['narHash']}` | {i['url'] or ''} | `{i['file']}` |")
    L += [
        "",
        "## Components",
        "",
        "| Component | Version | Licence | In the images | Source files |",
        "|---|---|---|---|---|",
    ]
    for c in sorted(ix["components"], key=lambda c: (c["name"].lower(), c["version"] or "", c["platform"] or "")):
        parts = []
        for f in c["files"]:
            if f["role"] == "repository":
                parts.append(f"repository: `{f['repository']}`")
            elif f["role"] == "generated":
                parts.append(f"`{f['generated']}` (generated by the repository's Nix code)")
            else:
                t = f"`{f['file']}`" + (f" (`{f['subpath']}/`)" if f.get("subpath") else "")
                parts.append(t)
        ver = (c["version"] or "") + (f" ({c['platform']})" if c["platform"] else "")
        L.append(
            f"| {c['name']} | {ver} | {', '.join(x for x in c['license'] if x) or '?'} | {', '.join(c['where'])} | "
            + "<br>".join(parts)
            + " |"
        )
    L += ["", "## Files", "", "| File | Size | SHA-256 | Fetched as |", "|---|---|---|---|"]
    for rel, f in files.items():
        origin = f.get("urls", [None])[0] or (f"flake input {f['flakeInput']}" if f.get("flakeInput") else "")
        L.append(f"| `{rel}` | {size(f['size'])} | `{f['sha256'][:16]}` | {origin} |")
    return "\n".join(L) + "\n"


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "check":
        check(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 3 and sys.argv[1] == "selftest":
        selftest(sys.argv[2])
    elif len(sys.argv) == 5 and sys.argv[1] == "bundle":
        bundle(sys.argv[2], sys.argv[3], sys.argv[4])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
