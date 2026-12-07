# A static program with the link maps of its executables: every link of the build writes GNU ld's map
# (-Map=DIR/ names it <output>.map) into the output `linkmap`, which the image does not take. A map lists the archive
# members the linker took into that executable, and why; system.build.inventory reads from it which libraries are
# in which executable. The program itself is the same.
#
# Only the maps of executables the package installs are kept (by name, or as `passthru.linkMaps` names them): the
# other links of a build are configure's test programs (conftest, a.out), whose maps name the compiler driver's
# temporary objects (/build/ccXXXXXX.o, a new name at every build) and would make the output differ from build to
# build.
{ lib }:
p:
p.overrideAttrs (old: {
  outputs = (old.outputs or [ "out" ]) ++ [ "linkmap" ];
  env = (old.env or { }) // {
    NIX_LDFLAGS = toString (
      lib.optional (old.env ? NIX_LDFLAGS) old.env.NIX_LDFLAGS ++ [ "-Map=${placeholder "linkmap"}/" ]
    );
  };
  postUnpack = ''
    mkdir -p $linkmap
  ''
  + (old.postUnpack or "");
  postFixup = (old.postFixup or "") + ''
    keep=" ${toString (lib.attrValues (old.passthru.linkMaps or { }))} "
    installed=" $(find $out -type f -perm -u+x -printf '%f.map ') "
    for m in $linkmap/*.map; do
      [ -e "$m" ] || continue
      n=$(basename "$m")
      case "$installed$keep" in *" $n "*) ;; *) rm "$m" ;; esac
    done
  '';
})
