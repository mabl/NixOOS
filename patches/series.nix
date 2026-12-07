# patches/<component>/series lists the patch files of a component in the order they apply.
# Empty lines and lines starting with '#' are ignored.
{ lib }:
component:
let
  dir = ./. + "/${component}";
  lines = lib.splitString "\n" (builtins.readFile (dir + "/series"));
  names = lib.filter (l: l != "" && !lib.hasPrefix "#" l) (map lib.trim lines);
in
map (n: dir + "/${n}") names
