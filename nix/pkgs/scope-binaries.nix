# The comparison of the image's programs of two OOS trees (nix/scripts/scope-binaries.sh): the app scope-binaries
# (the patched tree against its base) and checks.scope-binaries.
{
  lib,
  writeShellApplication,
  coreutils,
  # system.build.oos.scope-binaries of each side
  base,
  this,
  baseName,
  thisName,
}:
writeShellApplication {
  name = "scope-binaries";
  runtimeInputs = [ coreutils ];
  text = ''
    BASE=${base}
    THIS=${this}
    BASE_NAME=${lib.escapeShellArg "${baseName} (${base})"}
    THIS_NAME=${lib.escapeShellArg "${thisName} (${this})"}
    ${builtins.readFile ../scripts/scope-binaries.sh}
    main "$@"
  '';
}
