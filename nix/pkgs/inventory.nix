# inventory.json and inventory.md of one or more configurations (nix/modules/inventory.nix gives each one's data;
# nix/scripts/inventory.py merges them, packages by derivation).
{
  runCommand,
  python3,
  name,
  data,
}:
runCommand name { nativeBuildInputs = [ python3 ]; } ''
  mkdir $out
  python3 ${../scripts/inventory.py} $out ${toString data}
''
