# The board's device tree against the kernel's binding schemas (`make CHECK_DTBS=y`), with our binding patches and
# the board's out-of-tree bindings (oos.devicetree.bindings).
# Messages the same check gives for upstream's own RK3399 boards come from rk3399-base.dtsi and are not counted;
# any other message fails the check (nix/scripts/dtbs-check.sh).
{
  lib,
  hostPkgs,
  system,
}:
let
  cfg = system.config;
  kernel = cfg.oos.kernel;
  # the compiler the kernel is built with: a cross compiler, or the native one (empty prefix) on an aarch64 host
  inherit (system._module.specialArgs.pkgsTarget.stdenv) cc;
in
hostPkgs.stdenv.mkDerivation {
  name = "check-dtbs-${cfg.oos.devicetree.name}";
  inherit (kernel) src;
  patches = map (p: p.patch) kernel.patches;

  nativeBuildInputs = with hostPkgs; [
    bison
    flex
    dtc
    which
    cc
    (python3.withPackages (ps: [
      ps.dtschema
      ps.yamllint
    ]))
  ];

  env.CROSS_COMPILE = cc.targetPrefix;

  dontConfigure = true;
  buildPhase = ''
    runHook preBuild
    b=Documentation/devicetree/bindings
    ${lib.concatStrings (
      lib.mapAttrsToList (
        dest: file:
        assert lib.assertMsg (
          builtins.match "[a-z0-9-]+/[a-z0-9,._-]+[.]yaml" dest != null
        ) "oos.devicetree.bindings: ${dest} is not <directory>/<name>.yaml";
        ''
          if [ -e "$b/${dest}" ]; then
            echo "dtbs-check: ${dest} would replace the kernel's own binding" >&2
            exit 1
          fi
          install -Dm644 ${file} "$b/${dest}"
          # dt-doc-validate exits 0 on a meta-schema error, so any message fails
          msg=$(dt-doc-validate -u "$b" "$b/${dest}" 2>&1) || true
          if [ -n "$msg" ]; then
            echo "dtbs-check: ${dest}: $msg" >&2
            exit 1
          fi
        ''
      ) cfg.oos.devicetree.bindings
    )}
    bash ${../scripts/dtbs-check.sh} ${cfg.oos.devicetree.name} ${cfg.oos.devicetree.source} ${kernel.configfile} $out \
      rk3399-rockpro64 rk3399-pinebook-pro rk3399-roc-pc
    ${lib.concatMapStrings (dest: ''
      if ! grep -qF '"http://devicetree.org/schemas/${dest}#"' "$b/processed-schema.json"; then
        echo "dtbs-check: ${dest} is not among the processed schemas" >&2
        exit 1
      fi
    '') (lib.attrNames cfg.oos.devicetree.bindings)}
    runHook postBuild
  '';
  dontInstall = true;
}
