# The source bundle of one or more configurations (packages.sources, system.build.sources): the corresponding
# source of everything in the images, what OOS's tools/release-sources.sh lists for a release. Driven by the
# inventory: every entry's source files (sources in inventory.json; nix/scripts/sources.py), plus this repository at
# its revision, every flake input and flake.lock. `check` (checks.sources) compares the inventory with the bundle's
# inputs without fetching or copying anything.
{
  lib,
  runCommand,
  writeText,
  python3,
  xz,
  name,
  inventory,
  # the store paths the entries' sources are in, with their context (system.build.sourceInputs)
  sourceInputs,
  # the flake's inputs, self among them
  inputs,
}:
let
  plain = builtins.unsafeDiscardStringContext;
  lock = lib.importJSON ../../flake.lock;
  inherit (inputs) self;

  flakeInputs = lib.mapAttrsToList (
    input: node:
    let
      i = inputs.${input};
      l = lock.nodes.${node}.locked;
    in
    {
      name = input;
      path = i.outPath;
      rev = i.rev or null;
      narHash = i.narHash or null;
      ref = lock.nodes.${node}.original.ref or null;
      url = if l.type == "github" then "https://github.com/${l.owner}/${l.repo}" else l.url or null;
    }
  ) lock.nodes.${lock.root}.inputs;

  manifest = {
    inputs = lib.unique sourceInputs;
    inherit flakeInputs;
    repository = {
      path = self.outPath;
      rev = self.rev or self.dirtyRev or null;
    };
  };
  script = ../scripts/sources.py;
  # the same without context: what the check compares, without fetching it
  plainManifest = writeText "${name}-check-manifest.json" (plain (builtins.toJSON manifest));
in
runCommand name
  {
    nativeBuildInputs = [
      python3
      xz
    ];
    manifest = writeText "${name}-manifest.json" (builtins.toJSON manifest);
    passthru.check = runCommand "${name}-check" { nativeBuildInputs = [ python3 ]; } ''
      mkdir selftest
      python3 ${script} selftest selftest
      python3 ${script} check ${inventory}/inventory.json ${plainManifest}

      # the check names an entry without source and an entry whose source is not among the bundle's inputs
      python3 - ${inventory}/inventory.json <<'EOF'
      import json, sys
      inv = json.load(open(sys.argv[1]))
      a, b = inv["entries"][0], inv["entries"][1]
      a["sources"] = [s for s in a["sources"] if s["role"] == "patch"]
      b["sources"] = [{"role": "source", "path": "/nix/store/00000000000000000000000000000000-elsewhere"}]
      json.dump(inv, open("broken.json", "w"))
      print(a["name"], b["name"], sep="\n", file=open("names", "w"))
      EOF
      if python3 ${script} check broken.json ${plainManifest} > out.txt 2>&1; then
        cat out.txt; echo "check passed an inventory with entries lacking their source"; exit 1
      fi
      cat out.txt
      while read -r n; do grep -qF "$n" out.txt || { echo "check did not name $n"; exit 1; }; done < names
      touch $out
    '';
  }
  ''
    python3 ${script} bundle $out ${inventory} $manifest
  ''
