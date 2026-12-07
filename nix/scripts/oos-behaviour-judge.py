#!/usr/bin/env python3
"""oos-behaviour-judge.py REPORT KNOWN.json [TESTS]: the verdict on one run of an OOS behaviour tool against
oos-ui --serve.

REPORT: the evidence the tool wrote, either device-test.py's results.json (a list of {"test", "result"}; FAIL and
ERROR are failures, as tools/device_select.py counts them, GONE ends the run; TESTS: the number of tests the run
has, one result each when it ran to its end) or the JSON of scpi_validate.py and
sim_validate.py ({"checks": [{"name", "passed"}], "error"}). KNOWN.json: {name: reason} of the failures the unpatched
OOS tree has too. The run passes when exactly the known ones fail, each as a plain failure (FAIL; never ERROR or
GONE, a test that crashed or lost the scope): a new failure fails it, and so does a known one that passes now (its
entry is then removed).
"""

import json
import sys


def main():
    report = json.load(open(sys.argv[1]))
    known = json.load(open(sys.argv[2]))
    plain = set()
    if isinstance(report, list):
        failed = {
            r["test"]: f"{r['result']}: {r['detail']}" for r in report if r["result"] in ("FAIL", "ERROR", "GONE")
        }
        plain = {r["test"] for r in report if r["result"] == "FAIL"}
        counts = {}
        for r in report:
            counts[r["result"]] = counts.get(r["result"], 0) + 1
        print(f"results: {counts}")
        if not report:
            sys.exit("no test ran")
        if len(sys.argv) > 3 and len(report) != int(sys.argv[3]):
            sys.exit(f"{len(report)} results of {sys.argv[3]} tests: the run did not reach its end")
    else:
        if report.get("error"):
            sys.exit(f"the tool stopped: {report['error']}")
        if not report.get("checks"):
            sys.exit("no check ran")
        failed = {c["name"]: c for c in report["checks"] if not c["passed"]}
        plain = set(failed)
        print(f"checks: {report['passed']} passed, {report['failed']} failed")
    bad = False
    for name, detail in sorted(failed.items()):
        if name in known and name in plain:
            print(f"KNOWN {name}: {known[name]}")
        else:
            print(f"FAIL  {name}: {detail}")
            bad = True
    for name in sorted(set(known) - set(failed)):
        print(f"PASS  {name}, a known failure: remove it from the known failures")
        bad = True
    if bad:
        sys.exit(1)
    print("as expected: no failure but the known ones")


if __name__ == "__main__":
    main()
