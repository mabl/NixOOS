# OOS's behaviour tools against the native oos-ui (`oos-ui --serve`, the MHO family, as `nix run .#demo` starts it) on
# loopback in the sandbox, each called directly as tools/README.md runs it (tools/check.sh is not run):
#
#   oos-device-test-sim   tools/device-test.py --sim: the acceptance test of a running OOS, against the oos-ui it
#                         starts itself (ui/target/debug/oos-ui of the tree: here a link to the native build)
#   oos-scpi-validate     tools/scpi_validate.py --web-port 18080: analytic waveforms in R1-R3, numeric SCPI
#   oos-sim-validate      tools/sim_validate.py --web-port 18080: SIM generation in R8 (SSC, jitter, cancellation)
#
# Each against an oos-ui of its own (scpi_validate leaves settings behind that sim_validate does not expect). The
# tools' evidence (results.json, run.log, the JSON reports) is the output. The verdict (nix/scripts/
# oos-behaviour-judge.py): exactly the known failures fail, those the unpatched OOS tree has too.
{
  hostPkgs,
  # the patched OOS tree and the native oos-ui built from it
  src,
  ui,
}:
let
  # failures of the unpatched tree (base 481e2696, the MHO build, the same results): name = reason. Each must keep
  # failing; one that passes fails its check, so the entry is removed when OOS fixes it.
  knownFailures = {
    device-test = {
      identity = "device-test.py has a profile for the family dho only (PROFILES): the MHO954 of *IDN? does not match its models DHO[89]xx";
      depth_and_rate_matrix = "the dho profile's highest sample rate (1.25 GSa/s) is below the 4 GSa/s the MHO build reports";
    };
    scpi-validate = {
      "HTTP upload selects R1" = "the source stays CH1 after the CSV upload into R1-R3";
      "trigger sweep" = "the sweep reads AUTO after NORM was set";
      "cursor A time" = "cursor A reads 5e-06 s, 0 s set";
      "cursor delta" = "the cursor delta reads 0 s, 1e-06 s expected";
    };
    sim-validate = {
      "centered SSC generates full cycle" =
        "1939394 points (the 33 kHz cycle of the step before), 1600000 expected for 40 kHz";
    };
  };

  python = hostPkgs.python3;
  # the tool's status: 0 all passed, 1 a failure among its results; anything else (a signal, a status of its own) is
  # a run that did not end as the tool ends it
  judge = known: extra: ''
    case $rc in 0 | 1) ;; *) echo "the tool ended with status $rc"; exit 1 ;; esac
    python3 ${../scripts/oos-behaviour-judge.py} "$report" ${hostPkgs.writeText "known.json" (builtins.toJSON known)} ${extra}
  '';

  # a validator against `oos-ui --serve --web-port 18080` (SCPI on its default 5555)
  validator =
    tool: known:
    hostPkgs.runCommand "oos-${tool}"
      {
        nativeBuildInputs = [
          python
          hostPkgs.curl
        ];
      }
      ''
        set -euo pipefail
        export HOME=$TMPDIR PYTHONDONTWRITEBYTECODE=1
        mkdir -p store $out
        ${ui}/bin/oos-ui --serve --store-dir store --web-port 18080 > $out/oos-ui.log 2>&1 &
        pid=$!
        trap 'kill $pid 2>/dev/null || true' EXIT
        for _ in $(seq 60); do
          curl -sf -o /dev/null http://127.0.0.1:18080/ && break
          kill -0 $pid || { cat $out/oos-ui.log; echo "oos-ui ended"; exit 1; }
          sleep 1
        done
        report=$out/${tool}.json rc=0
        python3 ${src}/tools/${
          builtins.replaceStrings [ "-" ] [ "_" ] tool
        }.py --web-port 18080 --output "$report" > $out/${tool}.log 2>&1 || rc=$?
        cat $out/${tool}.log
        ${judge known ""}
      '';
in
{
  oos-device-test-sim =
    hostPkgs.runCommand "oos-device-test-sim"
      {
        nativeBuildInputs = [ python ];
      }
      ''
        set -euo pipefail
        export HOME=$TMPDIR PYTHONDONTWRITEBYTECODE=1
        # the tree as device-test.py expects it: tools/ (each file a link into the source) beside ui/target/debug/oos-ui
        mkdir -p tree/tools tree/ui/target/debug
        ln -s ${src}/tools/* tree/tools/
        ln -s ${ui}/bin/oos-ui tree/ui/target/debug/oos-ui
        # the number of tests (one result each in a run that reaches its end: the soak and --changed are not used)
        tests=$(python3 tree/tools/device-test.py --list | sed -n 's/^[0-9]* of \([0-9]*\) tests:.*/\1/p')
        [ -n "$tests" ] || { echo "device-test.py --list names no tests"; exit 1; }
        rc=0
        python3 tree/tools/device-test.py --sim --out $out || rc=$?
        # its last line, written after the report: the run reached its end
        tail -n 1 $out/run.log | grep -q ' done: {' || { echo "device-test.py did not reach its end"; exit 1; }
        report=$out/results.json
        ${judge knownFailures.device-test "$tests"}
      '';
  oos-scpi-validate = validator "scpi-validate" knownFailures.scpi-validate;
  oos-sim-validate = validator "sim-validate" knownFailures.sim-validate;
}
