# One check of tools/check.sh's layers text, syntax, ratchet or test:tools over the whole OOS tree, as a command run in its
# root (check.sh is not run). The tree is a throwaway git repository with every file of the source committed, so
# `git ls-files` (check.sh, tools/link-check.py, ...) sees what a checkout tracks.
{
  stdenvNoCC,
  git,
  python3,
  src,
  name,
  command,
  description,
  nativeBuildInputs ? [ ],
  env ? { },
  expectFailure ? false,
  reason ? null,
}:
stdenvNoCC.mkDerivation {
  inherit name src env;
  nativeBuildInputs = [
    git
    python3
  ]
  ++ nativeBuildInputs;

  dontConfigure = true;
  dontFixup = true;
  buildPhase = ''
    runHook preBuild
    export HOME=$NIX_BUILD_TOP/home
    git init -q
    git add -A -f
    GIT_AUTHOR_DATE=2000-01-01T00:00:00Z GIT_COMMITTER_DATE=2000-01-01T00:00:00Z \
      git -c user.name=oos-check -c user.email=oos-check@localhost commit -q --no-verify -m tree
    run() (
      set -e
      ${command}
    )
    ${import ./run.nix { inherit name expectFailure reason; }}
    runHook postBuild
  '';

  installPhase = ''
    mkdir -p $out
    cp "$NIX_BUILD_TOP/log" $out/log
  '';

  meta.description = "OOS: ${description}";
}
