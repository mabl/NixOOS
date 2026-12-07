# The opt-in 5.0 GT/s variant (oos.hardware.pcie.allowGen2) stays buildable without building a second kernel: the
# kernel series with the optional patch applies to the current source, and the board's device tree takes the Gen2
# overlay with the link speed it asks for.
{
  hostPkgs,
  system,
}:
let
  gen2 = system.extendModules { modules = [ { oos.hardware.pcie.allowGen2 = true; } ]; };
  cfg = gen2.config;
  patched = hostPkgs.applyPatches {
    name = "linux-gen2-patched";
    inherit (cfg.oos.kernel) src;
    patches = map (p: p.patch) cfg.oos.kernel.patches;
  };
in
hostPkgs.runCommand "check-pcie-gen2" { nativeBuildInputs = [ hostPkgs.dtc ]; } ''
  set -eu
  echo "kernel series with the optional patch: ${toString (map (p: p.name) cfg.oos.kernel.patches)}"
  test -d ${patched}/drivers/pci/controller
  speed=$(fdtget ${cfg.system.build.dtb} /pcie@f8000000 max-link-speed)
  echo "max-link-speed of the Gen2 device tree: $speed"
  [ "$speed" = 2 ] || { echo "the Gen2 overlay did not set max-link-speed = 2"; exit 1; }
  mkdir -p $out
  echo "$speed" > $out/max-link-speed
''
