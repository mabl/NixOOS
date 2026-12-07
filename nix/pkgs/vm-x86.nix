# The run script of an x86_64 OOS system in QEMU with KVM (nix/scripts/vm-x86.sh), for the configuration `system`
# (its evaluated config): the app `vm-x86` for qemu-x86, and the checks' test variants of it.
{
  lib,
  writeShellApplication,
  qemu_kvm,
  zstd,
  jq,
  gptfdisk,
  coreutils,
  gnused,
  gnugrep,
  system,
}:
let
  machine = import ../lib/qemu-machine.nix;
in
writeShellApplication {
  name = "vm-x86";
  runtimeInputs = [
    qemu_kvm
    system.system.build.oos.tools
    zstd
    jq
    gptfdisk
    coreutils
    gnused
    gnugrep
  ];
  text = ''
    IMAGE=${system.system.build.sdImage}/${system.oos.name}.img.zst
    LAYOUT=${system.system.build.sdImage}/layout.json
    MACHINE=(${lib.escapeShellArgs machine.x86_64.args})
    SDCARD=(${lib.escapeShellArgs (machine.sdCard { cache = "writeback"; } "@CARD@")})
    ${builtins.readFile ../scripts/vm-x86.sh}
    main "$@"
  '';
}
