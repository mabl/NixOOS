# OOS's bring-up and test tools for a scope, installed as commands with the board family set (package `oos-tools`
# together with ./tools.nix; the image builds use only those):
#   oos-device-test     tools/device-test.py (OOS's checks against a running scope: SCPI, web, SSH, serial console)
#   oos-scpi-validate   tools/scpi_validate.py (the SCPI commands against a running scope)
#   oos-sim-validate    tools/sim_validate.py (the same against the simulated signal)
#   oos-mho-check       tools/mho-check.py (an MHO900 under its stock system, over adb and SCPI)
#   oos-mho-settings    tools/mho-settings.py (the stock system's settings, step by step, with mho-check)
#   oos-mho-setup       tools/mho-setup.py (the captures OOS needs from a unit, then their installation)
#   oos-sdcard-layout   tools/sdcard-layout.py (a card's stock PARM layout)
#   oos-image-manifest  tools/image-manifest.py (SHA-256 of kernel, DTB and every initramfs file)
#   oos-ssh-keys        tools/ssh-keys.py (keys in an offline mounted /oos, or a check of build seeds)
#   oos-device-deploy   tools/device-deploy.sh (this configuration's oos-ui and oos-fpgad run from /tmp on a scope)
# The files keep OOS's layout under share/oos-bringup (tools/, boot/, rootfs/board/<family>/), which the scripts find
# next to themselves: oosclient.py and device_select.py, frontpanel.py, tools/lib/board.sh and the board's
# plan-matrix.sh, boot/boardconf.py; `mho-poll` for mho-check is the configuration's (fpgad), pushed to the stock
# system over adb; `device-test.py --sim` starts the oos-ui of this build for the build host (ui-native) at the place it
# looks for it in an OOS tree (../ui/target/debug/oos-ui from the script). Programs they run: ssh and scp (openssh),
# adb (android-tools), git (`device-test.py --changed`, in the OOS checkout it is run in), grep (device-deploy.sh),
# pyserial for the serial console.
{
  lib,
  stdenvNoCC,
  makeWrapper,
  python3,
  openssh,
  android-tools,
  coreutils,
  git,
  gnugrep,
  src,
  board,
  # the configuration's programs for the scope: oos-ui and oos-fpgad for device-deploy, mho-poll for mho-check
  ui,
  fpgad,
  # oos-ui for the build host, for device-test --sim
  ui-native,
}:
let
  python = python3.withPackages (ps: [ ps.pyserial ]);
  # command, script, programs on its PATH
  pythonTools = [
    [
      "oos-device-test"
      "device-test.py"
      [
        openssh
        git
      ]
    ]
    [
      "oos-scpi-validate"
      "scpi_validate.py"
      [ ]
    ]
    [
      "oos-sim-validate"
      "sim_validate.py"
      [ ]
    ]
    [
      "oos-mho-check"
      "mho-check.py"
      [ android-tools ]
    ]
    [
      "oos-mho-settings"
      "mho-settings.py"
      [ android-tools ]
    ]
    [
      "oos-mho-setup"
      "mho-setup.py"
      [
        android-tools
        openssh
      ]
    ]
    [
      "oos-sdcard-layout"
      "sdcard-layout.py"
      [ ]
    ]
    [
      "oos-image-manifest"
      "image-manifest.py"
      [ ]
    ]
    [
      "oos-ssh-keys"
      "ssh-keys.py"
      [ ]
    ]
  ];
  files = [
    "device-test.py"
    "device_select.py"
    "oosclient.py"
    "scpi_validate.py"
    "sim_validate.py"
    "mho-check.py"
    "frontpanel.py"
    "mho-settings.py"
    "mho-setup.py"
    "sdcard-layout.py"
    "image-manifest.py"
    "ssh-keys.py"
    "device-deploy.sh"
    "lib/board.sh"
    "board/${board}/plan-matrix.sh"
  ];
in
stdenvNoCC.mkDerivation {
  pname = "oos-bringup-tools-${board}";
  version = "0";
  inherit src;

  nativeBuildInputs = [ makeWrapper ];
  dontConfigure = true;
  dontBuild = true;
  # the scripts are started by their wrappers (python, sh); plan-matrix.sh runs on the scope, as it is
  dontPatchShebangs = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/oos-bringup
    mkdir -p $share/tools $share/boot $share/rootfs/board $out/bin
    for f in ${lib.escapeShellArgs files}; do
      install -D -m 0644 tools/$f $share/tools/$f
    done
    cp boot/boardconf.py $share/boot/
    cp -r rootfs/board/${board} $share/rootfs/board/${board}
    ln -s ${fpgad}/bin/mho-poll $share/tools/mho-poll
    mkdir -p $share/ui/target/debug
    ln -s ${ui-native}/bin/oos-ui $share/ui/target/debug/oos-ui
    ${lib.concatMapStrings (t: ''
      makeWrapper ${python}/bin/python3 $out/bin/${builtins.elemAt t 0} \
        --add-flags $share/tools/${builtins.elemAt t 1} --set OOS_BOARD ${board} \
        --prefix PATH : ${lib.makeBinPath (builtins.elemAt t 2)}
    '') pythonTools}
    makeWrapper ${stdenvNoCC.shell} $out/bin/oos-device-deploy \
      --add-flags $share/tools/device-deploy.sh --set OOS_BOARD ${board} \
      --set-default OOS_DEPLOY_UI ${ui}/bin/oos-ui --set-default OOS_DEPLOY_FPGAD ${fpgad}/bin/oos-fpgad \
      --prefix PATH : ${
        lib.makeBinPath [
          openssh
          coreutils
          gnugrep
        ]
      }
    runHook postInstall
  '';

  # every command starts and says how it is used
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    for t in ${lib.concatMapStringsSep " " (t: builtins.elemAt t 0) pythonTools}; do
      case $t in
        oos-image-manifest)
          # no options: its usage when the three paths are missing
          ! $out/bin/$t > help.txt 2>&1 ;;
        *) $out/bin/$t --help > help.txt 2>&1 ;;
      esac
      grep -qi "usage\|image-manifest" help.txt || { cat help.txt; echo "$t: no usage"; exit 1; }
    done
    ! $out/bin/oos-device-deploy > help.txt 2>&1
    grep -q "usage: device-deploy.sh" help.txt || { cat help.txt; echo "oos-device-deploy: no usage"; exit 1; }
    share=$out/share/oos-bringup
    [ -x $share/tools/mho-poll ]
    # what device-test --sim starts, relative to the script
    [ -x "$share/tools/../ui/target/debug/oos-ui" ]
    runHook postInstallCheck
  '';

  meta = {
    description = "OOS bring-up and test tools for the ${board} board family";
    license = lib.licenses.gpl2Plus;
    mainProgram = "oos-device-test";
  };
}
