# The inventory of what a configuration puts on the scope (system.build.inventory, inventory.json and inventory.md):
# every package whose files end up there, with version, licence, homepage and source, and how it gets there.
#
# Taken from the configuration, not from a list: the initramfs files (oos.rootfs.files) name their packages by their
# store paths' string context; the module tree is the kernel and oos.kernel.extraModules. A static program brings
# the libraries among its build inputs (buildInputs and propagatedBuildInputs, transitively) and its toolchain's C
# library and libgcc. Derivations do not say which of them the linker took; the linker does: each executable of the
# userland's programs has its GNU ld map (output linkmap), and a library is linked into the executables whose maps
# name an archive member or start file of it (linkMaps). A Rust program (no map) keeps its toolchain's C library
# and libgcc where they are static libraries. A Rust
# program brings its toolchain's standard library and the crates of its vendor directory. The GPU helper's archive
# holds store paths, whose packages are found among the helper's build inputs (transitively) and its toolchain's C
# library and compiler runtime. The boot image's kernel and device tree, and on the full card U-Boot, TF-A and
# Rockchip's DDR init (when it is the DRAM init), complete it. Files a Rust program embeds (include_bytes!, found in
# the installed binary) are entries of what they are made from (embeddedOrigins). Files of this repository
# (patches, device trees, U-Boot's board files) are named by their path in it, so a source bundle can tell them from
# upstream sources.
#
# Each package's licences: the first one it names (its own code), then its parts'. Its licence texts in
# /etc/licenses: the ones that come with it (oos.rootfs.licensePackages; they cover the packages of the same source
# too, and the device trees are passed on with the kernel's: textsOf), OOS's shared notices (sharedNotices); the
# generic text of a licence it is under is not one of its own.
#
# From it the build makes the image's licence list, /etc/licenses/THIRD-PARTY-LICENSES.md in place of OOS's (which
# describes OOS's release images): the inventory reads the base tree (oos.rootfs.baseTree), the list is added over
# it as the final tree (oos.rootfs.describingFiles), so nothing the list is made from depends on it.
# system.build.licenseCheck (checks.licenses) fails when a package or firmware file has no licence text of its own,
# when a text it names is not in the final tree, or when the tree does not hold the list made for it. Each entry
# names the files of its source (sources: the fixed-output source, the patches), from which system.build.sources
# builds the source bundle (nix/pkgs/sources.nix; what OOS's tools/release-sources.sh lists).
{
  lib,
  config,
  hostPkgs,
  inputs,
  ...
}:
let
  build = config.system.build;
  rootfs = config.oos.rootfs;
  flakeRoot = toString ../..;
  lock = (lib.importJSON ../../flake.lock).nodes;

  plain = builtins.unsafeDiscardStringContext;
  key = p: plain p.drvPath;
  # a store path's name without its hash
  baseName =
    s:
    let
      str = plain (toString s);
      b = baseNameOf str;
    in
    if dirOf str == builtins.storeDir then builtins.substring 33 (-1) b else b;

  # SPDX ids, compound licences as an expression; a licence without an id by its nixpkgs name
  expression =
    l:
    if l ? licenses then
      "(${lib.concatMapStringsSep " ${l.operator} " expression l.licenses})"
    else
      l.spdxId or l.shortName or l.fullName or "unknown";
  licenses =
    p:
    map (
      l:
      if builtins.isAttrs l then
        {
          spdx = expression l;
          fullName = l.fullName or null;
        }
      else
        {
          spdx = null;
          fullName = toString l;
        }
    ) (lib.toList (p.meta.license or [ ]));

  # a file of this repository by its path in it; anything else by its name
  local = f: lib.removePrefix "${flakeRoot}/" (plain (toString f));
  isLocal = f: lib.hasPrefix "${flakeRoot}/" (plain (toString f));
  patchRef =
    p:
    let
      f = p.patch or p;
    in
    if isLocal f then { local = local f; } else { name = baseName f; };

  source =
    src:
    if src == null then
      null
    else if builtins.isAttrs src && src ? urls then
      {
        kind = "download";
        urls = map plain src.urls;
        hash = src.outputHash or null;
        hashAlgo = src.outputHashAlgo or null;
      }
    else if builtins.isAttrs src && src ? narHash then
      let
        n = lib.findFirst (n: (n.locked.narHash or null) == src.narHash) null (lib.attrValues lock);
        l = n.locked;
      in
      {
        kind = "flake input";
        inherit (src) narHash;
        rev = src.rev or null;
      }
      // lib.optionalAttrs (n != null) {
        inherit (l) type;
        ref = l.ref or null;
        url = if l.type == "github" then "https://github.com/${l.owner}/${l.repo}" else l.url or null;
      }
    # applyPatches: the tree it starts from
    else if lib.isDerivation src && src ? src && src ? patches then
      source src.src // { patches = map patchRef src.patches; }
    else
      {
        kind = "local";
        path = local src;
      };

  # The files of a package's source for the source bundle (system.build.sources): the fixed-output source and the
  # patches as store paths (with their context here; the inventory's data drops it, so the inventory fetches no
  # source), files of this repository by their path in it (the bundle holds the repository).
  flakeInput =
    src: lib.findFirst (n: (lock.${n}.locked.narHash or null) == src.narHash) null (lib.attrNames lock);
  patchFile =
    p:
    let
      f = p.patch or p;
    in
    { role = "patch"; } // (if isLocal f then { local = local f; } else { path = "${f}"; });
  sourceFiles =
    src:
    if src == null then
      [ ]
    else if builtins.isAttrs src && src ? urls then
      [
        {
          role = "source";
          path = "${src}";
        }
      ]
    else if builtins.isAttrs src && src ? narHash then
      [
        {
          role = "source";
          path = "${src}";
          input = flakeInput src;
        }
      ]
    else if lib.isDerivation src && src ? src && src ? patches then
      sourceFiles src.src ++ map patchFile src.patches
    else if isLocal src then
      [
        {
          role = "repository";
          local = local src;
        }
      ]
    else
      [
        {
          role = "source";
          path = "${src}";
        }
      ];
  sourcesOf = p: sourceFiles (p.src or null) ++ map patchFile (lib.toList (p.patches or [ ]));
  withoutContext = map (s: s // lib.optionalAttrs (s ? path) { path = plain s.path; });

  libraryOutputNames =
    p:
    lib.intersectLists [
      "out"
      "lib"
      "dev"
      "static"
    ] (p.outputs or [ "out" ]);

  # what of GCC goes into programs
  runtimeNote.licenseNote = "libgcc and libstdc++: GPL-3.0-or-later WITH GCC-exception-3.1";

  fromOos = p: p ? src && lib.isDerivation p.src && key p.src == key build.oos.src;

  # outputs as plain store paths: matched against the GPU archive; the ones a static library would be in are looked
  # into for the libraries linked into a static program (with their context there)
  describe = p: {
    key = key p;
    name = p.pname or (lib.getName p);
    version = p.version or (lib.getVersion p);
    platform = p.stdenv.hostPlatform.config or null;
    # the licences of its parts with their own (licenseParts: { spdx, part })
    license =
      licenses p
      ++ map (l: {
        inherit (l) spdx part;
        fullName = null;
      }) (p.licenseParts or [ ]);
    homepage = p.meta.homepage or null;
    description = p.meta.description or null;
    source = source (p.src or null);
    patches = map patchRef (lib.toList (p.patches or [ ]));
    sources = sourcesOf p;
    # files of this repository built into it besides its patches
    localFiles = [ ];
    outputs = map (o: plain p.${o}.outPath) (p.outputs or [ "out" ]);
    libraryOutputs = map (o: plain p.${o}.outPath) (libraryOutputNames p);
    oos = fromOos p;
  };

  hostDeps =
    p:
    lib.filter lib.isDerivation (
      lib.flatten [
        (p.buildInputs or [ ])
        (p.propagatedBuildInputs or [ ])
      ]
    );
  closure =
    roots:
    map (x: x.p) (
      builtins.genericClosure {
        startSet = map (p: {
          key = key p;
          inherit p;
        }) roots;
        operator =
          x:
          map (p: {
            key = key p;
            inherit p;
          }) (hostDeps x.p);
      }
    );

  # the packages files of the initramfs come from: the userland, the OOS package set, the module tree's parts
  candidates = lib.filter lib.isDerivation (
    lib.attrValues (removeAttrs build.userland [ "licenses" ]) ++ lib.attrValues build.oos
  );
  owners = lib.listToAttrs (map (p: lib.nameValuePair (key p) [ p ]) candidates) // {
    ${key build.kernelModules} = [ build.kernel ] ++ config.oos.kernel.extraModules;
  };
  files = lib.mapAttrsToList (
    target: f:
    let
      from = lib.attrNames (builtins.getContext (toString f.source));
    in
    {
      inherit target;
      packages = lib.concatMap (d: owners.${d} or [ ]) from;
      from = map baseName from;
    }
  ) rootfs.files;
  imagePackages = lib.attrValues (
    lib.listToAttrs (map (p: lib.nameValuePair (key p) p) (lib.concatMap (f: f.packages) files))
  );
  filesOf = p: map (f: f.target) (lib.filter (f: lib.any (q: key q == key p) f.packages) files);

  # The link maps of the static programs' executables (output linkmap, nix/pkgs/userland/link-map.nix): image file ->
  # the map of the link that made it, <name>.map unless the package names another (linkMaps)
  linkMaps = lib.listToAttrs (
    map (
      p:
      lib.nameValuePair (describe p).name (
        lib.listToAttrs (
          map (
            target:
            let
              src = plain (toString rootfs.files.${target}.source);
              rel = lib.removePrefix "${plain p.out.outPath}/" src;
            in
            lib.nameValuePair target "${p.linkmap}/${(p.linkMaps or { }).${rel} or "${baseNameOf rel}.map"}"
          ) (filesOf p)
        )
      )
    ) (lib.filter (p: p ? linkmap) imagePackages)
  );

  imageEntries = lib.concatMap (
    p:
    let
      fs = filesOf p;
      static = p.stdenv.hostPlatform.isStatic or false;
      linked =
        via: d:
        describe d
        // {
          libraryOutputs = map (o: "${d.${o}}") (libraryOutputNames d);
          origin = {
            kind = "linked";
            into = (describe p).name;
            files = fs;
            inherit via;
          };
        };
      t = p.toolchain;
      rustSrc = t.availableComponents.rust-src.src or null;
    in
    [
      (
        describe p
        // {
          origin = {
            kind = "image file";
            files = fs;
          };
        }
      )
    ]
    ++ lib.optionals static (
      map (linked "build input") (closure (hostDeps p))
      # a package without a C compiler (stdenvNoCC) links nothing
      ++ lib.optionals (p.stdenv.cc or null != null) [
        (linked "toolchain" p.stdenv.cc.libc)
        (linked "toolchain" p.stdenv.cc.cc // runtimeNote)
      ]
    )
    ++ lib.optionals (p ? toolchain) [
      {
        key = "rust-std-${t.version}";
        name = "Rust standard library";
        inherit (t) version;
        platform = p.stdenv.hostPlatform.rust.rustcTarget;
        license = [
          {
            spdx = "MIT OR Apache-2.0";
            fullName = null;
          }
        ];
        licenseNote = "parts under other permissive licences: share/doc/rust/COPYRIGHT-library.html of the toolchain";
        homepage = "https://www.rust-lang.org/";
        description = "the standard library of the Rust toolchain ${t.name}";
        # the toolchain's own rust-src component (rust-overlay pins its hash): the library's source as shipped
        source =
          if rustSrc != null then
            source rustSrc
          else
            {
              kind = "download";
              urls = [ "https://static.rust-lang.org/dist/rustc-${t.version}-src.tar.xz" ];
              hash = null;
              hashAlgo = null;
            };
        sources = sourceFiles rustSrc;
        patches = [ ];
        outputs = [ ];
        libraryOutputs = [ ];
        oos = false;
        origin = {
          kind = "linked";
          into = (describe p).name;
          files = fs;
          via = "toolchain";
        };
      }
    ]
  ) imagePackages;

  # the crates of the Rust programs, read from their vendor directories by the build
  crates = map (p: {
    into = (describe p).name;
    files = filesOf p;
    vendor = "${p.cargoDeps}";
  }) (lib.filter (p: p ? cargoDeps) imagePackages);

  gpuEntries = lib.optionals (build.oos.gpu != null) (
    map
      (
        d:
        describe d
        // {
          origin.kind = "GPU archive";
        }
        // lib.optionalAttrs (key d == key build.oos.gpu.stdenv.cc.cc) runtimeNote
      )
      (closure [
        build.oos.gpu
        build.oos.gpu.stdenv.cc.libc
        build.oos.gpu.stdenv.cc.cc
      ])
  );

  boot =
    part: p:
    describe p
    // {
      origin = {
        kind = "boot";
        inherit part;
      };
    };
  dtsEntry = f: {
    # by its path in the repository: the image's list must not depend on the rest of the repository
    key = "file:${local f}";
    name = baseName f;
    version = null;
    platform = null;
    license = [ ];
    homepage = null;
    description = "device tree source of this repository";
    source = source f;
    sources = sourceFiles f;
    patches = [ ];
    outputs = [ ];
    libraryOutputs = [ ];
    oos = false;
    # its SPDX line, read by the build
    spdxFrom = "${f}";
    # built with the kernel's SoC .dtsi files and passed on under the GPL-2.0 like the kernel: the kernel's texts
    textsOf = [ (key build.kernel) ];
    origin = {
      kind = "boot";
      part = "device tree";
    };
  };
  dt = config.oos.devicetree;
  bootEntries = [
    (boot "kernel" build.kernel)
  ]
  ++ map dtsEntry (lib.optional (dt.source != null) dt.source ++ dt.overlays)
  ++ lib.optional (build ? uboot) (
    boot "U-Boot" build.uboot
    // {
      # a board file the configuration generates (the card layout's environment) by its name
      localFiles = lib.mapAttrsToList (
        target: f:
        { inherit target; } // (if isLocal f then { path = local f; } else { generated = baseName f; })
      ) config.oos.uboot.boardFiles;
    }
  )
  ++ lib.optional (build ? bl31) (boot "TF-A BL31" build.bl31)
  # of rkbin only the DDR init is on the card; its source, and so the source bundle, is the whole pinned rkbin
  ++ lib.optional (build ? rkbin) (
    boot "DDR init" build.rkbin
    // {
      description = "Rockchip's DDR init ${baseNameOf config.oos.uboot.rkbinTpl}, from rkbin";
    }
  );

  entries = imageEntries ++ gpuEntries ++ bootEntries;

  # What OOS's embedded assets are made from. The Rust programs' include_bytes! files that are in the installed
  # binary byte for byte are found by the build; where they come from only OOS's THIRD-PARTY-LICENSES.md (row
  # Roboto) and ui/tools/fonts/ say, in prose: the glyph tables ui/assets/font*.bin are drawn from the Roboto fonts
  # there. An embedded file this list does not name is reported.
  embeddedOrigins = [
    {
      assets = "ui/assets/font";
      name = "Roboto (roboto-classic)";
      license = licenses { meta.license = lib.licenses.asl20; };
      homepage = "https://github.com/googlefonts/roboto-classic";
      from = "ui/tools/fonts";
      licenseFile = "ui/tools/fonts/LICENSE-Roboto.txt";
    }
  ];
  embedded = map (p: {
    into = (describe p).name;
    files = filesOf p;
    tree = "${p.src}";
    crate = p.cargoRoot;
    inherit (describe p) source;
    # the tree the assets are in, without the patches
    sources = withoutContext (lib.filter (s: s.role == "source") (describe p).sources);
  }) (lib.filter (p: p ? cargoRoot) imagePackages);

  # OOS's notices in /etc/licenses (rootfs/initramfs/etc/licenses) that cover several packages: what each covers
  # is said in its first lines and in OOS's THIRD-PARTY-LICENSES.md, in prose. Texts that come with a package are
  # matched by the build (oos.rootfs.licensePackages, and the packages of the same source).
  sharedNotices = {
    "rust.txt" = [
      "Rust standard library"
      "libc"
    ];
    "musl.txt" = [ "musl" ];
    "GCC-exception-3.1.txt" = lib.unique (
      map (e: e.name) (lib.filter (e: (e.licenseNote or null) == runtimeNote.licenseNote) entries)
    );
    "wireless-regdb.txt" = [ "wireless-regdb" ];
    # OOS's THIRD-PARTY-LICENSES.md names it as the text of Roboto (LICENSE-Roboto.txt is the Apache licence)
    "Apache-2.0.txt" = [ "Roboto (roboto-classic)" ];
  };

  data = hostPkgs.writeText "${config.oos.name}-inventory-data.json" (
    builtins.toJSON {
      configuration = config.oos.name;
      inherit (config.oos.boot) backend;
      # the tree without the licence list made from this data
      tree = "${rootfs.baseTree}";
      archives = map (a: "${a.package}${a.file}") rootfs.extraArchives;
      # each with the packages it holds the licence of
      licensePackages = map (lp: {
        keys = [ (key lp) ] ++ lib.optional (lp ? package) (key lp.package);
        path = "${lp}";
      }) rootfs.licensePackages;
      entries = map (e: e // { sources = withoutContext e.sources; }) entries;
      inherit
        crates
        embedded
        embeddedOrigins
        sharedNotices
        linkMaps
        ;
      listTarget = lib.removePrefix "/" listTarget;
      files = map (f: {
        inherit (f) target from;
        packages = map (p: (describe p).name) f.packages;
      }) files;
    }
  );

  # what the source bundle needs fetched: every entry's source files, and the Rust programs' vendor directories (the
  # crates); also those of build inputs the inventory's build finds not linked (the bundle leaves them out)
  sourceInputs = lib.unique (
    lib.concatMap (e: map (s: s.path) (lib.filter (s: s ? path) e.sources)) entries
    ++ map (c: c.vendor) crates
  );
  # where the image's third-party licence list goes; OOS's tree has its own, stale for this image, there
  listTarget = "/etc/licenses/THIRD-PARTY-LICENSES.md";
in
{
  config.oos.rootfs.describingFiles.${listTarget} =
    "${build.inventory}/licenses/${config.oos.name}.md";

  config.system.build = {
    inventoryData = data;
    inherit sourceInputs;
    inventory = hostPkgs.callPackage ../pkgs/inventory.nix {
      name = "${config.oos.name}-inventory";
      data = [ data ];
    };
    # every package has a licence text of its own in the final tree, and the tree holds the list made for it
    licenseCheck =
      hostPkgs.runCommand "${config.oos.name}-licenses" { nativeBuildInputs = [ hostPkgs.python3 ]; }
        ''
          python3 ${../scripts/inventory.py} check ${build.inventory} ${config.oos.name} ${rootfs.tree} | tee $out
        '';
    sources = hostPkgs.callPackage ../pkgs/sources.nix {
      name = "${config.oos.name}-sources";
      inherit (build) inventory;
      inherit sourceInputs inputs;
    };
  };
}
