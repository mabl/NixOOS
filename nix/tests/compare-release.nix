# Our side-install image against OOS's own release image of the OOS tree (`mho-dev-70`, build 20261205-183244): built
# from the branch oos-mho at 481e2696, our OOS input. The same command line and device tree container, every kernel
# module of the release, and the initramfs's file list with every difference explained in compare-release.json
# (nix/scripts/compare-release.py).
# The release image is fetched by its hash; bump both together with the OOS input.
{
  hostPkgs,
  system,
}:
let
  build = system.config.system.build;
  n = system.config.oos.name;
  release = hostPkgs.fetchurl {
    url = "https://github.com/dekajoule/oos/releases/download/mho-dev-70/oos-mho900-dev-70.img";
    hash = "sha256-JnRZFy2WkWTh5qDubyiS8zlvEwH2zbKmsS1ZaV+XEP0=";
  };
in
hostPkgs.runCommand "check-compare-release"
  {
    nativeBuildInputs = [
      build.oos.tools
      hostPkgs.python3
    ];
  }
  ''
    mkdir -p $out
    python3 ${../scripts/compare-release.py} ${release} ${build.bootImage}/${n}.img ${./compare-release.json} $out/report.txt
  ''
